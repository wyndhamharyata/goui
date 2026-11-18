package kit

import "../platform"
import "../render"
import "../ui"
import "core:fmt"
import "core:hash"
import "core:math"
import "core:time"

_SPINNER_SPOKES :: 8
// Lit-spoke steps per second; one turn takes 0.8 seconds.
_SPINNER_STEPS_PER_SECOND :: 10

_Badge_Metrics :: struct {
	height, padding: f32,
}

_badge_metrics := [Size]_Badge_Metrics {
	.Medium = {18, 6},
	.Small  = {16, 5},
	.Large  = {22, 8},
}

// The time an indeterminate bar's segment takes to sweep across and back, and its share of the track.
_SWEEP_DURATION :: 1600 * time.Millisecond
_SWEEP_SEGMENT :: 0.3

// A filled track showing ratio from 0 to 1. With is_indeterminate, for a wait with no known end, a
// segment sweeps the track instead and ratio is unused; with Reduce motion it pulses in place.
progress :: proc(
	ratio: f32,
	tone := Tone.Primary,
	width := ui.Length{.Fill, 1},
	is_indeterminate := false,
) -> ui.Signal {
	shown := clamp(ratio, 0, 1)
	color, _ := tone_colors(tone)
	box := ui.box("", {width = width, height = ui.points(_BAR_TRACK_HEIGHT)})
	paint := new(_Bar_Paint, context.temp_allocator)
	paint^ = {
		last_ratio = shown,
		color      = color,
	}
	box.draw = _draw_bar
	box.data = paint

	if is_indeterminate {
		paint^ = _to_sweeping_bar(color)
		box.role, box.value = .Progress, "busy"
		ui.request_frame()
		return ui.signal(box)
	}

	box.role, box.value = .Progress, fmt.tprintf("%.0f%%", shown * 100)
	box.number, box.range = shown, {0, 1}

	return ui.signal(box)
}

_Spinner_Paint :: struct {
	lead:  int,
	color: [4]f32,
}

// It requests a frame each time a spoke lights, so build it only while the app waits.
spinner :: proc(size: f32 = 16, tone := Tone.Base) -> ui.Signal {
	box := ui.box("", {width = ui.points(size), height = ui.points(size)})
	steps := time.duration_seconds(time.tick_diff({}, platform.now())) * _SPINNER_STEPS_PER_SECOND
	ui.request_frame_after(
		time.Duration(
			(math.floor(steps) + 1 - steps) / _SPINNER_STEPS_PER_SECOND * f64(time.Second),
		),
	)

	color, _ := tone_colors(tone)
	paint := new(_Spinner_Paint, context.temp_allocator)
	paint^ = {int(steps) % _SPINNER_SPOKES, color}
	box.draw = _draw_spinner
	box.data = paint
	box.role, box.value = .Progress, "busy"

	return ui.signal(box)
}

_draw_spinner :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^_Spinner_Paint)box.data
	color := ui._to_readable(paint.color, ui._drawing_under, ui._min_contrast)
	size := min(rect_px.z - rect_px.x, rect_px.w - rect_px.y)
	center := [2]f32{(rect_px.x + rect_px.z) / 2, (rect_px.y + rect_px.w) / 2}
	length := size * 0.28
	thickness := max(1, size * 0.1)
	reach := size / 2 - length / 2

	for spoke in 0 ..< _SPINNER_SPOKES {
		// Angles run clockwise from the top, following the lit spoke.
		angle := f32(spoke) * 2 * math.PI / _SPINNER_SPOKES - math.PI / 2
		age := (paint.lead - spoke + _SPINNER_SPOKES) % _SPINNER_SPOKES
		alpha := 1 - f32(age) * 0.75 / (_SPINNER_SPOKES - 1)
		middle := center + [2]f32{math.cos(angle), math.sin(angle)} * reach
		spoke_rect := [4]f32 {
			middle.x - length / 2,
			middle.y - thickness / 2,
			middle.x + length / 2,
			middle.y + thickness / 2,
		}
		render.push(
			{
				rect = spoke_rect,
				color = with_opacity(color, alpha * opacity),
				corner_radius = thickness / 2,
				rotation = angle,
				clip = clip_px,
			},
		)
	}
}

// Where a black and a white text read equally well on a fill, in WCAG relative luminance.
_EVEN_CONTRAST_LUMINANCE :: 0.179

