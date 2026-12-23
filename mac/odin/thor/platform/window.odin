package platform

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"
import CA "vendor:darwin/QuartzCore"

objc_send :: intrinsics.objc_send

// Odin 2026-10 only builds objc_send calls in a program that looks up a class by name.
@(init)
_find_class_for_objc_send :: proc "contextless" () {
	_ = intrinsics.objc_find_class("NSObject")
}

// The Objective-C runtime calls that the delegate methods and the input view make.
foreign import objc_runtime "system:Foundation.framework"

@(default_calling_convention = "c")
foreign objc_runtime {
	@(link_name = "objc_msgSendSuper")
	_objc_msgSendSuper :: proc(super: ^_Objc_Super, selector: NS.SEL) ---
	@(link_name = "sel_getName")
	_sel_getName :: proc(selector: NS.SEL) -> cstring ---
	@(link_name = "objc_getProtocol")
	_objc_getProtocol :: proc(name: cstring) -> rawptr ---
	@(link_name = "class_addProtocol")
	_class_addProtocol :: proc(class: rawptr, protocol: rawptr) -> NS.BOOL ---
}

// What _objc_msgSendSuper needs to call the superclass's implementation.
_Objc_Super :: struct {
	receiver:    ^Blur_View,
	super_class: NS.Class,
}

Frame_Proc :: proc() -> bool

Window_Kind :: enum {
	Normal,
	// Floats over every app's windows, leaving the keyboard with the app in front.
	Panel,
	// A borderless panel under the first status item. It takes the keyboard as it shows.
	Status_Panel,
}

Native_Window :: struct {
	ns_window:              ^NS.Window,
	blur_view:              ^NS.View,
	drawable:               ^CA.MetalDrawable,
	device:                 ^MTL.Device,
	layer:                  ^CA.MetalLayer,
	size:                   [2]f32,
	// The part of the window the title bar and its traffic lights cover, as contentView.safeAreaInsets.
	safe_insets:            [4]f32,
	scale:                  f32,
	kind:                   Window_Kind,
	// Set by its close button, ⌘W, or close_window. A closed window runs no more frames.
	is_closed:              bool,
	// Set by hide_window. A hidden window keeps running its frames.
	is_hidden:              bool,
	// Set by set_mouse_through. Clicks pass to the window below.
	is_mouse_through:       bool,
	_view:                  ^NS.View,
	_input_view:            ^NS.View,
	_display_link:          ^Display_Link,
	// The window's delegate, and the target of its display link and timers.
	_target:                ^_Target,
	_timer:                 ^NS.Timer,
	// macOS pauses the display link of a covered window, so a timer runs its frames instead.
	_frame_timer:           ^NS.Timer,
	_is_link_running:       bool,
	_is_frame_requested:    bool,
	_is_screen_changed:     bool,
	_is_appearance_changed: bool,
	_is_frame_restored:     bool,
	// _release freed its AppKit objects; the struct stays until release_window.
	_is_released:           bool,
	_is_forgotten:          bool,
	_on_frame:              Frame_Proc,
	events:                 [dynamic]Event,
	_event_arena:           [2]runtime.Arena,
	_event_arena_index:     int,
	is_text_input:          bool,
	// Keys down in this window, which go up as it loses the keyboard.
	down_keys:              bit_set[0 ..< 128],
	_marked_byte_count:     int,
	_caret_rect:            [4]f32,
	a11y:                   _Accessibility,
	_glass:                 _Window_Glass,
}

_state: struct {
	app:           ^NS.Application,
	// The target for menu actions and appearance notifications.
	target:  ^_Target,
	windows: [dynamic]^Native_Window,
	// The window whose frame is running; window-less calls act on it.
	current:       ^Native_Window,
	is_accessory: bool,
	activation:   Activation,
	app_name:     string,
	is_quitting:   bool,
	odin_context:  runtime.Context,
	// Windows, their events and the date formatters live past the frame that made them.
	allocator: runtime.Allocator,
}

@(init)
_start_platform :: proc "contextless" () {
	_state.allocator = {procedure = runtime.heap_allocator_proc}
	_state.windows.allocator = _state.allocator
}

@(objc_class = "CAMetalDisplayLink")
Display_Link :: struct {
	using _: NS.Object,
}

@(objc_class = "ThorTarget", objc_superclass = NS.Object, objc_implement)
_Target :: struct {
	using _: NS.Object,
}

