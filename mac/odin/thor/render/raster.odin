package render

import "core:hash/xxhash"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:slice"

// Starts what end_raster may draw from a texture. Nothing pushed before it shares a batch with what follows.
begin_raster :: proc() -> Raster_Mark {
	_state.is_batch_cut = true

	return {
		instance = len(_state.instances),
		layer = len(_state.layers),
		batch = len(_state.batches),
		rendered = _state.rendered,
	}
}

// Draws what was pushed since mark, in a box's own pixels, at origin_px from key's texture, which renders only when it changes.
end_raster :: proc(key: u64, mark: Raster_Mark, origin_px: [2]f32, clip_px: [4]f32, opacity: f32) {
	if len(_state.instances) == mark.instance do return

	bounds := _to_pushed_bounds(mark.instance)
	size := [2]f32{bounds.z - bounds.x, bounds.w - bounds.y}
	if size.x <= 0 || size.y <= 0 do return

	// Too large for a texture: the box draws straight into the window instead.
	if size.x > MAX_RASTER_PX || size.y > MAX_RASTER_PX {
		_place_pushed(mark, origin_px, clip_px)
		return
	}

	window_key := _to_window_key(key)
	hash := _hash_pushed(mark)
	raster := _state.rasters[window_key] or_else {}

	if _is_same_raster(raster, hash, bounds) && _state.rendered == mark.rendered {
		_drop_pushed(mark)
	} else {
		_render_pushed_into(&raster, mark, bounds, window_key, hash)
	}

	raster.used_frame = _state.frame_count
	_state.rasters[window_key] = raster

	_state.is_batch_cut = true
	moved := _to_move_rect(origin_px)
	push(
		{
			rect = bounds + moved,
			uv = {0, 0, 1, 1},
			color = {1, 1, 1, opacity},
			clip = clip_px,
			kind = .Raster,
		},
		raster.texture,
	)
}

// Whether the raster's texture already holds what was pushed since mark, at the same place.
_is_same_raster :: proc(raster: _Raster, hash: u64, bounds: [4]f32) -> bool {
	return(
		raster.texture != nil &&
		raster.hash == hash &&
		raster.bounds == bounds &&
		raster.format == _to_pixel_format()
	)
}

// Throws away what was pushed since mark, as the raster's texture already holds it.
_drop_pushed :: proc(mark: Raster_Mark) {
	resize(&_state.instances, mark.instance)
	resize(&_state.layers, mark.layer)
	resize(&_state.batches, mark.batch)
}

// Draws what was pushed since mark into the raster's texture, making it again when its size or format changed.
_render_pushed_into :: proc(raster: ^_Raster, mark: Raster_Mark, bounds: [4]f32, window_key, hash: u64) {
	_resize_raster_texture(raster, bounds)
	raster.bounds = bounds

	for &batch in _state.batches[mark.batch:] {
		if batch.target == nil do batch.target = raster.texture
	}

	append(
		&_state.raster_passes,
		_Raster_Pass {
			texture = raster.texture,
			bounds = bounds,
			first_batch = mark.batch,
			key = window_key,
			hash = hash,
		},
	)
	_state.rendered += 1
}

// Makes the raster's texture the size of bounds, when it is not that size and format already.
_resize_raster_texture :: proc(raster: ^_Raster, bounds: [4]f32) {
	size := [2]f32{bounds.z - bounds.x, bounds.w - bounds.y}
	was_size := [2]f32{raster.bounds.z - raster.bounds.x, raster.bounds.w - raster.bounds.y}
	if raster.texture != nil && was_size == size && raster.format == _to_pixel_format() do return

	if raster.texture != nil do raster.texture->release()
	raster.texture, raster.format = _make_target({int(size.x), int(size.y)}), _to_pixel_format()
}

// Keys a raster by its own key and the target it is drawn for.
_to_window_key :: proc(key: u64) -> u64 {
	return key ~ u64(uintptr(_state.target)) * 0x9e3779b97f4a7c15
}

