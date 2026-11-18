package kit

import "../platform"
import "../ui"
import "core:strings"

_apply_input_event :: proc(input: ^Text_Input, event: platform.Event) {
	_keep_input(input)
	selection := _to_selection(input)
	#partial switch typed in event {
	case platform.Text_Insert:
		delete(input.marked, _heap)
		input.marked = ""
		// Return arrives as a command, never as text.
		if typed.text != "\r" && typed.text != "\n" do _edit(input, selection[0], selection[1], typed.text, true)
	case platform.Text_Marked:
		if selection[0] != selection[1] do _edit(input, selection[0], selection[1], "", false)
		delete(input.marked, _heap)
		input.marked = strings.clone(typed.text, _heap)
	case platform.Text_Command:
		_apply_input_command(input, typed.name)
	case platform.Key_Press:
		_apply_modified_key(input, typed, selection)
	}
}

// ⌘ with a letter or an arrow, which the input method never sees.
_apply_modified_key :: proc(input: ^Text_Input, typed: platform.Key_Press, selection: [2]int) {
	if .Command not_in typed.modifiers do return

	is_selecting := .Shift in typed.modifiers
	_apply_commanded_arrow(input, typed.key, is_selecting)

	switch typed.characters {
	case "a":
		input.anchor, input.caret = 0, len(input.text)
	case "c", "x":
		if selection[0] == selection[1] do return

		platform.set_clipboard(string(input.text[selection[0]:selection[1]]))
		if typed.characters == "x" do _edit(input, selection[0], selection[1], "", false)
	case "v":
		_edit(input, selection[0], selection[1], _to_pasted_text(input), false)
	case "z", "Z":
		_apply_history(input, typed.characters == "Z")
	}
}

// A single-line field joins pasted lines with spaces.
_to_pasted_text :: proc(input: ^Text_Input) -> string {
	pasted := platform.read_clipboard()
	if input._is_multiline do return pasted

	joined, _ := strings.replace_all(strings.trim_space(pasted), "\n", " ", context.temp_allocator)

	return joined
}

// Undo and redo put the selection back where the edit left it.
_apply_history :: proc(input: ^Text_Input, is_redoing: bool) {
	kept: [2]int
	ok: bool
	if is_redoing {
		kept, ok = _redo(&input._history, &input.text)
	} else {
		kept, ok = _undo(&input._history, &input.text)
	}
	if !ok do return

	input.anchor, input.caret = kept[0], kept[1]
	_mark_input_changed(input)
}

// ⌘ with an arrow arrives as a key press, because the input method never sees ⌘ keys.
_apply_commanded_arrow :: proc(input: ^Text_Input, key: platform.Key, is_selecting: bool) {
	line_start, line_end := _to_line_range(input, _to_line_of(input, input.caret))

	#partial switch key {
	case .Left:
		_move_caret(input, line_start, is_selecting)
	case .Right:
		_move_caret(input, line_end, is_selecting)
	case .Up:
		_move_caret(input, 0, is_selecting)
	case .Down:
		_move_caret(input, len(input.text), is_selecting)
	}
}

// The input method names each editing command; only these change the text or the caret.
_apply_input_command :: proc(input: ^Text_Input, name: string) {
	is_selecting := strings.has_suffix(name, "AndModifySelection:")
	base := strings.trim_suffix(strings.trim_suffix(name, ":"), "AndModifySelection")

	switch base {
	case "moveLeft", "moveBackward",
		"moveRight", "moveForward",
		"moveWordLeft", "moveWordBackward",
		"moveWordRight", "moveWordForward",
		"moveToBeginningOfLine", "moveToLeftEndOfLine", "moveToBeginningOfParagraph", "moveParagraphBackward",
		"moveToEndOfLine", "moveToRightEndOfLine", "moveToEndOfParagraph", "moveParagraphForward",
		"moveToBeginningOfDocument", "scrollToBeginningOfDocument",
		"moveToEndOfDocument", "scrollToEndOfDocument",
		"moveUp", "moveDown", "pageUp", "pageDown", "scrollPageUp", "scrollPageDown":
		_apply_move_command(input, base, is_selecting)
	case "deleteBackward", "deleteForward",
		"deleteWordBackward", "deleteWordForward",
		"deleteToBeginningOfLine", "deleteToEndOfLine", "deleteToEndOfParagraph":
		_apply_delete_command(input, base)
	case "insertNewline", "insertLineBreak", "insertParagraphSeparator",
		"insertTab", "insertBacktab", "cancelOperation", "selectAll":
		_apply_text_command(input, base)
	}
}

