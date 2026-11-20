package platform

import "base:intrinsics"
import "core:fmt"
import "core:path/filepath"
import "core:strings"
import NS "core:sys/darwin/Foundation"

// NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown, so one action takes both clicks.
_LEFT_AND_RIGHT_DOWN :: NS.UInteger(0x2 | 0x8)
_RIGHT_MOUSE_DOWN :: NS.UInteger(3)
// NSVariableStatusItemLength, so the item fits its icon.
_VARIABLE_LENGTH :: NS.Float(-1)
_DIMMED_OPACITY :: 0.35
_STATUS_PANEL_GAP_POINTS :: 6

Activation :: enum {
	Regular,
	// No Dock icon. The app runs after its last window closes, until it quits.
	Accessory,
}

@(objc_class = "NSStatusBar")
_NS_Status_Bar :: struct {
	using _: NS.Object,
}

@(objc_class = "NSStatusItem")
_NS_Status_Item :: struct {
	using _: NS.Object,
}

@(objc_class = "NSImage")
_NS_Image :: struct {
	using _: NS.Object,
}

// AppKit lets a borderless window take the keyboard only when its class says it can.
@(objc_class = "ThorKeyPanel", objc_superclass = NS.Panel, objc_implement)
_Key_Panel :: struct {
	using _: NS.Panel,
}

@(objc_type = _Key_Panel, objc_implement, objc_name = "canBecomeKeyWindow")
_Key_Panel_canBecomeKeyWindow :: proc "c" (self: ^_Key_Panel) -> NS.BOOL {
	return true
}

_Status_Item :: struct {
	id:         string,
	owner:      ^Native_Window,
	item:       ^_NS_Status_Item,
	button:     ^NS.Object,
	icon_path:  string,
	menu:       ^NS.Menu,
	items:      [dynamic]Menu_Item,
	is_dimmed:  bool,
	is_built:   bool,
	is_clicked: bool,
}

_status_items: [dynamic]^_Status_Item

// Keeps the item in the menu bar for this frame. True on the frame after a left click on it.
set_status_item :: proc(
	owner: ^Native_Window,
	id, icon_path, label: string,
	items: []Menu_Item,
	is_dimmed: bool,
) -> bool {
	if _headless.is_on || _state.app == nil do return false

	status := _find_status_item(id)
	if status == nil do status = _make_status_item(owner, id, icon_path, label)
	status.is_built = true

	if !_are_menu_items_equal(items, status.items[:]) do _set_status_menu(status, items)
	if is_dimmed != status.is_dimmed {
		status.is_dimmed = is_dimmed
		objc_send(
			nil,
			status.button,
			"setAlphaValue:",
			NS.Float(_DIMMED_OPACITY if is_dimmed else 1),
		)
	}

	is_clicked := status.is_clicked
	status.is_clicked = false

	return is_clicked
}

// Takes the items that owner's frame stopped building out of the menu bar.
remove_unbuilt_status_items :: proc(owner: ^Native_Window) {
	#reverse for status, index in _status_items {
		if status.owner != owner do continue
		if status.is_built {
			status.is_built = false
			continue
		}

		objc_send(
			nil,
			objc_send(^_NS_Status_Bar, _NS_Status_Bar, "systemStatusBar"),
			"removeStatusItem:",
			status.item,
		)
		objc_send(nil, status.item, "release")
		for item in status.items do _delete_menu_item(item)
		delete(status.items)
		delete(status.id, _state.allocator)
		free(status, _state.allocator)
		unordered_remove(&_status_items, index)
	}
}

_find_status_item :: proc(id: string) -> ^_Status_Item {
	for status in _status_items {
		if status.id == id do return status
	}

	return nil
}

_make_status_item :: proc(owner: ^Native_Window, id, icon_path, label: string) -> ^_Status_Item {
	status := new(_Status_Item, _state.allocator)
	status.id = strings.clone(id, _state.allocator)
	status.owner = owner
	status.items.allocator = _state.allocator
	_status_items.allocator = _state.allocator
	append(&_status_items, status)

	bar := objc_send(^_NS_Status_Bar, _NS_Status_Bar, "systemStatusBar")
	status.item = objc_send(^_NS_Status_Item, bar, "statusItemWithLength:", _VARIABLE_LENGTH)
	// The run loop drains its autorelease pool each pass, so the item needs its own hold.
	objc_send(nil, status.item, "retain")
	status.button = objc_send(^NS.Object, status.item, "button")

	ns_path := NS.String.alloc()->initWithOdinString(icon_path)
	defer ns_path->release()
	image := objc_send(
		^_NS_Image,
		objc_send(^_NS_Image, _NS_Image, "alloc"),
		"initWithContentsOfFile:",
		ns_path,
	)
	// AppKit's own rule: a name that ends in Template follows the menu bar's light or dark look.
	is_template := strings.has_suffix(filepath.stem(icon_path), "Template")
	objc_send(nil, image, "setTemplate:", NS.BOOL(is_template))
	objc_send(nil, status.button, "setImage:", image)
	objc_send(
		nil,
		status.button,
		"setAccessibilityLabel:",
		NS.String.alloc()->initWithOdinString(label),
	)

	objc_send(nil, status.button, "setTarget:", _state.target)
	objc_send(nil, status.button, "setAction:", intrinsics.objc_find_selector("statusClicked:"))
	objc_send(nil, status.button, "sendActionOn:", _LEFT_AND_RIGHT_DOWN)

	return status
}