// The segment of an indeterminate bar now: it eases across the track and back, or pulses in the middle.
_to_sweeping_bar :: proc(color: [4]f32) -> _Bar_Paint {
	seconds := time.duration_seconds(time.tick_diff({}, platform.now()))
	phase := f32(1 - math.cos(2 * math.PI * seconds / time.duration_seconds(_SWEEP_DURATION))) / 2

	if ui.preferences().is_reducing_motion {
		middle: f32 = (1 - _SWEEP_SEGMENT) / 2
		return {
			first_ratio = middle,
			last_ratio = middle + _SWEEP_SEGMENT,
			color = with_opacity(color, 0.4 + 0.6 * phase),
		}
	}

	first := phase * (1 - _SWEEP_SEGMENT)

	return {first_ratio = first, last_ratio = first + _SWEEP_SEGMENT, color = color}
}

// A short label in a pill: a count, a state, or "New". A zero color takes the tone's; otherwise color
// replaces it, as a brand color does: Soft and Outline tint with it, and Solid fills with it.
badge :: proc(
	label: string,
	tone := Tone.Base,
	variant := Variant.Soft,
	size := Size.Medium,
	color: [4]f32 = {},
) -> ui.Signal {
	metrics := _badge_metrics[size]
	look: ui.Style
	if color == {} {
		look, _ = _tone_style(tone, variant)
	} else {
		look = _to_colored_style(color, variant)
	}
	look.height = ui.points(metrics.height)
	look.padding = {metrics.padding, 0, metrics.padding, 0}
	look.corner_radius = shape.radius_selector
	look.font_size = _font_sizes[size].badge
	look.font_weight = .Semibold

	return ui.signal(ui.box("", look, label))
}

// The width in points kit.badge takes for label at size, padding included.
to_badge_width :: proc(label: string, size := Size.Medium) -> f32 {
	return(
		measure_text(label, _font_sizes[size].badge, .Semibold) +
		2 * _badge_metrics[size].padding \
	)
}

// A variant's look in color in place of a tone's. A Solid fill takes black or white text, whichever reads.
_to_colored_style :: proc(color: [4]f32, variant: Variant) -> ui.Style {
	switch variant {
	case .Solid:
		text_color := [4]f32{1, 1, 1, 1}
		if ui._to_luminance(color) > _EVEN_CONTRAST_LUMINANCE do text_color = {0, 0, 0, 1}
		return {bg = color, text_color = text_color}
	case .Soft:
		return _to_soft_style(color)
	case .Outline:
		return {border_width = shape.border, border_color = color, text_color = color}
	case .Ghost:
		return _to_ghost_style(color)
	}

	return {}
}

// A load that answers within this delay shows no bar.
_LOADING_DELAY :: 300 * time.Millisecond

_LOADING_FADE_SECONDS :: 0.2

_LOADING_WIDTH :: 160

_Loading :: struct {
	started_at:  time.Tick,
	asked_frame: int,
}

@(private)
_to_loading_key :: proc(id: string) -> u64 {
	return hash.fnv64a(transmute([]u8)id)
}

// A centered indeterminate bar for a page that waits. The bar fades in after a delay.
loading :: proc(id: string) -> ui.Signal {
	key := _to_loading_key(id)
	state := _window.loadings[key]
	if state == nil {
		state = new(_Loading, _heap)
		_window.loadings[key] = state
	}

	frame := ui._state._frame_index
	if state.asked_frame + 1 < frame do state.started_at = platform.now()
	state.asked_frame = frame

	shown := time.tick_diff(state.started_at, platform.now()) - _LOADING_DELAY
	if shown < 0 {
		ui.request_frame_after(-shown)

		return {}
	}

	opacity := min(1, f32(time.duration_seconds(shown)) / _LOADING_FADE_SECONDS)
	if opacity < 1 do ui.request_frame()

	ui.box("", {width = ui.fill(), height = ui.fill()})
	column := ui.box(id, {width = ui.fill(), axis = .Y, align = .Center, fade = 1 - opacity})

	if ui.scope(column) {
		progress(0, .Base, ui.points(_LOADING_WIDTH), is_indeterminate = true)
	}

	ui.box("", {width = ui.fill(), height = ui.fill()})

	return ui.signal(column)
}
