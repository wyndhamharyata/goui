package platform

import "base:intrinsics"
import "core:fmt"
import "core:strings"
import NS "core:sys/darwin/Foundation"

// NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown, so one action covers both clicks.
_LEFT_AND_RIGHT_DOWN :: NS.UInteger(0x2 | 0x8)

// NSEventTypeRightMouseDown.
_RIGHT_MOUSE_DOWN :: NS.UInteger(3)

_DIM_OPACITY :: 0.35

@(objc_class = "NSStatusBar")
_NS_Status_Bar :: struct {
	using _: NS.Object,
}

@(objc_class = "NSStatusItem")
_NS_Status_Item :: struct {
	using _: NS.Object,
}

@(objc_class = "NSStatusBarButton")
_NS_Status_Button :: struct {
	using _: NS.Object,
}

@(objc_class = "NSImage")
_NS_Image :: struct {
	using _: NS.Object,
}

_status: struct {
	app_name:   string,
	item:       ^_NS_Status_Item,
	button:     ^_NS_Status_Button,
	menu:       ^NS.Menu,
	// The items the app last asked for, so a pick's tag maps back to its id.
	items:      [dynamic]Menu_Item,
	views:      [dynamic]^NS.MenuItem,
	// Every pickable id, in the order the views carry as their tag.
	picks:      [dynamic]string,
	is_clicked: bool,
}

// Makes the app's menu bar item. app_name labels its Quit item, and icon_path names a PNG.
// The item is for an app that runs from the menu bar, so with no AppKit app yet this starts one
// as an accessory app, which shows no Dock icon.
make_status_item :: proc(app_name: string, icon_path: string) {
	if _headless.is_on do return

	if _state.app == nil do _start_app(true)
	_status.app_name = strings.clone(app_name, _state.allocator)

	bar := objc_send(^_NS_Status_Bar, _NS_Status_Bar, "systemStatusBar")
	// -1 is NSVariableStatusItemLength, so the item fits its icon.
	_status.item = objc_send(^_NS_Status_Item, bar, "statusItemWithLength:", NS.Float(-1))
	_status.button = objc_send(^_NS_Status_Button, _status.item, "button")

	ns_path := NS.String.alloc()->initWithOdinString(icon_path)
	defer ns_path->release()
	image := objc_send(
		^_NS_Image,
		objc_send(^_NS_Image, _NS_Image, "alloc"),
		"initWithContentsOfFile:",
		ns_path,
	)
	objc_send(nil, _status.button, "setImage:", image)

	// The app's run loop drains its autorelease pool each pass, so it holds the item itself.
	objc_send(nil, _status.item, "retain")

	objc_send(nil, _status.button, "setTarget:", _state.target)
	objc_send(nil, _status.button, "setAction:", intrinsics.objc_find_selector("statusClicked:"))
	objc_send(nil, _status.button, "sendActionOn:", _LEFT_AND_RIGHT_DOWN)
}

// Puts these items in the item's menu, over a separator and Quit. Call it each frame with their
// states. A pick arrives on the window with the keyboard, or the first open window, as
// ui.is_menu_picked(item.id).
set_status_menu :: proc(items: []Menu_Item) {
	if _headless.is_on || _status.item == nil do return
	if _menu_items_equal(items, _status.items[:]) do return

	for item in _status.items do free_menu_item(item, _state.allocator)
	clear(&_status.views)
	clear(&_status.items)
	clear(&_status.picks)

	_status.items.allocator = _state.allocator
	_status.views.allocator = _state.allocator
	_status.picks.allocator = _state.allocator
	for item in items do append(&_status.items, to_menu_item(item, _state.allocator))

	// The menu is popped up on a right click, so a left click still reaches the button's action.
	_status.menu = _make_status_menu()
}

_make_status_menu :: proc() -> ^NS.Menu {
	title := NS.String.alloc()->initWithOdinString("")
	menu := NS.Menu.alloc()->initWithTitle(title)

	for &item in _status.items do _add_status_item(menu, &item)

	NS.Menu_addItem(menu, NS.MenuItem_separatorItem())
	quit := _add_item(
		menu,
		fmt.tprintf("Quit %s", _status.app_name),
		intrinsics.objc_find_selector("menuQuit:"),
		"q",
	)
	NS.MenuItem_setTarget(quit, _state.target)

	return menu
}

_add_status_item :: proc(menu: ^NS.Menu, item: ^Menu_Item) {
	title := NS.String.alloc()->initWithOdinString(item.label)

	if len(item.children) > 0 {
		view := NS.MenuItem.alloc()->initWithTitle(
			title,
			nil,
			NS.String.alloc()->initWithOdinString(""),
		)
		submenu := NS.Menu.alloc()->initWithTitle(title)
		for &child in item.children do _add_status_item(submenu, &child)
		NS.MenuItem_setSubmenu(view, submenu)
		NS.Menu_addItem(menu, view)

		return
	}

	view := NS.MenuItem.alloc()->initWithTitle(
		title,
		intrinsics.objc_find_selector("statusPick:"),
		NS.String.alloc()->initWithOdinString(""),
	)
	NS.MenuItem_setTarget(view, _state.target)
	objc_send(nil, view, "setTag:", NS.Integer(len(_status.picks)))
	if item.is_checked do objc_send(nil, view, "setState:", NS.Integer(1))
	NS.Menu_addItem(menu, view)

	append(&_status.picks, strings.clone(item.id, _state.allocator))
}

