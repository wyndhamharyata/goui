package platform

import "../mac"
import "base:intrinsics"
import "core:mem"
import "base:runtime"
import "core:fmt"
import "core:strings"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

TITLE_HIDDEN :: 1
MATERIAL_SELECTION :: 4
// NSVisualEffectStateActive keeps the blur visible when the window is not key.
BLUR_ALWAYS_ACTIVE :: 1
SIZE_WITH_SUPERVIEW :: 2 | 16
// NSWindowCollectionBehaviorTransient | IgnoresCycle, so Spaces, Mission Control and ⌘` skip it.
TRANSIENT_WINDOW :: (1 << 3) | (1 << 6)

// Joins every Space, floats over full-screen apps, and stays out of ⌘`.
PANEL_BEHAVIOR :: NS.WindowCollectionBehavior {
	.CanJoinAllSpaces,
	.FullScreenAuxiliary,
	.IgnoresCycle,
}

// NSTrackingMouseEnteredAndExited | MouseMoved | ActiveAlways | InVisibleRect.
// A window that is not key, such as a panel, still gets pointer events.
TRACKING_OPTIONS :: 0x01 | 0x02 | 0x80 | 0x200

@(objc_class = "NSTrackingArea")
_Tracking_Area :: struct {
	using _: NS.Object,
}

_COMMAND_MASK :: NS.UInteger(1 << 20)
_OPTION_MASK :: NS.UInteger(1 << 19)
_CONTROL_MASK :: NS.UInteger(1 << 18)
_SHIFT_MASK :: NS.UInteger(1 << 17)

// An item the app puts at the top of its app menu. key and modifiers are its shortcut; Key.None has none.
Menu_Item :: struct {
	id, label:  string,
	key:        Key,
	modifiers:  Modifiers,
	is_checked: bool,
	// A parent item shows these in its submenu and takes no pick of its own.
	children:   []Menu_Item,
}

// The app menu, and the items the app put in it, so a frame with the same items changes nothing.
_app_menu: struct {
	menu:  ^NS.Menu,
	items: [dynamic]Menu_Item,
	views: [dynamic]^NS.MenuItem,
}

// The first call sets up the app. is_accessory makes an accessory app, which AeroSpace skips.
// A menu bar app's windows open hidden, and it shows them itself from its item.
// Each later window opens a little below and right of the window in front.
open_window :: proc(
	title: string,
	size, min_size: [2]f32,
	on_frame: Frame_Proc,
	is_blurred := false,
	is_accessory := false,
	// AppKit saves the frame under this name on each move or resize, and restores it next launch.
	frame_name := "",
	kind := Window_Kind.Normal,
	is_menu_bar_app := false,
) -> ^Native_Window {
	_state.odin_context = context
	window := new(Native_Window, _state.allocator)
	window^ = {
		size      = size,
		kind      = kind,
		_on_frame = on_frame,
	}
	// The window's events and their text live as long as the window, not the frame that made them.
	window.events.allocator = _state.allocator
	for &arena in window._event_arena do _ = runtime.arena_init(&arena, 4 * 1024, _state.allocator)

	if _headless.is_on {
		window.device = _headless.device
		window.scale = _headless.scale
		append(&_state.windows, window)
		return window
	}

	if _state.app == nil do _start_app(is_accessory)
	_state.is_menu_bar_app = is_menu_bar_app
	in_front := _find_key_window()

	content_rect := NS.Rect{{0, 0}, {NS.Float(size.x), NS.Float(size.y)}}
	window.ns_window = _make_ns_window(title, content_rect, min_size, is_blurred, kind)
	_add_window_views(window, content_rect, is_blurred)

	// Restores the frame after the views exist, so their autoresizing follows it.
	if frame_name != "" do _restore_frame(window, frame_name)

	window._target = objc_send(^_Target, objc_send(^_Target, _Target, "alloc"), "init")
	window.ns_window->setDelegate(cast(^NS.WindowDelegate)window._target)
	window._display_link = _make_display_link(window.layer, window._target)
	append(&_state.windows, window)

	_apply_window_size(window)
	_show_window(window, in_front, is_accessory, is_menu_bar_app)

	return window
}

