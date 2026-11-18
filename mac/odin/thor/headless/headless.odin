package headless

import "../app"
import "../kit"
import "../platform"
import "core:time"

DEFAULT_SIZE :: [2]f32{1000, 700}

Options :: struct {
	// In points. DEFAULT_SIZE when zero.
	size:       [2]f32,
	// Pixels per point. 2 when zero.
	scale:      f32,
	// Defaults to 1 when zero.
	zoom:       f32,
	// .System keeps the app's kit.appearance; if that is .System too, the window is dark.
	appearance: platform.Appearance,
}

_session: struct {
	kept_appearance: platform.Appearance,
	// The window that has the keyboard: the last one the test clicked, else the main window.
	key_window:      ^app.Window,
	// Held down by hold and hold_key until release.
	is_holding: bool,
	held_keys:  bit_set[0 ..< 128],
}

// Draws every app window into memory, never touching the person's keyboard, mouse, or clipboard.
// Call close when done. Only one app runs headless at a time.
open :: proc(frame: proc(), options: Options = {}) {
	_session = {
		kept_appearance = kit.appearance,
	}
	if options.appearance != .System do kit.appearance = options.appearance

	size := options.size if options.size != {} else DEFAULT_SIZE
	scale := options.scale if options.scale > 0 else 2
	zoom := options.zoom if options.zoom > 0 else 1
	app._open_headless({size = size}, frame, scale, zoom)
	app._settle_headless()
}

// Closes the windows created by open, and restores kit.appearance.
close :: proc() {
	app._close_headless()
	kit.appearance = _session.kept_appearance
}

// Runs frames until no window asks for one and no image is loading. Input and read calls run it first.
settle :: proc() {
	app._settle_headless()
}

// Moves the clock by duration and runs a frame each 1/60 s, so a toast fades or an image fades in.
wait :: proc(duration: time.Duration) {
	for _ in 0 ..< int((duration + platform.HEADLESS_FRAME / 2) / platform.HEADLESS_FRAME) do platform.step_headless(nil)
}

// Closes the window like its close button.
close_window :: proc(id: string) {
	settle()
	app.close_window(id)
	settle()
}
