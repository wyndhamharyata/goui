package kit

import "core:slice"
import "core:strings"
import "core:unicode/utf8"

// Ignores case. 4: text starts with typed. 3: a word of text starts with it. 2: it is in text.
// 1: its letters are in text in that order. 0: no match. An empty typed scores 1.
to_match_score :: proc(text, typed: string) -> int {
	if typed == "" do return 1

	lower := strings.to_lower(text, context.temp_allocator)
	wanted := strings.to_lower(typed, context.temp_allocator)
	at := strings.index(lower, wanted)
	if at == 0 do return 4
	if at < 0 {
		if _has_letters_in_order(lower, wanted) do return 1
		return 0
	}

	for start := at; start >= 0; {
		if !_is_word_byte(lower[start - 1]) do return 3

		next := strings.index(lower[start + 1:], wanted)
		if next < 0 do break
		start += 1 + next
	}

	return 2
}

// True if every letter of wanted is in text in that order.
_has_letters_in_order :: proc(text, wanted: string) -> bool {
	rest := wanted
	for letter in text {
		if rest == "" do break
		first, size := utf8.decode_rune_in_string(rest)
		if letter == first do rest = rest[size:]
	}

	return rest == ""
}

_is_word_byte :: proc(byte: u8) -> bool {
	return (byte >= 'a' && byte <= 'z') || (byte >= '0' && byte <= '9') || byte >= 0x80
}

// Indexes of the matches, best first, stable among equals. In the temp allocator.
_to_ranked_indexes :: proc(texts: []string, typed: string) -> []int {
	Scored :: struct {
		index, score: int,
	}
	found := make([dynamic]Scored, context.temp_allocator)
	for text, index in texts {
		if score := to_match_score(text, typed); score > 0 do append(&found, Scored{index, score})
	}
	slice.stable_sort_by(found[:], proc(a, b: Scored) -> bool {return a.score > b.score})

	ranked := make([]int, len(found), context.temp_allocator)
	for &index, place in ranked do index = found[place].index

	return ranked
}

// The options' labels, in the temp allocator.
_to_labels :: proc(options: []Option) -> []string {
	labels := make([]string, len(options), context.temp_allocator)
	for option, index in options do labels[index] = option.label

	return labels
}
