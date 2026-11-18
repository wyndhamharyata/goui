package app

import "../dev"
import "../images"
import "../platform"
import "../render"
import "core:fmt"
import "core:time"

HEADLESS_SETTLE_FRAMES :: 120
HEADLESS_LOAD_WAIT :: 5 * time.Second

// For the headless package and THOR_CAPTURE: platform.step_headless runs each frame in memory.
// appearance replaces the system appearance. Later windows have no screen either.
_open_headless :: proc(
	config: Config,
	frame: proc(),
	scale: f32 = 2,
	zoom_wanted: f32 = 1,
	appearance: platform.Appearance = .Dark,
) {
	platform.start_headless(scale, appearance)
	_open_new_window(MAIN_WINDOW, config, frame, _run_frame, zoom_wanted)
}

_close_headless :: proc() {
	_use_window(nil)
	for window in _windows do _destroy_window(window)
	clear(&_windows)
	platform.stop_headless()
	native_window = nil
	zoom = 1
	render.use_target(nil)
}

// Runs frames until no window wants one and no image is loading, or until it hits a limit.
_settle_headless :: proc() {
	load_deadline := time.tick_add(time.tick_now(), HEADLESS_LOAD_WAIT)
	for frame := 0; frame < HEADLESS_SETTLE_FRAMES; {
		is_wanted := platform.step_headless(nil)
		if images.is_loading() && time.tick_diff(time.tick_now(), load_deadline) > 0 {
			time.sleep(time.Millisecond)
			continue
		}
		if !is_wanted do return
		frame += 1
	}
}

// Between headless frames, it points read_pixels and the globals here at the window with this id.
_use_headless_window :: proc(id: string) -> bool {
	window := _find_window(id)
	if window == nil do return false

	_use_window(window)

	return true
}

// THOR_CAPTURE: writes a PNG after the app settles and its clock moves THOR_CAPTURE_SECONDS more.
_capture :: proc(config: Config, frame: proc()) {
	// _open_headless opens the main window, which _open_new_window sizes from dev.window_size.
	at := dev.forced_zoom if dev.forced_zoom > 0 else 1
	_open_headless(config, frame, zoom_wanted = at)
	defer _close_headless()

	_settle_headless()
	for _ in 0 ..< int(dev.capture_duration / platform.HEADLESS_FRAME) do platform.step_headless(nil)

	_use_headless_window(MAIN_WINDOW)
	pixels, size := render.read_pixels(context.temp_allocator)
	if !images.write_png(dev.capture_path, pixels, size) {
		fmt.eprintfln("app: can't write the capture to %s", dev.capture_path)
		return
	}
	fmt.printfln("captured %dx%d to %s", size.x, size.y, dev.capture_path)
}
