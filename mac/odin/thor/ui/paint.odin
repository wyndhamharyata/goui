package ui

import "../images"
import "../platform"
import "../render"
import "core:math"

// app sets this each frame: kit.min_contrast, or at least 4.5 with Increase contrast.
_min_contrast: f32 = 3
// Fallback for text with no text_color; app refreshes it from the theme each frame.
_default_text_color := [4]f32{0.95, 0.95, 0.96, 1}

// The color behind the box being drawn, for draw procs that tint icons.
_drawing_under: [4]f32
// app sets these each frame. No glass shows with no screen or with Reduce transparency.
_is_glass_shown: bool
_glass_fallback: [4]f32

// Blends premultiplied colors so fading to a translucent color never brightens or darkens.
_mix :: proc(a, b: [4]f32, fraction: f32) -> [4]f32 {
	if b.a == 0 do return a

	from := [4]f32{a.r * a.a, a.g * a.a, a.b * a.a, a.a}
	to := [4]f32{b.r * b.a, b.g * b.a, b.b * b.a, b.a}
	mixed := from + (to - from) * fraction
	if mixed.a == 0 do return {}

	return {mixed.r / mixed.a, mixed.g / mixed.a, mixed.b / mixed.a, mixed.a}
}

// What top looks like once laid over under.
_lay_over :: proc(top, under: [4]f32) -> [4]f32 {
	if under.a == 0 do return top

	alpha := top.a + under.a * (1 - top.a)
	if alpha == 0 do return {}
	rgb := (top.rgb * top.a + under.rgb * under.a * (1 - top.a)) / alpha

	return {rgb.r, rgb.g, rgb.b, alpha}
}

// Nudges a faint color lighter or darker than under by the smallest step that meets minimum,
// keeping its hue. When its own side can't reach minimum, it flips to black or white:
// stepping across would land on muddy gray.
_to_readable :: proc(color, under: [4]f32, minimum: f32) -> [4]f32 {
	if under.a < 0.5 || color.a == 0 do return color

	shown := _lay_over(color, under)
	if _to_contrast_ratio(shown, under) >= minimum do return color

	white, black := [4]f32{1, 1, 1, 1}, [4]f32{0, 0, 0, 1}
	is_lighter := _to_luminance(shown) > _to_luminance(under)
	target := white if is_lighter else black
	if _to_contrast_ratio(target, under) < minimum do return black if is_lighter else white

	// Find the smallest step toward target that meets minimum.
	low, high: f32 = 0, 1
	for _ in 0 ..< 12 {
		middle := (low + high) / 2

		if _to_contrast_ratio(shown + (target - shown) * middle, under) >= minimum {
			high = middle
		} else {
			low = middle
		}
	}
	readable := shown + (target - shown) * high
	readable.a = 1

	return readable
}