// A move keeps the selection when the command modifies it.
_apply_move_command :: proc(input: ^Text_Input, base: string, is_selecting: bool) {
	selection := _to_selection(input)
	has_selection := selection[0] != selection[1]
	line_start, line_end := _to_line_range(input, _to_line_of(input, input.caret))

	switch base {
	case "moveLeft", "moveBackward":
		to := _to_prev_rune(input, input.caret)
		if has_selection && !is_selecting do to = selection[0]
		_move_caret(input, to, is_selecting)
	case "moveRight", "moveForward":
		to := _to_next_rune(input, input.caret)
		if has_selection && !is_selecting do to = selection[1]
		_move_caret(input, to, is_selecting)
	case "moveWordLeft", "moveWordBackward":
		_move_caret(input, _to_prev_word(input, input.caret), is_selecting)
	case "moveWordRight", "moveWordForward":
		_move_caret(input, _to_next_word(input, input.caret), is_selecting)
	case "moveToBeginningOfLine", "moveToLeftEndOfLine", "moveToBeginningOfParagraph", "moveParagraphBackward":
		_move_caret(input, line_start, is_selecting)
	case "moveToEndOfLine", "moveToRightEndOfLine", "moveToEndOfParagraph", "moveParagraphForward":
		_move_caret(input, line_end, is_selecting)
	case "moveToBeginningOfDocument", "scrollToBeginningOfDocument":
		_move_caret(input, 0, is_selecting)
	case "moveToEndOfDocument", "scrollToEndOfDocument":
		_move_caret(input, len(input.text), is_selecting)
	case "moveUp", "moveDown", "pageUp", "pageDown", "scrollPageUp", "scrollPageDown":
		_apply_vertical_command(input, base, is_selecting)
	}
}

// A line move waits for the build, which has the line shapes; a field beside a list passes Up and Down on as step.
_apply_vertical_command :: proc(input: ^Text_Input, base: string, is_selecting: bool) {
	direction := 1
	switch base {
	case "moveUp", "pageUp", "scrollPageUp":
		direction = -1
	}

	is_line_move := base == "moveUp" || base == "moveDown"
	switch {
	case input._is_multiline && is_line_move:
		input._moved_lines += direction
		input._is_moving_selection = is_selecting
	case input._is_multiline:
		input._moved_pages += direction
		input._is_moving_selection = is_selecting
	case input.is_taking_up_down && !is_selecting && is_line_move:
		input.step = direction
	case:
		_move_caret(input, 0 if direction < 0 else len(input.text), is_selecting)
	}
}

_apply_delete_command :: proc(input: ^Text_Input, base: string) {
	line_start, line_end := _to_line_range(input, _to_line_of(input, input.caret))

	switch base {
	case "deleteBackward":
		_delete_toward(input, _to_prev_rune(input, input.caret))
	case "deleteForward":
		_delete_toward(input, _to_next_rune(input, input.caret))
	case "deleteWordBackward":
		_delete_toward(input, _to_prev_word(input, input.caret))
	case "deleteWordForward":
		_delete_toward(input, _to_next_word(input, input.caret))
	case "deleteToBeginningOfLine":
		_delete_toward(input, line_start)
	case "deleteToEndOfLine", "deleteToEndOfParagraph":
		to := _to_next_rune(input, input.caret)
		if input.caret < line_end do to = line_end
		_delete_toward(input, to)
	}
}

_apply_text_command :: proc(input: ^Text_Input, base: string) {
	selection := _to_selection(input)

	switch base {
	case "insertNewline", "insertLineBreak", "insertParagraphSeparator":
		if input._is_multiline {
			_edit(input, selection[0], selection[1], "\n", true)
		} else {
			input.is_submitted = true
		}
	case "insertTab":
		if input._is_multiline {
			_edit(input, selection[0], selection[1], "\t", true)
		} else if ui._is_focused_flagged(.Tab_As_Arrows) {
			input.step = 1
		}
	case "insertBacktab":
		if !input._is_multiline && ui._is_focused_flagged(.Tab_As_Arrows) do input.step = -1
	case "cancelOperation":
		if input._is_multiline do return

		input.is_cancelled = true
		input.is_focused = false
		ui.clear_focus()
	case "selectAll":
		input.anchor, input.caret = 0, len(input.text)
	}
}

// Applies the change and keeps it in the undo history.
_edit :: proc(input: ^Text_Input, start, end: int, text: string, is_typing: bool) {
	before := [2]int{input.anchor, input.caret}
	caret := _replace_text(&input._history, &input.text, start, end, text, before, is_typing)
	input.anchor, input.caret = caret, caret
	_mark_input_changed(input)
}

// The change must show and scroll, and the lines are stale.
_mark_input_changed :: proc(input: ^Text_Input) {
	input.is_changed = true
	input._is_line_stale = true
	input._has_goal = false
	input._is_caret_moved = true
	input._moved_at = platform.now()
}

_move_caret :: proc(input: ^Text_Input, offset: int, is_selecting: bool) {
	input.caret = clamp(offset, 0, len(input.text))
	if !is_selecting do input.anchor = input.caret

	input._has_goal = false
	input._is_caret_moved = true
	input._moved_at = platform.now()
}

_delete_toward :: proc(input: ^Text_Input, to: int) {
	selection := _to_selection(input)
	if selection[0] != selection[1] {
		_edit(input, selection[0], selection[1], "", false)
		return
	}

	_edit(input, min(input.caret, to), max(input.caret, to), "", true)
}
