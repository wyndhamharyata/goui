package kit

import "../ui"

// Gives box a button's behavior: a click, a tap, or Return or Space is its action. A disabled box ignores them.
as_button :: proc(box: ^ui.Box, label: string, is_disabled := false) -> ui.Signal {
	box.role, box.label = .Button, label
	if is_disabled {
		box.style.pointer = .Passive
		if box.style.cursor == .Auto do box.style.cursor = .Not_Allowed
		return {box = box}
	}
	box.style.pointer = .Click

	return ui.signal(box)
}

// Gives box a switch's behavior, or a checkbox's with role .Checkbox: its action flips is_on^ and sets is_changed.
as_toggle :: proc(box: ^ui.Box, is_on: ^bool, label: string, role := ui.Role.Toggle) -> ui.Signal {
	box.style.pointer = .Click
	box.role, box.label = role, label
	signal := ui.signal(box)
	if signal.is_activated {
		is_on^ = !is_on^
		signal.is_changed = true
		// Boxes built before this one already read the old value.
		ui.request_frame()
	}
	box.is_on = is_on^

	return signal
}

// Gives box a radio's behavior: its action, or the arrow keys reaching it in an .Arrow_Keys parent, sets selected^ to value.
as_choice :: proc(
	box: ^ui.Box,
	selected: ^$T,
	value: T,
	label: string,
	role := ui.Role.Radio,
	is_disabled := false,
) -> ui.Signal {
	box.role, box.label = role, label
	signal := ui.Signal {
		box = box,
	}
	if is_disabled {
		box.style.pointer = .Passive
		if box.style.cursor == .Auto do box.style.cursor = .Not_Allowed
	} else {
		box.style.pointer = .Click
		signal = ui.signal(box)
		if (signal.is_activated || _is_focused_by_arrow(signal)) && selected^ != value {
			selected^ = value
			signal.is_changed = true
			ui.request_frame()
		}
	}
	box.is_on = selected^ == value
	if box.is_on do _enter_group_at(box)

	return signal
}

_DRAG_PREVIEW_OFFSET :: [2]f32{12, 8}

// A floating box at the pointer while the app drags. The app fills it inside the if.
@(deferred_none = ui.pop_parent)
drag_preview :: proc(id: string, is_dragging: bool, style: ui.Style = {}) -> bool {
	if !is_dragging do return false

	base := ui.Style {
		pos           = ui.pointer_pos() + _DRAG_PREVIEW_OFFSET,
		axis          = .X,
		align         = .Center,
		gap           = 7,
		padding       = {10, 0, 12, 0},
		corner_radius = 8,
		border_width  = 1,
		border_color  = with_opacity(colors.primary, 0.6),
		bg            = colors.base_200,
		flags         = {.Floating},
	}
	ui.push_parent(ui.box(id, ui.merge(base, style)))
	ui.request_frame()

	return true
}