// WCAG contrast ratio of two colors, 1 to 21; ignores alpha.
_to_contrast_ratio :: proc(first, second: [4]f32) -> f32 {
	a, b := _to_luminance(first), _to_luminance(second)

	return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

_to_luminance :: proc(color: [4]f32) -> f32 {
	return 0.2126 * _to_linear_channel(color.r) + 0.7152 * _to_linear_channel(color.g) + 0.0722 * _to_linear_channel(color.b)
}

// One sRGB channel as a linear one.
_to_linear_channel :: proc(channel: f32) -> f32 {
	if channel <= 0.04045 do return channel / 12.92

	return math.pow((channel + 0.055) / 1.055, 2.4)
}

_to_faded_color :: proc(color: [4]f32, opacity: f32) -> [4]f32 {
	return {color.r, color.g, color.b, color.a * opacity}
}

// A layer that loads an image is skipped until the image is ready.
_to_painted_layer :: proc(layer: Layer, rect_px: [4]f32) -> (painted: render.Layer, ok: bool) {
	size := [2]f32{rect_px.z - rect_px.x, rect_px.w - rect_px.y}

	switch value in layer {
	case Gradient:
		return _to_gradient_layer(value), true
	case Radial:
		return _to_radial_layer(value), true
	case Texture:
		return _to_texture_layer(value, size)
	case Relief:
		return _to_surface_layer(value, size)
	case Bevel:
		return _to_bevel_layer(value), true
	}

	return
}

_to_gradient_layer :: proc(value: Gradient) -> render.Layer {
	stops := value.stops if value.stops != {} else {0, 1}

	return {
		data = {
			kind = .Gradient,
			from = value.from,
			to = value.to,
			shape = {stops.x, stops.y, math.to_radians(value.angle), 0},
		},
	}
}

_to_radial_layer :: proc(value: Radial) -> render.Layer {
	stops := value.stops if value.stops != {} else {0, 1}

	return {
		data = {
			kind = .Radial,
			from = value.from,
			to = value.to,
			amount = value.radius * _state._px_per_pt,
			shape = {stops.x, stops.y, value.at.x, value.at.y},
		},
	}
}

_to_texture_layer :: proc(value: Texture, size: [2]f32) -> (painted: render.Layer, ok: bool) {
	painted = _watch_layer_image(value.image, value.tile, size) or_return

	painted.data.kind, painted.data.blend, painted.data.amount = .Texture, u32(value.blend), 1 - value.fade
	painted.data.shape.xy = value.offset * _state._px_per_pt

	return painted, true
}

_to_surface_layer :: proc(value: Relief, size: [2]f32) -> (painted: render.Layer, ok: bool) {
	painted = _watch_layer_image(value.height_map, value.tile, size) or_return

	painted.data.kind, painted.data.amount = .Surface, value.depth * _state._px_per_pt
	painted.data.from = value.light_color if value.light_color != {} else {1, 1, 1, 1}
	painted.data.shade = value.shade_color if value.shade_color != {} else {0, 0, 0, 1}
	painted.data.shape.xy = value.offset * _state._px_per_pt
	painted.data.shape.z = math.to_radians(value.light)

	return painted, true
}

_to_bevel_layer :: proc(value: Bevel) -> render.Layer {
	px_per_pt := _state._px_per_pt
	mitered: f32
	if value.is_mitered do mitered = 1

	painted := render.Layer {
		data = {
			kind = .Bevel,
			amount = value.depth * px_per_pt,
			uv = value.width * px_per_pt,
			shape = {mitered, value.curve, math.to_radians(value.light), value.middle_radius * px_per_pt},
		},
	}
	painted.data.from = value.light_color if value.light_color != {} else {1, 1, 1, 1}
	painted.data.shade = value.shade_color if value.shade_color != {} else {0, 0, 0, 1}
	painted.data.to.x = value.shine

	return painted
}

_watch_layer_image :: proc(source: string, tile: [2]f32, size_px: [2]f32) -> (watched: render.Layer, ok: bool) {
	if tile == {} {
		watched.texture, watched.data.uv, _ = images.load_filling_texture(source, size_px)
	} else {
		tile_px := tile * _state._px_per_pt
		watched.texture, _ = images.load_texture(source, tile_px)
		watched.data.is_tiled = true
		watched.data.uv = {tile_px.x, tile_px.y, 0, 0}
	}

	return watched, watched.texture != nil
}

// A glass box clears what is under it so the window's glass shows through, tinted by its background.
// With no glass to show, it paints its tint, or the window color, opaque.
_apply_glass :: proc(box: ^Box, bg: [4]f32, rect, rect_px, clip_px: [4]f32) -> (paint, under: [4]f32) {
	if !_is_glass_shown {
		paint = bg if bg.a > 0 else _glass_fallback
		paint.a = 1

		return paint, paint
	}

	render.push_clear(rect_px, box.style.corner_radius * _state._px_per_pt, clip_px)
	// shortcut: NSGlassEffectView takes one radius, so glass rounds every corner by the top left's. Mask the view for per-corner glass.
	area := platform.Glass_Area{_to_window_space(rect), box.style.corner_radius[0] * _state._zoom, box.style.glass, bg}
	append(&_state._glass_areas, area)

	return {}, _glass_fallback
}

// Draws the shadows that fall under the box.
_draw_outer_shadows :: proc(box: ^Box, rect_px, clip_px: [4]f32, opacity: f32) {
	px_per_pt := _state._px_per_pt

	for shadow in box.style.shadows {
		if shadow.color.a <= 0 || shadow.is_inset do continue

		moved := [4]f32{shadow.offset.x, shadow.offset.y, shadow.offset.x, shadow.offset.y}
		render.push(
			{
				rect = rect_px + ([4]f32{-1, -1, 1, 1} * shadow.spread + moved) * px_per_pt,
				color = _to_faded_color(shadow.color, opacity),
				corner_radius = _to_shadow_radius(box.style.corner_radius + shadow.spread) * px_per_pt,
				softness = shadow.blur * px_per_pt,
				clip = clip_px,
				kind = .Shadow,
			},
		)
	}
}

// Draws the shadows that fall inside the border, over the background and layers.
_draw_inset_shadows :: proc(box: ^Box, rect_px, clip_px: [4]f32, opacity: f32) {
	style := box.style
	px_per_pt := _state._px_per_pt
	// As in CSS, an inset shadow falls inside the border.
	border := _to_border_px(style.border_width, px_per_pt)

	for shadow in style.shadows {
		if shadow.color.a <= 0 || !shadow.is_inset do continue

		render.push(
			{
				rect = rect_px + [4]f32{1, 1, -1, -1} * border,
				uv = [4]f32{shadow.offset.x, shadow.offset.y, shadow.spread, 0} * px_per_pt,
				color = _to_faded_color(shadow.color, opacity),
				corner_radius = _to_shadow_radius(style.corner_radius * px_per_pt - border),
				softness = shadow.blur * px_per_pt,
				clip = clip_px,
				kind = .Inset_Shadow,
			},
		)
	}
}

// A shadow's corners never turn inside out.
_to_shadow_radius :: proc(corners: [4]f32) -> [4]f32 {
	radius := corners
	for &corner in radius do corner = max(corner, 0)

	return radius
}
