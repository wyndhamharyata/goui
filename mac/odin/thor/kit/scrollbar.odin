package kit

import "../ui"

_MIN_THUMB_LENGTH :: 24

// Gives track a scroll bar's behavior for scroller: a press or a drag on the track scrolls to the point
// under the pointer. The app builds the thumb from to_scroll_thumb. VoiceOver scrolls scroller itself.
as_scrollbar :: proc(track: ^ui.Box, scroller: ^ui.Box) -> ui.Signal {
	track.style.pointer = .Click
	signal := ui.signal(track)
	if !signal.is_held || scroller == nil do return signal

	track_length := track.rect.w - track.rect.y
	_, thumb_length := to_scroll_thumb(scroller, track_length)
	travel := track_length - thumb_length
	max_scroll := scroller.content_size.y - scroller.size.y
	if travel <= 0 || max_scroll <= 0 do return signal

	along := ui.pointer_pos().y - track.rect.y - thumb_length / 2
	ui.set_scroll(scroller, clamp(along / travel, 0, 1) * max_scroll)
	signal.is_changed = true

	return signal
}

// The thumb's offset from the top of a track track_length points long, and its length. With nothing to
// scroll, the length is 0.
to_scroll_thumb :: proc(scroller: ^ui.Box, track_length: f32) -> (offset, length: f32) {
	max_scroll := scroller.content_size.y - scroller.size.y
	if max_scroll <= 0 || scroller.content_size.y <= 0 do return 0, 0

	length = max(track_length * scroller.size.y / scroller.content_size.y, _MIN_THUMB_LENGTH)
	offset = clamp(scroller.scroll / max_scroll, 0, 1) * (track_length - length)

	return offset, length
}
