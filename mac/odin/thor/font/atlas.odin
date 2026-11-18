package font

import "../mac"
import "../render"
import "core:math"
import MTL "vendor:darwin/Metal"

_Atlas_Entry :: struct {
	region: [4]int,
	offset: [2]f32,
}

_Atlas :: struct {
	texture:    ^MTL.Texture,
	size:       int,
	glyphs:     map[[3]u64]_Atlas_Entry,
	pen:        [2]int,
	row_height: int,
}

_ATLAS_SIZE :: 4096

// Holds about 900 emoji at 13 points on a 2x screen. The texture waits for the first one.
_COLOR_ATLAS_SIZE :: 1024

_BYTES_PER_COLOR_PIXEL :: 4

_SUBPIXEL_STEPS :: 4

Color_Proc :: #type proc(utf16_index: int, data: rawptr) -> [4]f32

draw :: proc(
	shaped: ^Shaped_Text,
	origin_px: [2]f32,
	color: [4]f32,
	clip_px: [4]f32,
	opacity: f32,
	// The color under the text, for linear blending's weight correction.
	under: [4]f32 = {},
) {
	_draw_lines(shaped, origin_px, color, clip_px, nil, nil, opacity, under)
}

// Draws the text with a color per character, which color_of gives from data.
draw_colored :: proc(
	shaped: ^Shaped_Text,
	origin_px: [2]f32,
	color: [4]f32,
	clip_px: [4]f32,
	color_of: Color_Proc,
	data: rawptr,
	opacity: f32,
	// The color under the text, for linear blending's weight correction.
	under: [4]f32 = {},
) {
	_draw_lines(shaped, origin_px, color, clip_px, color_of, data, opacity, under)
}

_draw_lines :: proc(
	shaped: ^Shaped_Text,
	origin_px: [2]f32,
	color: [4]f32,
	clip_px: [4]f32,
	color_of: Color_Proc,
	data: rawptr,
	opacity: f32,
	under: [4]f32,
) {
	for line in shaped.lines {
		baseline_y := math.round(origin_px.y + line.baseline_y_px)
		if _is_line_outside_clip(line, shaped, baseline_y, clip_px) do continue

		for glyph in line.glyphs {
			_draw_glyph(glyph, origin_px.x, baseline_y, color, clip_px, color_of, data, opacity, under)
		}
	}
}

// A line reaches past the clip when its tallest extent does.
_is_line_outside_clip :: proc(
	line: Shaped_Line,
	shaped: ^Shaped_Text,
	baseline_y: f32,
	clip_px: [4]f32,
) -> bool {
	return(
		baseline_y - shaped.size_px.y > clip_px.w ||
		baseline_y + shaped.size_px.y < clip_px.y
	)
}

_draw_glyph :: proc(
	glyph: Placed_Glyph,
	origin_x, baseline_y: f32,
	color: [4]f32,
	clip_px: [4]f32,
	color_of: Color_Proc,
	data: rawptr,
	opacity: f32,
	under: [4]f32,
) {
	pen_x := origin_x + glyph.x_px
	whole_x := math.floor(pen_x)
	is_color := _state.is_color_font[glyph.font_index]

	// A color glyph is a picture, so it sits on whole pixels.
	subpixel := 0
	if !is_color do subpixel = int((pen_x - whole_x) * _SUBPIXEL_STEPS)

	atlas := &_state.atlas
	if is_color do atlas = &_state.color_atlas

	entry := _find_glyph(atlas, glyph.font_index, glyph.glyph, subpixel, is_color)
	region := entry.region
	if region.z == 0 do return

	left := whole_x + entry.offset.x
	top := baseline_y + entry.offset.y
	rect := [4]f32{left, top, left + f32(region.z), top + f32(region.w)}
	if rect.z < clip_px.x || rect.x > clip_px.z do return

	uv := _to_uv(region, atlas.size)
	if is_color {
		render.push(
			{rect = rect, uv = uv, color = {1, 1, 1, opacity}, clip = clip_px, kind = .Image},
			atlas.texture,
		)
		return
	}

	glyph_color := color
	if color_of != nil do glyph_color = color_of(glyph.utf16_index, data)
	glyph_color.a *= opacity

	render.push(
		{rect = rect, uv = uv, color = glyph_color, clip = clip_px, kind = .Glyph, under_color = under},
		atlas.texture,
	)
}

// The atlas texture's coordinates of a region, from 0 to 1.
_to_uv :: proc(region: [4]int, atlas_size: int) -> [4]f32 {
	return [4]f32{f32(region.x), f32(region.y), f32(region.x + region.z), f32(region.y + region.w)} / f32(atlas_size)
}

