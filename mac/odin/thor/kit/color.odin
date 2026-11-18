package kit

import "../ui"
import "core:fmt"
import "core:math"

_COLOR_KEY_STEP :: 0.02
_COLOR_HUE_KEY_STEP :: 3
_COLOR_PICKER_WIDTH :: 220

// Keeps hue, saturation and brightness, so a gray, which has no hue, keeps the hue it had.
_Color_Picker :: struct {
	hsv:   [3]f32,
	// The color hsv was last read from or written to.
	rgb:   [3]f32,
	input: ^Text_Input,
}

// Sets color^ but not its alpha, by drag, arrow keys, or a hex such as #3b82f6 on Return.
// label is what VoiceOver calls it. Sets is_changed on the frame color^ changes.
color_picker :: proc(
	id: string,
	label: string,
	color: ^[4]f32,
	hue_label := "Hue",
	saturation_label := "Saturation and Brightness",
) -> ui.Signal {
	_keep_state(_window)
	box := ui.box(id, {width = ui.points(_COLOR_PICKER_WIDTH), axis = .Y, gap = 10})
	box.label = label
	is_new := box._key not_in _window.color_pickers
	if is_new {
		_window.color_pickers[box._key] = {input = new(Text_Input, _heap)}
		_keep_input(_window.color_pickers[box._key].input)
	}
	state := &_window.color_pickers[box._key]
	if is_new || state.rgb != color.rgb {
		state.hsv = _to_kept_hsv(color.rgb, state.hsv)
		state.rgb = color.rgb
	}
	hsv := state.hsv

	if ui.scope(box) {
		hsv = _to_square_hsv(box, hsv, saturation_label)
		hsv = _to_strip_hsv(box, hsv, hue_label)
		if ui.row("code", {width = ui.fill(), gap = 8, align = .Center}) {
			hsv = _to_hex_row_hsv(color, state.input, hsv)
		}
	}

	hsv[0] = math.mod(hsv[0] + 360, 360)
	hsv[1] = clamp(hsv[1], 0, 1)
	hsv[2] = clamp(hsv[2], 0, 1)

	is_changed := hsv != state.hsv
	if is_changed {
		rgb := to_color_from_hsv(hsv[0], hsv[1], hsv[2]).rgb
		color.rgb = rgb
		state^ = {hsv, rgb, state.input}
		ui.request_frame()
	}

	signal := ui.signal(box)
	signal.is_changed = is_changed

	return signal
}

// A swatch of color^ that opens a color_picker in a popover.
color_well :: proc(
	id: string,
	label: string,
	color: ^[4]f32,
	hue_label := "Hue",
	saturation_label := "Saturation and Brightness",
) -> ui.Signal {
	look := ui.Style {
		width         = ui.points(44),
		height        = ui.points(_BUTTON_HEIGHT),
		padding       = 4,
		corner_radius = shape.radius_field,
		bg            = with_opacity(colors.base_content, HOVER_OPACITY),
		hover_bg      = with_opacity(colors.base_content, _BUTTON_HOVER_ALPHA),
		press_bg      = with_opacity(colors.base_content, _BUTTON_PRESS_ALPHA),
		pointer       = .Click,
	}
	box := ui.box(id, look)
	box.role, box.label, box.value = .Pop_Up, label, to_hex(color^)
	trigger := ui.signal(box)
	if ui.scope(box) {
		ui.box("", {width = ui.fill(), height = ui.fill(), corner_radius = shape.radius_field - 4, bg = color^})
	}

	is_open := _window.open_pop_up == box._key
	if trigger.is_activated do is_open = !is_open
	is_changed := false
	if popover(fmt.tprintf("%s_picker", id), &is_open, box) {
		if ui.col("padding", {padding = 6}) do is_changed = color_picker("picker", label, color, hue_label, saturation_label).is_changed
	}
	_set_open_pop_up(box, is_open)

	signal := trigger
	signal.is_changed = is_changed

	return signal
}

// The saturation and brightness square: saturation across, brightness up from the bottom.
_to_square_hsv :: proc(box: ^ui.Box, hsv: [3]f32, label: string) -> [3]f32 {
	hsv := hsv
	square := ui.box("square", {width = ui.fill(), height = ui.points(math.round(f32(_COLOR_PICKER_WIDTH) * 0.66)), corner_radius = shape.radius_field - _FIELD_INSET_RADIUS, cursor = .Crosshair, pointer = .Click})
	square.role, square.label, square.value = .Slider, label, fmt.tprintf("%.0f%% %.0f%%", hsv[1] * 100, hsv[2] * 100)
	// Increment and decrement step the brightness, so that is its number.
	square.number, square.range = hsv[2], {0, 1}
	_set_color_paint(square, hsv, _draw_color_square)
	signal := ui.signal(square)
	if ratio, is_held := _to_pointer_ratio(square, signal); is_held do hsv[1], hsv[2] = ratio.x, 1 - ratio.y
	hsv[1] += _to_arrow_step(signal, .Left, .Right) * _COLOR_KEY_STEP
	hsv[2] += _to_arrow_step(signal, .Down, .Up) * _COLOR_KEY_STEP

	return hsv
}

// The hue strip, from red to red around the wheel.
_to_strip_hsv :: proc(box: ^ui.Box, hsv: [3]f32, label: string) -> [3]f32 {
	hsv := hsv
	strip := ui.box("hue", {width = ui.fill(), height = ui.points(_COLOR_STRIP_HEIGHT), corner_radius = _COLOR_STRIP_HEIGHT / 2, cursor = .Drag_Left_Right, pointer = .Click})
	strip.role, strip.label, strip.value = .Slider, label, fmt.tprintf("%.0f°", hsv[0])
	strip.step_keys = {.Left, .Right}
	strip.number, strip.range = hsv[0], {0, 360}
	_set_color_paint(strip, hsv, _draw_hue_strip)
	signal := ui.signal(strip)
	if ratio, is_held := _to_pointer_ratio(strip, signal); is_held do hsv[0] = ratio.x * 360
	hsv[0] += _to_arrow_step(signal, .Left, .Right) * _COLOR_HUE_KEY_STEP

	return hsv
}

// The swatch and the hex field; a hex typed and submitted keeps its hue and saturation.
_to_hex_row_hsv :: proc(color: ^[4]f32, field: ^Text_Input, hsv: [3]f32) -> [3]f32 {
	hsv := hsv
	swatch := ui.Style {
		width         = ui.points(30),
		height        = ui.points(30),
		corner_radius = shape.radius_field,
		bg            = {color.r, color.g, color.b, 1},
		border_width  = shape.border,
		border_color  = colors.line,
	}
	ui.box("", swatch)
	hex := to_hex(color^)
	if !field.is_focused && to_input_text(field) != hex do set_input_text(field, hex)
	text_field("hex", field, "#000000")
	if field.is_submitted {
		if parsed, ok := to_color_from_hex(to_input_text(field)); ok do hsv = _to_kept_hsv(parsed.rgb, hsv)
	}

	return hsv
}
