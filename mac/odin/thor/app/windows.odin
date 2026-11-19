package app

import "../dev"
import "../font"
import "../icon"
import "../images"
import "../kit"
import "../platform"
import "../render"
import "../ui"
import "base:runtime"
import "core:fmt"
import "core:strings"

_open_new_window :: proc(
	id: string,
	config: Config,
	frame: proc(),
	on_frame: platform.Frame_Proc,
	zoom_wanted: f32,
) -> ^Window {
	window := new(Window, _heap)
	window^ = {
		id          = strings.clone(id, _heap),
		kind        = config.kind,
		data        = config.data,
		_frame      = frame,
		_on_frame   = on_frame,
		_is_blurred = config.is_blurred,
	}
	window._platform = _open_platform_window(config, id)
	append(&_windows, window)

	is_first := len(_windows) == 1
	_use_window(window)
	// The pointer starts outside the window.
	ui._reset()
	if is_first do _start_window_services()

	window._target = render.make_target(native_window.layer)
	render.use_target(window._target)
	_start_zoom(config.min_size, zoom_wanted)
	window._last_frame = platform.now()

	_install_menu(config.title)

	return window
}

// The native window for this app window, sized, placed and named for dev runs.
_open_platform_window :: proc(config: Config, id: string) -> ^platform.Native_Window {
	size := config.size
	if id == MAIN_WINDOW && dev.window_size != {} do size = dev.window_size

	is_accessory := config.is_menu_bar_app || (dev.is_accessory && !dev.is_bench)
	// A measured run ignores the saved window place, as it ignores the saved zoom. A menu bar app
	// places its panel under its item, so it saves no place either.
	frame_name := ""
	if !dev.is_bench && !dev._is_startup_mark && !config.is_menu_bar_app do frame_name = fmt.tprintf("thor window %s", id)

	return platform.open_window(
		config.title,
		size,
		config.min_size,
		_run_settled,
		is_blurred = config.is_blurred,
		is_accessory = is_accessory,
		frame_name = frame_name,
		kind = config.kind,
		is_menu_bar_app = config.is_menu_bar_app,
	)
}

// Puts items at the top of the app menu. Call it each frame with their states; thor changes the native
// menu only when they differ. ui.is_menu_picked says when one is picked.
set_menu_items :: proc(items: []platform.Menu_Item) {
	platform._set_app_menu_items(items)
}

// A size or a place waits for the next frame, so the layout is measured against the window it draws into.
_pending_size: [2]f32
_has_pending_size: bool
_pending_origin: [2]f32
_has_pending_origin: bool

// Resizes the window's content at the next frame. The window's top left stays where it was.
resize_window :: proc(id: string, size: [2]f32) {
	_pending_size, _has_pending_size = size, true
}

// Moves the window at the next frame so its top left is at this screen point, in points from the top
// left of the screen the menu bar item is on. With no item it does nothing.
place_window :: proc(id: string, top_left: [2]f32) {
	_pending_origin, _has_pending_origin = top_left, true
}

// Takes the size and the place queued since the last frame, before the layout reads the window size.
_apply_pending_window_frame :: proc(window: ^Window) {
	if _has_pending_size {
		platform.set_window_frame(window._platform, _pending_size, _pending_origin, _has_pending_origin)
	} else if _has_pending_origin {
		platform.set_window_origin(window._platform, _pending_origin)
	}
	_has_pending_size, _has_pending_origin = false, false
}

// Call it each frame to let the clicks outside rect, in points from the top left, through to the windows below.
set_window_hit_rect :: proc(id: string, rect: [4]f32) {
	if window := _find_window(id); window != nil do platform.set_window_hit_rect(window._platform, rect)
}

// Hides the window without closing it. open_window brings it back.
hide_window :: proc(id: string) {
	if window := _find_window(id); window != nil do platform.hide_window(window._platform)
}

// ⌘+ and ⌘− get a menu entry, which needs a menu to hold it.
_install_menu :: proc(title: string) {
	if _has_menu || platform.is_headless() do return

	platform.install_menu(title, has_zoom_keys)
	_has_menu = true
}

// The app-wide services. Only the first window starts them.
_start_window_services :: proc() {
	if dev.forced_appearance != .System do kit.appearance = dev.forced_appearance
	_theme = {}
	_apply_theme(nil)
	render.start(native_window.device)
	font.start()
	icon.start()
	images.start()
}

// Makes this the window that ui, kit, render and the globals here act on.
_use_window :: proc(window: ^Window) {
	if _current != nil {
		_current._is_inspecting = dev.is_inspecting
		_current._is_outlining = dev.is_outlining
	}
	_current = window
	if window == nil do return

	native_window = window._platform
	zoom = window._zoom.shown
	platform.use_window(window._platform)
	render.use_target(window._target)
	ui._use_context(&window._ui)
	kit._use_window_state(&window._kit)
	dev.is_inspecting = window._is_inspecting
	dev.is_outlining = window._is_outlining
}

_find_window :: proc(id: string) -> ^Window {
	for window in _windows {
		if window.id == id && !window._platform.is_closed do return window
	}

	return nil
}

_find_by_platform :: proc(target: ^platform.Native_Window) -> ^Window {
	for window in _windows {
		if window._platform == target do return window
	}

	return nil
}

// Skips the current window, whose frame is running now.
_remove_closed :: proc() {
	for index := len(_windows) - 1; index >= 0; index -= 1 {
		window := _windows[index]
		if !window._platform.is_closed || window == _current do continue

		ordered_remove(&_windows, index)
		_destroy_window(window)
	}
}

_destroy_window :: proc(window: ^Window) {
	ui._destroy_context(&window._ui)
	kit._destroy_window_state(&window._kit)
	if window._target != nil do render.destroy_target(window._target)
	runtime.arena_destroy(&window._temp)
	platform.release_window(window._platform)
	delete(window.id, _heap)
	free(window, _heap)
}