// Adding it to a rect moves the rect's top left to origin.
_to_move_rect :: proc(origin: [2]f32) -> [4]f32 {
	return {origin.x, origin.y, origin.x, origin.y}
}

// The pixels the instances since first cover, padded for their soft edges and cut to their clips.
_to_pushed_bounds :: proc(first: int) -> [4]f32 {
	bounds := [4]f32{max(f32), max(f32), min(f32), min(f32)}

	for instance in _state.instances[first:] {
		rect, ok := _to_instance_bounds(instance)
		if !ok do continue

		bounds.xy = linalg.min(bounds.xy, rect.xy)
		bounds.zw = linalg.max(bounds.zw, rect.zw)
	}

	if bounds.z <= bounds.x do return {}

	return {math.floor(bounds.x), math.floor(bounds.y), math.ceil(bounds.z), math.ceil(bounds.w)}
}

// The pixels an instance covers, padded for its soft edge and cut to its clip.
_to_instance_bounds :: proc(instance: Instance) -> (rect: [4]f32, ok: bool) {
	pad: f32
	#partial switch instance.kind {
	case .Solid:
		pad = instance.softness + 1
	case .Shadow:
		pad = instance.softness * 1.5 + 1
	}

	rect = instance.rect + {-pad, -pad, pad, pad}
	if instance.rotation != 0 do rect = _to_turned_bounds(rect)

	rect.xy = linalg.max(rect.xy, instance.clip.xy)
	rect.zw = linalg.min(rect.zw, instance.clip.zw)
	if rect.z <= rect.x || rect.w <= rect.y do return rect, false

	return rect, true
}

// The square that holds a rect at any turn of it about its center.
_to_turned_bounds :: proc(rect: [4]f32) -> [4]f32 {
	center := (rect.xy + rect.zw) / 2
	reach := max(rect.z - rect.x, rect.w - rect.y) * 0.71

	return {center.x - reach, center.y - reach, center.x + reach, center.y + reach}
}

// Hashes what was pushed since mark in a form that a move of the whole leaves the same.
_hash_pushed :: proc(mark: Raster_Mark) -> u64 {
	instances := _state.instances[mark.instance:]
	layer_bytes := mem.slice_to_bytes(_state.layers[mark.layer:])
	batches := _state.batches[mark.batch:]
	bytes := make(
		[dynamic]u8,
		0,
		len(instances) * size_of(Instance) + len(layer_bytes) + len(batches) * 6 * size_of(rawptr),
		context.temp_allocator,
	)

	append(&bytes, ..mem.slice_to_bytes(instances))
	for &instance in slice.reinterpret([]Instance, bytes[:]) do instance.layer_first -= u32(mark.layer)
	append(&bytes, ..layer_bytes)

	for batch in batches {
		textures := [?]rawptr {
			batch.texture,
			batch.target,
			batch.layer_textures[0],
			batch.layer_textures[1],
			batch.layer_textures[2],
			batch.layer_textures[3],
		}
		append(&bytes, ..mem.slice_to_bytes(textures[:]))
	}

	return xxhash.XXH3_64_default(bytes[:])
}

// Moves what was pushed since mark from a box's own pixels to the window's, cut to clip.
_place_pushed :: proc(mark: Raster_Mark, origin: [2]f32, clip: [4]f32) {
	moved := _to_move_rect(origin)
	for &instance in _state.instances[mark.instance:] {
		instance.rect += moved
		instance.clip += moved
		if instance.round_clip.corner_radius != {} do instance.round_clip.rect += moved

		instance.clip.xy = linalg.max(instance.clip.xy, clip.xy)
		instance.clip.zw = linalg.min(instance.clip.zw, clip.zw)
	}
}

_free_unused_rasters :: proc() {
	gone := make([dynamic]u64, context.temp_allocator)
	for key, raster in _state.rasters {
		if _state.frame_count - raster.used_frame > _RASTER_KEEP_FRAMES do append(&gone, key)
	}
	for key in gone {
		_state.rasters[key].texture->release()
		delete_key(&_state.rasters, key)
	}
}
