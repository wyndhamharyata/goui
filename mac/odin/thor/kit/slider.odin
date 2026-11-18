package kit

import "../platform"
import "../ui"
import "core:fmt"
import "core:math"

// How the pointer moves a slider's value.
Slider_Drag :: enum {
	// The value follows the pointer from the left edge to the right: a slider.
	Across,
	// The value follows the pointer from the bottom edge to the top: a fader.
	Up,
	// A drag up raises the value from where it was, the whole range in _TURN_DISTANCE: a knob.
	Turn,
}

_TURN_DISTANCE :: 150

// Gives box a slider's behavior: the pointer, as drag says, and the arrow keys move value^ in range and set is_changed. Its cursor shows the way to drag.
as_slider :: proc(
	box: ^ui.Box,
	value: ^f32,
	label: string,
	range := [2]f32{0, 1},
	// Arrows move by step, or a twentieth of the range when step is 0. step also snaps drags.
	step: f32 = 0,
	drag := Slider_Drag.Across,
	// Points the thumb covers along the drag, so the thumb stays inside the box at both ends.
	thumb: f32 = 0,
	// Reports is_changed only on release, for seek bars, while value^ follows the drag.
	is_set_on_release := false,
) -> ui.Signal {
	box.style.pointer = .Click
	if box.style.cursor == .Auto do box.style.cursor = .Drag_Left_Right if drag == .Across else .Drag_Up_Down
	box.role, box.label = .Slider, label
	signal := ui.signal(box)
	span := range[1] - range[0]
	was := value^

	// A forced state from the gallery only looks held. A drag that ends off the track still sets the value.
	is_live := box.forced == .None
	is_released := box._key != 0 && ui._state._released_key == box._key
	value^ = _to_dragged_value(box, signal, value^, range, span, step, drag, thumb, is_live, is_released)

	is_keyed := false
	if signal.is_focused && is_live {
		key_step := span * _SLIDER_KEY_SHARE
		if step > 0 do key_step = step
		moved, was_keyed := _to_keyed_value(value^, key_step)
		value^ = moved
		is_keyed = was_keyed
	}

	value^ = clamp(value^, min(range[0], range[1]), max(range[0], range[1]))
	// Boxes built before this one already read the old value.
	if value^ != was do ui.request_frame()
	is_changed := value^ != was
	if is_set_on_release do is_changed = (is_released && is_live) || (is_keyed && value^ != was)
	signal.is_changed = is_changed

	box.value = fmt.tprintf("%.0f%%", _to_track_ratio(value^, range) * 100)
	box.number, box.range = value^, range

	return signal
}

// The value the pointer drags to.
_to_dragged_value :: proc(
	box: ^ui.Box,
	signal: ui.Signal,
	value: f32,
	range: [2]f32,
	span: f32,
	step: f32,
	drag: Slider_Drag,
	thumb: f32,
	is_live, is_released: bool,
) -> f32 {
	is_dragging := false
	dragged := value

	switch drag {
	case .Across, .Up:
		travel := box.rect.z - box.rect.x - thumb
		if drag == .Up do travel = box.rect.w - box.rect.y - thumb
		if (signal.is_held || is_released) && is_live && travel > 0 {
			mouse := ui.pointer_pos()
			along := mouse.x - box.rect.x
			if drag == .Up do along = box.rect.w - mouse.y
			dragged = range[0] + clamp((along - thumb / 2) / travel, 0, 1) * span
			is_dragging = true
		}
	case .Turn:
		if signal.is_held && is_live {
			if _window.drag._key != box._key do _window.drag = {box._key, value}
			dragged = _window.drag.start + (ui.interaction().start.y - ui.pointer_pos().y) / _TURN_DISTANCE * span
			is_dragging = true
		} else if _window.drag._key == box._key {
			_window.drag = {}
		}
	}

	if is_dragging && step > 0 do dragged = range[0] + math.round((dragged - range[0]) / step) * step

	return dragged
}

// The value the arrow keys move to, and whether any of them was pressed. It takes the keys it uses.
_to_keyed_value :: proc(value: f32, key_step: f32) -> (keyed: f32, is_keyed: bool) {
	keyed = value
	for key in ([]platform.Key{.Left, .Down, .Right, .Up}) {
		if !ui.is_key_pressed(key) || ui.is_key_taken(key) do continue

		if key == .Left || key == .Down {
			keyed -= key_step
		} else {
			keyed += key_step
		}
		is_keyed = true
		// The slider takes the key, so the app's arrow shortcuts wait while it is focused.
		ui._state._taken_keys += {int(key)}
	}

	return
}

// Where value sits along the track, from 0 to 1; 0 for a range of no width.
_to_track_ratio :: proc(value: f32, range: [2]f32) -> f32 {
	span := range[1] - range[0]
	if span == 0 do return 0

	return (value - range[0]) / span
}