// The item's icon, dimmed as the app draws its own off state.
set_status_item_dimmed :: proc(is_dimmed: bool) {
	if _headless.is_on || _status.button == nil do return

	objc_send(nil, _status.button, "setAlphaValue:", NS.Float(_DIM_OPACITY if is_dimmed else 1))
}

// True on the frame after a left click on the item, then false until the next click.
is_status_clicked :: proc() -> bool {
	clicked := _status.is_clicked
	_status.is_clicked = false

	return clicked
}

// The item's rect in screen points, measured from the top left of the screen it is on.
status_item_rect :: proc() -> (rect: [4]f32, ok: bool) {
	if _headless.is_on || _status.button == nil do return {}, false

	window := objc_send(^NS.Window, _status.button, "window")
	if window == nil do return {}, false

	screen := objc_send(^NS.Screen, window, "screen")
	if screen == nil do return {}, false

	// AppKit measures the screen up from its bottom left, so the rect flips to measure down.
	frame := screen->frame()
	button := objc_send(
		NS.Rect,
		window,
		"convertRectToScreen:",
		objc_send(NS.Rect, _status.button, "bounds"),
	)

	x := f32(button.origin.x)
	y := f32(frame.origin.y + frame.size.height - (button.origin.y + button.size.height))

	return {x, y, f32(button.size.width), f32(button.size.height)}, true
}

// Sets the content size and, when has_origin, the top left in one frame change. Two changes would
// show the window grown to the right for a moment before it moves left.
set_window_frame :: proc(window: ^Native_Window, size: [2]f32, top_left: [2]f32, has_origin: bool) {
	if _headless.is_on {
		window.size = size
		return
	}
	if window.is_closed do return

	old := window.ns_window->frame()
	content := NS.Rect{old.origin, NS.Size{NS.Float(size.x), NS.Float(size.y)}}
	frame := objc_send(NS.Rect, window.ns_window, "frameRectForContentRect:", content)
	top := old.origin.y + old.size.height
	left := old.origin.x

	if has_origin && _status.button != nil {
		screen := objc_send(^NS.Screen, objc_send(^NS.Window, _status.button, "window"), "screen")
		if screen == nil do screen = NS.Screen.mainScreen()
		screen_frame := screen->frame()
		left = NS.Float(top_left.x)
		top = screen_frame.origin.y + screen_frame.size.height - NS.Float(top_left.y)
	}

	frame.origin = NS.Point{left, top - frame.size.height}
	objc_send(nil, window.ns_window, "setContentMinSize:", NS.Size{0, 0})
	objc_send(nil, window.ns_window, "setFrame:display:", frame, NS.BOOL(true))
	objc_send(nil, window.ns_window, "setContentMinSize:", content.size)
}

// Lets the clicks outside rect, in points from the window's top left, through to the windows below.
set_window_hit_rect :: proc(window: ^Native_Window, rect: [4]f32) {
	if _headless.is_on || window.is_closed do return

	mouse := NS.Event.mouseLocation()
	frame := window.ns_window->frame()
	x := f32(mouse.x - frame.origin.x)
	y := f32(frame.origin.y + frame.size.height - mouse.y)
	is_inside := x >= rect[0] && x < rect[2] && y >= rect[1] && y < rect[3]

	// Setting it on each frame drops the click in progress, so it changes only on a change.
	is_ignoring := bool(objc_send(NS.BOOL, window.ns_window, "ignoresMouseEvents"))
	if is_ignoring == is_inside do objc_send(nil, window.ns_window, "setIgnoresMouseEvents:", NS.BOOL(!is_inside))
}

// Moves the window so its top left is at this point, in points from the top left of the screen
// the item is on. With no item it does nothing.
set_window_origin :: proc(window: ^Native_Window, top_left: [2]f32) {
	if _headless.is_on || window.is_closed || _status.button == nil do return

	screen := objc_send(^NS.Screen, objc_send(^NS.Window, _status.button, "window"), "screen")
	if screen == nil do screen = NS.Screen.mainScreen()

	frame := screen->frame()
	origin := NS.Point {
		NS.Float(top_left.x),
		frame.origin.y + frame.size.height - NS.Float(top_left.y),
	}
	objc_send(nil, window.ns_window, "setFrameTopLeftPoint:", origin)
}

_pop_up_status_menu :: proc() {
	if _status.menu == nil do return

	// The item places its menu under itself and AppKit keeps it on the screen.
	objc_send(nil, _status.item, "popUpStatusItemMenu:", _status.menu)
}
