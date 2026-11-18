package ui

import "../platform"
import "../render"

// Like macOS, only the keyboard moves focus. A click clears it; kit hands it to text fields.

FOCUS_RING_WIDTH :: 2
FOCUS_RING_GAP :: 1

// app sets this from the theme.
_focus_ring_color := [4]f32{0.04, 0.52, 1, 0.54}

_Focus_Stop :: struct {
	_key:  u64,
	// Key of the nearest enclosing .Arrow_Keys box, or 0.
	group: u64,
}

// Moves keyboard focus to the box.
focus :: proc(box: ^Box) {
	_state._focused_key = box._key
	_state._is_focus_moved = true
}

// Takes keyboard focus away from every box.
clear_focus :: proc() {
	_state._focused_key = 0
	_state._is_focus_moved = true
}

// True when the person pressed the key this frame. No modifiers matches any, and others must match exactly.
is_key_pressed :: proc(key: platform.Key, modifiers := platform.Modifiers{}) -> bool {
	if int(key) >= 128 || int(key) not_in _state._pressed_keys do return false
	if modifiers == {} do return true

	return _state._press_modifiers[int(key)] == modifiers
}

// The modifier keys held when the person pressed key this frame; empty when they didn't press it.
press_modifiers :: proc(key: platform.Key) -> platform.Modifiers {
	if int(key) >= 128 || int(key) not_in _state._pressed_keys do return {}

	return _state._press_modifiers[int(key)]
}

// True while the key is down, from its press to its release. A key a text field takes as typing never counts.
is_key_down :: proc(key: platform.Key) -> bool {
	return int(key) < 128 && int(key) in _state._down_keys
}

// True when keyboard focus used this key this frame, so the app must skip its own handling.
is_key_taken :: proc(key: platform.Key) -> bool {
	return int(key) < 128 && int(key) in _state._taken_keys
}

_apply_focus_key :: proc(press: platform.Key_Press) {
	// Ctrl-Tab moves focus out of a box that keeps Tab, as macOS text views do.
	if press.key == .Tab && press.modifiers - {.Shift} == {.Control} {
		step := 1
		if .Shift in press.modifiers do step = -1
		_move_focus(step)
		_state._taken_keys += {int(press.key)}

		return
	}

	if press.modifiers & {.Command, .Control, .Option} != {} || int(press.key) >= 128 do return
	if _apply_focus_navigation(press) do _state._taken_keys += {int(press.key)}
}

// Moves or acts on focus for the key, and says whether focus used it.
_apply_focus_navigation :: proc(press: platform.Key_Press) -> bool {
	is_taken := false

	#partial switch press.key {
	case .Tab:
		step := 1
		if .Shift in press.modifiers do step = -1
		_move_focus(step)
		is_taken = true
	case .Up:
		is_taken = _move_in_group(-1, .Y)
	case .Left:
		is_taken = _move_in_group(-1, .X)
	case .Down:
		is_taken = _move_in_group(1, .Y)
	case .Right:
		is_taken = _move_in_group(1, .X)
	case .Return, .Enter:
		is_taken = _activate_focused()
	case .Space:
		// In a group such as a list the app gets Space, because focus already shows the selected row.
		is_taken = _hold_or_activate_focused()
	case .Escape:
		is_taken = _state._focused_key != 0
		_state._focused_key = 0
	}

	return is_taken
}

_hold_or_activate_focused :: proc() -> bool {
	index, ok := _find_focused()

	return ok && _state._focus_order[index].group == 0 && (_hold_focused() || _activate_focused())
}

_is_tab_kept :: proc() -> bool {
	return _is_focused_flagged(.Keeps_Tab) || _is_focused_flagged(.Tab_As_Arrows)
}

// Whether the box with the keyboard has flag.
_is_focused_flagged :: proc(flag: Flag) -> bool {
	box := _state._boxes[_state._focused_key] or_else nil

	return box != nil && flag in box.style.flags
}

_find_focused :: proc() -> (index: int, ok: bool) {
	if _state._focused_key == 0 do return -1, false

	for stop, stop_index in _state._focus_order {
		if stop._key == _state._focused_key do return stop_index, true
	}

	return -1, false
}

