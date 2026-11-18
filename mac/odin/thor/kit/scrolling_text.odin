package kit

import "../font"
import "../platform"
import "../ui"
import "core:fmt"
import "core:strings"
import "core:time"

_SLIDE_SPEED :: 40

_SLIDE_REST_DURATION :: 300 * time.Millisecond

// When each text's scroll began, by id and text.
_slide_starts: map[string]time.Tick

// One line of text. It slides to show the part that does not fit while is_sliding, or under the pointer.
scrolling_text :: proc(
	id, text: string,
	color: [4]f32,
	font_size: f32,
	weight := font.Weight.Regular,
	is_clickable := false,
	is_sliding := false,
	pointer := ui.Pointer.Hover,
	width := ui.Length{.Fill, 1},
) -> ui.Signal {
	_keep_state(_window)
	box := ui.box(
		id,
		{
			width = width,
			text_color = color,
			font_size = font_size,
			font_weight = weight,
			text_fit = .Truncate,
			pointer = .Click if is_clickable else pointer,
		},
		text,
	)

	key := fmt.tprint(id, text)

	is_under_pointer := is_sliding || ui.signal(box).is_hovered
	if !is_under_pointer {
		_clear_slide(key)
		return ui.signal(box)
	}

	now := platform.now()
	if key not_in _slide_starts do _slide_starts[strings.clone(key, _heap)] = now

	// A rest under the pointer before the text starts to move.
	rested := time.tick_diff(_slide_starts[key], now) - _SLIDE_REST_DURATION
	if rested < 0 {
		ui.request_frame_after(-rested)
		return ui.signal(box)
	}
	if _slide_to_end(box, text, font_size, weight, rested) do ui.request_frame()

	return ui.signal(box)
}

// Clears the start time of a text the pointer left.
_clear_slide :: proc(key: string) {
	stored_key, _ := delete_key(&_slide_starts, key)
	delete(stored_key, _heap)
}

// Slides the text as far as the rest time allows; true while it is still moving.
_slide_to_end :: proc(box: ^ui.Box, text: string, font_size: f32, weight: font.Weight, rested: time.Duration) -> bool {
	overflow := measure_text(text, font_size, weight) - (box.rect.z - box.rect.x)
	if overflow <= 0 do return false

	box.style.text_fit = .None
	box.style.text_offset = min(overflow, f32(time.duration_seconds(rested)) * _SLIDE_SPEED)

	return box.style.text_offset < overflow
}
