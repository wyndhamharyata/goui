package kit

import "../font"
import "../platform"
import "../ui"
import "core:slice"

_FOCUS_BORDER_ALPHA :: 3 * SOFT_OPACITY

_Field_Metrics :: struct {
	height, padding: f32,
}

_field_metrics := [Size]_Field_Metrics {
	.Medium = {30, 9},
	.Small  = {26, 7},
	.Large  = {40, 12},
}

// Focuses the input the next time kit builds it.
focus_input :: proc(input: ^Text_Input) {
	_take_keyboard(input)
	_window.focus_request = input
}

// True while a text field or editor in this window has the keyboard, so app shortcuts wait.
has_focused_input :: proc() -> bool {
	_, is_focused := _find_focused_input()

	return is_focused
}

// Routes the frame's typing to the focused input; app calls it as each frame begins.
_apply_text_events :: proc(events: []platform.Event) {
	for input in _window.inputs {
		input.is_changed = false
		input.is_submitted = false
		input.is_cancelled = false
		input.step = 0
	}

	for event in events {
		if _, is_press := event.(platform.Mouse_Press); is_press {
			_focus_hovered_input()
			continue
		}
		if input, is_focused := _find_focused_input(); is_focused do _apply_input_event(input, event)
	}

	for input in _window.inputs do input._is_hovered = false
}

// A press gives the keyboard to the input under it and takes it from the rest.
_focus_hovered_input :: proc() {
	for input in _window.inputs {
		if input._is_hovered {
			focus_input(input)
		} else if !input.is_keeping_focus {
			input.is_focused = false
		}
	}
}

// app calls it as each frame ends, so macOS can place the input method's window at the caret.
_finish_text_fields :: proc() {
	platform.set_text_input(has_focused_input(), _window.caret_rect)
}

// Return sets input.is_submitted, Escape sets input.is_cancelled. style.font_size sizes the text.
text_field :: proc(
	id: string,
	input: ^Text_Input,
	placeholder: string,
	icon := "",
	tone := Tone.Base,
	// A light fill that shows a border while focused. Outline keeps the border. Ghost has no fill or border, for a field with no fill; a tone still shows its border.
	variant := Variant.Soft,
	size := Size.Medium,
	style: ui.Style = {},
) -> ui.Signal {
	_keep_state(_window)
	if !slice.contains(_window.inputs[:], input) {
		_keep_input(input)
		append(&_window.inputs, input)
	}
	input._is_multiline = false

	is_focused := _to_shown_focus(input)
	merged := _to_field_style(size, variant, tone, is_focused, style)

	box := ui.box(id, merged)
	box.role, box.label, box.value = .Text_Field, placeholder, to_input_text(input)

	signal := ui.signal(box)
	// A press focuses the input under the pointer, never one only forced to look hovered.
	input._is_hovered = signal.is_hovered && box.forced == .None
	if box.forced == .None do _follow_input_focus(input, box, signal.is_focused)

	text_look := ui.Style {
		width      = ui.fill(),
		font_size  = merged.font_size,
		text_align = merged.text_align,
		font_family = merged.font_family,
	}
	if merged.text_align == .Center do box.style.justify = .Center
	shown, marked := _to_shown_line(input, 0, is_focused)
	shaped := font.shape_text(shown, ui._read_font(text_look))
	px_per_pt := ui.to_px(1)

	if ui.scope(box) {
		if icon != "" do icon_box(icon, merged.font_size, with_opacity(colors.base_content, 0.5))
		_build_field_line(input, signal, text_look, shown, marked, shaped, placeholder, is_focused, px_per_pt, box.forced)
	}

	signal.is_changed = input.is_changed

	return signal
}

// The field's look before the app's style is merged over it.
_to_field_style :: proc(size: Size, variant: Variant, tone: Tone, is_focused: bool, style: ui.Style) -> ui.Style {
	hover_opacity: f32 = SELECTED_OPACITY
	if is_focused do hover_opacity = HOVER_OPACITY

	metrics := _field_metrics[size]
	base := ui.Style {
		width         = ui.fill(),
		height        = ui.points(metrics.height),
		axis          = .X,
		align         = .Center,
		gap           = 7,
		padding       = {metrics.padding, 0, metrics.padding, 0},
		corner_radius = shape.radius_field,
		bg            = with_opacity(colors.base_content, HOVER_OPACITY),
		hover_bg      = with_opacity(colors.base_content, hover_opacity),
		font_size     = _font_sizes[size].field,
		cursor        = .I_Beam,
		pointer       = .Click,
		flags         = {.No_Focus_Ring},
	}
	if variant == .Ghost do base.bg, base.hover_bg = {}, {}

	merged := ui.merge(base, style)

	// A tone, such as .Error for an invalid field, shows in the border whether focused or not.
	tone_color, _ := tone_colors(tone)
	is_bordered := tone != .Base || ((is_focused || variant == .Outline) && variant != .Ghost)
	border_color := colors.line
	if is_focused do border_color = with_opacity(colors.primary, _FOCUS_BORDER_ALPHA)
	if tone != .Base do border_color = tone_color
	merged.border_width = shape.border if is_bordered else 0
	merged.border_color = border_color

	return merged
}