// The first window sets up the app, which owns the menu target and the appearance observer.
_start_app :: proc(is_accessory: bool) {
	_state.is_accessory = is_accessory
	_state.app = NS.Application.sharedApplication()
	_state.app->setActivationPolicy(.Accessory if is_accessory else .Regular)
	// run reads events instead of NSApplication's run, so this sends finishLaunching itself.
	objc_send(nil, _state.app, "finishLaunching")
	_state.target = objc_send(^_Target, objc_send(^_Target, _Target, "alloc"), "init")
	_watch_appearance()
}

// The blur sits behind thor's view, and the input view in front of it.
_add_window_views :: proc(window: ^Native_Window, content_rect: NS.Rect, is_blurred: bool) {
	content := objc_send(
		^NS.View,
		objc_send(^NS.View, NS.View, "alloc"),
		"initWithFrame:",
		content_rect,
	)
	objc_send(nil, content, "setAutoresizingMask:", NS.UInteger(SIZE_WITH_SUPERVIEW))
	window.ns_window->setContentView(content)

	// The sheet's own glass draws in the frame, so a menu bar panel gets no square blur view.
	if is_blurred && !_state.is_menu_bar_app {
		window.blur_view = _make_blur_view(content_rect)
		content->addSubview(window.blur_view)
	}

	window.device = MTL.CreateSystemDefaultDevice()
	window.layer = _make_metal_layer(window.device)
	window._view = _make_metal_view(window.layer, content_rect)
	content->addSubview(window._view)
	_add_tracking_area(window._view)

	window._input_view = _make_input_view()
	content->addSubview(window._input_view)
}

_add_tracking_area :: proc(view: ^NS.View) {
	tracking := objc_send(^_Tracking_Area, _Tracking_Area, "alloc")
	tracking = objc_send(
		^_Tracking_Area,
		tracking,
		"initWithRect:options:owner:userInfo:",
		NS.Rect{},
		NS.UInteger(TRACKING_OPTIONS),
		view,
		rawptr(nil),
	)
	objc_send(nil, view, "addTrackingArea:", tracking)
	objc_send(nil, tracking, "release")
}

_restore_frame :: proc(window: ^Native_Window, frame_name: string) {
	ns_name := NS.String.alloc()->initWithOdinString(frame_name)
	defer ns_name->release()
	window._is_frame_restored = bool(
		objc_send(NS.BOOL, window.ns_window, "setFrameUsingName:", ns_name),
	)
	objc_send(NS.BOOL, window.ns_window, "setFrameAutosaveName:", ns_name)
}

_make_ns_window :: proc(
	title: string,
	content_rect: NS.Rect,
	min_size: [2]f32,
	is_blurred: bool,
	kind: Window_Kind,
) -> ^NS.Window {
	ns_window: ^NS.Window
	ns_title := NS.String.alloc()->initWithOdinString(title)
	defer ns_title->release()

	switch kind {
	case .Normal:
		ns_window = _make_normal_window(content_rect, ns_title)
	case .Panel:
		ns_window = _make_panel_window(content_rect, ns_title)
	}

	objc_send(nil, ns_window, "setReleasedWhenClosed:", NS.BOOL(false))
	objc_send(nil, ns_window, "setAcceptsMouseMovedEvents:", NS.BOOL(true))
	objc_send(
		nil,
		ns_window,
		"setContentMinSize:",
		NS.Size{NS.Float(min_size.x), NS.Float(min_size.y)},
	)

	// An opaque window lets the window server skip the blur and the desktop behind it.
	ns_window->setOpaque(!is_blurred)
	bg := objc_send(^NS.Color, NS.Color, "blackColor")
	if is_blurred do bg = objc_send(^NS.Color, NS.Color, "clearColor")
	ns_window->setBackgroundColor(bg)

	return ns_window
}

