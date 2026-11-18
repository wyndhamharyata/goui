package render

import NS "core:sys/darwin/Foundation"
import "core:time"
import MTL "vendor:darwin/Metal"

// For headless snapshots: draws the last frame into memory, as BGRA with premultiplied alpha.
read_pixels :: proc(allocator := context.allocator) -> (pixels: []u8, size: [2]int) {
	target := _state.target
	if target == nil || target.frame_index == 0 do return

	size = {int(target.size_px.x), int(target.size_px.y)}
	texture := _make_readable_texture(size)
	defer texture->release()

	buf := target.bufs[(target.frame_index - 1) % _FRAMES_IN_FLIGHT]
	cmd_buf := _state.queue->commandBuffer()
	_encode_pass(cmd_buf, texture, buf)
	cmd_buf->commit()
	cmd_buf->waitUntilCompleted()

	pixels = make([]u8, size.x * size.y * _BYTES_PER_PIXEL, allocator)
	region := MTL.Region{{0, 0, 0}, {NS.Integer(size.x), NS.Integer(size.y), 1}}
	texture->getBytes(raw_data(pixels), NS.UInteger(size.x * _BYTES_PER_PIXEL), region, 0)

	return
}

// Draws the last frame again and returns the GPU's time for it, for benchmarks.
time_gpu_frame :: proc() -> time.Duration {
	target := _state.target
	if target == nil || target.frame_index == 0 do return 0

	pool := NS.AutoreleasePool.alloc()->init()
	defer pool->drain()

	size := [2]int{int(target.size_px.x), int(target.size_px.y)}
	texture := _make_target(size)
	defer texture->release()

	cmd_buf := _state.queue->commandBuffer()
	_encode_pass(cmd_buf, texture, target.bufs[(target.frame_index - 1) % _FRAMES_IN_FLIGHT])
	cmd_buf->commit()
	cmd_buf->waitUntilCompleted()

	return time.Duration((cmd_buf->GPUEndTime() - cmd_buf->GPUStartTime()) * 1e9)
}

// A texture the CPU can read back, in the color mode in use.
_make_readable_texture :: proc(size: [2]int) -> ^MTL.Texture {
	descriptor := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(
		_to_pixel_format(),
		NS.UInteger(size.x),
		NS.UInteger(size.y),
		false,
	)

	descriptor->setUsage({.RenderTarget, .ShaderRead})
	descriptor->setStorageMode(.Shared)

	return _state.device->newTextureWithDescriptor(descriptor)
}