// The window whose frame is running, or the first open one between frames.
current_window :: proc "contextless" () -> ^Native_Window {
	if _state.current != nil do return _state.current

	for window in _state.windows {
		if !window.is_closed do return window
	}

	return nil
}

// Calls without a window act on this one until its frame ends or the next call.
use_window :: proc "contextless" (window: ^Native_Window) {
	_state.current = window
}

// Brings an open window forward; a panel without bringing the app forward.
bring_to_front :: proc(window: ^Native_Window) {
	if window.is_closed do return

	window.is_hidden = false
	// A hidden window drew its last frame before it hid, so every window draws again.
	_request_every_frame()
	if _headless.is_on do return

	switch window.kind {
	case .Panel:
		objc_send(nil, window.ns_window, "orderFrontRegardless")
		return
	case .Status_Panel:
		_place_status_panel(window)
		objc_send(nil, window.ns_window, "orderFrontRegardless")
		objc_send(nil, window.ns_window, "makeKeyWindow")
		return
	case .Normal:
	}

	window.ns_window->makeKeyAndOrderFront(nil)
	_state.app->activate()
}

// Orders the window out. bring_to_front shows it again.
hide_window :: proc(window: ^Native_Window) {
	if window.is_closed || window.is_hidden do return

	window.is_hidden = true
	// The panel takes clicks again when it shows, until its first frame reads the pointer.
	set_mouse_through(window, false)
	if !_headless.is_on do objc_send(nil, window.ns_window, "orderOut:", rawptr(nil))
	_request_every_frame()
}

// True while the window whose frame runs has the keyboard, and always true with no screen.
is_key_window :: proc() -> bool {
	window := current_window()
	if _headless.is_on || window == nil do return true

	return !window.is_closed && bool(window.ns_window->keyWindow())
}

// shortcut: with no screen the title bar is always 28 points, so it needs no read.
safe_insets :: proc() -> [4]f32 {
	window := current_window()
	if _headless.is_on || window == nil do return HEADLESS_SAFE_INSETS

	return window.safe_insets
}

// Works like the close button: frames stop, and the struct stays until release_window.
close_window :: proc(window: ^Native_Window) {
	if window.is_closed do return

	_mark_closed(window)
	if window.ns_window != nil do objc_send(nil, window.ns_window, "close")
}

// Marks that the owner no longer holds the window, so _release_closed can free it.
release_window :: proc(window: ^Native_Window) {
	window._is_forgotten = true
}

set_min_size :: proc(min_size: [2]f32) {
	if _headless.is_on do return

	window := current_window()
	min_size := NS.Size{NS.Float(min_size.x), NS.Float(min_size.y)}
	objc_send(nil, window.ns_window, "setContentMinSize:", min_size)

	frame := window.ns_window->frame()
	if frame.size.width >= min_size.width && frame.size.height >= min_size.height do return

	// A window smaller than the new minimum grows from its top left and stays on screen.
	visible := _read_visible_frame()
	size := NS.Size{max(frame.size.width, min_size.width), max(frame.size.height, min_size.height)}
	top := frame.origin.y + frame.size.height
	origin := NS.Point{frame.origin.x, top - size.height}

	origin.x = max(
		visible.origin.x,
		min(origin.x, visible.origin.x + visible.size.width - size.width),
	)
	origin.y = max(
		visible.origin.y,
		min(origin.y, visible.origin.y + visible.size.height - size.height),
	)

	objc_send(
		nil,
		window.ns_window,
		"setFrame:display:animate:",
		NS.Rect{origin, size},
		NS.BOOL(true),
		NS.BOOL(!_state.is_accessory),
	)
}

// Changes the window's content size, keeping its top-right corner where it is.
set_frame_size :: proc(window: ^Native_Window, size: [2]f32) {
	if window == nil || window.ns_window == nil do return

	frame := window.ns_window->frame()
	w := NS.Float(size.x)
	h := NS.Float(size.y)
	if frame.size.width == w && frame.size.height == h do return

	right := frame.origin.x + frame.size.width
	top := frame.origin.y + frame.size.height
	frame_rect := NS.Rect{NS.Point{right - w, top - h}, NS.Size{w, h}}
	objc_send(nil, window.ns_window, "setFrame:display:animate:", frame_rect, NS.BOOL(true), NS.BOOL(false))
}

read_screen_size :: proc() -> [2]f32 {
	// With no screen, the zoom has no limit.
	if _headless.is_on do return {1e5, 1e5}

	visible := _read_visible_frame()

	return {f32(visible.size.width), f32(visible.size.height)}
}