_find_glyph :: proc(
	atlas: ^_Atlas,
	font_index: u16,
	glyph: mac.Glyph,
	subpixel: int,
	is_color: bool,
) -> _Atlas_Entry {
	key := [3]u64{u64(font_index), u64(glyph), u64(subpixel)}
	if entry, ok := atlas.glyphs[key]; ok do return entry

	if atlas.texture == nil {
		atlas.texture = render.make_texture({_COLOR_ATLAS_SIZE, _COLOR_ATLAS_SIZE}, .BGRA8Unorm)
		atlas.size = _COLOR_ATLAS_SIZE
		atlas.glyphs = make(map[[3]u64]_Atlas_Entry, 128, _state.allocator)
	}

	entry := _rasterize(atlas, _state.fonts[font_index], glyph, subpixel, is_color)
	atlas.glyphs[key] = entry

	return entry
}

_rasterize :: proc(
	atlas: ^_Atlas,
	ct_font: mac.Font_Ref,
	glyph: mac.Glyph,
	subpixel: int,
	is_color: bool,
) -> _Atlas_Entry {
	bounds := _to_glyph_bounds(ct_font, glyph)
	if !(bounds.size.width > 0 && bounds.size.height > 0) do return {}

	left := int(math.floor(bounds.origin.x)) - 1
	bottom := int(math.floor(bounds.origin.y)) - 1
	width := int(math.ceil(bounds.origin.x + bounds.size.width)) - left + 2
	height := int(math.ceil(bounds.origin.y + bounds.size.height)) - bottom + 1

	region, ok := _allocate(atlas, width, height)
	if !ok do return {}

	bytes_per_row := width
	if is_color do bytes_per_row = width * _BYTES_PER_COLOR_PIXEL

	pixels := _draw_glyph_pixels(ct_font, glyph, subpixel, left, bottom, width, height, bytes_per_row, is_color)
	render.upload_texture(atlas.texture, region, raw_data(pixels), bytes_per_row)

	// CoreGraphics counts y up from the bitmap's bottom; the screen counts down from the top.
	return _Atlas_Entry{region = region, offset = {f32(left), -f32(height + bottom)}}
}

// The glyph's extent in pixels. CoreText fills it for the glyph asked for.
_to_glyph_bounds :: proc(ct_font: mac.Font_Ref, glyph: mac.Glyph) -> (bounds: mac.Rect) {
	glyph := glyph
	mac.CTFontGetBoundingRectsForGlyphs(ct_font, 0, &glyph, &bounds, 1)

	return
}

// Draws the glyph into a bitmap of width and height pixels, left and bottom pixels from its corner, and returns its rows.
_draw_glyph_pixels :: proc(
	ct_font: mac.Font_Ref,
	glyph: mac.Glyph,
	subpixel: int,
	left, bottom, width, height, bytes_per_row: int,
	is_color: bool,
) -> []u8 {
	pixels := make([]u8, bytes_per_row * height, context.temp_allocator)

	space: mac.Color_Space_Ref
	if is_color {
		space = mac.CGColorSpaceCreateWithName(mac.kCGColorSpaceSRGB)
	} else {
		space = mac.CGColorSpaceCreateDeviceGray()
	}
	defer mac.CGColorSpaceRelease(space)

	// BGRA with premultiplied alpha, matching image textures.
	color_info: u32 = mac.IMAGE_ALPHA_NONE
	if is_color do color_info = u32(mac.IMAGE_ALPHA_PREMULTIPLIED_FIRST | mac.BITMAP_BYTE_ORDER_32_LITTLE)

	BITS_PER_COMPONENT :: 8
	bitmap_context := mac.CGBitmapContextCreate(
		raw_data(pixels),
		uint(width),
		uint(height),
		BITS_PER_COMPONENT,
		uint(bytes_per_row),
		space,
		color_info,
	)
	defer mac.CGContextRelease(bitmap_context)

	mac.CGContextSetAllowsFontSubpixelPositioning(bitmap_context, true)
	mac.CGContextSetShouldSubpixelPositionFonts(bitmap_context, true)
	mac.CGContextSetAllowsFontSubpixelQuantization(bitmap_context, false)
	mac.CGContextSetShouldSubpixelQuantizeFonts(bitmap_context, false)
	mac.CGContextSetGrayFillColor(bitmap_context, 1, 1)

	pos := mac.Point{f64(-left) + f64(subpixel) / _SUBPIXEL_STEPS, f64(-bottom)}
	glyph := glyph
	mac.CTFontDrawGlyphs(ct_font, &glyph, &pos, 1, bitmap_context)

	return pixels
}

_allocate :: proc(atlas: ^_Atlas, width, height: int) -> ([4]int, bool) {
	if width > atlas.size || height > atlas.size do return {}, false

	if atlas.pen.x + width > atlas.size {
		atlas.pen = {0, atlas.pen.y + atlas.row_height}
		atlas.row_height = 0
	}

	if atlas.pen.y + height > atlas.size {
		clear(&atlas.glyphs)
		atlas.pen = {0, 0}
		atlas.row_height = 0
		_state.is_atlas_reset = true
	}

	region := [4]int{atlas.pen.x, atlas.pen.y, width, height}
	atlas.pen.x += width
	atlas.row_height = max(atlas.row_height, height)

	return region, true
}
