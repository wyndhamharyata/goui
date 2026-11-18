package kit

import "../ui"
import "core:fmt"

_POPOVER_GAP :: 4
_POPOVER_MIN_WIDTH :: 160

// A menu's padding, so a highlighted item nearly reaches its edge; its items add their own inset.
_MENU_PADDING :: 5
// A popover's padding, a menu label's inset, and the space between its children.
_POPOVER_PADDING :: 14
_POPOVER_SPACING :: 8

_Popover_Kind :: enum {
	Menu,
	Submenu,
	Panel,
}

_Popover :: struct {
	// The popover kit is building now, so a menu_item inside it can close it.
	is_open:           ^bool,
	box:               ^ui.Box,
	anchor:            ^ui.Box,
	is_focusing_first: bool,
	kind:              _Popover_Kind,
}

// A panel of any content by anchor, padded and spaced like a small dialog. It opens below the anchor, or
// above it with no room below, and stays inside the window. Escape or a click outside it and the anchor
// closes it. A focused anchor passes focus in. A zero width fits its children.
@(deferred_out = _end_popover)
popover :: proc(id: string, is_open: ^bool, anchor: ui.Target, width := ui.Length{}) -> bool {
	return _begin_popover(id, is_open, anchor, width, .Panel)
}

// A list of menu_items by anchor, placed and closed as a popover is: the arrow keys move between the
// items, and picking one closes it.
@(deferred_out = _end_popover)
menu :: proc(id: string, is_open: ^bool, anchor: ui.Target, width := ui.Length{}) -> bool {
	return _begin_popover(id, is_open, anchor, width, .Menu)
}

// A button that opens a menu. Build the menu items inside the if block.
@(deferred_out = _end_popover)
menu_button :: proc(
	id: string,
	label: string,
	is_open: ^bool,
	icon := "",
	tone := Tone.Base,
	variant := Variant.Solid,
) -> bool {
	trigger := button(id, label, icon, tone, variant)
	if trigger.is_activated do is_open^ = !is_open^

	return _begin_popover(fmt.tprintf("%s_menu", id), is_open, trigger.box, {}, .Menu)
}

_begin_popover :: proc(id: string, is_open: ^bool, anchor: ui.Target, width: ui.Length, kind: _Popover_Kind) -> bool {
	_keep_last_popovers()

	if !is_open^ {
		_close_nested_popovers(is_open)
		return false
	}

	anchor_box, anchor_rect, has_anchor := _to_anchor(anchor)
	if !has_anchor {
		_close_nested_popovers(is_open)
		is_open^ = false
		return false
	}

	last := ui.find_box(id, ui._state._overlay_root)
	if last != nil && _is_dismissed(last.rect, anchor_rect, _is_topmost_popover(is_open)) {
		_close_nested_popovers(is_open)
		is_open^ = false
		if last._key == _window.popover_focus && anchor_box != nil do ui.focus(anchor_box)
		return false
	}

	panel := _build_popover_panel(id, anchor_rect, last, width, kind)

	entry := _Popover {
		is_open           = is_open,
		box               = panel,
		anchor            = anchor_box,
		is_focusing_first = last == nil && anchor_box != nil && ui.signal(anchor_box).is_focused,
		kind              = kind,
	}
	depth := len(_window._popovers)
	append(&_window._popovers, entry)
	resize(&_window._open_popovers, depth)
	append(&_window._open_popovers, entry)
	_window.popover = entry

	return true
}

// Keeps the popovers this frame's first popover found open last frame, before this frame changes them.
_keep_last_popovers :: proc() {
	if _window._popover_frame == ui._state._frame_index do return

	_window._popover_frame = ui._state._frame_index
	_window._last_popovers, _window._open_popovers = _window._open_popovers, _window._last_popovers
	clear(&_window._open_popovers)
}

// True when no popover was open inside this one last frame, so Escape closes this one alone.
_is_topmost_popover :: proc(is_open: ^bool) -> bool {
	for entry, index in _window._last_popovers {
		if entry.is_open != is_open do continue

		for deeper in index + 1 ..< len(_window._last_popovers) {
			nested := _window._last_popovers[deeper]
			if nested.is_open != nil && nested.is_open^ do return false
		}

		return true
	}

	return true
}

// Closes the popovers that were built inside this one, which closes with it.
_close_nested_popovers :: proc(is_open: ^bool) {
	for entry, index in _window._last_popovers {
		if entry.is_open != is_open do continue

		for deeper in index + 1 ..< len(_window._last_popovers) {
			nested := _window._last_popovers[deeper]
			if nested.is_open != nil do nested.is_open^ = false
		}

		return
	}
}

