package headless

import "../app"
import "../platform"
import "../ui"
import "base:runtime"
import "core:fmt"
import "core:log"
import "core:strings"

// Returns nil and fails the test when no element or more than one element matches.
find :: proc(target: ui.Target, loc := #caller_location) -> ^ui.Box {
	settle()
	switch value in target {
	case ^ui.Box:
		return value
	case [2]f32:
		log.errorf("headless: find takes an id, a label or an element, not a point.", location = loc)
	case string:
		found := find_all(value)
		switch len(found) {
		case 1:
			return found[0]
		case 0:
			_log_no_match(value, loc)
		case:
			_log_many_matches(found, value, loc)
		}
	}

	return nil
}

// Matches the id first, then the label, across open windows in build order.
find_all :: proc(id_or_label: string, allocator := context.temp_allocator) -> []^ui.Box {
	settle()
	found := make([dynamic]^ui.Box, allocator)
	for window in _open_windows() {
		for root in _to_roots(window) do _find_with_id(root, id_or_label, &found)
	}
	if len(found) > 0 do return found[:]

	for window in _open_windows() {
		for root in _to_roots(window) do _find_labelled(root, id_or_label, &found)
	}

	return found[:]
}

// Acts on the target as VoiceOver does: .Press for VO-Space, .Increment for VO-Up, and so on.
perform :: proc(target: ui.Target, action: platform.Accessibility_Action_Kind, loc := #caller_location) {
	settle()
	box := find(target, loc)
	if box == nil do return
	if !_takes_action(box, action) {
		log.errorf("headless: %s takes no %v. Target the control or the scroll area itself.", _to_tree_line(box, false), action, location = loc)
		return
	}

	window := _window_of(box)
	if window == nil do return

	platform.step_headless(window._platform, platform.Accessibility_Action{box._key, action})
	settle()
}

// A scroll page needs a scroll area; every other action needs a control that takes a click.
_takes_action :: proc(box: ^ui.Box, action: platform.Accessibility_Action_Kind) -> bool {
	if action == .Scroll_Page_Back || action == .Scroll_Page_Forward do return .Scroll in box.style.flags

	return box.style.pointer == .Click
}

_log_no_match :: proc(value: string, loc: runtime.Source_Code_Location) {
	list := strings.builder_make(context.temp_allocator)
	for window in _open_windows() do strings.write_string(&list, tree(window = window.id))
	log.errorf("headless: no element has the id or label %q. The windows have:\n%s", value, strings.to_string(list), location = loc)
}

_log_many_matches :: proc(found: []^ui.Box, value: string, loc: runtime.Source_Code_Location) {
	list := strings.builder_make(context.temp_allocator)
	for box in found do fmt.sbprintf(&list, "\n  %s", _to_tree_line(box, true))
	log.errorf("headless: %d elements have the id or label %q. Pick one with find_all(%q)[index]:%s", len(found), value, value, strings.to_string(list), location = loc)
}

_open_windows :: proc() -> []^app.Window {
	open_windows := make([dynamic]^app.Window, context.temp_allocator)
	for window in app._windows {
		if !window._platform.is_closed do append(&open_windows, window)
	}

	return open_windows[:]
}

_find_window :: proc(id: string) -> ^app.Window {
	for window in _open_windows() {
		if window.id == id do return window
	}

	return nil
}

_to_key_window :: proc() -> ^app.Window {
	for window in _open_windows() {
		if window == _session.key_window do return window
	}

	return _find_window(app.MAIN_WINDOW)
}

_to_roots :: proc(window: ^app.Window) -> [2]^ui.Box {
	return {window._ui._root, window._ui._overlay_root}
}

_window_of :: proc(box: ^ui.Box) -> ^app.Window {
	root := box
	for root.parent != nil do root = root.parent
	for window in _open_windows() {
		if root == window._ui._root || root == window._ui._overlay_root do return window
	}

	return nil
}

_find_labelled :: proc(box: ^ui.Box, label: string, found: ^[dynamic]^ui.Box) {
	for child := box.first; child != nil; child = child.next {
		role, child_label := ui._to_role(child)
		if role != .None && child_label == label do append(found, child)
		if !ui._is_control(role) do _find_labelled(child, label, found)
	}
}

_find_with_id :: proc(box: ^ui.Box, id: string, found: ^[dynamic]^ui.Box) {
	for child := box.first; child != nil; child = child.next {
		if child.id == id do append(found, child)
		_find_with_id(child, id, found)
	}
}
