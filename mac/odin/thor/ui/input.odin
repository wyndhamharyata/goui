package ui

import "../platform"
import "core:math/linalg"
import "core:slice"
import "core:time"

SWIPE_DECIDE_DISTANCE :: 4

SWIPE_SIDEWAYS_RATIO :: 1.5

// A wheel's line, in points.
SCROLL_PER_LINE :: 40

// A press held still this long is a long press.
LONG_PRESS_DURATION :: 500 * time.Millisecond

// A press that moves this far is a drag.
DRAG_THRESHOLD :: 3

// The device that started an interaction.
Device :: enum {
	None,
	Mouse,
	Touch,
	Pen,
	Keyboard,
	// VoiceOver, Voice Control or Switch Control asked the element to act.
	Assistive,
}

// A press by the pointer, a finger or a pen, until its release. ui keeps one at a time.
Interaction :: struct {
	is_held:         bool,
	device:          Device,
	// Where and when the press began, in points.
	start:           [2]f32,
	started_at:      time.Tick,
	// 1, 2, or 3 for a single, double, or triple press.
	count:           int,
	is_long_pressed: bool,
	is_dragged:      bool,
	_key:            u64,
}

// Controls and displays return one. Unused fields stay zero. Never name a field after a mouse.
Signal :: struct {
	// The box itself: a popover's anchor, a test's target, or its rect.
	box:             ^Box,
	// Pointer or pen over it or inside it; a finger never hovers.
	is_hovered:      bool,
	// Pressed and not yet released.
	is_held:         bool,
	is_focused:      bool,
	// Its action fired this frame: a click, tap, or Return/Space while focused.
	is_activated:    bool,
	// 1, 2, or 3 for a single, double, or triple click or tap; 0 from the keyboard or an assistive app.
	count:           int,
	// A right click, Control-click, two-finger click or touch long press, for a context menu.
	is_secondary:    bool,
	// Held still for LONG_PRESS_DURATION, true on the frame it passes that mark.
	is_long_pressed: bool,
	// Held and moved past DRAG_THRESHOLD, with the distance from the press start in points.
	is_dragged:      bool,
	drag:            [2]f32,
	// A drag that began on another box ended over this one this frame.
	is_dropped_on:   bool,
	// The edited value changed this frame; the component sets it, never ui.
	is_changed:      bool,
	// The device behind this frame's interaction with it.
	device:          Device,
}

_apply_events :: proc(events: []platform.Event) {
	for item in events {
		switch event in item {
		case platform.Mouse_Move:
			_apply_mouse_move(event)
		case platform.Mouse_Press:
			_apply_mouse_press(event)
		case platform.Mouse_Release:
			_apply_mouse_release()
		case platform.Mouse_Exit:
			_state._mouse = {-1, -1}
		case platform.Scroll:
			_apply_scroll(event)
		case platform.Key_Press:
			_apply_key_press(event)
		case platform.Key_Release:
			_apply_key_release(event)
		case platform.Text_Command:
			_apply_text_command(event)
		case platform.Accessibility_Action:
			_apply_a11y_action(event)
		case platform.Menu_Pick:
			_state._menu_pick = event.id
		case platform.Text_Insert, platform.Text_Marked, platform.Screen_Change, platform.Appearance_Change:
		}
	}

	// A key that goes up while another window has the keyboard never sends its release here.
	if !platform.is_key_window() {
		_state._down_keys = {}
		_release_space()
	}

	_update_long_press()
}

_update_long_press :: proc() {
	press := &_state._interaction
	is_long := press.is_held && press.device != .Keyboard && !press.is_long_pressed && !press.is_dragged
	if !is_long || time.tick_diff(press.started_at, platform.now()) < LONG_PRESS_DURATION do return

	press.is_long_pressed = true
	_state._long_pressed_key = press._key
}

_apply_mouse_move :: proc(event: platform.Mouse_Move) {
	_state._mouse = event.pos / _state._zoom

	press := &_state._interaction
	is_far := linalg.length(_state._mouse - press.start) > DRAG_THRESHOLD
	if press.is_held && is_far do press.is_dragged = true
}

_apply_mouse_press :: proc(event: platform.Mouse_Press) {
	_state._mouse = event.pos / _state._zoom
	_state._pressed_at = _state._mouse
	_state._is_pressed = true

	if event.button == .Right || .Control in event.modifiers {
		_state._secondary_key = _state._hovered_key
		_state._secondary_device = .Mouse
		_state._is_secondary_press = true

		return
	}

	_state._focused_key = 0
	_state._held_key = _state._hovered_key
	_state._interaction = {
		is_held    = true,
		device     = .Mouse,
		start      = _state._mouse,
		started_at = platform.now(),
		count      = event.count,
		_key       = _state._hovered_key,
	}
	// Ask for a frame at the moment the press becomes a long press.
	if _state._hovered_key != 0 do platform._request_frame_after(LONG_PRESS_DURATION)
}

