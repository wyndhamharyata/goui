package headless

import "../app"
import "../platform"
import "../ui"
import "base:runtime"
import "core:log"

// Clicks the target count times; 2 is a double-click.
click :: proc(target: ui.Target, count := 1, loc := #caller_location) {
	_press(target, .Left, count, loc)
}

// Right-clicks the target.
right_click :: proc(target: ui.Target, loc := #caller_location) {
	_press(target, .Right, 1, loc)
}

// Presses on target, moves the pointer by points in steps, and releases the button.
drag :: proc(target: ui.Target, by: [2]f32, loc := #caller_location) {
	settle()
	window, pos, ok := _to_pointer_pos(target, loc)
	if !ok do return
	_session.key_window = window

	platform.step_headless(window._platform, platform.Mouse_Move{pos})
	settle()
	platform.step_headless(window._platform, platform.Mouse_Press{pos, .Left, {}, 1})
	DRAG_STEPS :: 4
	for step in 1 ..= DRAG_STEPS {
		moved := pos + by * window._zoom.shown * f32(step) / DRAG_STEPS
		platform.step_headless(window._platform, platform.Mouse_Move{moved})
	}
	platform.step_headless(window._platform, platform.Mouse_Release{.Left})
	settle()
}

// Moves the pointer over the target.
hover :: proc(target: ui.Target, loc := #caller_location) {
	settle()
	window, pos, ok := _to_pointer_pos(target, loc)
	if !ok do return
	platform.step_headless(window._platform, platform.Mouse_Move{pos})
	settle()
}

// Scrolls the box under target by a distance in points like a trackpad; positive y reveals what is below.
scroll :: proc(target: ui.Target, by: [2]f32, loc := #caller_location) {
	settle()
	window, pos, ok := _to_pointer_pos(target, loc)
	if !ok do return
	platform.step_headless(window._platform, platform.Mouse_Move{pos})
	delta := -by * window._zoom.shown
	platform.step_headless(window._platform, platform.Scroll{delta = delta, is_precise = true, is_start = true})
	settle()
}

// Presses the left button on target and keeps it down until release.
hold :: proc(target: ui.Target, loc := #caller_location) {
	settle()
	window, pos, ok := _to_pointer_pos(target, loc)
	if !ok do return
	_session.key_window = window
	platform.step_headless(window._platform, platform.Mouse_Move{pos})
	settle()
	platform.step_headless(window._platform, platform.Mouse_Press{pos, .Left, {}, 1})
	_session.is_holding = true
	settle()
}

_press :: proc(target: ui.Target, button: platform.Mouse_Button, count: int, loc: runtime.Source_Code_Location) {
	settle()
	window, pos, ok := _to_pointer_pos(target, loc)
	if !ok do return
	_session.key_window = window
	// Move the pointer first, as a person's pointer would, so a press over a text field focuses it.
	platform.step_headless(window._platform, platform.Mouse_Move{pos})
	settle()
	for click_count in 1 ..= count {
		platform.step_headless(window._platform, platform.Mouse_Press{pos, button, {}, click_count})
		platform.step_headless(window._platform, platform.Mouse_Release{button})
	}
	settle()
}

// The target's window and the middle of its visible part, in that window's own points.
_to_pointer_pos :: proc(
	target: ui.Target,
	loc: runtime.Source_Code_Location,
) -> (
	window: ^app.Window,
	pos: [2]f32,
	ok: bool,
) {
	if value, is_point := target.([2]f32); is_point {
		window = _find_window(app.MAIN_WINDOW)
		return window, value * window._zoom.shown, window != nil
	}

	box := find(target, loc)
	if box == nil do return

	visible := ui._to_shown_rect(box)
	if visible.z <= visible.x || visible.w <= visible.y {
		log.errorf("headless: %s is off screen, so the test can't point at it", _to_tree_line(box, false), location = loc)
		return
	}
	window = _window_of(box)
	if window == nil do return

	middle := (visible.xy + visible.zw) / 2

	return window, middle * window._zoom.shown, true
}
