package dev

import "../platform"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

DEFAULT_BENCH_DURATION :: 20 * time.Second

TEST_TYPING_DELAY :: 1 * time.Second

// Tests drive and read a window through THOR_ settings, never taking the screen.
// THOR_CAPTURE runs headless and writes the PNG THOR_CAPTURE_SECONDS of app time after settling.
capture_path: string
capture_duration: time.Duration
is_bench: bool
bench_duration: time.Duration
_is_startup_mark: bool
is_showing_frames: bool
is_accessory: bool
// THOR_KEEP_FRAME, set by watch.sh, reopens the window where it last was.
_is_keeping_frame: bool
window_size: [2]f32
// THOR_ZOOM sets the zoom at open without saving it; 0 means unset.
forced_zoom: f32
// THOR_APPEARANCE=light or dark overrides the app's appearance.
forced_appearance: platform.Appearance
// Tests set these instead of the person's accessibility settings.
forced_preferences: platform.Preferences
is_forcing_preferences: bool
test_typing: string
started_at: time.Tick
build_durations: [dynamic]time.Duration
frame_starts: [dynamic]time.Tick

_is_started: bool
_frame_start: time.Tick
_first_frame_end: time.Tick
_bench_start: time.Tick
_bench_from: f32
_bench_direction: f32
_is_startup_marked: bool
// The bench and inspector state live past the frame that made them, so they use this allocator.
_heap: runtime.Allocator

@(init)
_start_heap :: proc "contextless" () {
	_heap = {procedure = runtime.heap_allocator_proc}
}

// Reads the THOR_ settings, once per app.
start :: proc() {
	if _is_started do return

	_is_started = true
	_read_switches()
	_read_forced_zoom_and_appearance()
	started_at = time.tick_now()
	if seconds, ok := strconv.parse_f64(os.get_env("THOR_CAPTURE_SECONDS", context.temp_allocator)); ok {
		capture_duration = time.Duration(seconds * f64(time.Second))
	}
	_read_window_size()
}

// The switches that turn a mode on or off.
_read_switches :: proc() {
	capture_path = os.get_env("THOR_CAPTURE", _heap)
	test_typing = os.get_env("THOR_TYPE", _heap)
	is_bench = os.get_env("THOR_BENCH", context.temp_allocator) == "1"
	bench_duration = DEFAULT_BENCH_DURATION
	if seconds, ok := strconv.parse_f64(os.get_env("THOR_BENCH_SECONDS", context.temp_allocator)); ok {
		bench_duration = time.Duration(seconds * f64(time.Second))
	}
	_is_startup_mark = os.get_env("THOR_STARTUP_MARK", context.temp_allocator) == "1"
	_is_keeping_frame = os.get_env("THOR_KEEP_FRAME", context.temp_allocator) == "1"
	is_inspecting = os.get_env("THOR_INSPECT", context.temp_allocator) == "1"
	is_showing_frames = os.get_env("THOR_FRAMES", context.temp_allocator) == "1"
	is_accessory = is_bench || os.get_env("THOR_ACCESSORY", context.temp_allocator) == "1"
}

_read_forced_zoom_and_appearance :: proc() {
	forced_zoom = f32(strconv.parse_f64(os.get_env("THOR_ZOOM", context.temp_allocator)) or_else 0)

	switch os.get_env("THOR_APPEARANCE", context.temp_allocator) {
	case "light":
		forced_appearance = .Light
	case "dark":
		forced_appearance = .Dark
	}
}

// THOR_WINDOW=800x600 sets the main window's size in points.
_read_window_size :: proc() {
	size_text := os.get_env("THOR_WINDOW", context.temp_allocator)
	width_text, _, height_text := strings.partition(size_text, "x")
	width, is_width := strconv.parse_f64(width_text)
	height, is_height := strconv.parse_f64(height_text)
	if is_width && is_height do window_size = {f32(width), f32(height)}
}

_apply_test_typing :: proc() {
	is_typing_due := test_typing != "" && time.tick_since(started_at) > TEST_TYPING_DELAY

	if !is_typing_due do return

	has_context := platform.type_for_test(test_typing)
	fmt.eprintfln("typed %q. The input view has an input context: %v", test_typing, has_context)
	test_typing = ""
}

begin_frame :: proc(start: time.Tick) {
	_frame_start = start
	frame_starts.allocator = _heap
	if is_bench do append(&frame_starts, start)
}

// THOR_STARTUP_MARK prints first-frame once the layout needs no further frame.
_mark_startup :: proc(is_layout_settled: bool) {
	if !_is_startup_mark || _is_startup_marked || !is_layout_settled do return

	_is_startup_marked = true
	fmt.println("first-frame")
}

end_frame :: proc(start: time.Tick) -> (is_bench_done: bool) {
	if !is_bench do clear(&build_durations)
	build_durations.allocator = _heap
	append(&build_durations, time.tick_since(start))
	if _first_frame_end == {} do _first_frame_end = time.tick_now()

	is_bench_done =
		is_bench &&
		_bench_start != {} &&
		time.tick_diff(_bench_start, start) >= bench_duration

	return is_bench_done
}
