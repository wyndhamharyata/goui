package kit

import "../platform"
import "../ui"

_TREE_INDENT :: 16
TREE_ROW_HEIGHT :: 28
_TREE_CHEVRON_SIZE :: 14

// A sidebar icon's size, and the width its box takes, so labels line up whatever each symbol's width.
_NAV_ICON_SIZE :: 15
_NAV_ICON_WIDTH :: 18

_Row_Kind :: enum {
	List,
	Nav,
	Tree,
}

// Sets selected^ to id on a click or when the arrow keys focus it. Children go inside the if.
// selected^ stores the id string, so the id must outlive the frame, such as one from app data.
@(deferred_none = ui.pop_parent)
list_row :: proc(id: string, selected: ^string, label: string, is_label_hidden := false, style: ui.Style = {}) -> bool {
	return _build_row(id, selected, label, is_label_hidden, .List, 0, nil, style)
}

// Sets selected^ on click only; arrow keys move focus without changing it. icon is an SF Symbol before
// the label, in icon_color, or the label's color when zero. tone tints the current row: Base in gray.
@(deferred_none = ui.pop_parent)
nav_row :: proc(
	id: string,
	selected: ^string,
	label: string,
	icon := "",
	tone := Tone.Base,
	icon_color: [4]f32 = {},
	is_label_hidden := false,
	style: ui.Style = {},
) -> bool {
	return _build_row(id, selected, label, is_label_hidden, .Nav, 0, nil, style, icon, tone, icon_color)
}

// Selects as list_row does. The chevron, Right and Left set is_expanded^. icon is an SF Symbol, as on nav_row.
// The app flattens open rows into a kit.list, so kit builds only the rows on screen.
@(deferred_none = ui.pop_parent)
tree_row :: proc(
	id: string,
	selected: ^string,
	label: string,
	depth: int,
	is_expanded: ^bool,
	is_label_hidden := false,
	style: ui.Style = {},
	icon := "",
	icon_color: [4]f32 = {},
) -> bool {
	return _build_row(id, selected, label, is_label_hidden, .Tree, depth, is_expanded, style, icon, icon_color = icon_color)
}

// A row with no children: the same look and indent as a tree_row, without its chevron.
@(deferred_none = ui.pop_parent)
tree_leaf :: proc(
	id: string,
	selected: ^string,
	label: string,
	depth: int,
	is_label_hidden := false,
	style: ui.Style = {},
	icon := "",
	icon_color: [4]f32 = {},
) -> bool {
	return _build_row(id, selected, label, is_label_hidden, .Tree, depth, nil, style, icon, icon_color = icon_color)
}

// The row's look before the app's style is merged over it.
_to_row_style :: proc(kind: _Row_Kind, depth: int) -> ui.Style {
	style := ui.Style {
		width         = ui.fill(),
		height        = ui.points(34),
		axis          = .X,
		align         = .Center,
		gap           = 12,
		padding       = {12, 0, 12, 0},
		corner_radius = shape.radius_field - _FIELD_INSET_RADIUS,
		hover_bg      = with_opacity(colors.base_content, HOVER_OPACITY),
		press_bg      = with_opacity(colors.base_content, SELECTED_OPACITY),
		pointer       = .Click,
	}
	switch kind {
	case .List:
	case .Nav:
		style.height = ui.points(32)
		style.press_bg = with_opacity(colors.base_content, SELECTED_OPACITY)
	case .Tree:
		style.height = ui.points(TREE_ROW_HEIGHT)
		style.gap = 4
		style.padding = {6 + f32(depth) * _TREE_INDENT, 0, 12, 0}
	}

	return style
}

_build_row :: proc(
	id: string,
	selected: ^string,
	label: string,
	is_label_hidden: bool,
	kind: _Row_Kind,
	depth: int,
	is_expanded: ^bool,
	style: ui.Style,
	icon := "",
	tone := Tone.Base,
	icon_color: [4]f32 = {},
) -> bool {
	is_on := selected^ == id
	row := ui.box(id, ui.merge(_to_row_style(kind, depth), style))
	row.role, row.label = .Row, label
	signal := ui.signal(row)

	// A list's selection follows focus; a sidebar's follows only a click.
	is_selecting := signal.is_activated || (signal.is_focused && kind != .Nav)
	if is_selecting && !is_on {
		selected^ = id
		is_on = true
		ui.request_frame()
	}

	_set_row_on_style(row, kind, is_on, tone)

	ui.push_parent(row)
	if kind == .Tree do _build_tree_chevron(row, signal, is_expanded)

	label_look := _to_row_label_look(kind, is_on)
	if icon != "" {
		color := icon_color if icon_color != {} else label_look.text_color
		icon_box(icon, _NAV_ICON_SIZE, color, {width = ui.points(_NAV_ICON_WIDTH)})
	}
	if !is_label_hidden do ui.box("", label_look, label)

	return true
}

// A row that is on takes a tint that stays under the pointer; a sidebar's Base tint is a quieter gray.
_set_row_on_style :: proc(row: ^ui.Box, kind: _Row_Kind, is_on: bool, tone: Tone) {
	row.is_on = is_on
	if !is_on do return

	row.style.bg = with_opacity(colors.primary, SOFT_OPACITY)
	if kind == .Nav {
		color, _ := tone_colors(tone)
		row.style.bg = with_opacity(color, SOFT_OPACITY)
		if tone == .Base do row.style.bg = with_opacity(colors.base_content, SELECTED_OPACITY)
	}
	row.style.hover_bg = row.style.bg
	row.style.press_bg = row.style.bg
}

// A sidebar's label is quieter until the row is current.
_to_row_label_look :: proc(kind: _Row_Kind, is_on: bool) -> ui.Style {
	look := ui.Style {
		width      = ui.fill(),
		text_color = colors.base_content,
		text_fit   = .Truncate,
	}
	if kind == .Nav {
		look.font_weight = .Medium
		if !is_on do look.text_color = with_opacity(colors.base_content, 0.7)
	}

	return look
}

_build_tree_chevron :: proc(row: ^ui.Box, signal: ui.Signal, is_expanded: ^bool) {
	// A leaf row has no chevron, only the space one takes.
	if is_expanded == nil {
		ui.box("", {width = ui.points(_TREE_CHEVRON_SIZE)})
		return
	}

	if signal.is_focused && row.forced == .None {
		key := platform.Key.Left if is_expanded^ else .Right
		if ui.is_key_pressed(key) && !ui.is_key_taken(key) {
			is_expanded^ = !is_expanded^
			ui._state._taken_keys += {int(key)}
			ui.request_frame()
		}
	}

	row.value = "open" if is_expanded^ else "closed"
	look := ui.Style {
		width   = ui.points(_TREE_CHEVRON_SIZE),
		height  = ui.points(_TREE_CHEVRON_SIZE),
		pointer = .Click,
	}
	symbol := "chevron.down" if is_expanded^ else "chevron.right"
	chevron := _icon_box("disclosure", symbol, 9, with_opacity(colors.base_content, 0.7), look)
	if ui.signal(chevron).is_activated {
		is_expanded^ = !is_expanded^
		ui.request_frame()
	}
}
