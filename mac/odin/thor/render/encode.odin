package render

import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"

// Each raster that renders this frame draws into its texture first, then the window draws.
_encode_pass :: proc(cmd_buf: ^MTL.CommandBuffer, target: ^MTL.Texture, buf: ^MTL.Buffer) {
	_encode_rasters(cmd_buf, buf)
	size := _state.target.size_px
	_encode_batches(cmd_buf, target, buf, {size.x, size.y, 0, 0}, 0, nil)
}

_commit_rasters :: proc() {
	for pass in _state.raster_passes {
		if raster, ok := &_state.rasters[pass.key]; ok do raster.hash = pass.hash
	}
}

_encode_rasters :: proc(cmd_buf: ^MTL.CommandBuffer, buf: ^MTL.Buffer) {
	for pass in _state.raster_passes {
		viewport := [4]f32 {
			pass.bounds.z - pass.bounds.x,
			pass.bounds.w - pass.bounds.y,
			pass.bounds.x,
			pass.bounds.y,
		}
		_encode_batches(cmd_buf, pass.texture, buf, viewport, pass.first_batch, pass.texture)
	}
}

// Draws the batches from first_batch that draw into only_target. viewport is the target's size, then where its top left is.
_encode_batches :: proc(
	cmd_buf: ^MTL.CommandBuffer,
	target: ^MTL.Texture,
	buf: ^MTL.Buffer,
	viewport: [4]f32,
	first_batch: int,
	only_target: ^MTL.Texture,
) {
	encoder := _begin_encoder(cmd_buf, target, buf, viewport)
	_draw_batches(encoder, _to_is_linear(), first_batch, only_target)

	encoder->endEncoding()
}

// Starts the pass that clears the target, and binds what every batch shares.
_begin_encoder :: proc(
	cmd_buf: ^MTL.CommandBuffer,
	target: ^MTL.Texture,
	buf: ^MTL.Buffer,
	viewport: [4]f32,
) -> ^MTL.RenderCommandEncoder {
	pass := MTL.RenderPassDescriptor.renderPassDescriptor()
	color := pass->colorAttachments()->object(0)
	color->setTexture(target)
	color->setLoadAction(.Clear)
	color->setClearColor({0, 0, 0, 0})
	color->setStoreAction(.Store)

	encoder := cmd_buf->renderCommandEncoderWithDescriptor(pass)
	encoder->setRenderPipelineState(_state.pipelines[_to_is_linear()][0])

	flags := _state.color_flags
	encoder->setFragmentBytes(([^]byte)(&flags)[:size_of(flags)], 1)
	encoder->setVertexBuffer(buf, 0, 0)
	encoder->setFragmentBuffer(buf, 0, 0)

	layer_offset := 0
	if len(_state.layers) > 0 do layer_offset = _to_layer_offset()
	encoder->setFragmentBuffer(buf, NS.UInteger(layer_offset), 2)

	viewport := viewport
	encoder->setVertexBytes(([^]byte)(&viewport)[:size_of(viewport)], 1)
	encoder->setFragmentSamplerState(_state.sampler, 0)
	encoder->setFragmentSamplerState(_state.tile_sampler, 1)

	return encoder
}

// Draws the batches from first_batch that draw into only_target, clearing where a batch clears.
_draw_batches :: proc(
	encoder: ^MTL.RenderCommandEncoder,
	is_linear: int,
	first_batch: int,
	only_target: ^MTL.Texture,
) {
	is_clearing := false
	for batch in _state.batches[first_batch:] {
		if batch.target != only_target do continue

		if batch.is_clear != is_clearing {
			is_clearing = batch.is_clear

			pipeline := 0
			if is_clearing do pipeline = 1
			encoder->setRenderPipelineState(_state.pipelines[is_linear][pipeline])
		}

		_draw_batch(encoder, batch)
	}
}

// Binds a batch's textures and draws its instances.
_draw_batch :: proc(encoder: ^MTL.RenderCommandEncoder, batch: _Batch) {
	encoder->setFragmentTexture(batch.texture, 0)
	for texture, slot in batch.layer_textures {
		layer_texture := _state.white_texture
		if texture != nil do layer_texture = texture

		encoder->setFragmentTexture(layer_texture, NS.UInteger(1 + slot))
	}

	encoder->drawPrimitivesWithInstances(
		.TriangleStrip,
		0,
		_QUAD_VERTEX_COUNT,
		NS.UInteger(batch.count),
		NS.UInteger(batch.first_index),
	)
}
