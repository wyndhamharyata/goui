package dev

import "../ui"
import "core:fmt"
import "core:time"

FRAME_TIME_WIDTH :: 110

FRAME_TIME_RIGHT_MARGIN :: 10

// THOR_FRAMES draws the time the last build took in the window's top right corner.
build_frame_time :: proc(color: [4]f32) {
	count := len(build_durations)
	if count == 0 || !is_showing_frames do return

	last_ms := time.duration_milliseconds(build_durations[count - 1])
	root := ui.current_parent()

	ui.box(
		"",
		{
			width = ui.points(FRAME_TIME_WIDTH),
			height = ui.points(20),
			pos = {
				root.style.width.value - FRAME_TIME_WIDTH - FRAME_TIME_RIGHT_MARGIN,
				8,
			},
			text_align = .End,
			text_color = color,
			font_size = 11,
			flags = {.Floating},
		},
		fmt.tprintf("frame %.2f ms", last_ms),
	)
}