_set_status_menu :: proc(status: ^_Status_Item, items: []Menu_Item) {
	for item in status.items do _delete_menu_item(item)
	clear(&status.items)
	for item in items do append(&status.items, _clone_menu_item(item))

	if len(items) == 0 {
		status.menu = nil
		return
	}

	status.menu = NS.Menu.alloc()->initWithTitle(NS.String.alloc()->initWithOdinString(""))
	for item in items do NS.Menu_addItem(status.menu, _to_menu_view(item))
	NS.Menu_addItem(status.menu, NS.MenuItem_separatorItem())

	about_title := fmt.tprintf("About %s", _state.app_name)
	about := _add_item(status.menu, about_title, intrinsics.objc_find_selector("statusAbout:"), "")
	NS.MenuItem_setTarget(about, _state.target)
	quit := _add_item(
		status.menu,
		fmt.tprintf("Quit %s", _state.app_name),
		intrinsics.objc_find_selector("menuQuit:"),
		"q",
	)
	NS.MenuItem_setTarget(quit, _state.target)
}

_find_status_by_button :: proc(button: NS.id) -> ^_Status_Item {
	for status in _status_items {
		if rawptr(status.button) == rawptr(button) do return status
	}

	return nil
}

_find_shown_status_panel :: proc() -> ^Native_Window {
	for window in _state.windows {
		if window.kind == .Status_Panel && !window.is_closed && !window.is_hidden do return window
	}

	return nil
}

_make_status_panel :: proc(content_rect: NS.Rect, ns_title: ^NS.String) -> ^NS.Window {
	panel := objc_send(^NS.Window, _Key_Panel, "alloc")
	// Borderless is a zero style mask. The app draws the panel's edge and corners.
	ns_window := panel->initWithContentRect(content_rect, {.NonactivatingPanel}, .Buffered, false)
	ns_window->setTitle(ns_title)
	objc_send(nil, ns_window, "setHasShadow:", NS.BOOL(false))
	objc_send(nil, ns_window, "setFloatingPanel:", NS.BOOL(true))
	objc_send(nil, ns_window, "setHidesOnDeactivate:", NS.BOOL(false))
	objc_send(nil, ns_window, "setBecomesKeyOnlyIfNeeded:", NS.BOOL(false))
	objc_send(nil, ns_window, "setCollectionBehavior:", PANEL_BEHAVIOR)

	return ns_window
}

// The panel's right edge goes under the right edge of the first status item. With no item, under the menu bar at the right.
_place_status_panel :: proc(window: ^Native_Window) {
	screen := NS.Screen.mainScreen()
	right := screen->frame().origin.x + screen->frame().size.width
	top := screen->visibleFrame().origin.y + screen->visibleFrame().size.height

	if len(_status_items) > 0 {
		button_window := objc_send(^NS.Window, _status_items[0].button, "window")
		bounds := objc_send(NS.Rect, _status_items[0].button, "bounds")
		button := objc_send(NS.Rect, button_window, "convertRectToScreen:", bounds)
		right = button.origin.x + button.size.width
		top = button.origin.y
	}

	frame := window.ns_window->frame()
	top_left := NS.Point{right - frame.size.width, top - _STATUS_PANEL_GAP_POINTS}
	objc_send(nil, window.ns_window, "setFrameTopLeftPoint:", top_left)
}

// NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged.
_MOUSE_MOVED_MASK :: NS.UInteger(1 << 5 | 1 << 6)

_mouse_monitor: rawptr

// While is_through holds, clicks pass to the window below and the panel reads the pointer from a global monitor.
set_mouse_through :: proc(window: ^Native_Window, is_through: bool) {
	if window.is_mouse_through == is_through do return

	window.is_mouse_through = is_through
	if _headless.is_on do return

	objc_send(nil, window.ns_window, "setIgnoresMouseEvents:", NS.BOOL(is_through))
	if _mouse_monitor != nil do return

	handler := NS.Block_createGlobalWithParam(nil, _take_outside_mouse_move, _state.allocator)
	_mouse_monitor = objc_send(
		rawptr,
		NS.Event,
		"addGlobalMonitorForEventsMatchingMask:handler:",
		_MOUSE_MOVED_MASK,
		handler,
	)
}

// A window that ignores the mouse gets no moves, so it reads them as they go to the app below.
_take_outside_mouse_move :: proc "c" (user_data: rawptr, event: ^NS.Event) {
	context = _state.odin_context

	for window in _state.windows {
		if !window.is_mouse_through || window.is_hidden || window.is_closed do continue

		append(&window.events, Mouse_Move{_read_pos(event, window)})
		_request_frame_of(window)
	}
}
