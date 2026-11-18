package ui

import "../font"
import "../render"
import "core:math"

_Ghost :: struct {
	pushed:      [dynamic]render._Pushed,
	opacity:     _Animated_Value,
	drawn_frame: int,
}

// A color that a floating child lays under the children after it.
_Cover :: struct {
	rect:  [4]f32,
	color: [4]f32,
}

// Inside a raster, boxes draw in its own pixels.
_raster_depth: int

// Children of a raster draw around the box's top left, and no ancestor cuts them.
_RASTER_CLIP :: [4]f32{-1e9, -1e9, 1e9, 1e9}

// under is the color behind the box, which its text must read against.
_draw :: proc(box: ^Box, clip: [4]f32, parent_opacity: f32, under: [4]f32) {
	// shortcut: a box inside a raster disappears with no fade out. Draw its copy where the raster is if that shows.
	if .Fade_In_Out not_in box.style.flags || box._key == 0 || _raster_depth > 0 {
		_draw_box_or_raster(box, clip, parent_opacity, under)

		return
	}

	first := render._pushed_count()
	_draw_box_or_raster(box, clip, parent_opacity, under)

	// Keep a copy, so the frames after the box goes draw it fading out.
	if box._key not_in _state._ghosts do _state._ghosts[box._key] = {}
	ghost := &_state._ghosts[box._key]
	clear(&ghost.pushed)
	ghost.pushed.allocator = _heap
	render._read_pushed(first, &ghost.pushed)
	ghost.opacity = {value = 1}
	ghost.drawn_frame = _state._frame_index
}

// A raster draws the box and its children in the box's own pixels, so a move, as on a scroll, reuses its texture.
_draw_box_or_raster :: proc(box: ^Box, clip: [4]f32, parent_opacity: f32, under: [4]f32) {
	// shortcut: glass clears the window under it, so a glass box never rasters. A glass box inside a raster draws wrong.
	if .Rasterize not_in box.style.flags || box._key == 0 || box.style.glass != .None {
		_draw_box(box, clip, parent_opacity, under)

		return
	}

	opacity := parent_opacity * (1 - box.style.fade)
	if opacity <= 0 do return

	// shortcut: a raster out of view draws nothing, so its memory follows the screen, but children reaching past its edges into view are skipped too.
	reach := _to_raster_reach(box)
	seen := _intersect(box.rect + {-reach, -reach, reach, reach}, clip)
	if seen.z <= seen.x || seen.w <= seen.y do return

	_draw_raster(box, clip, under, opacity)
}

// How far past its rect the box's shadows reach.
_to_raster_reach :: proc(box: ^Box) -> f32 {
	reach := box.style.softness + 1

	for shadow in box.style.shadows {
		reach = max(reach, shadow.blur * 1.5 + max(abs(shadow.offset.x), abs(shadow.offset.y)) + max(shadow.spread, 0) + box.style.softness + 1)
	}

	return reach
}

// Draws into the raster around the box's top left, then puts the texture back in place.
_draw_raster :: proc(box: ^Box, clip: [4]f32, under: [4]f32, opacity: f32) {
	origin := box.rect.xy
	fade := box.style.fade
	box.style.fade = 0

	mark := render.begin_raster()
	_raster_depth += 1
	_move_subtree(box, -origin)
	_draw_box(box, _RASTER_CLIP, 1, under)
	_move_subtree(box, origin)
	_raster_depth -= 1
	box.style.fade = fade

	px_per_pt := _state._px_per_pt
	origin_px := [2]f32{math.round(origin.x * px_per_pt), math.round(origin.y * px_per_pt)}
	render.end_raster(box._key, mark, origin_px, _to_whole_px(clip * px_per_pt), opacity)
}

