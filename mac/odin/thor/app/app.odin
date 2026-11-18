package app

import "../dev"
import "../kit"
import "../platform"
import "../render"
import "../ui"
import "base:runtime"
import "core:strings"
import "core:time"

Window_Kind :: platform.Window_Kind

Config :: struct {
	title:           string,
	size:            [2]f32,
	min_size:        [2]f32,
	// Shows the blurred desktop behind the window. kit.colors.base_100 needs alpha below 1.
	is_blurred:      bool,
	kind:            Window_Kind,
	// The app's own pointer, for a window per document. Read it from current_window().data.
	data:            rawptr,
	// The app runs from the menu bar: no Dock icon, the main window opens hidden, and closing a
	// window never quits it.
	is_menu_bar_app: bool,
}

FRAME_TIME_COLOR :: [4]f32{0.5, 0.5, 0.5, 1}

// The id of the window app.run and app.open_main_window open.
MAIN_WINDOW :: "main"

Window :: struct {
	id:             string,
	kind:           Window_Kind,
	data:           rawptr,
	// The window size in points at the current zoom, as ui.window_size gives it.
	size:           [2]f32,
	_platform:      ^platform.Native_Window,
	_target:        ^render.Target,
	_ui:            ui.Context,
	_kit:           kit._Window_State,
	_frame:         proc(),
	_on_frame:      platform.Frame_Proc,
	_zoom:          _Zoom,
	// The window's own temp allocator, so another window's frame never frees its boxes.
	_temp:          runtime.Arena,
	_is_blurred:    bool,
	_bg:            [4]f32,
	_is_inspecting: bool,
	_is_outlining:  bool,
	// Window size in points at the zoom, as of the last build.
	_layout_size:   [2]f32,
	// Set during the first of two builds, which lays out boxes without drawing.
	_is_unseen:     bool,
	_last_frame:    time.Tick,
	_frame_start:   time.Tick,
}

// The current window's native window, whose frame the app builds now.
native_window: ^platform.Native_Window

zoom: f32 = 1

// Total frames drawn across all windows.
frame_count: int

_windows: [dynamic]^Window
_current: ^Window
_has_menu: bool
// Windows outlive the frame that opened them, so they use this allocator, never the caller's.
_heap: runtime.Allocator

@(init)
_start_windows :: proc "contextless" () {
	_heap = {
		procedure = runtime.heap_allocator_proc,
	}
	_windows.allocator = _heap
}

// Runs the app until it quits.
run :: proc(config: Config, frame: proc()) {
	context.logger = _to_logger()
	dev.start()
	if dev.capture_path != "" {
		_capture(config, frame)
		return
	}

	_open_new_window(MAIN_WINDOW, config, frame, _run_frame, dev.forced_zoom)
	platform.run()
}

// For an app whose frame proc calls begin_frame and end_frame and runs platform.run itself.
open_main_window :: proc(config: Config, frame: platform.Frame_Proc) {
	context.logger = _to_logger()
	dev.start()
	_open_new_window(MAIN_WINDOW, config, nil, frame, dev.forced_zoom)
}

// Brings an open window to the front. Call it on an event such as a click, not every frame.
open_window :: proc(id: string, config: Config, frame: proc()) {
	if window := _find_window(id); window != nil {
		platform.bring_to_front(window._platform)
		// A window draws no frame while it is hidden, so the content draws after it shows.
		platform.request_frame_all()
		return
	}

	kept := _current
	_open_new_window(id, config, frame, _run_frame, 0)
	_use_window(kept)
}

// Closes the window like its close button. The app quits when its last Normal window closes.
close_window :: proc(id: string) {
	if window := _find_window(id); window != nil do platform.close_window(window._platform)
}

// True while the window with this id is open.
is_window_open :: proc(id: string) -> bool {
	return _find_window(id) != nil
}

// The window whose frame the app is building now.
current_window :: proc() -> ^Window {
	return _current
}

// bundle.sh copies resources/ into the .app. Without a .app, the binary reads resources/ beside it.
resource_path :: proc(name: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({platform.resource_folder(), "/", name}, allocator)
}