_make_normal_window :: proc(content_rect: NS.Rect, ns_title: ^NS.String) -> ^NS.Window {
	style := NS.WindowStyleMask {
		.Titled,
		.Closable,
		.Miniaturizable,
		.Resizable,
		.FullSizeContentView,
	}
	ns_window := NS.Window.alloc()->initWithContentRect(content_rect, style, .Buffered, false)
	ns_window->setTitle(ns_title)
	ns_window->setTitlebarAppearsTransparent(true)
	objc_send(nil, ns_window, "setTitleVisibility:", NS.Integer(TITLE_HIDDEN))

	return ns_window
}

_make_panel_window :: proc(content_rect: NS.Rect, ns_title: ^NS.String) -> ^NS.Window {
	style := NS.WindowStyleMask {
		.Titled,
		.Closable,
		.Resizable,
		.UtilityWindow,
		.NonactivatingPanel,
	}
	// Borderless is a zero style mask in AppKit. A menu bar app's panel is a chrome-less sheet.
	if _state.is_menu_bar_app do style = {.NonactivatingPanel}

	allocated := objc_send(^NS.Window, NS.Panel, "alloc")
	if _state.is_menu_bar_app do allocated = objc_send(^NS.Window, _Key_Panel, "alloc")
	ns_window := allocated->initWithContentRect(
		content_rect,
		style,
		.Buffered,
		false,
	)
	ns_window->setTitle(ns_title)
	// A menu bar panel is rounded and chrome-less, so the window keeps no square edge of its own.
	if _state.is_menu_bar_app {
		objc_send(nil, ns_window, "setHasShadow:", NS.BOOL(false))
	}
	objc_send(nil, ns_window, "setFloatingPanel:", NS.BOOL(true))
	objc_send(nil, ns_window, "setHidesOnDeactivate:", NS.BOOL(false))
	// A menu bar panel takes the keys on a click, so its text fields can be typed in.
	objc_send(nil, ns_window, "setBecomesKeyOnlyIfNeeded:", NS.BOOL(!_state.is_menu_bar_app))
	objc_send(nil, ns_window, "setCollectionBehavior:", PANEL_BEHAVIOR)

	return ns_window
}

// AppKit gives a view an input method only when its class declares NSTextInputClient.
_make_input_view :: proc() -> ^NS.View {
	input_class := intrinsics.objc_find_class("ThorInputView")
	_class_addProtocol(rawptr(input_class), _objc_getProtocol("NSTextInputClient"))

	return objc_send(
		^NS.View,
		objc_send(^Input_View, Input_View, "alloc"),
		"initWithFrame:",
		NS.Rect{{0, 0}, {1, 1}},
	)
}

_make_blur_view :: proc(content_rect: NS.Rect) -> ^Blur_View {
	blur := objc_send(
		^Blur_View,
		objc_send(^Blur_View, Blur_View, "alloc"),
		"initWithFrame:",
		content_rect,
	)

	objc_send(nil, blur, "setMaterial:", NS.Integer(MATERIAL_SELECTION))
	objc_send(nil, blur, "setState:", NS.Integer(BLUR_ALWAYS_ACTIVE))
	objc_send(nil, blur, "setAutoresizingMask:", NS.UInteger(SIZE_WITH_SUPERVIEW))

	return blur
}

_make_metal_layer :: proc(device: ^MTL.Device) -> ^CA.MetalLayer {
	layer := CA.MetalLayer.layer()
	layer->setDevice(device)
	layer->setPixelFormat(.BGRA8Unorm)
	layer->setOpaque(false)
	layer->setFramebufferOnly(true)

	// render converts thor's sRGB colors to Display P3, so P3 colors show at full strength.
	p3 := mac.CGColorSpaceCreateWithName(mac.kCGColorSpaceDisplayP3)
	defer mac.CGColorSpaceRelease(p3)
	objc_send(nil, layer, "setColorspace:", rawptr(p3))

	// A menu bar panel's picture shows in the same commit as its glass views, so the two move together.
	if _state.is_accessory do objc_send(nil, layer, "setPresentsWithTransaction:", NS.BOOL(true))

	// A menu bar panel keeps to its right edge, so a frame drawn before a resize shows unstretched.
	if _state.is_accessory do objc_send(nil, layer, "setContentsGravity:", NS.AT("topRight"))

	return layer
}