// shortcut: a fading copy can outlive its image texture after the image cache frees it. Keep
// the texture alive in the copy if that shows.
_draw_ghosts :: proc() {
	gone := make([dynamic]u64, context.temp_allocator)

	for key, &ghost in _state._ghosts {
		if ghost.drawn_frame == _state._frame_index do continue

		ghost.opacity.value, ghost.opacity.velocity = _spring(ghost.opacity.value, ghost.opacity.velocity, 0, _FADE_MOTION)
		if ghost.opacity.value <= 0 {
			append(&gone, key)

			continue
		}

		for &pushed in ghost.pushed {
			faded := pushed.instance
			faded.color.a *= ghost.opacity.value
			faded.border_color.a *= ghost.opacity.value
			faded.end_color.a *= ghost.opacity.value
			faded.layer_opacity *= ghost.opacity.value
			render.push(faded, pushed.texture, pushed.layers[:faded.layer_count])
		}
	}

	for key in gone {
		delete(_state._ghosts[key].pushed)
		delete_key(&_state._ghosts, key)
	}
}

_draw_box :: proc(box: ^Box, clip: [4]f32, parent_opacity: f32, under: [4]f32) {
	style := box.style
	opacity := parent_opacity * (1 - style.fade)
	if opacity <= 0 do return

	rect := box.rect
	px_per_pt := _state._px_per_pt
	rect_px := _to_whole_px(rect * px_per_pt)
	clip_px := _to_whole_px(clip * px_per_pt)

	is_outside := rect.x > clip.z || rect.z < clip.x || rect.y > clip.w || rect.w < clip.y
	if is_outside && .Clip in style.flags do return

	bg := _to_box_bg(box)
	_draw_outer_shadows(box, rect_px, clip_px, opacity)

	inner_under, paint := _draw_glass_or_bg(box, bg, rect, rect_px, clip_px, under)
	_draw_fill(box, paint, rect_px, clip_px, opacity)
	_draw_inset_shadows(box, rect_px, clip_px, opacity)

	_draw_content(box, rect, rect_px, clip_px, opacity, inner_under)
	_draw_children(box, clip, rect_px, opacity, inner_under)
	_draw_focus_ring(box, rect_px, clip_px, opacity)
}

// The background mixes toward its hover and press colors before anything draws over it.
_to_box_bg :: proc(box: ^Box) -> [4]f32 {
	return _mix(
		_mix(box.style.bg, box.style.hover_bg, box._hot_fraction),
		box.style.press_bg,
		box._active_fraction,
	)
}

// Glass decides what shows through the box, and the color its text must read against.
_draw_glass_or_bg :: proc(
	box: ^Box,
	bg: [4]f32,
	rect, rect_px, clip_px: [4]f32,
	under: [4]f32,
) -> (inner_under, paint: [4]f32) {
	inner_under = under
	paint = bg

	if box.style.glass != .None {
		box_paint, glass_under := _apply_glass(box, bg, rect, rect_px, clip_px)
		paint = box_paint
		inner_under = _lay_over(glass_under, under)
	} else if bg.a > 0 {
		inner_under = _lay_over(bg, under)
	}

	return
}

// The box's own text and draw proc.
_draw_content :: proc(box: ^Box, rect, rect_px, clip_px: [4]f32, opacity: f32, inner_under: [4]f32) {
	if box.shaped != nil do _draw_text(box, rect, clip_px, opacity, inner_under)

	_drawing_under = inner_under
	if box.draw != nil do box.draw(box, rect_px, clip_px, opacity)
}

// Draws the background, the border and the layers in one pass, with the layers ready or skipped.
_draw_fill :: proc(box: ^Box, bg: [4]f32, rect_px, clip_px: [4]f32, opacity: f32) {
	style := box.style
	layers, layer_count := _to_painted_layers(box, rect_px)

	has_fill := bg.a > 0 || style.border_width > 0 || layer_count > 0
	if !has_fill do return

	px_per_pt := _state._px_per_pt
	render.push(
		{
			layer_opacity = opacity,
			rect = rect_px,
			color = _to_faded_color(bg, opacity),
			border_color = _to_faded_color(style.border_color, opacity),
			border_width = _to_border_px(style.border_width, px_per_pt),
			corner_radius = style.corner_radius * px_per_pt,
			softness = style.softness * px_per_pt,
			clip = clip_px,
		},
		nil,
		layers[:layer_count],
	)
}

