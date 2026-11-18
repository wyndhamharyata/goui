package render

import MTL "vendor:darwin/Metal"

// One instance with the textures it draws with. ui keeps these to redraw a box's last frame.
_Pushed :: struct {
	instance: Instance,
	texture:  ^MTL.Texture,
	layers:   [MAX_LAYERS]Layer,
}

push :: proc(instance: Instance, texture: ^MTL.Texture = nil, layers: []Layer = nil) {
	if len(_state.instances) >= _MAX_INSTANCE_COUNT do return

	instance := instance
	instance.round_clip = _state.round_clip
	instance.layer_first, instance.layer_count = u32(len(_state.layers)), u32(len(layers))

	layer_textures: [MAX_LAYERS]^MTL.Texture
	for layer, slot in layers {
		append(&_state.layers, layer.data)
		layer_textures[slot] = layer.texture
	}

	texture := texture
	if texture == nil do texture = _state.white_texture

	can_join := _can_join_last_batch(texture, layer_textures, instance.kind)
	_state.is_batch_cut = false

	if can_join {
		_add_to_last_batch(layer_textures)
	} else {
		append(
			&_state.batches,
			_Batch {
				texture = texture,
				first_index = len(_state.instances),
				count = 1,
				layer_textures = layer_textures,
			},
		)
	}

	append(&_state.instances, instance)
}

// A batch's layer textures are free until an instance with layers takes them.
_add_to_last_batch :: proc(layer_textures: [MAX_LAYERS]^MTL.Texture) {
	last := &_state.batches[len(_state.batches) - 1]
	last.count += 1
	if layer_textures != {} do last.layer_textures = layer_textures
}

// Erases a rounded rect of the frame so far, in pixels.
push_clear :: proc(rect_px: [4]f32, corner_radius: [4]f32, clip_px: [4]f32) {
	if len(_state.instances) >= _MAX_INSTANCE_COUNT do return

	append(
		&_state.batches,
		_Batch{texture = _state.white_texture, first_index = len(_state.instances), count = 1, is_clear = true},
	)
	append(
		&_state.instances,
		Instance {
			rect = rect_px,
			color = {0, 0, 0, 1},
			corner_radius = corner_radius,
			clip = clip_px,
			round_clip = _state.round_clip,
		},
	)
}

// Every push until the next call is cut to clip; a zero Round_Clip cuts nothing.
set_round_clip :: proc(clip: Round_Clip) {
	_state.round_clip = clip
}

round_clip :: proc() -> Round_Clip {
	return _state.round_clip
}

_pushed_count :: proc() -> int {
	return len(_state.instances)
}

// Appends every instance from index first on, with its texture.
_read_pushed :: proc(first: int, into: ^[dynamic]_Pushed) {
	for batch in _state.batches {
		if batch.is_clear || batch.target != nil do continue

		for index in max(first, batch.first_index) ..< batch.first_index + batch.count {
			instance := _state.instances[index]
			pushed := _Pushed{instance = instance, texture = batch.texture}
			for &layer, slot in pushed.layers[:instance.layer_count] {
				layer = {_state.layers[int(instance.layer_first) + slot], batch.layer_textures[slot]}
			}

			append(into, pushed)
		}
	}
}

// A batch's layer textures are free until an instance with layers takes them.
_can_join_last_batch :: proc(
	texture: ^MTL.Texture,
	layer_textures: [MAX_LAYERS]^MTL.Texture,
	kind: Kind,
) -> bool {
	if _state.is_batch_cut || len(_state.batches) == 0 do return false

	last := &_state.batches[len(_state.batches) - 1]
	if last.is_clear do return false

	is_same_layers :=
		layer_textures == {} || last.layer_textures == {} || last.layer_textures == layer_textures
	is_same_texture := last.texture == texture || kind == .Solid

	return is_same_layers && is_same_texture
}