_build_popover_panel :: proc(id: string, anchor_rect: [4]f32, last: ^ui.Box, width: ui.Length, kind: _Popover_Kind) -> ^ui.Box {
	size := last.size if last != nil else {}
	pos := _to_popover_pos(anchor_rect, size, kind)

	ui.push_parent(ui._state._overlay_root)
	min_width := max(_POPOVER_MIN_WIDTH, anchor_rect.z - anchor_rect.x)
	if width.kind != .Fit do min_width = 0
	panel := ui.Style {
		width         = width,
		min_size      = {min_width, 0},
		axis          = .Y,
		gap           = 1,
		padding       = _MENU_PADDING,
		corner_radius = shape.radius_box,
		bg            = colors.popover,
		shadows       = {shadows.menu},
		border_width  = shape.border,
		border_color  = colors.line,
		pos           = pos,
		// Hidden until kit measures it, so it never flashes in the wrong place.
		fade    = 0 if size.y > 0 else 1,
		pointer = .Hover,
		flags   = {.Floating, .Arrow_Keys, .Fade_In_Out},
	}
	// A panel's controls are each a Tab stop, as on a page; a menu's items are one, moved through by the arrows.
	if kind == .Panel {
		panel.padding = _POPOVER_PADDING
		panel.gap = _POPOVER_SPACING
		panel.flags -= {.Arrow_Keys}
	}
	box := ui.box(id, panel)
	box.role, box.label = .Popover, id
	ui.pop_parent()
	ui.push_parent(box)
	if size.y == 0 do ui.request_frame()

	return box
}

// Inside the window: a submenu beside its menu, to the right; a menu at a point, to its lower right;
// anything else below its anchor. Each flips to the other side when its own side has no room.
_to_popover_pos :: proc(anchor_rect: [4]f32, size: [2]f32, kind: _Popover_Kind) -> [2]f32 {
	is_point := anchor_rect.xy == anchor_rect.zw
	if size.y <= 0 do return anchor_rect.xw

	window := ui.window_size()
	room := window - MENU_MARGIN
	pos: [2]f32

	switch {
	case kind == .Submenu:
		// Its first item sits level with the item that opens it.
		pos = {anchor_rect.z + _MENU_PADDING, anchor_rect.y - _MENU_PADDING}
		left := anchor_rect.x - _MENU_PADDING - size.x
		if pos.x + size.x > room.x && left >= MENU_MARGIN do pos.x = left
	case is_point:
		pos = anchor_rect.xy
		if pos.x + size.x > room.x && pos.x - size.x >= MENU_MARGIN do pos.x -= size.x
		if pos.y + size.y > room.y && pos.y - size.y >= MENU_MARGIN do pos.y -= size.y
	case:
		pos = {anchor_rect.x, anchor_rect.w + _POPOVER_GAP}
		above := anchor_rect.y - _POPOVER_GAP - size.y
		if pos.y + size.y > room.y && above >= MENU_MARGIN do pos.y = above
	}

	pos.x = clamp(pos.x, MENU_MARGIN, max(MENU_MARGIN, room.x - size.x))
	pos.y = clamp(pos.y, MENU_MARGIN, max(MENU_MARGIN, room.y - size.y))

	return pos
}

_end_popover :: proc(ok: bool) {
	if !ok do return

	box := _window.popover.box
	if _window.popover.is_focusing_first {
		if first := _find_first_clickable(box); first != nil do ui.focus(first)
	}

	if _has_focus_inside(box) {
		_window.popover_focus = box._key
	} else if _window.popover_focus == box._key {
		_window.popover_focus = 0
	}

	ui.pop_parent()
	resize(&_window._popovers, len(_window._popovers) - 1)
	_window.popover = {}
	if len(_window._popovers) > 0 do _window.popover = _window._popovers[len(_window._popovers) - 1]
}

// Closes the menu kit is building now, with the menus it opens from when it is a submenu, as picking an
// item in a submenu closes the whole menu. Focus goes back to the first menu's anchor if the menus had it.
_close_popover :: proc() {
	count := len(_window._popovers)
	if count == 0 do return

	first := count - 1
	for first > 0 && _window._popovers[first].kind == .Submenu do first -= 1
	root := _window._popovers[first]

	had_focus := false
	for entry in _window._popovers[first:] do had_focus ||= _window.popover_focus == entry.box._key

	_close_nested_popovers(root.is_open)
	root.is_open^ = false
	if had_focus && root.anchor != nil do ui.focus(root.anchor)
}

// Records which box's pop-up is open, so the app stores only the value.
_set_open_pop_up :: proc(box: ^ui.Box, is_open: bool) {
	if is_open {
		_window.open_pop_up = box._key
	} else if _window.open_pop_up == box._key {
		_window.open_pop_up = 0
	}
}