_make_metal_view :: proc(layer: ^CA.MetalLayer, content_rect: NS.Rect) -> ^NS.View {
	view := objc_send(
		^NS.View,
		objc_send(^NS.View, _Metal_View, "alloc"),
		"initWithFrame:",
		content_rect,
	)

	view->setLayer(layer)
	view->setWantsLayer(true)
	objc_send(nil, view, "setAutoresizingMask:", NS.UInteger(SIZE_WITH_SUPERVIEW))

	return view
}

_make_display_link :: proc(layer: ^CA.MetalLayer, target: ^_Target) -> ^Display_Link {
	link := objc_send(
		^Display_Link,
		objc_send(^Display_Link, Display_Link, "alloc"),
		"initWithMetalLayer:",
		layer,
	)

	objc_send(nil, link, "setDelegate:", target)
	objc_send(nil, link, "setPreferredFrameLatency:", f32(1))
	objc_send(nil, link, "addToRunLoop:forMode:", NS.RunLoop.mainRunLoop(), NS.RunLoopCommonModes)
	objc_send(nil, link, "setPaused:", NS.BOOL(true))

	return link
}

_show_window :: proc(
	window: ^Native_Window,
	in_front: ^Native_Window,
	is_accessory: bool,
	is_menu_bar_app: bool,
) {
	if !window._is_frame_restored do _place_new_window(window, in_front)

	switch {
	case is_menu_bar_app:
	// The app shows the window itself, from its item.
	case window.kind == .Panel:
		// Shows the panel without bringing its app to the front.
		objc_send(nil, window.ns_window, "orderFrontRegardless")
	case is_accessory:
		objc_send(nil, window.ns_window, "setCollectionBehavior:", NS.UInteger(TRANSIENT_WINDOW))
		objc_send(nil, window.ns_window, "orderBack:", rawptr(nil))
	case:
		window.ns_window->makeKeyAndOrderFront(nil)
		_state.app->activate()
	}

	_request_frame_of(window)
}

// A window with no saved frame opens centered, or a little below and right of the window in front.
_place_new_window :: proc(window: ^Native_Window, in_front: ^Native_Window) {
	if in_front == nil || in_front.ns_window == nil {
		window.ns_window->center()
		return
	}

	frame := in_front.ns_window->frame()
	top_left := NS.Point{frame.origin.x, frame.origin.y + frame.size.height}
	// The first call returns the next cascade position; the second moves the window there.
	next := objc_send(NS.Point, window.ns_window, "cascadeTopLeftFromPoint:", top_left)
	objc_send(NS.Point, window.ns_window, "cascadeTopLeftFromPoint:", next)
}

// Reads the view's size each frame, and gives the drawable the pixels for it.
_apply_window_size :: proc(window: ^Native_Window) -> bool {
	if _headless.is_on do return false

	bounds := window._view->bounds()
	scale := f32(window.ns_window->backingScaleFactor())

	window.size = {f32(bounds.size.width), f32(bounds.size.height)}
	window.safe_insets = _to_safe_insets(window)
	window.scale = scale
	size_px := NS.Size{bounds.size.width * NS.Float(scale), bounds.size.height * NS.Float(scale)}
	is_resized := window.layer->drawableSize() != size_px

	window.layer->setDrawableSize(size_px)
	objc_send(nil, window.layer, "setContentsScale:", NS.Float(scale))

	return is_resized
}

// AppKit's edge insets, in top, left, bottom, right order.
_Edge_Insets :: struct {
	top, left, bottom, right: NS.Float,
}