// The field's text, with its selection, composing underline, caret and pointer.
_build_field_line :: proc(
	input: ^Text_Input,
	signal: ui.Signal,
	text_look: ui.Style,
	shown: string,
	marked: [2]int,
	shaped: ^font.Shaped_Text,
	placeholder: string,
	is_focused: bool,
	px_per_pt: f32,
	forced: ui.Forced_State,
) {
	// Centred text: the line hugs the text, plus caret room, and the field centres it.
	line_width := ui.fill()
	if text_look.text_align == .Center do line_width = ui.points(shaped.size_px.x / px_per_pt + 2)
	line := ui.box("line", {width = line_width, axis = .Y, flags = {.Clip}})
	ui.push_parent(line)
	defer ui.pop_parent()

	_build_field_selection(input, shaped, shown, is_focused, px_per_pt)

	look := text_look
	look.text_color = colors.base_content
	if shown == "" do look.text_color = with_opacity(colors.base_content, 0.5)
	text := ui.box("text", look, placeholder if shown == "" else shown)
	_build_field_composing_underline(shaped, shown, marked, text, px_per_pt)
	if is_focused do _build_field_caret(input, shaped, shown, marked, text, line, px_per_pt)

	// After the first press, only a drag moves the caret, so keys can move it during a hold.
	_, is_press := ui._pressed_at()
	if signal.is_held && forced == .None && (is_press || signal.is_dragged) {
		offset := _to_field_offset_at_x(shaped, shown, line, px_per_pt)
		_apply_field_pointer(input, min(offset, len(input.text)))
	}
}

// The selection sits under the text.
_build_field_selection :: proc(input: ^Text_Input, shaped: ^font.Shaped_Text, shown: string, is_focused: bool, px_per_pt: f32) {
	selection := _to_selection(input)
	if !is_focused || selection[0] == selection[1] || len(shaped.lines) == 0 do return

	left := font.caret_x(shaped.lines[0], font.to_utf16_index(shown, selection[0])) / px_per_pt
	right := font.caret_x(shaped.lines[0], font.to_utf16_index(shown, selection[1])) / px_per_pt
	ui.box("", {width = ui.points(right - left), height = ui.fill(), bg = with_opacity(colors.primary, SOFT_OPACITY), pos = {left, 0}, flags = {.Floating}})
}

// A line under the input method's composing text.
_build_field_composing_underline :: proc(shaped: ^font.Shaped_Text, shown: string, marked: [2]int, text: ^ui.Box, px_per_pt: f32) {
	if marked[0] < 0 || len(shaped.lines) == 0 do return

	left := font.caret_x(shaped.lines[0], font.to_utf16_index(shown, marked[0])) / px_per_pt
	right := font.caret_x(shaped.lines[0], font.to_utf16_index(shown, marked[1])) / px_per_pt
	ui.box("", {width = ui.points(right - left), height = ui.points(1), bg = colors.base_content, pos = {left, text.rect.w - text.rect.y - 1}, flags = {.Floating}})
}

_build_field_caret :: proc(input: ^Text_Input, shaped: ^font.Shaped_Text, shown: string, marked: [2]int, text, line: ^ui.Box, px_per_pt: f32) {
	at := input.caret + _to_marked_shift(marked)
	left: f32
	if len(shaped.lines) > 0 do left = font.caret_x(shaped.lines[0], font.to_utf16_index(shown, at)) / px_per_pt

	height := text.rect.w - text.rect.y
	ui.box("", {width = ui.points(1.5), height = ui.points(height), bg = colors.primary, pos = {left, 0}, flags = {.Floating}})

	// Only real focus moves the input method window, never a forced state.
	if !input.is_focused do return

	_window.caret_rect = ui._to_window_space([4]f32{line.rect.x + left, line.rect.y, line.rect.x + left + 2, line.rect.y + height})
}

// The byte offset under the pointer, across the line's text.
_to_field_offset_at_x :: proc(shaped: ^font.Shaped_Text, shown: string, line: ^ui.Box, px_per_pt: f32) -> int {
	if len(shaped.lines) == 0 do return 0

	x := (ui.pointer_pos().x - line.rect.x) * px_per_pt

	return font.to_byte_index(shown, font.index_at_x(shaped.lines[0], x))
}

// One press places the caret, two select a word, three select all; a drag extends in that unit.
_apply_field_pointer :: proc(input: ^Text_Input, offset: int) {
	_, is_press := ui._pressed_at()
	if is_press {
		_select_field_at_press(input, offset)
	} else {
		_extend_field_drag(input, offset)
	}

	input._moved_at = platform.now()
	ui.request_frame()
}

// The press's click count picks the unit of selection.
_select_field_at_press :: proc(input: ^Text_Input, offset: int) {
	count, is_shifted := _to_click_count()
	input._drag_unit = count

	switch {
	case is_shifted:
		input.caret = offset
	case count == 2:
		input.anchor, input.caret = _to_word_range(input, offset)
	case count == 3:
		input.anchor, input.caret = 0, len(input.text)
	case:
		input.anchor, input.caret = offset, offset
	}

	input._drag_origin = _to_selection(input)
}

// A drag extends the unit the press selected.
_extend_field_drag :: proc(input: ^Text_Input, offset: int) {
	switch input._drag_unit {
	case 1:
		input.caret = offset
	case 2:
		start, end := _to_word_range(input, offset)
		origin := input._drag_origin
		if offset < origin[0] {
			input.anchor, input.caret = origin[1], start
		} else {
			input.anchor, input.caret = origin[0], max(end, origin[1])
		}
	}
}
