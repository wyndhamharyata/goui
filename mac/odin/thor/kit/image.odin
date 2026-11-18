package kit

import "../icon"
import "../images"
import "../render"
import "../ui"
import "core:math"
import MTL "vendor:darwin/Metal"

_Image_Paint :: struct {
	source:            string,
	is_fading_in:      bool,
	placeholder_icon:  string,
	placeholder_color: [4]f32,
	focus_y:           f32,
}

// Crops to fill the box. source is a file path, or a URL that images.fetch loads; label names it.
// Shows base_300 while the image decodes, then fades in. While it loads or when it fails, the
// placeholder_icon, an SF Symbol, shows in the middle in placeholder_color, muted base_content when zero,
// and fades out as the image fades in. focus_y keeps that part of the image when it is cropped: 0 its
// top, 0.5 its middle, 1 its bottom. A zero width or height fills the parent.
image :: proc(
	source: string,
	label: string,
	style: ui.Style = {},
	is_fading_in := true,
	placeholder_icon := "",
	placeholder_color: [4]f32 = {},
	focus_y: f32 = 0.5,
) -> ui.Signal {
	base := ui.Style {
		width  = ui.fill(),
		height = ui.fill(),
		bg     = colors.base_300,
	}
	box := ui.box("", ui.merge(base, style))
	box.role, box.label = .Image, label
	paint := new(_Image_Paint, context.temp_allocator)
	paint^ = {source, is_fading_in, placeholder_icon, placeholder_color, focus_y}
	box.draw = _draw_image
	box.data = paint

	return ui.signal(box)
}

_draw_image :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^_Image_Paint)box.data
	texture: ^MTL.Texture
	uv: [4]f32
	fade: f32
	if paint.source != "" {
		texture, uv, fade = images.load_filling_texture(paint.source, {rect_px.z - rect_px.x, rect_px.w - rect_px.y}, paint.focus_y)
	}
	if texture != nil && !paint.is_fading_in do fade = 1

	if fade < 1 do _draw_image_placeholder(paint, rect_px, clip_px, opacity * (1 - fade))
	if texture == nil do return

	render.push(
		{
			rect = rect_px,
			uv = uv,
			color = {1, 1, 1, opacity * fade},
			corner_radius = box.style.corner_radius * ui.to_px(1),
			clip = clip_px,
			kind = .Image,
		},
		texture,
	)
}

// The symbol in the middle of the box, 30 percent of its shorter side.
_draw_image_placeholder :: proc(paint: ^_Image_Paint, rect_px, clip_px: [4]f32, opacity: f32) {
	if paint.placeholder_icon == "" do return

	side_px := min(rect_px.z - rect_px.x, rect_px.w - rect_px.y)
	size_px := math.round(side_px * 0.3)
	color := paint.placeholder_color
	if color == {} do color = with_opacity(colors.base_content, 0.5)
	color = with_opacity(color, opacity)
	icon.draw(paint.placeholder_icon, size_px, rect_px, clip_px, color)
}