_apply_mouse_release :: proc() {
	if _state._is_secondary_press {
		_state._is_secondary_press = false

		return
	}

	// A press that became a drag is a drag, not a click, wherever it ends.
	is_dragged := _state._interaction.is_dragged
	if _state._held_key != 0 && _state._held_key == _state._hovered_key && !is_dragged {
		_state._activated_key = _state._held_key
		_state._activated_count = _state._interaction.count
		_state._activated_device = _state._interaction.device
	}

	_state._released_key = _state._held_key
	if is_dragged do _state._dropped_from = _state._held_key
	_state._held_key = 0
	_state._interaction.is_held = false
}

_apply_key_press :: proc(event: platform.Key_Press) {
	if int(event.key) < 128 {
		_state._pressed_keys += {int(event.key)}
		_state._press_modifiers[int(event.key)] = event.modifiers
		_state._down_keys += {int(event.key)}
	}

	_apply_focus_key(event)
}

_apply_key_release :: proc(event: platform.Key_Release) {
	if int(event.key) < 128 do _state._down_keys -= {int(event.key)}
	if event.key == .Space do _release_space()
}

// A text field's Tab and Escape arrive through the input method.
_apply_text_command :: proc(event: platform.Text_Command) {
	is_tab_kept := _is_tab_kept()
	if event.name == "insertTab:" && !is_tab_kept do _move_focus(1)
	if event.name == "insertBacktab:" && !is_tab_kept do _move_focus(-1)
	if event.name == "cancelOperation:" {
		_state._pressed_keys += {int(platform.Key.Escape)}
		_state._press_modifiers[int(platform.Key.Escape)] = {}
	}
}

_apply_scroll :: proc(event: platform.Scroll) {
	delta := event.delta * SCROLL_PER_LINE
	if event.is_precise do delta = event.delta / _state._zoom

	if event.is_start {
		_state._swipe_axis = nil
		_state._undecided_swipe_delta = {}
	}

	swipe, is_decided := _to_swipe_delta(delta, event.is_precise)
	if !is_decided do return

	_scroll_boxes(swipe, event.is_precise)
}

// A precise scroll first picks the axis it moves along, so a swiping finger never scrolls both ways.
_to_swipe_delta :: proc(delta: [2]f32, is_precise: bool) -> (swipe: [2]f32, is_decided: bool) {
	swipe = delta
	if !is_precise do return swipe, true

	axis, is_known := _state._swipe_axis.?
	if !is_known {
		_state._undecided_swipe_delta += delta
		undecided := _state._undecided_swipe_delta
		if abs(undecided.x) + abs(undecided.y) < SWIPE_DECIDE_DISTANCE do return swipe, false

		axis = .Y
		if abs(undecided.x) > abs(undecided.y) * SWIPE_SIDEWAYS_RATIO do axis = .X
		_state._swipe_axis = axis
		swipe = undecided
	}

	swipe[1 - _axis_index(axis)] = 0

	return swipe, true
}

// Scrolls the box under the pointer, and the box under it, along the side the swipe moves.
_scroll_boxes :: proc(delta: [2]f32, is_precise: bool) {
	for side in 0 ..< 2 {
		scroller, ok := _state._boxes[_state._scroll_keys[side]]
		if !ok || delta[side] == 0 do continue

		// Ticks in one frame add up, and a tick during the glide starts from where it is going.
		max_scroll := max(0, scroller.content_size[side] - scroller.size[side])
		scroller._scroll_target = clamp(scroller._scroll_target - delta[side], 0, max_scroll)
		// The person's own scroll wins over an offset set_scroll asked for.
		scroller._scroll_wanted = nil
		scroller._scrolled_frame = _state._frame_index
		// macOS already supplies the glide after a trackpad flick.
		if is_precise do scroller.scroll = scroller._scroll_target
	}
}

// This box's input for the frame: hover, press, activation, focus, and drag.
signal :: proc(box: ^Box) -> Signal {
	if box.forced != .None do return _to_forced_signal(box)

	key := box._key
	if key == 0 do return {box = box}

	result := Signal {
		box             = box,
		is_hovered      = slice.contains(_state._hover_chain[:], key),
		is_held         = key == _state._held_key,
		is_focused      = key == _state._focused_key,
		is_activated    = key == _state._activated_key,
		is_secondary    = key == _state._secondary_key,
		is_long_pressed = key == _state._long_pressed_key,
	}
	if result.is_activated {
		result.count = _state._activated_count
		result.device = _state._activated_device
	}
	if result.is_secondary && result.device == .None do result.device = _state._secondary_device
	result.is_dropped_on = _state._dropped_from != 0 && _state._dropped_from != key && result.is_hovered

	_add_press_to_signal(&result)

	return result
}

// A forced state shows its boxes as it says, and ignores the mouse.
_to_forced_signal :: proc(box: ^Box) -> Signal {
	return {
		box = box,
		is_hovered = box.forced == .Hover || box.forced == .Press,
		is_held = box.forced == .Press,
		is_focused = box.forced == .Focus,
	}
}