// The part of the content view that the title bar and its traffic lights cover, in window points.
_to_safe_insets :: proc(window: ^Native_Window) -> [4]f32 {
	content := objc_send(^NS.View, window._view, "superview")
	if content == nil do return {}

	insets := objc_send(_Edge_Insets, content, "safeAreaInsets")

	return {f32(insets.left), f32(insets.top), f32(insets.right), f32(insets.bottom)}
}

// Edit and View items turn a typed or clicked shortcut into a key press, for text fields and zoom.
install_menu :: proc(app_name: string, has_zoom: bool) {
	bar := NS.Menu.alloc()->init()

	app_menu := _add_menu(bar, app_name)
	_app_menu.menu = app_menu
	_add_item(
		app_menu,
		fmt.tprintf("Hide %s", app_name),
		intrinsics.objc_find_selector("hide:"),
		"h",
	)
	others := _add_item(
		app_menu,
		"Hide Others",
		intrinsics.objc_find_selector("hideOtherApplications:"),
		"h",
	)
	objc_send(nil, others, "setKeyEquivalentModifierMask:", _COMMAND_MASK | _OPTION_MASK)
	_add_item(app_menu, "Show All", intrinsics.objc_find_selector("unhideAllApplications:"), "")
	NS.Menu_addItem(app_menu, NS.MenuItem_separatorItem())
	quit_item := _add_item(
		app_menu,
		fmt.tprintf("Quit %s", app_name),
		intrinsics.objc_find_selector("menuQuit:"),
		"q",
	)
	NS.MenuItem_setTarget(quit_item, _state.target)

	_add_edit_menu(bar)
	if has_zoom do _add_view_menu(bar)
	window_menu := _add_window_menu(bar)

	_state.app->setMainMenu(bar)
	objc_send(nil, _state.app, "setWindowsMenu:", window_menu)
}

// True when two menus hold the same rows, their submenus included.
_menu_items_equal :: proc(first, second: []Menu_Item) -> bool {
	if len(first) != len(second) do return false

	for item, index in first {
		other := second[index]
		if item.id != other.id || item.label != other.label do return false
		if item.key != other.key || item.modifiers != other.modifiers do return false
		if item.is_checked != other.is_checked do return false
		if !_menu_items_equal(item.children, other.children) do return false
	}

	return true
}

to_menu_item :: proc(item: Menu_Item, allocator: mem.Allocator) -> Menu_Item {
	children := make([]Menu_Item, len(item.children), allocator)
	for child, index in item.children do children[index] = to_menu_item(child, allocator)

	return {
		id = strings.clone(item.id, allocator),
		label = strings.clone(item.label, allocator),
		key = item.key,
		modifiers = item.modifiers,
		is_checked = item.is_checked,
		children = children,
	}
}

free_menu_item :: proc(item: Menu_Item, allocator: mem.Allocator) {
	for child in item.children do free_menu_item(child, allocator)

	delete(item.children, allocator)
	delete(item.id, allocator)
	delete(item.label, allocator)
}

// Puts items at the top of the app menu, over a separator, in place of the last ones when they differ.
_set_app_menu_items :: proc(items: []Menu_Item) {
	if _app_menu.menu == nil || _menu_items_equal(items, _app_menu.items[:]) do return

	for view in _app_menu.views do objc_send(nil, _app_menu.menu, "removeItem:", view)
	for item in _app_menu.items do free_menu_item(item, _state.allocator)
	clear(&_app_menu.views)
	clear(&_app_menu.items)
	_app_menu.items.allocator = _state.allocator
	_app_menu.views.allocator = _state.allocator

	for item, index in items {
		view := _to_app_menu_view(item, index)
		NS.Menu_insertItem(_app_menu.menu, view, NS.Integer(index))
		append(&_app_menu.views, view)
		append(&_app_menu.items, to_menu_item(item, _state.allocator))
	}

	if len(items) == 0 do return

	separator := NS.MenuItem_separatorItem()
	NS.Menu_insertItem(_app_menu.menu, separator, NS.Integer(len(items)))
	append(&_app_menu.views, separator)
}

