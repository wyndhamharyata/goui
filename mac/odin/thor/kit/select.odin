package kit

import "../render"
import "../ui"
import "core:fmt"

_SLIDER_KNOB_SIZE :: 16
_SLIDER_HEIGHT :: 20
// The share of the range one key press moves when step is zero.
_SLIDER_KEY_SHARE :: 0.05

_Select_Metrics :: struct {
	height, padding: f32,
}

_select_metrics := [Size]_Select_Metrics {
	.Medium = {_BUTTON_HEIGHT, 12},
	.Small  = {26, 8},
	.Large  = {40, 16},
}

// selected^ stores an option id, so the ids must outlive the frame.
// A zero width fits the text. Sets is_changed on the frame selected^ changes.
select :: proc(
	id: string,
	selected: ^string,
	options: []Option,
	placeholder := "",
	tone := Tone.Base,
	size := Size.Medium,
	width := ui.Length{},
) -> ui.Signal {
	metrics := _select_metrics[size]
	look, _ := _tone_style(tone, .Solid)
	if width != {} do look.width = width
	look.height = ui.points(metrics.height)
	look.axis = .X
	look.align = .Center
	look.gap = 8
	look.padding = {metrics.padding, 0, metrics.padding - 2, 0}
	look.corner_radius = shape.radius_field
	look.pointer = .Click

	box := ui.box(id, look)
	shown := _to_option_label(options, selected^)
	// VoiceOver reads the placeholder, which names what the person picks.
	box.role, box.label, box.value = .Pop_Up, placeholder, shown
	trigger := ui.signal(box)

	shown_color := look.text_color
	if shown == "" do shown, shown_color = placeholder, with_opacity(look.text_color, 0.5)
	if ui.scope(box) {
		text_look := ui.Style {
			text_color  = shown_color,
			font_size   = _font_sizes[size].field,
			font_weight = .Medium,
			text_fit    = .Truncate,
		}
		if width != {} do text_look.width = ui.fill()

		ui.box("", text_look, shown)
		icon_box("chevron.up.chevron.down", 10, with_opacity(look.text_color, 0.7))
	}

	is_open := _window.open_pop_up == box._key
	if trigger.is_activated do is_open = !is_open

	is_changed := false
	if menu(fmt.tprintf("%s_options", id), &is_open, box) {
		is_changed = _build_option_menu(options, selected)
	}

	if is_open {
		_window.open_pop_up = box._key
	} else if _window.open_pop_up == box._key {
		_window.open_pop_up = 0
	}

	signal := trigger
	signal.is_changed = is_changed

	return signal
}

// The options menu. When the keyboard opens it, focus goes to the selected option, or else the first.
_build_option_menu :: proc(options: []Option, selected: ^string) -> (is_changed: bool) {
	is_focusing := _window.popover.is_focusing_first
	_window.popover.is_focusing_first = false
	defer _window.popover.is_focusing_first = is_focusing

	for option in options {
		item := menu_item(option.id, option.label, is_checked = option.id == selected^, is_disabled = option.is_disabled)

		if is_focusing && option.id == selected^ {
			ui.focus(item.box)
			is_focusing = false
		}
		if item.is_activated && option.id != selected^ {
			selected^ = option.id
			is_changed = true
			ui.request_frame()
		}
	}

	return
}

_Slider_Paint :: struct {
	ratio: f32,
	color: [4]f32,
}

// Arrows move value^ by step, or a twentieth of the range when step is 0; step also snaps drags.
// is_set_on_release reports is_changed only on release, for seek bars; value^ still follows the drag.
slider :: proc(
	id: string,
	value: ^f32,
	label: string,
	is_label_hidden := false,
	range := [2]f32{0, 1},
	step: f32 = 0,
	is_set_on_release := false,
	tone := Tone.Primary,
	width := ui.Length{.Fill, 1},
) -> ui.Signal {
	// The corners shape the focus ring only.
	look := ui.Style {
		width         = width,
		height        = ui.points(_SLIDER_HEIGHT),
		corner_radius = _SLIDER_HEIGHT / 2,
	}
	if !is_label_hidden {
		row := ui.box("", {width = width, axis = .X, align = .Center, gap = 10})
		ui.push_parent(row)
		ui.box("", {text_color = colors.base_content, font_size = 13}, label)
		look.width = ui.fill()
	}
	defer if !is_label_hidden do ui.pop_parent()
	box := ui.box(id, look)

	signal := as_slider(box, value, label, range, step, thumb = _SLIDER_KNOB_SIZE, is_set_on_release = is_set_on_release)

	span := range[1] - range[0]
	color, _ := tone_colors(tone)
	ratio: f32
	if span != 0 do ratio = (value^ - range[0]) / span
	paint := new(_Slider_Paint, context.temp_allocator)
	paint^ = {ratio, color}
	box.draw, box.data = _draw_slider, paint

	return signal
}

_draw_slider :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^_Slider_Paint)box.data
	knob := ui.to_px(_SLIDER_KNOB_SIZE)
	track_height := ui.to_px(_BAR_TRACK_HEIGHT)
	middle := (rect_px.y + rect_px.w) / 2
	x := rect_px.x + knob / 2 + (rect_px.z - rect_px.x - knob) * paint.ratio
	track := [4]f32{rect_px.x, middle - track_height / 2, rect_px.z, middle + track_height / 2}
	filled := track
	filled.z = x
	knob_rect := [4]f32{x - knob / 2, middle - knob / 2, x + knob / 2, middle + knob / 2}

	render.push({rect = track, color = with_opacity(colors.base_content, TRACK_OPACITY * opacity), corner_radius = track_height / 2, clip = clip_px})
	render.push({rect = filled, color = with_opacity(paint.color, opacity), corner_radius = track_height / 2, clip = clip_px})
	shadow_offset := ui.to_px(0.5)
	render.push({rect = knob_rect + {0, shadow_offset, 0, shadow_offset}, color = {0, 0, 0, 0.3 * opacity}, corner_radius = knob / 2, softness = ui.to_px(2), clip = clip_px})
	render.push({rect = knob_rect, color = {1, 1, 1, opacity}, corner_radius = knob / 2, clip = clip_px})
}
