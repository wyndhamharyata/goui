package platform

import "base:intrinsics"
import "core:strings"
import NS "core:sys/darwin/Foundation"

// An item the app puts in a menu. key and modifiers are its shortcut; Key.None has none.
Menu_Item :: struct {
	id, label:  string,
	key:        Key,
	modifiers:  Modifiers,
	is_checked: bool,
	// A submenu. An item with children takes no pick of its own.
	children:   []Menu_Item,
}

// The app menu, and the items the app put in it, so a frame with the same items changes nothing.
_app_menu: struct {
	menu:  ^NS.Menu,
	items: [dynamic]Menu_Item,
	views: [dynamic]^NS.MenuItem,
}

// Puts items at the top of the app menu, over a separator, in place of the last ones when they differ.
_set_app_menu_items :: proc(items: []Menu_Item) {
	if _app_menu.menu == nil || _are_menu_items_equal(items, _app_menu.items[:]) do return

	for view in _app_menu.views do objc_send(nil, _app_menu.menu, "removeItem:", view)
	for item in _app_menu.items do _delete_menu_item(item)
	clear(&_app_menu.views)
	clear(&_app_menu.items)
	_app_menu.items.allocator = _state.allocator
	_app_menu.views.allocator = _state.allocator

	for item, index in items {
		view := _to_menu_view(item)
		NS.Menu_insertItem(_app_menu.menu, view, NS.Integer(index))
		append(&_app_menu.views, view)
		append(&_app_menu.items, _clone_menu_item(item))
	}

	if len(items) == 0 do return

	separator := NS.MenuItem_separatorItem()
	NS.Menu_insertItem(_app_menu.menu, separator, NS.Integer(len(items)))
	append(&_app_menu.views, separator)
}

_are_menu_items_equal :: proc(first, second: []Menu_Item) -> bool {
	if len(first) != len(second) do return false

	for item, index in first {
		other := second[index]
		is_same_row :=
			item.id == other.id && item.label == other.label && item.is_checked == other.is_checked
		is_same_key := item.key == other.key && item.modifiers == other.modifiers
		if !is_same_row || !is_same_key do return false
		if !_are_menu_items_equal(item.children, other.children) do return false
	}

	return true
}

_clone_menu_item :: proc(item: Menu_Item) -> Menu_Item {
	children := make([]Menu_Item, len(item.children), _state.allocator)
	for child, index in item.children do children[index] = _clone_menu_item(child)

	clone := item
	clone.id = strings.clone(item.id, _state.allocator)
	clone.label = strings.clone(item.label, _state.allocator)
	clone.children = children

	return clone
}

_delete_menu_item :: proc(item: Menu_Item) {
	for child in item.children do _delete_menu_item(child)

	delete(item.children, _state.allocator)
	delete(item.id, _state.allocator)
	delete(item.label, _state.allocator)
}

// The native item for item. It sends menuPick:, which reads the item's id from its representedObject.
_to_menu_view :: proc(item: Menu_Item) -> ^NS.MenuItem {
	title := NS.String.alloc()->initWithOdinString(item.label)

	if len(item.children) > 0 {
		view := NS.MenuItem.alloc()->initWithTitle(
			title,
			nil,
			NS.String.alloc()->initWithOdinString(""),
		)
		submenu := NS.Menu.alloc()->initWithTitle(title)
		for child in item.children do NS.Menu_addItem(submenu, _to_menu_view(child))
		NS.MenuItem_setSubmenu(view, submenu)

		return view
	}

	key := ""
	if item.key != .None do key = to_key_text(item.key, false)

	key_name := NS.String.alloc()->initWithOdinString(key)
	view := NS.MenuItem.alloc()->initWithTitle(
		title,
		intrinsics.objc_find_selector("menuPick:"),
		key_name,
	)
	NS.MenuItem_setTarget(view, _state.target)
	objc_send(nil, view, "setState:", NS.Integer(1 if item.is_checked else 0))
	objc_send(nil, view, "setRepresentedObject:", NS.String.alloc()->initWithOdinString(item.id))

	mask: NS.UInteger
	if .Command in item.modifiers do mask |= _COMMAND_MASK
	if .Option in item.modifiers do mask |= _OPTION_MASK
	if .Control in item.modifiers do mask |= _CONTROL_MASK
	if .Shift in item.modifiers do mask |= _SHIFT_MASK
	objc_send(nil, view, "setKeyEquivalentModifierMask:", mask)

	return view
}