// The native item for item, which sends menuPick: with its index as its tag.
_to_app_menu_view :: proc(item: Menu_Item, index: int) -> ^NS.MenuItem {
	key := ""
	if item.key != .None do key = to_key_text(item.key, false)

	title := NS.String.alloc()->initWithOdinString(item.label)
	key_name := NS.String.alloc()->initWithOdinString(key)
	view := NS.MenuItem.alloc()->initWithTitle(
		title,
		intrinsics.objc_find_selector("menuPick:"),
		key_name,
	)
	NS.MenuItem_setTarget(view, _state.target)
	objc_send(nil, view, "setTag:", NS.Integer(index))
	objc_send(nil, view, "setState:", NS.Integer(1 if item.is_checked else 0))

	mask: NS.UInteger
	if .Command in item.modifiers do mask |= _COMMAND_MASK
	if .Option in item.modifiers do mask |= _OPTION_MASK
	if .Control in item.modifiers do mask |= _CONTROL_MASK
	if .Shift in item.modifiers do mask |= _SHIFT_MASK
	objc_send(nil, view, "setKeyEquivalentModifierMask:", mask)

	return view
}

_add_edit_menu :: proc(bar: ^NS.Menu) {
	edit := _add_menu(bar, "Edit")
	_add_key_item(edit, "Undo", "z", .Z)
	// An upper-case key equivalent adds Shift, so this is ⇧⌘Z.
	_add_key_item(edit, "Redo", "Z", .Z)
	NS.Menu_addItem(edit, NS.MenuItem_separatorItem())
	_add_key_item(edit, "Cut", "x", .X)
	_add_key_item(edit, "Copy", "c", .C)
	_add_key_item(edit, "Paste", "v", .V)
	_add_key_item(edit, "Select All", "a", .A)
}

_add_view_menu :: proc(bar: ^NS.Menu) {
	view := _add_menu(bar, "View")
	_add_key_item(view, "Actual Size", "0", .Digit_0)
	_add_key_item(view, "Zoom In", "=", .Equal)
	_add_key_item(view, "Zoom Out", "-", .Minus)
}

_add_window_menu :: proc(bar: ^NS.Menu) -> ^NS.Menu {
	window := _add_menu(bar, "Window")
	_add_item(window, "Minimize", intrinsics.objc_find_selector("performMiniaturize:"), "m")
	_add_item(window, "Close", intrinsics.objc_find_selector("performClose:"), "w")

	return window
}

_add_menu :: proc(bar: ^NS.Menu, title: string) -> ^NS.Menu {
	name := NS.String.alloc()->initWithOdinString(title)
	item := NS.MenuItem.alloc()->init()
	menu := NS.Menu.alloc()->initWithTitle(name)
	NS.Menu_addItem(bar, item)
	NS.Menu_setSubmenu(bar, menu, item)

	return menu
}

// With no target, the action goes to the key window or the app, which know hide: and performClose:.
_add_item :: proc(menu: ^NS.Menu, title: string, action: NS.SEL, key: string) -> ^NS.MenuItem {
	name := NS.String.alloc()->initWithOdinString(title)
	key_name := NS.String.alloc()->initWithOdinString(key)
	item := NS.MenuItem.alloc()->initWithTitle(name, action, key_name)
	NS.Menu_addItem(menu, item)

	return item
}

_add_key_item :: proc(menu: ^NS.Menu, title, key: string, key_code: Key) {
	item := _add_item(menu, title, intrinsics.objc_find_selector("menuKey:"), key)
	NS.MenuItem_setTarget(item, _state.target)
	objc_send(nil, item, "setTag:", NS.Integer(key_code))
}

// AppKit lets a borderless window become key only when its class says it can.
@(objc_class = "ThorKeyPanel", objc_superclass = NS.Panel, objc_implement)
_Key_Panel :: struct {
	using _: NS.Panel,
}

@(objc_type = _Key_Panel, objc_implement, objc_name = "canBecomeKeyWindow")
_Key_Panel_canBecomeKeyWindow :: proc "c" (self: ^_Key_Panel) -> NS.BOOL {
	return true
}
