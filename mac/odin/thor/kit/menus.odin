package kit

import "../platform"
import "../ui"
import "core:fmt"

MENU_ITEM_HEIGHT :: 26

MENU_MARGIN :: 8

// tone colors the label, like .Error for Delete. is_highlighted fills the row as focus would;
// every item reserves the check column, and is_checked draws the check and tells VoiceOver the item is on.
menu_item :: proc(
	id, label: string,
	hint := "",
	tone := Tone.Base,
	is_highlighted := false,
	is_checked := false,
	is_disabled := false,
) -> ui.Signal {
	item := ui.box(id, _to_menu_item_style(is_highlighted))
	if is_disabled do _set_menu_item_disabled(item)
	item.role, item.label = .Menu_Item, label
	item.is_on = is_checked
	signal := ui.signal(item)

	// A focused item fills with primary, as in a macOS menu.
	if signal.is_focused do item.style.bg = colors.primary
	if signal.is_hovered do _close_submenus_in(_window.popover.box)
	if signal.is_activated do _close_popover()

	label_color, hint_color := _to_menu_item_colors(tone, is_highlighted, is_disabled, signal, item._hot_fraction)
	if ui.scope(item) {
		_build_menu_item_body(label, hint, is_checked, label_color, hint_color)
	}

	return signal
}

_to_menu_item_style :: proc(is_highlighted: bool) -> ui.Style {
	return {
		width = ui.fill(),
		height = ui.points(MENU_ITEM_HEIGHT),
		axis = .X,
		align = .Center,
		padding = {9, 0, 9, 0},
		corner_radius = shape.radius_field - _FIELD_INSET_RADIUS,
		bg = colors.primary if is_highlighted else {},
		hover_bg = colors.primary,
		press_bg = _to_darker(colors.primary, _FILL_HOVER_DARKEN),
		pointer = .Click,
		flags = {.No_Focus_Ring},
	}
}

// A disabled item shows the pointer and the keyboard that it takes no action.
_set_menu_item_disabled :: proc(item: ^ui.Box) {
	item.style.hover_bg, item.style.press_bg = {}, {}
	item.style.flags = {}
	item.style.cursor = .Not_Allowed
}

// The label's color in its tone, and the hint's, fainter unless the row is filled.
_to_menu_item_colors :: proc(tone: Tone, is_highlighted, is_disabled: bool, signal: ui.Signal, hot_fraction: f32) -> (label_color, hint_color: [4]f32) {
	label_color, _ = tone_colors(tone)
	if is_disabled do label_color = with_opacity(colors.base_content, 0.35)

	is_filled := !is_disabled && (is_highlighted || signal.is_focused || hot_fraction > 0.5)
	if is_filled do label_color = colors.primary_content

	hint_color = label_color
	if !is_filled do hint_color = with_opacity(colors.base_content, 0.5)

	return
}

// The check column, then the label, then the hint at the right of the row if there is one.
_build_menu_item_body :: proc(label, hint: string, is_checked: bool, label_color, hint_color: [4]f32) {
	// Every item reserves the check column, so its label lines up with a checked item's.
	if is_checked {
		icon_box("checkmark", 11, label_color)
	} else {
		ui.box("", {width = ui.points(11), height = ui.points(11)})
	}
	ui.box(
		"",
		{
			width = ui.fill(),
			text_color = label_color,
			font_size = 13,
			text_fit = .Truncate,
		},
		label,
	)

	if hint == "" do return
	ui.box(
		"",
		{
			text_color = hint_color,
			font_size = 12,
		},
		hint,
	)
}

_Submenu :: struct {
	is_open: bool,
	// The menu it sits in, by key, so opening it closes the others there.
	menu:    u64,
}

// A menu item that opens a menu beside it on hover, a click, Return or Right; Left or Escape closes only
// it. It works in any menu, a submenu too, to any depth, and kit keeps whether it is open. Picking an item
// in it closes the whole menu. Build its items inside the if.
@(deferred_out = _end_popover)
submenu :: proc(id, label: string, width := ui.Length{}) -> bool {
	menu := _window.popover.box
	if menu == nil {
		ui._warn(ui.current_parent(), "kit.submenu \"%s\" is not in a menu.", id)
		return false
	}

	item := ui.box(id, _to_menu_item_style(false))
	item.role, item.label = .Menu_Item, label
	state := _to_submenu(item._key, menu._key)
	signal := ui.signal(item)
	menu_id := fmt.tprintf("%s_menu", id)
	_apply_submenu_input(state, item, signal, menu_id)

	// The item stays filled while its menu is open, as in macOS.
	is_highlighted := state.is_open || signal.is_focused
	if is_highlighted do item.style.bg = colors.primary
	label_color, _ := _to_menu_item_colors(.Base, is_highlighted, false, signal, item._hot_fraction)

	if ui.scope(item) {
		_build_menu_item_body(label, "", false, label_color, label_color)
		icon_box("chevron.right", 10, label_color)
	}

	return _begin_popover(menu_id, &state.is_open, item, width, .Submenu)
}

// The state of the submenu whose item has this key, made the first time it is built.
_to_submenu :: proc(key, menu: u64) -> ^_Submenu {
	state := _window._submenus[key] or_else nil
	if state == nil {
		state = new(_Submenu, _heap)
		_window._submenus[key] = state
	}
	state.menu = menu

	return state
}

// Hover, a click, Return or Right opens the submenu; Left closes it while its items have focus.
_apply_submenu_input :: proc(state: ^_Submenu, item: ^ui.Box, signal: ui.Signal, menu_id: string) {
	is_right := signal.is_focused && _take_key(.Right)
	if signal.is_hovered || signal.is_activated || is_right do _open_submenu(state)

	last := ui.find_box(menu_id, ui._state._overlay_root)
	is_focus_in := state.is_open && last != nil && _window.popover_focus == last._key
	if is_focus_in && _take_key(.Left) {
		state.is_open = false
		ui.focus(item)
		ui.request_frame()
	}
}

// True when key was pressed this frame and nothing used it; it is used now.
_take_key :: proc(key: platform.Key) -> bool {
	if !ui.is_key_pressed(key) || ui.is_key_taken(key) do return false

	ui._state._taken_keys += {int(key)}

	return true
}

// Opens state's submenu and closes the others in its menu, as a menu shows one submenu at a time.
_open_submenu :: proc(state: ^_Submenu) {
	if state.is_open do return

	_close_submenus_in_key(state.menu)
	state.is_open = true
	ui.request_frame()
}

// Closes the submenus open in menu; the ones they opened close with them.
_close_submenus_in :: proc(menu: ^ui.Box) {
	if menu != nil do _close_submenus_in_key(menu._key)
}

_close_submenus_in_key :: proc(menu: u64) {
	for _, other in _window._submenus {
		if other.menu != menu || !other.is_open do continue

		other.is_open = false
		ui.request_frame()
	}
}