// The window's delegate: AppKit calls these for its frames, keys, size and appearance.
@(objc_type = _Target, objc_implement, objc_name = "metalDisplayLink", objc_selector = "metalDisplayLink:needsUpdate:")
_Target_metalDisplayLink :: proc "c" (self: ^_Target, link: NS.id, update: ^NS.Object) {
	context = _state.odin_context
	window := _find_by_target(self)
	if window == nil || window.is_closed do return

	window.drawable = objc_send(^CA.MetalDrawable, update, "drawable")
	_run_frame(window)
	window.drawable = nil
}

@(objc_type = _Target, objc_implement, objc_name = "frameTimerFired", objc_selector = "frameTimerFired:")
_Target_frameTimerFired :: proc "c" (self: ^_Target, timer: NS.id) {
	context = _state.odin_context
	if window := _find_by_target(self); window != nil && !window.is_closed do _run_frame(window)
}

@(objc_type = _Target, objc_implement, objc_name = "timerFired", objc_selector = "timerFired:")
_Target_timerFired :: proc "c" (self: ^_Target, timer: NS.id) {
	window := _find_by_target(self)
	if window == nil do return

	window._timer = nil
	_request_frame_of(window)
}

// A key let go in another window never reaches this one, so the keys held here go up at once.
@(objc_type = _Target, objc_implement, objc_name = "windowDidResignKey", objc_selector = "windowDidResignKey:")
_Target_windowDidResignKey :: proc "c" (self: ^_Target, notification: NS.id) {
	context = _state.odin_context
	window := _find_by_target(self)
	if window == nil do return

	for key in window.down_keys do append(&window.events, Key_Release{Key(key)})
	window.down_keys = {}
	_request_frame_of(window)

	// A status panel closes as a menu does, on a click outside it.
	if window.kind == .Status_Panel do hide_window(window)
}

@(objc_type = _Target, objc_implement, objc_name = "windowDidResize", objc_selector = "windowDidResize:")
_Target_windowDidResize :: proc "c" (self: ^_Target, notification: NS.id) {
	if window := _find_by_target(self); window != nil do _request_frame_of(window)
}

@(objc_type = _Target, objc_implement, objc_name = "windowDidChangeScreen", objc_selector = "windowDidChangeScreen:")
_Target_windowDidChangeScreen :: proc "c" (self: ^_Target, notification: NS.id) {
	window := _find_by_target(self)
	if window == nil do return

	window._is_screen_changed = true
	_request_frame_of(window)
}

@(objc_type = _Target, objc_implement, objc_name = "windowDidChangeOcclusionState", objc_selector = "windowDidChangeOcclusionState:")
_Target_windowDidChangeOcclusionState :: proc "c" (self: ^_Target, notification: NS.id) {
	window := _find_by_target(self)
	if window == nil || window.is_closed do return

	_stop_frames(window)
	_request_frame_of(window)
}

// The menu bar's Edit and View items send their shortcut to the window in front as a key press.
@(objc_type = _Target, objc_implement, objc_name = "menuKey", objc_selector = "menuKey:")
_Target_menuKey :: proc "c" (self: ^_Target, item: ^NS.MenuItem) {
	context = _state.odin_context
	window := _find_key_window()
	if window == nil do return

	key := objc_send(^NS.String, item, "keyEquivalent")->odinString()
	key_code := Key(objc_send(NS.Integer, item, "tag"))
	append(&window.events, Key_Press{key_code, strings.clone(key, _event_allocator(window)), {.Command}})
	_request_frame_of(window)
}

// An app menu item the app put there: the window with the keyboard, or the first window, gets the pick.
@(objc_type = _Target, objc_implement, objc_name = "menuPick", objc_selector = "menuPick:")
_Target_menuPick :: proc "c" (self: ^_Target, item: ^NS.MenuItem) {
	context = _state.odin_context
	id := objc_send(^NS.String, item, "representedObject")
	if id == nil do return

	window := _find_key_window()
	if window == nil && len(_state.windows) > 0 do window = _state.windows[0]
	if window == nil do return

	append(&window.events, Menu_Pick{strings.clone(id->odinString(), _event_allocator(window))})
	_request_frame_of(window)
}

