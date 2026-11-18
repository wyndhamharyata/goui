package render

import "base:runtime"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

_FRAMES_IN_FLIGHT :: 3
_MAX_INSTANCE_COUNT :: 64 * 1024
INITIAL_INSTANCE_COUNT :: 8 * 1024
_QUAD_VERTEX_COUNT :: 4
_BYTES_PER_PIXEL :: 4

_Batch :: struct {
	texture:     ^MTL.Texture,
	first_index: int,
	count:       int,
	// Erases beneath its instances so glass behind the window shows through.
	is_clear:       bool,
	// Layer i of each instance reads texture i.
	layer_textures: [MAX_LAYERS]^MTL.Texture,
	// A raster's texture that the batch draws into, in place of the window.
	target:         ^MTL.Texture,
}

MAX_RASTER_PX :: 8192

// A raster is unused this many frames before its texture is freed.
_RASTER_KEEP_FRAMES :: 120

_Raster :: struct {
	texture:    ^MTL.Texture,
	format:     MTL.PixelFormat,
	// In the box's own pixels.
	bounds:     [4]f32,
	hash:       u64,
	used_frame: int,
}

_Raster_Pass :: struct {
	texture:     ^MTL.Texture,
	bounds:      [4]f32,
	first_batch: int,
	// The raster takes this hash once the pass is sent, as a frame built twice draws only its second build.
	key, hash:   u64,
}

Raster_Mark :: struct {
	instance, layer, batch: int,
	// How many rasters had rendered, so a raster around one that renders again renders too.
	rendered:               int,
}

// A window draws into it. It keeps the last frame so a matching frame can skip drawing.
Target :: struct {
	layer:              ^CA.MetalLayer,
	bufs:               [_FRAMES_IN_FLIGHT]^MTL.Buffer,
	cmd_bufs:           [_FRAMES_IN_FLIGHT]^MTL.CommandBuffer,
	frame_index:        int,
	size_px:            [2]f32,
	shown_instances:    [dynamic]Instance,
	shown_batches:      [dynamic]_Batch,
	shown_layers:       [dynamic]Layer_Data,
	shown_size_px:      [2]f32,
	shown_upload_count: int,
	shown_color_flags:  u32,
}

_state: struct {
	device: ^MTL.Device,
	queue:  ^MTL.CommandQueue,
	// The batches and rasters live past the frame that made them, so they use this allocator.
	allocator:     runtime.Allocator,
	// Indexed [is_linear][is_clear].
	pipelines:     [2][2]^MTL.RenderPipelineState,
	color_flags:   u32,
	sampler:       ^MTL.SamplerState,
	tile_sampler:  ^MTL.SamplerState,
	white_texture: ^MTL.Texture,
	// The instances and batches of the current frame, for the target in use.
	instances:     [dynamic]Instance,
	batches:       [dynamic]_Batch,
	layers:        [dynamic]Layer_Data,
	upload_count:  int,
	rasters:       map[u64]_Raster,
	raster_passes: [dynamic]_Raster_Pass,
	rendered:      int,
	frame_count:   int,
	// The next push starts a batch of its own.
	is_batch_cut: bool,
	round_clip:   Round_Clip,
	target:       ^Target,
}
