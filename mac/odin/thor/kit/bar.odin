package kit

import "../render"
import "../ui"

_BAR_TRACK_HEIGHT :: 4

_Bar_Paint :: struct {
	first_ratio, last_ratio: f32,
	// A zero color fills with base_content.
	color:                   [4]f32,
}

_draw_bar :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^_Bar_Paint)box.data
	track_height := ui.to_px(_BAR_TRACK_HEIGHT)
	top := (rect_px.y + rect_px.w - track_height) / 2
	track := [4]f32{rect_px.x, top, rect_px.z, top + track_height}
	track_width := track.z - track.x
	radius := track_height / 2

	filled := track
	filled.x = track.x + track_width * clamp(paint.first_ratio, 0, 1)
	filled.z = track.x + track_width * clamp(paint.last_ratio, 0, 1)

	render.push(
		{rect = track, color = with_opacity(colors.base_content, TRACK_OPACITY * opacity), corner_radius = radius, clip = clip_px},
	)
	fill_color := paint.color
	if fill_color.a <= 0 do fill_color = colors.base_content
	render.push(
		{rect = filled, color = with_opacity(fill_color, opacity), corner_radius = radius, clip = clip_px},
	)
}