// A click on the item closes its open panel, and takes no is_activated with it.
@(objc_type = _Target, objc_implement, objc_name = "statusClicked", objc_selector = "statusClicked:")
_Target_statusClicked :: proc "c" (self: ^_Target, button: NS.id) {
	context = _state.odin_context
	status := _find_status_by_button(button)
	if status == nil do return

	event := objc_send(^NS.Event, _state.app, "currentEvent")
	is_secondary := objc_send(NS.UInteger, event, "type") == _RIGHT_MOUSE_DOWN || .Control in event->modifierFlags()
	if is_secondary && status.menu != nil {
		objc_send(nil, status.item, "popUpStatusItemMenu:", status.menu)
		return
	}

	if panel := _find_shown_status_panel(); panel != nil {
		hide_window(panel)
		return
	}

	status.is_clicked = true
	_request_frame_of(status.owner)
}

@(objc_type = _Target, objc_implement, objc_name = "statusAbout", objc_selector = "statusAbout:")
_Target_statusAbout :: proc "c" (self: ^_Target, item: NS.id) {
	context = _state.odin_context
	show_about()
}

@(objc_type = _Target, objc_implement, objc_name = "menuQuit", objc_selector = "menuQuit:")
_Target_menuQuit :: proc "c" (self: ^_Target, item: NS.id) {
	context = _state.odin_context
	quit()
}

// Accessibility element frames are in screen points, so a moved window needs new ones.
@(objc_type = _Target, objc_implement, objc_name = "windowDidMove", objc_selector = "windowDidMove:")
_Target_windowDidMove :: proc "c" (self: ^_Target, notification: NS.id) {
	window := _find_by_target(self)
	if window != nil && window.a11y.is_wanted do _request_frame_of(window)
}

@(objc_type = _Target, objc_implement, objc_name = "appearanceChanged", objc_selector = "appearanceChanged:")
_Target_appearanceChanged :: proc "c" (self: ^_Target, notification: NS.id) {
	for window in _state.windows do window._is_appearance_changed = true
	_request_every_frame()
}

@(objc_type = _Target, objc_implement, objc_name = "windowShouldClose", objc_selector = "windowShouldClose:")
_Target_windowShouldClose :: proc "c" (self: ^_Target, sender: NS.id) -> NS.BOOL {
	context = _state.odin_context
	if window := _find_by_target(self); window != nil do _mark_closed(window)

	return true
}

_find_by_target :: proc "contextless" (target: ^_Target) -> ^Native_Window {
	for window in _state.windows {
		if window._target == target && !window._is_released do return window
	}

	return nil
}

// Our window that has the keyboard, or else the current one.
_find_key_window :: proc "contextless" () -> ^Native_Window {
	if !_headless.is_on && _state.app != nil {
		key := _state.app->keyWindow()
		for window in _state.windows {
			if window.ns_window == key && !window.is_closed do return window
		}
	}

	return current_window()
}

_find_by_ns_window :: proc "contextless" (ns_window: ^NS.Window) -> ^Native_Window {
	for window in _state.windows {
		if window.ns_window == ns_window && !window.is_closed do return window
	}

	return nil
}

_mark_closed :: proc(window: ^Native_Window) {
	window.is_closed = true
	if !_headless.is_on {
		_stop_frames(window)
		if window._timer != nil do objc_send(nil, window._timer, "invalidate")
		window._timer = nil
	}
	// Other windows may depend on this one being open.
	_request_every_frame()
}

// Call it between events, never from a window's own callbacks.
_release_closed :: proc() {
	for index := len(_state.windows) - 1; index >= 0; index -= 1 {
		window := _state.windows[index]
		if window.is_closed && !window._is_released do _release(window)
		if !window._is_forgotten do continue

		ordered_remove(&_state.windows, index)
		_free_window(window)
	}
}

// The struct and its event buffer go once the owner has forgotten the window.
_free_window :: proc(window: ^Native_Window) {
	delete(window.events)
	for &arena in window._event_arena do runtime.arena_destroy(&arena)
	free(window, _state.allocator)
}

_release :: proc(window: ^Native_Window) {
	window._is_released = true
	if _headless.is_on do return

	objc_send(nil, window._display_link, "invalidate")
	_release_a11y(window)
	_release_glass(window)
	window.ns_window->setDelegate(nil)
	window.ns_window->release()
	window._target->release()
	window._display_link = nil
	window.ns_window = nil
}

// The visible frame of the current window's screen, else the main screen's.
_read_visible_frame :: proc() -> NS.Rect {
	window := current_window()
	screen: ^NS.Screen
	if window != nil && window.ns_window != nil do screen = objc_send(^NS.Screen, window.ns_window, "screen")
	if screen == nil do screen = NS.Screen.mainScreen()

	return screen->visibleFrame()
}
