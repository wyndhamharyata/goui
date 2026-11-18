package kit

import "../ui"
import "core:math"

_DIALOG_PADDING :: 20

_DIALOG_WIDTH :: 400

_Dialog :: struct {
	// The box that had keyboard focus when the dialog opened, and gets it back when it closes.
	return_focus: u64,
	panel:        ^ui.Box,
	is_open:        ^bool,
	is_new:         bool,
	is_dismissable: bool,
}

// Escape sets is_open^ to false unless is_dismissable is false, when only the app closes it, as when a
// step must be done; a click on the dimmed page never does.
// shortcut: kit saves one dialog's focus to give back, so add a stack for dialogs over dialogs.
@(deferred_out = _end_dialog)
dialog :: proc(id: string, is_open: ^bool, is_dismissable := true) -> bool {
	return _begin_dialog(id, is_open, _DIALOG_WIDTH, _DIALOG_PADDING, 12, -1, is_dismissable)
}

// top is in points from the window's top. A negative top puts the panel in the middle.
_begin_dialog :: proc(id: string, is_open: ^bool, width, padding, gap, top: f32, is_dismissable := true) -> bool {
	last := ui.find_box(id, ui._state._overlay_root)
	if !is_open^ {
		_return_dialog_focus(last)
		return false
	}
	if last == nil do _window.dialog.return_focus = ui._state._focused_key

	backdrop := _build_dialog_backdrop(id)
	panel := _build_dialog_panel(backdrop, id, width, padding, gap, top)

	_window.dialog.panel = panel
	_window.dialog.is_open = is_open
	_window.dialog.is_new = last == nil
	_window.dialog.is_dismissable = is_dismissable

	return true
}

// The dimmed page behind the panel.
_build_dialog_backdrop :: proc(id: string) -> ^ui.Box {
	window := ui.window_size()
	look := ui.Style {
		width   = ui.points(window.x),
		height  = ui.points(window.y),
		bg      = colors.shadow,
		pointer = .Hover,
		flags   = {.Floating, .Modal, .Fade_In_Out},
	}
	ui.push_parent(ui._state._overlay_root)
	backdrop := ui.box(id, look)
	ui.pop_parent()

	return backdrop
}

_build_dialog_panel :: proc(backdrop: ^ui.Box, id: string, width, padding, gap, top: f32) -> ^ui.Box {
	last_panel := ui.find_box("panel", backdrop)
	size := last_panel.size if last_panel != nil else {}
	window := ui.window_size()
	pos := [2]f32{math.round((window.x - size.x) / 2), math.round(max(0, window.y - size.y) / 2)}
	if top >= 0 do pos.y = top

	ui.push_parent(backdrop)
	look := ui.Style {
		width         = ui.points(width),
		axis          = .Y,
		gap           = gap,
		padding       = padding,
		corner_radius = shape.radius_box,
		bg            = colors.popover,
		shadows       = {shadows.dialog},
		border_width  = shape.border,
		border_color  = colors.line,
		pos           = pos,
		// Hidden until the first layout, so it never flashes in the wrong place.
		fade  = 0 if size.y > 0 else 1,
		flags = {.Floating},
	}
	panel := ui.box("panel", look)
	panel.role, panel.label = .Dialog, id
	ui.pop_parent()
	ui.push_parent(panel)
	if size.y == 0 do ui.request_frame()

	return panel
}

// The dialog closed this frame, so focus goes back to where it was.
_return_dialog_focus :: proc(last: ^ui.Box) {
	if last == nil || _window.dialog.return_focus == 0 do return

	if returned := ui._find_box_with_key(_window.dialog.return_focus); returned != nil do ui.focus(returned)
	_window.dialog.return_focus = 0
}

_end_dialog :: proc(ok: bool) {
	if !ok do return

	if _window.dialog.is_new {
		if first := _find_first_clickable(_window.dialog.panel); first != nil do ui.focus(first)
	}
	// An Escape that already closed a popover in the dialog leaves the dialog open.
	is_escaped := ui.is_key_pressed(.Escape) && _window.escape_frame != ui._state._frame_index
	if is_escaped && _window.dialog.is_dismissable {
		_window.dialog.is_open^ = false
		ui.request_frame()
	}
	ui.pop_parent()
}
