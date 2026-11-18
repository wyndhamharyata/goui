package kit

import "../platform"
import "../ui"

// True on the frame the arrow keys moved keyboard focus onto the box, in a group with .Arrow_Keys.
_is_focused_by_arrow :: proc(signal: ui.Signal) -> bool {
	if !signal.is_focused do return false

	for key in ([]platform.Key{.Left, .Right, .Up, .Down}) {
		if ui.is_key_taken(key) do return true
	}

	return false
}

// Makes Tab enter the box's .Arrow_Keys group at this box, while focus is outside the group.
_enter_group_at :: proc(box: ^ui.Box) {
	for group := box.parent; group != nil; group = group.parent {
		if .Arrow_Keys not_in group.style.flags do continue

		index, is_focused := ui._find_focused()
		is_inside := is_focused && ui._state._focus_order[index].group == group._key
		if !is_inside do ui._state._group_focus[group._key] = box._key
		return
	}
}
