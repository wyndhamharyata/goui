package kit

import "../ui"

_to_anchor :: proc(anchor: ui.Target) -> (box: ^ui.Box, rect: [4]f32, ok: bool) {
	switch value in anchor {
	case ^ui.Box:
		if value != nil do return value, value.rect, true
	case string:
		found := ui._find_box_by_id(value)
		if found != nil do return found, found.rect, true
		ui._warn(ui.current_parent(), "kit found no popover anchor \"%s\" this frame or the last.", value)
	case [2]f32:
		return nil, {value.x, value.y, value.x, value.y}, true
	}

	return nil, {}, false
}

// Escape on the topmost popover, or a press outside both the popover and its anchor, dismisses it.
_is_dismissed :: proc(popover_rect, anchor_rect: [4]f32, is_topmost: bool) -> bool {
	if is_topmost && ui.is_key_pressed(.Escape) {
		_window.escape_frame = ui._state._frame_index
		return true
	}

	press, is_pressed := ui._pressed_at()
	// A point anchor is the press that opened the popover, which must not close it again.
	around_anchor := anchor_rect + {-1, -1, 1, 1}
	if !is_pressed || _is_point_in(popover_rect, press) || _is_point_in(around_anchor, press) do return false

	// A press in another popover from the last frame, such as the menu this one opened, leaves it open.
	last_frame := ui._state._frame_index - 1
	for _, other in ui._state._boxes {
		if other.role != .Popover || other._last_built_frame != last_frame do continue
		if _is_point_in(other.rect, press) do return false
	}

	return true
}

_is_point_in :: proc(rect: [4]f32, point: [2]f32) -> bool {
	return point.x >= rect.x && point.x < rect.z && point.y >= rect.y && point.y < rect.w
}

_find_first_clickable :: proc(box: ^ui.Box) -> ^ui.Box {
	for child := box.first; child != nil; child = child.next {
		if child.style.pointer == .Click && child._key != 0 do return child
		if found := _find_first_clickable(child); found != nil do return found
	}

	return nil
}

_has_focus_inside :: proc(box: ^ui.Box) -> bool {
	for child := box.first; child != nil; child = child.next {
		if ui.signal(child).is_focused || _has_focus_inside(child) do return true
	}

	return false
}
