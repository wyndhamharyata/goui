package render

import MTL "vendor:darwin/Metal"

Kind :: enum u32 {
	Solid = 0,
	Glyph = 1,
	Image = 2,
	// A Gaussian blur of the rounded rect, as wide as softness.
	Shadow = 3,
	// A raster's texture, already in the target's colors.
	Raster = 4,
	// A Gaussian blur inside the rounded rect, of all but a copy of it moved by uv.xy and shrunk by uv.z.
	Inset_Shadow = 5,
}

// Must match Instance in shaders.metal.
Instance :: struct {
	rect:          [4]f32,
	uv:            [4]f32,
	color:         [4]f32,
	border_color:  [4]f32,
	clip:          [4]f32,
	// Top left, top right, bottom right, bottom left.
	corner_radius: [4]f32,
	border_width:  f32,
	softness:      f32,
	kind:          Kind,
	// Scales every layer's alpha, as the instance's own colors carry its fade.
	layer_opacity: f32,
	end_color:     [4]f32,
	gradient:      [2]f32,
	// Spins a Solid rect about its center, in radians, clockwise on screen.
	rotation:      f32,
	gradient_kind: Gradient_Flags,
	// The color under a glyph. With linear blending it keeps the text's weight, as Ghostty does.
	under_color:   [4]f32,
	// push sets them from its layers.
	layer_first:   u32,
	layer_count:   u32,
	_:             [2]u32,
	// push sets them from set_round_clip: a rounded rect, in pixels, that cuts the instance. Zero radii cut nothing.
	round_clip:    Round_Clip,
}

// A rounded rect that cuts what is drawn, as a .Clip box with corner_radius does.
Round_Clip :: struct {
	rect:   [4]f32,
	// Top left, top right, bottom right, bottom left, in pixels.
	corner_radius: [4]f32,
}

// Linear blends in linear light; P3 writes Display P3 for a layer in that space.
Color_Mode_Flag :: enum u32 {
	Linear,
	P3,
}

Color_Mode :: bit_set[Color_Mode_Flag; u32]

// With no flags, the gradient runs top to bottom from color to end_color, easing in and out.
Gradient_Flags :: bit_set[Gradient_Flag; u32]

Gradient_Flag :: enum u32 {
	// Left to right instead of top to bottom.
	Across,
	// At a steady rate, as a color ramp needs.
	Linear,
}

#assert(size_of(Instance) == 208)

MAX_LAYERS :: 4

Layer_Kind :: enum u32 {
	None,
	Gradient,
	Texture,
	Surface,
	Radial,
	Bevel,
}

// One layer of a Solid instance, drawn over its color in order. Must match Layer in shaders.metal.
Layer_Data :: struct {
	kind:     Layer_Kind,
	// Normal, Multiply, Screen, Overlay, Soft_Light, as ui.Blend.
	blend:    u32,
	is_tiled: b32,
	// A texture's opacity, a surface's or a bevel's depth in pixels, or a radial's radius in pixels.
	amount:   f32,
	// A gradient's start color, or a surface's or a bevel's light color.
	from:     [4]f32,
	// A gradient's end color, or a bevel's shine in x.
	to:       [4]f32,
	// A gradient's stops in xy and angle in radians in z, a radial's stops in xy and middle in zw, a texture's or a surface's offset in pixels in xy and a surface's light angle in z, or a bevel's miter in x, curve in y, light angle in z and middle radius in pixels in w.
	shape:    [4]f32,
	// The image region that fills the box, one tile's size in pixels in xy, or a bevel's widths in pixels at the left, top, right and bottom.
	uv:       [4]f32,
	// A surface's or a bevel's shade color.
	shade:    [4]f32,
}

#assert(size_of(Layer_Data) == 96)

Layer :: struct {
	data:    Layer_Data,
	texture: ^MTL.Texture,
}