// Space holds these down until it goes up, and their action fires then, as in AppKit.
_SPACE_HELD_ROLES :: bit_set[Role]{.Button, .Checkbox, .Toggle, .Radio, .Tab, .Pop_Up}

_hold_focused :: proc() -> bool {
	box := _state._boxes[_state._focused_key] or_else nil
	if box == nil || box.role not_in _SPACE_HELD_ROLES do return false
	// A held key repeats its press.
	if _state._held_key == box._key do return true

	_state._held_key = box._key
	_state._interaction = {
		is_held    = true,
		device     = .Keyboard,
		start      = _state._mouse,
		started_at = platform.now(),
		_key       = box._key,
	}

	return true
}

// Space going up acts on the box it holds while that box has focus and the window has the keyboard.
_release_space :: proc() {
	press := &_state._interaction
	if !press.is_held || press.device != .Keyboard do return

	if platform.is_key_window() && _state._held_key == _state._focused_key {
		_state._activated_key = _state._held_key
		_state._activated_count = 0
		_state._activated_device = .Keyboard
	}
	_state._held_key = 0
	press.is_held = false
}

_activate_focused :: proc() -> bool {
	if _, ok := _find_focused(); !ok do return false

	_state._activated_key = _state._focused_key
	_state._activated_count = 0
	_state._activated_device = .Keyboard

	return true
}

// The next Tab stop is a box outside any group, or a group at its last focused box.
_move_focus :: proc(direction: int) {
	stops, pos := _to_tab_stops()
	if len(stops) == 0 do return

	next := _to_next_stop(pos, direction, len(stops))
	stop_index := stops[next]
	target := _state._focus_order[stop_index]
	if target.group != 0 do target = _to_group_stop(target, stop_index)

	_state._focused_key = target._key
	_state._is_focus_moved = true
}

// The Tab stops among the focused boxes, and where focus is among them, or -1.
_to_tab_stops :: proc() -> (stops: []int, pos: int) {
	order := _state._focus_order[:]
	focused, has_focused := _find_focused()
	pos = -1

	all := make([dynamic]int, context.temp_allocator)
	for stop, index in order {
		is_stop := stop.group == 0 || index == 0 || order[index - 1].group != stop.group
		if is_stop do append(&all, index)

		is_current := has_focused && (index == focused || (stop.group != 0 && stop.group == order[focused].group))
		if is_current && pos < 0 do pos = len(all) - 1
	}

	return all[:], pos
}

_to_next_stop :: proc(pos, direction, count: int) -> int {
	if pos < 0 {
		if direction > 0 do return 0

		return count - 1
	}

	return (pos + direction + count) % count
}

// A group is entered at the box that had focus there last, if it still has one.
_to_group_stop :: proc(target: _Focus_Stop, stop_index: int) -> _Focus_Stop {
	found := target
	remembered := _state._group_focus[target.group]

	for stop in _state._focus_order[stop_index:] {
		if stop.group != target.group do break
		if stop._key == remembered do found = stop
	}

	return found
}

_move_in_group :: proc(direction: int, axis: Axis) -> bool {
	index, ok := _find_focused()
	if !ok || _state._focus_order[index].group == 0 do return false

	group := _state._boxes[_state._focus_order[index].group] or_else nil
	if group == nil do return false
	// An Auto-axis group lays out as a row, so Left and Right move within it.
	group_axis := Axis.Y if group.style.axis == .Y else Axis.X
	if group_axis != axis do return false

	order := _state._focus_order[:]
	next := index + direction
	is_inside := next >= 0 && next < len(order) && order[next].group == order[index].group
	if is_inside {
		_state._focused_key = order[next]._key
		_state._is_focus_moved = true
	}

	return true
}

// After layout, rebuilds the Tab order and scrolls the focused box into view.
_finish_focus :: proc() {
	clear(&_state._focus_order)
	_read_focus_stops()

	index, ok := _find_focused()
	if !ok {
		_state._focused_key = 0

		return
	}

	group := _state._focus_order[index].group
	if group != 0 do _state._group_focus[group] = _state._focused_key

	if _state._is_focus_moved {
		_state._is_focus_moved = false
		_scroll_into_view(_state._boxes[_state._focused_key])
	}
}