// The box's layers that are ready to draw, up to MAX_LAYERS of them.
_to_painted_layers :: proc(box: ^Box, rect_px: [4]f32) -> (layers: [MAX_LAYERS]render.Layer, count: int) {
	style := box.style

	if len(style.layers) > MAX_LAYERS do _warn(box, "the box has %d layers, and draws only the first %d.", len(style.layers), MAX_LAYERS)

	for layer in style.layers[:min(len(style.layers), MAX_LAYERS)] {
		painted, ok := _to_painted_layer(layer, rect_px)
		if !ok do continue

		layers[count] = painted
		count += 1
	}

	return
}

_draw_children :: proc(box: ^Box, clip: [4]f32, rect_px: [4]f32, opacity: f32, inner_under: [4]f32) {
	style := box.style
	px_per_pt := _state._px_per_pt
	child_clip := clip
	if .Clip in style.flags do child_clip = _intersect(clip, box.rect)

	was_round_clip := render.round_clip()
	if .Clip in style.flags && style.corner_radius != {} {
		render.set_round_clip({rect_px, style.corner_radius * px_per_pt})
	}

	// A floating, filled child (like a segmented control's pill) becomes the color under
	// any later child whose middle it covers.
	covers: [8]_Cover
	cover_count := 0

	for child := box.first; child != nil; child = child.next {
		_draw(child, child_clip, opacity, _to_child_under(child, covers[:cover_count], inner_under))

		if .Floating in child.style.flags && child.style.bg.a > 0 && cover_count < len(covers) {
			covers[cover_count] = {child.rect, _lay_over(child.style.bg, inner_under)}
			cover_count += 1
		}
	}
	render.set_round_clip(was_round_clip)
}

// The color under a child: that of the last floating box that covers its middle, or the box's own.
_to_child_under :: proc(child: ^Box, covers: []_Cover, inner_under: [4]f32) -> [4]f32 {
	under := inner_under
	middle := [2]f32{(child.rect.x + child.rect.z) / 2, (child.rect.y + child.rect.w) / 2}

	for cover in covers {
		if _is_inside(middle, cover.rect) do under = cover.color
	}

	return under
}

// Whole pixels keep edges sharp at any zoom, and a box keeps at least one pixel so a hairline shows.
_to_whole_px :: proc(rect: [4]f32) -> [4]f32 {
	whole := [4]f32{math.round(rect.x), math.round(rect.y), math.round(rect.z), math.round(rect.w)}
	if rect.z > rect.x && whole.z <= whole.x do whole.z = whole.x + 1
	if rect.w > rect.y && whole.w <= whole.y do whole.w = whole.y + 1

	return whole
}

// Borders are whole pixels, at least one, as in CSS.
_to_border_px :: proc(width, px_per_pt: f32) -> f32 {
	if width <= 0 do return 0

	return max(1, math.floor(width * px_per_pt + 0.001))
}

_draw_text :: proc(box: ^Box, rect: [4]f32, clip_px: [4]f32, opacity: f32, under: [4]f32) {
	style := box.style
	px_per_pt := _state._px_per_pt
	inner := [4]f32 {
		rect.x + style.padding.x,
		rect.y + style.padding.y,
		rect.z - style.padding.z,
		rect.w - style.padding.w,
	}
	text_size := box.shaped.size_px / px_per_pt

	left := _to_text_left(style, inner, text_size.x)
	left -= style.text_offset

	top := inner.y + (inner.w - inner.y - text_size.y) / 2
	origin := [2]f32{math.round(left * px_per_pt), math.round(top * px_per_pt)}

	color := _to_readable(style.text_color if style.text_color.a > 0 else _default_text_color, under, _min_contrast)
	clip := _intersect(clip_px, inner * px_per_pt)

	if box.color_of != nil {
		font.draw_colored(box.shaped, origin, color, clip, box.color_of, box.data, opacity, under)
	} else {
		font.draw(box.shaped, origin, color, clip, opacity, under)
	}
}

_to_text_left :: proc(style: Style, inner: [4]f32, text_width: f32) -> f32 {
	switch style.text_align {
	case .Auto, .Start:
		return inner.x
	case .Center:
		return inner.x + (inner.z - inner.x - text_width) / 2
	case .End:
		return inner.z - text_width
	}

	return inner.x
}
