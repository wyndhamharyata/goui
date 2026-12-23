package kit

import "../ui"
import "core:fmt"

_STEPPER_HEIGHT :: 24
_STEPPER_WIDTH :: 128

// A value between a minus and a plus button. The buttons and the arrow keys move value^ by step in range.
// format writes the value, such as "%.1f dB". A text that is not empty shows in its place, for a value that steps in another unit.
stepper :: proc(
	id: string,
	label: string,
	value: ^f32,
	step: f32,
	range: [2]f32,
	format := "%.0f",
	text := "",
	style: ui.Style = {},
	// With an input, the value between the steps takes typing. The caller reads input.is_submitted.
	input: ^Text_Input = nil,
) -> ui.Signal {
	look := ui.Style {
		width         = ui.points(_STEPPER_WIDTH),
		height        = ui.points(_STEPPER_HEIGHT),
		axis          = .X,
		align         = .Center,
		corner_radius = shape.radius_field,
		border_color  = colors.line,
		border_width  = 1,
		pointer       = .Click,
	}
	box := ui.box(id, ui.merge(look, style))
	box.role, box.label = .Slider, label
	signal := ui.signal(box)
	was := value^
	value_text := text if text != "" else fmt.tprintf(format, value^)

	if signal.is_focused && (input == nil || !input.is_focused) {
		keyed, _ := _to_keyed_value(value^, step)
		value^ = keyed
	}

	if ui.scope(box) {
		lower := fmt.tprintf("Lower %s", label)
		if button("lower", lower, "minus", variant = .Ghost, size = .Small, is_label_hidden = true).is_activated do value^ -= step
		if input != nil {
			if !input.is_focused do set_input_text(input, value_text)
			text_field("value", input, label, variant = .Ghost, size = .Small, style = {width = ui.fill(), height = ui.fill(), font_family = .Mono, font_size = 12, text_align = .Center})
		} else {
			ui.box(
				"value",
				{width = ui.fill(), font_family = .Mono, font_size = 12, text_align = .Center},
				value_text,
			)
		}
		raise := fmt.tprintf("Raise %s", label)
		if button("raise", raise, "plus", variant = .Ghost, size = .Small, is_label_hidden = true).is_activated do value^ += step
	}

	value^ = clamp(value^, min(range[0], range[1]), max(range[0], range[1]))
	signal.is_changed = value^ != was
	if signal.is_changed do ui.request_frame()

	box.value = value_text
	box.number, box.range = value^, range

	return signal
}