// Only the boxes a modal box covers, or the whole window, take focus.
_read_focus_stops :: proc() {
	modal := _find_modal()
	first_overlay := _state._overlay_root.first

	if modal == nil {
		_read_focus_order(_state._root, 0)
	} else {
		first_overlay = modal
	}
	for child := first_overlay; child != nil; child = child.next do _read_focus_order(child, 0)
}

_read_focus_order :: proc(box: ^Box, group: u64) {
	inner_group := box._key if .Arrow_Keys in box.style.flags else group
	is_focusable := box.style.pointer == .Click && box._key != 0 && box.forced == .None

	if is_focusable {
		_warn_if_unnamed(box)
		append(&_state._focus_order, _Focus_Stop{box._key, inner_group})

		// Inside a group, arrows move between its controls, never into the controls within them.
		if inner_group != 0 do return
	}

	for child := box.first; child != nil; child = child.next do _read_focus_order(child, inner_group)
}

// VoiceOver needs a name for a control, and one that is not just its id.
_warn_if_unnamed :: proc(box: ^Box) {
	if box.role == .None do return

	if box.label == "" {
		_warn(box, "VoiceOver has no name for this control. Give it a label.")
	} else if _is_id_on_path(box, box.label) {
		_warn(box, "VoiceOver reads the id \"%s\" for this control. Give it a label.", box.label)
	}
}

_scroll_into_view :: proc(box: ^Box) {
	scroller := box.parent
	for scroller != nil && (.Scroll not_in scroller.style.flags) do scroller = scroller.parent
	if scroller == nil do return

	axis := _axis_index(scroller.style.axis)
	start := box.rect[axis] - scroller.rect[axis]
	end := box.rect[axis + 2] - scroller.rect[axis]
	shift: f32
	if start < 0 {
		shift = start
	} else if end > scroller.size[axis] {
		shift = min(end - scroller.size[axis], start)
	}
	if shift == 0 do return

	set_scroll(scroller, scroller.scroll + shift)
	request_frame()
}

_is_id_on_path :: proc(box: ^Box, text: string) -> bool {
	for at := box; at != nil; at = at.parent do if at.id != "" && at.id == text do return true

	return false
}

// Forced focus reaches inside components, but only the box holding focus draws the ring.
_draw_focus_ring :: proc(box: ^Box, rect_px, clip_px: [4]f32, opacity: f32) {
	is_forced_focus := box.forced == .Focus && box.style.pointer == .Click
	is_focused := is_forced_focus || (box.forced == .None && box._key != 0 && box._key == _state._focused_key)
	if !is_focused || .No_Focus_Ring in box.style.flags do return

	px_per_pt := _state._px_per_pt
	// In tight groups like list rows or segmented controls, the ring draws inside the box.
	outset := (FOCUS_RING_GAP + FOCUS_RING_WIDTH) * px_per_pt
	for group := box.parent; group != nil; group = group.parent {
		if .Arrow_Keys not_in group.style.flags do continue

		if group.style.gap < FOCUS_RING_GAP + FOCUS_RING_WIDTH do outset = 0
		break
	}
	// A box that fits its clip, but whose ring would not, such as a row that fills a scroll area, draws it inside.
	if _is_ring_cut(rect_px, clip_px, outset) do outset = 0

	render.push(
		{
			rect = rect_px + {-outset, -outset, outset, outset},
			border_color = _to_faded_color(_focus_ring_color, opacity),
			border_width = _to_border_px(FOCUS_RING_WIDTH, px_per_pt),
			corner_radius = box.style.corner_radius * px_per_pt + outset,
			clip = clip_px,
		},
	)
}

// Whether the clip cuts a ring drawn outset beyond the box on a side where the box itself fits.
_is_ring_cut :: proc(rect_px, clip_px: [4]f32, outset: f32) -> bool {
	is_left_cut := rect_px.x >= clip_px.x && rect_px.x - outset < clip_px.x
	is_top_cut := rect_px.y >= clip_px.y && rect_px.y - outset < clip_px.y
	is_right_cut := rect_px.z <= clip_px.z && rect_px.z + outset > clip_px.z
	is_bottom_cut := rect_px.w <= clip_px.w && rect_px.w + outset > clip_px.w

	return is_left_cut || is_top_cut || is_right_cut || is_bottom_cut
}
