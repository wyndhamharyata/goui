package render

import "base:intrinsics"
import "base:runtime"
import "core:fmt"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"

_shader_source := #load("shaders.metal", string)

// Every window shares one renderer. Later calls, such as from each headless run, do nothing.
start :: proc(device: ^MTL.Device) {
	if _state.device != nil do return

	_state.allocator = runtime.heap_allocator()
	_state.instances = make([dynamic]Instance, 0, INITIAL_INSTANCE_COUNT, _state.allocator)
	_state.batches = make([dynamic]_Batch, 0, INITIAL_INSTANCE_COUNT / 8, _state.allocator)
	_state.layers = make([dynamic]Layer_Data, 0, INITIAL_INSTANCE_COUNT / 8, _state.allocator)
	_state.raster_passes = make([dynamic]_Raster_Pass, 0, 8, _state.allocator)
	_state.rasters = make(map[u64]_Raster, 16, _state.allocator)

	_state.device = device
	_state.queue = device->newCommandQueue()

	library, library_error := device->newLibraryWithSource(
		NS.String.alloc()->initWithOdinString(_shader_source),
		nil,
	)

	if library == nil {
		fmt.panicf(
			"render: shaders do not compile: %s",
			library_error->localizedDescription()->odinString(),
		)
	}

	descriptor := MTL.RenderPipelineDescriptor.alloc()->init()
	descriptor->setVertexFunction(library->newFunctionWithName(NS.AT("vertex_main")))
	descriptor->setFragmentFunction(library->newFunctionWithName(NS.AT("fragment_main")))
	_make_pipelines(device, descriptor)

	sampler_descriptor := MTL.SamplerDescriptor.alloc()->init()
	sampler_descriptor->setMinFilter(.Linear)
	sampler_descriptor->setMagFilter(.Linear)
	_state.sampler = device->newSamplerState(sampler_descriptor)

	// A texture that tiles, such as a pattern, repeats past its edges.
	sampler_descriptor->setSAddressMode(.Repeat)
	sampler_descriptor->setTAddressMode(.Repeat)
	_state.tile_sampler = device->newSamplerState(sampler_descriptor)

	white := [4]u8{255, 255, 255, 255}
	_state.white_texture = make_texture({1, 1}, .RGBA8Unorm)
	upload_texture(_state.white_texture, {0, 0, 1, 1}, raw_data(white[:]), _BYTES_PER_PIXEL)
}

// The shaders emit premultiplied color. A clear pipeline keeps only the color under each shape
// that the shape leaves uncovered. An sRGB target blends in linear light.
_make_pipelines :: proc(device: ^MTL.Device, descriptor: ^MTL.RenderPipelineDescriptor) {
	attachment := descriptor->colorAttachments()->object(0)
	attachment->setBlendingEnabled(true)
	attachment->setDestinationRGBBlendFactor(.OneMinusSourceAlpha)
	attachment->setDestinationAlphaBlendFactor(.OneMinusSourceAlpha)

	for is_linear in 0 ..< 2 {
		format := MTL.PixelFormat.BGRA8Unorm
		if is_linear == 1 do format = .BGRA8Unorm_sRGB
		attachment->setPixelFormat(format)

		for is_clear in 0 ..< 2 {
			source := MTL.BlendFactor.One
			if is_clear == 1 do source = .Zero
			attachment->setSourceRGBBlendFactor(source)
			attachment->setSourceAlphaBlendFactor(source)

			pipeline, pipeline_error := device->newRenderPipelineStateWithDescriptor(descriptor)
			if pipeline == nil {
				fmt.panicf("render: no pipeline: %s", pipeline_error->localizedDescription()->odinString())
			}
			_state.pipelines[is_linear][is_clear] = pipeline
		}
	}
}

make_texture :: proc(size_px: [2]int, format: MTL.PixelFormat) -> ^MTL.Texture {
	// Image threads have no autorelease pool of their own, and Metal autoreleases the descriptor.
	pool := NS.AutoreleasePool.alloc()->init()
	defer pool->drain()

	descriptor := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(
		format,
		NS.UInteger(size_px.x),
		NS.UInteger(size_px.y),
		false,
	)

	descriptor->setUsage({.ShaderRead})

	return _state.device->newTextureWithDescriptor(descriptor)
}

upload_texture :: proc(texture: ^MTL.Texture, region: [4]int, pixels: rawptr, bytes_per_row: int) {
	mtl_region := MTL.Region {
		{NS.Integer(region.x), NS.Integer(region.y), 0},
		{NS.Integer(region.z), NS.Integer(region.w), 1},
	}

	texture->replaceRegion(mtl_region, 0, pixels, NS.UInteger(bytes_per_row))
	intrinsics.atomic_add(&_state.upload_count, 1)
}

_make_target :: proc(size: [2]int) -> ^MTL.Texture {
	descriptor := MTL.TextureDescriptor.texture2DDescriptorWithPixelFormat(
		_to_pixel_format(),
		NS.UInteger(size.x),
		NS.UInteger(size.y),
		false,
	)
	descriptor->setUsage({.RenderTarget, .ShaderRead})
	descriptor->setStorageMode(.Private)

	return _state.device->newTextureWithDescriptor(descriptor)
}

// Linear blends in linear light; P3 writes Display P3 for a layer in that space.
set_color_mode :: proc(mode: Color_Mode) {
	flags: u32
	if .Linear in mode do flags |= 1
	if .P3 in mode do flags |= 2

	_state.color_flags = flags
}

_to_pixel_format :: proc() -> MTL.PixelFormat {
	if _state.color_flags & 1 != 0 do return .BGRA8Unorm_sRGB

	return .BGRA8Unorm
}

// The first index of _state.pipelines for the color mode in use.
_to_is_linear :: proc() -> int {
	if _state.color_flags & 1 != 0 do return 1

	return 0
}
