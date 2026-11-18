package kit

import "../icon"
import "../ui"

_Icon_Paint :: struct {
	name:  string,
	size:  f32,
	color: [4]f32,
}

_draw_icon :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^_Icon_Paint)box.data
	color := paint.color
	if color == {} do color = ui._default_text_color
	color = with_opacity(ui._to_readable(color, ui._drawing_under, ui._min_contrast), opacity)
	icon.draw(paint.name, ui.to_px(paint.size), rect_px, clip_px, color, ui._drawing_under)
}

// An SF Symbol `size` points tall, centered in its box; style can grow the box.
// A zero color takes the theme's text color.
icon_box :: proc(symbol: string, size: f32 = 13, color: [4]f32 = {}, style: ui.Style = {}) -> ui.Signal {
	return ui.signal(_icon_box("", symbol, size, color, style))
}

// The id lets a component make the icon clickable.
_icon_box :: proc(id, symbol: string, size: f32, color: [4]f32, style: ui.Style) -> ^ui.Box {
	style := style
	box_size := size + style.padding.x + style.padding.z
	if _is_size_unset(style.width) do style.width = ui.points(box_size)
	if _is_size_unset(style.height) do style.height = ui.points(box_size)

	box := ui.box(id, style)
	paint := new(_Icon_Paint, context.temp_allocator)
	paint^ = {symbol, size, color}
	box.draw = _draw_icon
	box.data = paint

	return box
}

_is_size_unset :: proc(size: ui.Length) -> bool {
	return size == {}
}