// A held box reports the whole press, so a slider can follow the pointer past its own edges.
_add_press_to_signal :: proc(result: ^Signal) {
	if !result.is_held do return

	result.is_dragged = _state._interaction.is_dragged
	result.drag = _state._mouse - _state._interaction.start
	result.device = _state._interaction.device
}

// The current container's Signal; call it inside the container's if.
here :: proc() -> Signal {
	return signal(current_parent())
}

// The whole current or last press, for a custom component that needs more than a Signal.
interaction :: proc() -> Interaction {
	return _state._interaction
}

// Pointer position in points from the window's top left; {-1, -1} when outside.
pointer_pos :: proc() -> [2]f32 {
	return _state._mouse
}

_is_inside :: proc(point: [2]f32, rect: [4]f32) -> bool {
	return point.x >= rect.x && point.x < rect.z && point.y >= rect.y && point.y < rect.w
}

_apply_mouse_to_boxes :: proc() {
	_reset_hot_state()
	_visit_input_boxes()
	_keep_pressed_cursor()
	_build_hover_chain()
	_update_hot_fractions()
}

_reset_hot_state :: proc() {
	_state._hovered_key = 0
	_state._pointer_box = nil
	// A pointer outside the window passes through nothing, so the window takes the first click once it comes in.
	window_rect := [4]f32{0, 0, _state._window_size.x, _state._window_size.y}
	_state._is_pointer_through = _is_inside(_state._mouse, window_rect)
	_state._scroll_keys = {}
	_state._cursor = .Arrow
}

// The overlay layer covers the window, so only the boxes on it are under the mouse. A modal
// takes the input first, so the boxes under it are not.
_visit_input_boxes :: proc() {
	modal := _find_modal()
	first_overlay := _state._overlay_root.first

	if modal == nil {
		_visit_hot(_state._root, .Arrow)
	} else {
		first_overlay = modal
	}
	for child := first_overlay; child != nil; child = child.next do _visit_hot(child, .Arrow)
}

// A pressed box keeps its cursor until the release, also where the pointer leaves it during a drag.
_keep_pressed_cursor :: proc() {
	pressed := _state._boxes[_state._held_key] or_else nil
	is_pointer_held := pressed != nil && _state._interaction.device != .Keyboard
	if is_pointer_held && pressed._last_built_frame == _state._frame_index do _state._cursor = _to_cursor(pressed)
}

// Like CSS, the deepest box under the pointer and every box around it count as hovered.
_build_hover_chain :: proc() {
	clear(&_state._hover_chain)

	for at := _state._pointer_box; at != nil; at = at.parent {
		if at._key != 0 do append(&_state._hover_chain, at._key)
	}
}

_update_hot_fractions :: proc() {
	for _, box in _state._boxes {
		if box.forced != .None {
			box._hot_fraction = 1 if box.forced == .Hover || box.forced == .Press else 0
			box._active_fraction = 1 if box.forced == .Press else 0

			continue
		}

		is_hot := box._key == _state._hovered_key && (_state._held_key == 0 || _state._held_key == box._key)
		box._hot_fraction = _approach(box._hot_fraction, 1 if is_hot else 0, HOVER_RATE_PER_SECOND)
		box._active_fraction = _approach(
			box._active_fraction,
			1 if box._key == _state._held_key else 0,
			HOVER_RATE_PER_SECOND,
		)
	}
}

// The last box under the mouse draws on top, so its cursor, or its parent's, wins.
_visit_hot :: proc(box: ^Box, parent_cursor: platform.Cursor) {
	flags := box.style.flags
	is_under_mouse := _is_inside(_state._mouse, _intersect(box.rect, box.clip))
	is_clipped_away := !is_under_mouse && .Clip in flags
	is_kept_under_mouse := is_under_mouse && box._key != 0
	is_hoverable := (box.style.pointer == .Hover || box.style.pointer == .Click) && box.forced == .None

	if is_under_mouse do _state._is_pointer_through = box.style.pointer == .Through
	if is_clipped_away || box.style.pointer == .Through do return

	cursor := _cursor_over(box, parent_cursor)
	if is_under_mouse {
		_state._cursor = cursor
		_state._pointer_box = box
	}

	if is_kept_under_mouse {
		if is_hoverable do _state._hovered_key = box._key
		if .Scroll in flags do _state._scroll_keys[_axis_index(box.style.axis)] = box._key
	}

	for child := box.first; child != nil; child = child.next do _visit_hot(child, cursor)
}

// The box's own cursor; else, as on the web, the pointing hand when it takes clicks; else the one it inherits.
_cursor_over :: proc(box: ^Box, inherited: platform.Cursor) -> platform.Cursor {
	if box.style.cursor != .Auto do return box.style.cursor
	if box.style.pointer == .Click do return .Pointing_Hand

	return inherited
}

_to_cursor :: proc(box: ^Box) -> platform.Cursor {
	if box == nil do return .Arrow

	return _cursor_over(box, _to_cursor(box.parent))
}

// True on the frame the person picks the app menu item with this id, one app.set_menu_items put there.
is_menu_picked :: proc(id: string) -> bool {
	return id != "" && _state._menu_pick == id
}
