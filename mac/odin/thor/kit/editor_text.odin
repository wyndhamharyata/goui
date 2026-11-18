package kit

import "core:slice"
import "core:unicode"
import "core:unicode/utf8"

// The byte offset of each line start, rebuilt after a change.
_to_line_starts :: proc(input: ^Text_Input) -> []int {
	if input._is_line_stale || len(input._line_starts) == 0 {
		clear(&input._line_starts)
		append(&input._line_starts, 0)
		for byte, at in input.text {
			if byte == '\n' do append(&input._line_starts, at + 1)
		}
		input._is_line_stale = false
	}

	return input._line_starts[:]
}

// The line's byte range, without its line break.
_to_line_range :: proc(input: ^Text_Input, line: int) -> (start, end: int) {
	starts := _to_line_starts(input)
	start = starts[line]
	end = len(input.text)
	if line + 1 < len(starts) do end = starts[line + 1] - 1

	return
}

_to_line_range_with_break :: proc(input: ^Text_Input, line: int) -> (start, end: int) {
	starts := _to_line_starts(input)
	start = starts[line]
	end = len(input.text)
	if line + 1 < len(starts) do end = starts[line + 1]

	return
}

_to_line_of :: proc(input: ^Text_Input, offset: int) -> int {
	starts := _to_line_starts(input)
	index, _ := slice.binary_search(starts, offset)
	// binary_search returns the insert place. A start equal to offset begins the line.
	if index < len(starts) && starts[index] == offset do return index

	return max(0, index - 1)
}

_to_selection :: proc(input: ^Text_Input) -> [2]int {
	return {min(input.anchor, input.caret), max(input.anchor, input.caret)}
}

// How far the composing text moves the caret along the shown line.
_to_marked_shift :: proc(marked: [2]int) -> int {
	if marked[0] < 0 do return 0

	return marked[1] - marked[0]
}

_is_word_rune :: proc(letter: rune) -> bool {
	return unicode.is_letter(letter) || unicode.is_digit(letter) || letter == '_'
}

_to_word_range :: proc(input: ^Text_Input, offset: int) -> (start, end: int) {
	text := to_input_text(input)
	start, end = offset, offset
	for start > 0 {
		letter, size := utf8.decode_last_rune_in_string(text[:start])
		if !_is_word_rune(letter) do break
		start -= size
	}
	for end < len(text) {
		letter, size := utf8.decode_rune_in_string(text[end:])
		if !_is_word_rune(letter) do break
		end += size
	}
	if start == end && end < len(text) {
		_, size := utf8.decode_rune_in_string(text[end:])
		end += size
	}

	return
}

_to_prev_word :: proc(input: ^Text_Input, offset: int) -> int {
	text := to_input_text(input)
	at := offset
	for at > 0 {
		letter, size := utf8.decode_last_rune_in_string(text[:at])
		if _is_word_rune(letter) do break
		at -= size
	}
	for at > 0 {
		letter, size := utf8.decode_last_rune_in_string(text[:at])
		if !_is_word_rune(letter) do break
		at -= size
	}

	return at
}

_to_next_word :: proc(input: ^Text_Input, offset: int) -> int {
	text := to_input_text(input)
	at := offset
	for at < len(text) {
		letter, size := utf8.decode_rune_in_string(text[at:])
		if _is_word_rune(letter) do break
		at += size
	}
	for at < len(text) {
		letter, size := utf8.decode_rune_in_string(text[at:])
		if !_is_word_rune(letter) do break
		at += size
	}

	return at
}

_to_prev_rune :: proc(input: ^Text_Input, offset: int) -> int {
	if offset <= 0 do return 0
	_, size := utf8.decode_last_rune(input.text[:offset])

	return offset - size
}

_to_next_rune :: proc(input: ^Text_Input, offset: int) -> int {
	if offset >= len(input.text) do return len(input.text)
	_, size := utf8.decode_rune(input.text[offset:])

	return offset + size
}
