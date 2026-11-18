package kit

import "../ui"

_RADIO_SIZE :: 16
_RADIO_DOT_SIZE :: 6

// Sets selected^ to value on click, such as an enum value; a string value must outlive the frame.
// In an .Arrow_Keys box, Tab enters at the selected radio, and arrows move and select.
radio :: proc(id: string, selected: ^$T, value: T, label: string, is_label_hidden := false, tone := Tone.Primary, style: ui.Style = {}) -> ui.Signal {
	shown := "" if is_label_hidden else label
	box_style: ui.Style
	if shown != "" do box_style = {axis = .X, align = .Center, gap = 8}
	box := ui.box(id, box_style)

	signal := as_choice(box, selected, value, label)

	_arrange_radio(box, selected^ == value, shown, tone, signal, style)

	return signal
}

// Styles box as the radio's dot, or puts the dot and shown in it side by side.
_arrange_radio :: proc(box: ^ui.Box, is_on: bool, shown: string, tone: Tone, signal: ui.Signal, style: ui.Style) {
	if shown == "" {
		_style_radio(box, is_on, tone, signal, style)
		return
	}

	if ui.scope(box) {
		_style_radio(ui.box("dot", {}), is_on, tone, signal, style)
		ui.box("", {text_color = colors.base_content, font_size = 13}, shown)
	}
}

_style_radio :: proc(box: ^ui.Box, is_on: bool, tone: Tone, signal: ui.Signal, style: ui.Style) {
	color, content := tone_colors(tone)
	bg: [4]f32
	if is_on do bg = _to_state_fill(color, signal)
	look := ui.Style {
		width         = ui.points(_RADIO_SIZE),
		height        = ui.points(_RADIO_SIZE),
		align         = .Center,
		justify       = .Center,
		corner_radius = _RADIO_SIZE / 2,
		border_width  = 0 if is_on else 1.5,
		border_color  = _to_state_border(signal),
		bg            = bg,
	}
	box.style = ui.merge(ui.merge(box.style, look), style)
	if !is_on do return

	_build_radio_dot(box, content)
}

_build_radio_dot :: proc(box: ^ui.Box, content: [4]f32) {
	dot := ui.Style {
		width         = ui.points(_RADIO_DOT_SIZE),
		height        = ui.points(_RADIO_DOT_SIZE),
		corner_radius = _RADIO_DOT_SIZE / 2,
		bg            = content,
	}
	if ui.scope(box) do ui.box("", dot)
}
