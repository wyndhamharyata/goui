package kit

import "../ui"
import "core:fmt"
import "core:math"

_TOGGLE_SIZE :: [2]f32{26, 15}
_TOGGLE_KNOB_INSET :: 1

_CHECKBOX_SIZE :: 16
_CHIP_HEIGHT :: 24

// Flips is_on^ on a click on the box or label, or on Return or Space, and sets is_changed.
// A style corner_radius of half the width makes a round checkbox.
checkbox :: proc(id: string, is_on: ^bool, label: string, is_label_hidden := false, tone := Tone.Primary, style: ui.Style = {}) -> ui.Signal {
	return _build_toggle(id, is_on, label, is_label_hidden, .Checkbox, tone, style)
}

// A switch for a setting that takes effect at once; flips is_on^ like checkbox.
toggle :: proc(id: string, is_on: ^bool, label: string, is_label_hidden := false, tone := Tone.Primary, style: ui.Style = {}) -> ui.Signal {
	return _build_toggle(id, is_on, label, is_label_hidden, .Toggle, tone, style)
}

// A pill with the label inside, in its tone's color when on; flips is_on^ like checkbox.
toggle_chip :: proc(id: string, is_on: ^bool, label: string, tone := Tone.Primary) -> ui.Signal {
	box := ui.box(id, {}, label)
	signal := as_toggle(box, is_on, label)

	look, _ := _tone_style(tone if is_on^ else .Base, .Soft if is_on^ else .Solid)
	if !is_on^ do look.text_color = with_opacity(colors.base_content, 0.7)
	look.height = ui.points(_CHIP_HEIGHT)
	look.padding = {10, 0, 10, 0}
	look.corner_radius = _CHIP_HEIGHT / 2
	look.font_size = 12
	look.font_weight = .Semibold
	box.style = ui.merge(box.style, look)

	return signal
}

_build_toggle :: proc(id: string, is_on: ^bool, label: string, is_label_hidden: bool, role: ui.Role, tone: Tone, style: ui.Style) -> ui.Signal {
	shown := "" if is_label_hidden else label
	box_style: ui.Style
	if shown != "" do box_style = {axis = .X, align = .Center, gap = 8}
	// A labeled switch fills its row, with the switch at the trailing edge, as in macOS settings.
	if shown != "" && role == .Toggle do box_style.width = ui.fill()
	box := ui.box(id, box_style)

	signal := as_toggle(box, is_on, label, role)

	_arrange_toggle(box, is_on^, shown, role, tone, signal, style)

	return signal
}

// Styles box as the checkbox or switch, or puts the control and shown in it side by side: a checkbox
// before its label, and a switch after it.
_arrange_toggle :: proc(box: ^ui.Box, is_on: bool, shown: string, role: ui.Role, tone: Tone, signal: ui.Signal, style: ui.Style) {
	if shown == "" {
		_style_toggle(box, is_on, role, tone, signal, style)
		return
	}

	label_look := ui.Style {
		text_color = colors.base_content,
		font_size  = 13,
	}

	if ui.scope(box) {
		if role == .Toggle {
			label_look.width = ui.fill()
			ui.box("", label_look, shown)
		}
		_style_toggle(ui.box("control", {}), is_on, role, tone, signal, style)
		if role != .Toggle do ui.box("", label_look, shown)
	}
}

_style_toggle :: proc(box: ^ui.Box, is_on: bool, role: ui.Role, tone: Tone, signal: ui.Signal, style: ui.Style) {
	color, content := tone_colors(tone)
	#partial switch role {
	case .Checkbox:
		_style_checkbox(box, is_on, color, content, signal, style)
	case .Toggle:
		_style_switch(box, is_on, color, tone, signal, style)
	}
}

_style_checkbox :: proc(box: ^ui.Box, is_on: bool, color, content: [4]f32, signal: ui.Signal, style: ui.Style) {
	bg: [4]f32
	if is_on do bg = _to_state_fill(color, signal)
	look := ui.Style {
		width         = ui.points(_CHECKBOX_SIZE),
		height        = ui.points(_CHECKBOX_SIZE),
		align         = .Center,
		justify       = .Center,
		corner_radius = shape.radius_selector,
		border_width  = 0 if is_on else 1.5,
		border_color  = _to_state_border(signal),
		bg            = bg,
	}
	box.style = ui.merge(ui.merge(box.style, look), style)
	if !is_on do return

	check_size := math.round(box.style.width.value * 0.625)
	if ui.scope(box) do icon_box("checkmark", check_size, content)
}

_style_switch :: proc(box: ^ui.Box, is_on: bool, color: [4]f32, tone: Tone, signal: ui.Signal, style: ui.Style) {
	size := _TOGGLE_SIZE
	look := ui.Style {
		width         = ui.points(size.x),
		height        = ui.points(size.y),
		corner_radius = size.y / 2,
		bg            = _to_switch_track(is_on, color, signal),
	}
	box.style = ui.merge(ui.merge(box.style, look), style)

	_build_switch_knob(box, is_on, tone, size)
}

// The gray track when off; the tone's color, a step darker while held or hovered, when on.
_to_switch_track :: proc(is_on: bool, color: [4]f32, signal: ui.Signal) -> [4]f32 {
	if is_on do return _to_state_fill(color, signal)

	opacity: f32 = TRACK_OPACITY
	if signal.is_held {
		opacity += SELECTED_OPACITY
	} else if signal.is_hovered {
		opacity += HOVER_OPACITY
	}

	return with_opacity(colors.base_content, opacity)
}

_build_switch_knob :: proc(box: ^ui.Box, is_on: bool, tone: Tone, size: [2]f32) {
	// Base fills the track with base_content, where a white knob would not show.
	knob := colors.base_100 if is_on && tone == .Base else [4]f32{1, 1, 1, 1}
	knob_size := size.y - 2 * _TOGGLE_KNOB_INSET
	travel := size.x - 2 * _TOGGLE_KNOB_INSET - knob_size
	fraction := ui.animate(fmt.tprintf("%x knob", box._key), 1 if is_on else 0, motion.fast)
	pos := [2]f32{_TOGGLE_KNOB_INSET + fraction * travel, _TOGGLE_KNOB_INSET}

	if ui.scope(box) {
		ui.box("", {width = ui.points(knob_size), height = ui.points(knob_size), corner_radius = knob_size / 2, bg = {0, 0, 0, 0.3}, softness = 1.5, pos = pos + {0, 0.5}, flags = {.Floating}})
		ui.box("", {width = ui.points(knob_size), height = ui.points(knob_size), corner_radius = knob_size / 2, bg = knob, pos = pos, flags = {.Floating}})
	}
}
