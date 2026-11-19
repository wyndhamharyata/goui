package render

import "base:intrinsics"
import "core:mem"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

// layer may be nil when there is no screen. Call use_target to draw into the target.
make_target :: proc(layer: ^CA.MetalLayer) -> ^Target {
	target := new(Target)
	target.layer = layer
	for &buf in target.bufs {
		buf = _state.device->newBufferWithLength(INITIAL_INSTANCE_COUNT * size_of(Instance), {})
	}

	return target
}

use_target :: proc(target: ^Target) {
	_state.target = target
}

// Frees the target once the GPU finishes its frames.
destroy_target :: proc(target: ^Target) {
	for cmd_buf in target.cmd_bufs {
		if cmd_buf == nil do continue

		cmd_buf->waitUntilCompleted()
		cmd_buf->release()
	}
	for buf in target.bufs do buf->release()
	delete(target.shown_instances)
	delete(target.shown_batches)
	delete(target.shown_layers)

	if _state.target == target do _state.target = nil
	free(target)
}

begin_frame :: proc(size_px: [2]f32) {
	_state.target.size_px = size_px
	layer := _state.target.layer
	if layer != nil && layer->pixelFormat() != _to_pixel_format() do layer->setPixelFormat(_to_pixel_format())

	clear(&_state.instances)
	clear(&_state.batches)
	clear(&_state.layers)
	clear(&_state.raster_passes)

	_state.frame_count += 1
	if _state.frame_count % 60 == 0 do _free_unused_rasters()
}

end_frame :: proc(drawable: ^CA.MetalDrawable) {
	target := _state.target
	upload_count := intrinsics.atomic_load(&_state.upload_count)

	if drawable != nil && _is_same_as_shown(target, upload_count) do return

	slot := target.frame_index % _FRAMES_IN_FLIGHT
	target.frame_index += 1
	_release_cmd_buf(target, slot)

	buf := _fill_buf(target, slot)

	// With no window, a frame draws only when read, but its rasters must be ready for the frames after it.
	if drawable == nil {
		_draw_rasters(target, buf, slot)
		return
	}

	_draw_window(target, drawable, buf, slot)
	_show(target, drawable, upload_count)
}

// Sends the rasters of a framed built without a window, which nothing presents.
_draw_rasters :: proc(target: ^Target, buf: ^MTL.Buffer, slot: int) {
	if len(_state.raster_passes) == 0 do return

	cmd_buf := _state.queue->commandBuffer()
	_encode_rasters(cmd_buf, buf)
	cmd_buf->commit()
	cmd_buf->retain()
	target.cmd_bufs[slot] = cmd_buf
	_commit_rasters()
}

_draw_window :: proc(target: ^Target, drawable: ^CA.MetalDrawable, buf: ^MTL.Buffer, slot: int) {
	cmd_buf := _state.queue->commandBuffer()
	_encode_pass(cmd_buf, drawable->texture(), buf)
	_commit_rasters()
	cmd_buf->retain()
	target.cmd_bufs[slot] = cmd_buf

	if intrinsics.objc_send(bool, target.layer, "presentsWithTransaction") {
		cmd_buf->commit()
		cmd_buf->waitUntilScheduled()
		intrinsics.objc_send(nil, drawable, "present")
		return
	}

	cmd_buf->presentDrawable(drawable)
	cmd_buf->commit()
}

// Keeps this frame so the next frame that matches it can skip drawing.
_show :: proc(target: ^Target, drawable: ^CA.MetalDrawable, upload_count: int) {
	_state.instances, target.shown_instances = target.shown_instances, _state.instances
	_state.batches, target.shown_batches = target.shown_batches, _state.batches
	_state.layers, target.shown_layers = target.shown_layers, _state.layers

	// A frame drawn during a resize has the drawable's old size, and the layer stretches it.
	texture := drawable->texture()
	target.shown_size_px = {f32(texture->width()), f32(texture->height())}
	target.shown_upload_count = upload_count
	target.shown_color_flags = _state.color_flags
}

// Waits for the command buffer in the slot, so its buffer can be written again.
_release_cmd_buf :: proc(target: ^Target, slot: int) {
	prev := target.cmd_bufs[slot]
	if prev == nil do return

	prev->waitUntilCompleted()
	prev->release()
	target.cmd_bufs[slot] = nil
}

// Grows the slot's buffer to hold this frame's instances and layers, fills it, and returns it.
_fill_buf :: proc(target: ^Target, slot: int) -> ^MTL.Buffer {
	buf := _grow_buf(target, slot, _to_layer_offset() + len(_state.layers) * size_of(Layer_Data))

	instance_bytes := len(_state.instances) * size_of(Instance)
	layer_bytes := len(_state.layers) * size_of(Layer_Data)
	intrinsics.mem_copy_non_overlapping(buf->contentsPointer(), raw_data(_state.instances), instance_bytes)

	if layer_bytes > 0 {
		layers_at := rawptr(uintptr(buf->contentsPointer()) + uintptr(_to_layer_offset()))
		intrinsics.mem_copy_non_overlapping(layers_at, raw_data(_state.layers), layer_bytes)
	}

	return buf
}

// The slot's buffer, made larger when it is too small for needed_bytes.
_grow_buf :: proc(target: ^Target, slot: int, needed_bytes: int) -> ^MTL.Buffer {
	buf := target.bufs[slot]
	if int(buf->length()) >= needed_bytes do return buf

	capacity := int(buf->length())
	for capacity < needed_bytes do capacity *= 2

	buf->release()
	buf = _state.device->newBufferWithLength(NS.UInteger(capacity), {})
	target.bufs[slot] = buf

	return buf
}

// Layers follow the instances in the same buffer, at an offset any Mac can bind.
_to_layer_offset :: proc() -> int {
	LAYER_ALIGNMENT :: 256
	return (len(_state.instances) * size_of(Instance) + LAYER_ALIGNMENT - 1) / LAYER_ALIGNMENT * LAYER_ALIGNMENT
}

_is_same_as_shown :: proc(target: ^Target, upload_count: int) -> bool {
	batch_bytes := mem.slice_to_bytes(_state.batches[:])
	instance_bytes := mem.slice_to_bytes(_state.instances[:])
	layer_bytes := mem.slice_to_bytes(_state.layers[:])

	is_same_size :=
		target.size_px == target.shown_size_px &&
		_state.color_flags == target.shown_color_flags
	is_same_batches := mem.compare(batch_bytes, mem.slice_to_bytes(target.shown_batches[:])) == 0
	is_same_instances := mem.compare(instance_bytes, mem.slice_to_bytes(target.shown_instances[:])) == 0
	is_same_layers := mem.compare(layer_bytes, mem.slice_to_bytes(target.shown_layers[:])) == 0

	return(
		is_same_size &&
		upload_count == target.shown_upload_count &&
		is_same_batches &&
		is_same_instances &&
		is_same_layers
	)
}
