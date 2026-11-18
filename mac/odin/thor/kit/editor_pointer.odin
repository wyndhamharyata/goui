package kit

import "../platform"
import "../ui"

_apply_editor_pointer :: proc(input: ^Text_Input, built: []_Built_Line, shaper: _Shaper) {
	offset := _to_offset_at_point(input, built, ui.pointer_pos(), shaper)
	_, is_press := ui._pressed_at()
	if is_press {
		_select_editor_at_press(input, offset)
	} else {
		_extend_editor_drag(input, offset)
	}

	input._has_goal = false
	input._moved_at = platform.now()
	// Kit already built the selection above from the old one.
	ui.request_frame()
}

// The press's click count picks the unit of selection; three clicks take the line with its break.
_select_editor_at_press :: proc(input: ^Text_Input, offset: int) {
	count, is_shifted := _to_click_count()
	input._drag_unit = count

	switch {
	case is_shifted:
		input.caret = offset
	case count == 2:
		input.anchor, input.caret = _to_word_range(input, offset)
	case count == 3:
		input.anchor, input.caret = _to_line_range_with_break(input, _to_line_of(input, offset))
	case:
		input.anchor, input.caret = offset, offset
	}

	input._drag_origin = _to_selection(input)
}

// A drag extends the unit the press selected.
_extend_editor_drag :: proc(input: ^Text_Input, offset: int) {
	origin := input._drag_origin
	unit_range := [2]int{offset, offset}

	switch input._drag_unit {
	case 2:
		unit_range[0], unit_range[1] = _to_word_range(input, offset)
	case 3:
		unit_range[0], unit_range[1] = _to_line_range_with_break(input, _to_line_of(input, offset))
	}

	if offset < origin[0] {
		input.anchor, input.caret = origin[1], unit_range[0]
	} else {
		input.anchor, input.caret = origin[0], max(unit_range[1], origin[1])
	}
}

// The click count of the press this frame, from 1 to 3, and whether it held Shift.
_to_click_count :: proc() -> (count: int, is_shifted: bool) {
	count = 1
	for event in platform.list_events() {
		if press, ok := event.(platform.Mouse_Press); ok {
			count = clamp(press.count, 1, 3)
			is_shifted = .Shift in press.modifiers
		}
	}

	return
}
