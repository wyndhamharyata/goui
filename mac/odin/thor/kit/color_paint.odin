package kit

import "../platform"
import "../render"
import "../ui"

_COLOR_KNOB_SIZE :: 14
_COLOR_STRIP_HEIGHT :: 14

_Color_Paint :: struct {
	hsv: [3]f32,
}

// Pointer position in the box from 0 to 1 on each axis, while the pointer holds it.
_to_pointer_ratio :: proc(box: ^ui.Box, signal: ui.Signal) -> (ratio: [2]f32, is_held: bool) {
	size := box.rect.zw - box.rect.xy
	if !signal.is_held || box.forced != .None || size.x <= 0 || size.y <= 0 do return

	mouse := ui.pointer_pos()

	return {clamp((mouse.x - box.rect.x) / size.x, 0, 1), clamp((mouse.y - box.rect.y) / size.y, 0, 1)}, true
}

// -1 for lower, 1 for higher, or 0, while the box has focus. It takes the key it uses.
_to_arrow_step :: proc(signal: ui.Signal, lower, higher: platform.Key) -> f32 {
	if !signal.is_focused || signal.box.forced != .None do return 0

	step: f32
	for key, index in ([2]platform.Key{lower, higher}) {
		if !ui.is_key_pressed(key) || ui.is_key_taken(key) do continue

		step += -1 if index == 0 else 1
		ui._state._taken_keys += {int(key)}
	}

	return step
}

_set_color_paint :: proc(box: ^ui.Box, hsv: [3]f32, draw: ui.Draw_Proc) {
	paint := new(_Color_Paint, context.temp_allocator)
	paint.hsv = hsv
	box.data = paint
	box.draw = draw
}

_draw_color_square :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	hsv := (cast(^_Color_Paint)box.data).hsv
	radius := box.style.corner_radius * ui.to_px(1)
	hue := to_color_from_hsv(hsv[0], 1, 1)
	across := render.Gradient_Flags{.Across, .Linear}
	render.push({rect = rect_px, color = with_opacity({1, 1, 1, 1}, opacity), end_color = with_opacity(hue, opacity), gradient = {0, 1}, gradient_kind = across, corner_radius = radius, clip = clip_px})
	render.push({rect = rect_px, color = {}, end_color = {0, 0, 0, opacity}, gradient = {0, 1}, gradient_kind = {.Linear}, corner_radius = radius, clip = clip_px})

	size := rect_px.zw - rect_px.xy
	center := rect_px.xy + [2]f32{size.x * hsv[1], size.y * (1 - hsv[2])}
	_draw_knob(center, to_color_from_hsv(hsv[0], hsv[1], hsv[2]), clip_px, opacity)
}

_draw_hue_strip :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	hsv := (cast(^_Color_Paint)box.data).hsv
	size := rect_px.zw - rect_px.xy
	radius := size.y / 2
	segment := size.x / 6
	across := render.Gradient_Flags{.Across, .Linear}
	for index in 0 ..< 6 {
		left := rect_px.x + f32(index) * segment
		part := [4]f32{left, rect_px.y, left + segment, rect_px.w}
		gradient := [2]f32{0, 1}
		// End segments overlap their neighbors by the radius so only the strip's ends round.
		if index == 0 {
			part.z += radius
			gradient = {0, segment / (segment + radius)}
		} else if index == 5 {
			part.x -= radius
			gradient = {radius / (segment + radius), 1}
		}
		start := to_color_from_hsv(f32(index) * 60, 1, 1)
		end := to_color_from_hsv(f32(index + 1) * 60, 1, 1)
		corner := radius if index == 0 || index == 5 else 0
		render.push({rect = part, color = with_opacity(start, opacity), end_color = with_opacity(end, opacity), gradient = gradient, gradient_kind = across, corner_radius = corner, clip = clip_px})
	}

	center := [2]f32{rect_px.x + size.x * hsv[0] / 360, (rect_px.y + rect_px.w) / 2}
	_draw_knob(center, to_color_from_hsv(hsv[0], 1, 1), clip_px, opacity)
}

_draw_knob :: proc(center: [2]f32, fill: [4]f32, clip: [4]f32, opacity: f32) {
	size := ui.to_px(_COLOR_KNOB_SIZE)
	knob := [4]f32{center.x - size / 2, center.y - size / 2, center.x + size / 2, center.y + size / 2}
	render.push({rect = knob + {0, 1, 0, 1}, color = {0, 0, 0, 0.3 * opacity}, corner_radius = size / 2, softness = ui.to_px(2), clip = clip})
	render.push({rect = knob, color = with_opacity(fill, opacity), border_color = {1, 1, 1, opacity}, border_width = ui.to_px(2), corner_radius = size / 2, clip = clip})
}
