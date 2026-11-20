package platform

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import "core:time"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"

// A background app, or one with no visible window, runs frames from a timer instead of the link.
_FRAME_SECONDS :: 1.0 / 60

OCCLUSION_VISIBLE :: 1 << 1

HEADLESS_FRAME :: time.Second / 60

HEADLESS_START :: time.Tick{1_000_000_000_000}

// macOS's default accent, used by a window with no screen instead of the person's.
HEADLESS_ACCENT :: [4]f32{0x0a / 255.0, 0x84 / 255.0, 1, 1}

// A window with no screen: the 28 points a title bar covers, which headless snapshots keep.
HEADLESS_SAFE_INSETS :: [4]f32{0, 28, 0, 0}

_headless: struct {
	// stop_headless keeps it, because the renderer starts only once and holds this device.
	device:     ^MTL.Device,
	is_on:      bool,
	now:        time.Tick,
	appearance: Appearance,
	scale:      f32,
	clipboard:  string,
}

// The clock thor's animations read. With no window, it moves only as frames run.
now :: proc "contextless" () -> time.Tick {
	if _headless.is_on do return _headless.now

	return time.tick_now()
}

is_headless :: proc "contextless" () -> bool {
	return _headless.is_on
}

// Reads events until quit is called or the last Normal window closes.
run :: proc() {
	for !_state.is_quitting && (_state.activation == .Accessory || _has_normal_window()) {
		pool := NS.AutoreleasePool.alloc()->init()
		event := _next_event()

		if event != nil && !_apply_event(event) do _state.app->sendEvent(event)
		_release_closed()

		pool->drain()
	}
}

// Requests another frame for the current window.
_request_frame :: proc "contextless" () {
	if window := current_window(); window != nil do _request_frame_of(window)
}

// Asks for a frame of the current window after this long.
_request_frame_after :: proc(after: time.Duration) {
	// With no window, the test moves the clock and runs the frames itself.
	if _headless.is_on do return

	window := current_window()
	if window == nil || window.is_closed do return

	delay_seconds := max(0, time.duration_seconds(after))
	fire_date := objc_send(
		^NS.Date,
		NS.Date,
		"dateWithTimeIntervalSinceNow:",
		NS.TimeInterval(delay_seconds),
	)

	// A frame due later than this one stays as it is.
	if window._timer != nil {
		pending := objc_send(^NS.Date, window._timer, "fireDate")
		if objc_send(NS.TimeInterval, pending, "timeIntervalSinceDate:", fire_date) <= 0 do return

		objc_send(nil, window._timer, "invalidate")
	}

	window._timer = _start_timer(window._target, delay_seconds, intrinsics.objc_find_selector("timerFired:"), false)
}

// Asks every window for a frame. Worker threads call it.
request_frame_all :: proc "contextless" () {
	if _headless.is_on || _state.app == nil do return

	// Worker threads have no autorelease pool, so make one for this event.
	pool := NS.AutoreleasePool.alloc()->init()
	defer pool->drain()

	event := NS.Event.otherEventWithType(.ApplicationDefined, {0, 0}, {}, 0, 0, nil, 0, 0, 0)
	_state.app->postEvent(event, true)
}

quit :: proc() {
	_state.is_quitting = true
	request_frame_all()
}

// For headless and THOR_CAPTURE: new windows never show, and step_headless runs frames in memory.
// appearance replaces the system appearance. The person's clipboard and settings stay untouched.
start_headless :: proc(scale: f32, appearance: Appearance) {
	if _headless.device == nil do _headless.device = MTL.CreateSystemDefaultDevice()
	_headless.is_on = true
	// The same start every run, so anything that reads the clock, such as a spinner, draws the same.
	_headless.now = HEADLESS_START
	_headless.appearance = appearance
	_headless.scale = scale
	_state.odin_context = context
}

// Frees every window and leaves headless mode.
stop_headless :: proc() {
	for window in _state.windows {
		window.is_closed = true
		window._is_forgotten = true
	}
	_release_closed()
	_state.current = nil
	delete(_headless.clipboard)
	_headless = {
		device = _headless.device,
	}
}

// Moves the clock by HEADLESS_FRAME and runs every open window. input gets the events.
step_headless :: proc(input: ^Native_Window, events: ..Event) -> bool {
	pool := NS.AutoreleasePool.alloc()->init()
	defer pool->drain()

	_headless.now = time.tick_add(_headless.now, HEADLESS_FRAME)
	if input != nil && !input.is_closed {
		for event in events do append(&input.events, _to_kept_event(event, input))
	}

	is_wanted := false
	// A frame may open a window, which joins in from the next step.
	count := len(_state.windows)
	for index in 0 ..< count {
		window := _state.windows[index]
		if window.is_closed do continue

		is_wanted = _step_window(window) || is_wanted
	}
	_state.current = nil
	_release_closed()

	return is_wanted
}

// True while keys arrive as text and commands for a text field in the current window.
is_text_input :: proc() -> bool {
	window := current_window()

	return window != nil && window.is_text_input
}

_next_event :: proc() -> ^NS.Event {
	return _state.app->nextEventMatchingMask(
		NS.EventMaskAny,
		NS.Date.distantFuture(),
		NS.DefaultRunLoopMode,
		true,
	)
}

_request_every_frame :: proc "contextless" () {
	for window in _state.windows do _request_frame_of(window)
}

_request_frame_of :: proc "contextless" (window: ^Native_Window) {
	window._is_frame_requested = true
	if window._is_link_running || window.is_closed || _headless.is_on do return

	window._is_link_running = true

	is_visible := objc_send(NS.UInteger, window.ns_window, "occlusionState") & OCCLUSION_VISIBLE != 0

	// The display link keeps the pace of a visible window, in an accessory app too.
	if is_visible {
		objc_send(nil, window._display_link, "setPaused:", NS.BOOL(false))
		return
	}

	window._frame_timer = _start_timer(
		window._target,
		_FRAME_SECONDS,
		intrinsics.objc_find_selector("frameTimerFired:"),
		true,
	)
}

_start_timer :: proc "contextless" (
	target: ^_Target,
	seconds: f64,
	selector: NS.SEL,
	is_repeating: bool,
) -> ^NS.Timer {
	timer := objc_send(
		^NS.Timer,
		NS.Timer,
		"timerWithTimeInterval:target:selector:userInfo:repeats:",
		NS.TimeInterval(seconds),
		target,
		selector,
		rawptr(nil),
		NS.BOOL(is_repeating),
	)

	main_run_loop := objc_send(^NS.RunLoop, NS.RunLoop, "mainRunLoop")
	objc_send(nil, main_run_loop, "addTimer:forMode:", timer, NS.RunLoopCommonModes)

	return timer
}

_stop_frames :: proc "contextless" (window: ^Native_Window) {
	window._is_link_running = false

	if window._frame_timer != nil {
		objc_send(nil, window._frame_timer, "invalidate")
		window._frame_timer = nil
	} else if window._display_link != nil {
		objc_send(nil, window._display_link, "setPaused:", NS.BOOL(true))
	}
}

_run_frame :: proc(window: ^Native_Window) {
	pool := NS.AutoreleasePool.alloc()->init()
	defer pool->drain()

	_state.current = window
	defer _state.current = nil

	is_resized := _apply_window_size(window)
	_take_pending_changes(window)
	had_input := len(window.events) > 0

	window._is_frame_requested = false
	is_drawn_wanted := window._on_frame()
	// A covered window runs the frames that input or the app's timers ask for, and waits with its animations until it shows.
	// THOR_ACCESSORY and the bench open their window behind the others, and keep drawing it there.
	is_covered := window._frame_timer != nil && !_state.is_accessory
	is_frame_wanted := (is_drawn_wanted && !is_covered) || window._is_frame_requested || is_resized

	_clear_events(window)
	if had_input do _request_windows_that_read_app_state(window)

	// A window with nothing to draw leaves the link or the timer off.
	if is_frame_wanted || !window._is_link_running do return

	_stop_frames(window)
}

// A screen or appearance change between frames arrives as an event the next frame reads.
_take_pending_changes :: proc(window: ^Native_Window) {
	if window._is_screen_changed do append(&window.events, Screen_Change{})
	if window._is_appearance_changed do append(&window.events, Appearance_Change{})

	window._is_screen_changed = false
	window._is_appearance_changed = false
}

// Other windows read the same app state, which this frame's input may have changed.
_request_windows_that_read_app_state :: proc(window: ^Native_Window) {
	for other in _state.windows {
		if other != window do _request_frame_of(other)
	}
}

_clear_events :: proc(window: ^Native_Window) {
	clear(&window.events)
	window._event_arena_index = 1 - window._event_arena_index
	runtime.arena_free_all(&window._event_arena[window._event_arena_index])
}

_has_normal_window :: proc() -> bool {
	for window in _state.windows {
		if window.kind == .Normal && !window.is_closed do return true
	}

	return false
}

// Runs one window's frame, and returns whether it wants another.
_step_window :: proc(window: ^Native_Window) -> bool {
	_state.current = window
	window._is_frame_requested = false

	if window._is_appearance_changed do append(&window.events, Appearance_Change{})
	window._is_appearance_changed = false

	is_wanted := window._on_frame() || window._is_frame_requested
	_clear_events(window)

	return is_wanted
}

// Copies the event's text into the window's event arena, as AppKit events do.
_to_kept_event :: proc(event: Event, window: ^Native_Window) -> Event {
	allocator := _event_allocator(window)
	#partial switch value in event {
	case Key_Press:
		kept := value
		kept.characters = strings.clone(value.characters, allocator)
		return kept
	case Text_Insert:
		return Text_Insert{strings.clone(value.text, allocator)}
	case Text_Command:
		return Text_Command{strings.clone(value.name, allocator)}
	case Menu_Pick:
		return Menu_Pick{strings.clone(value.id, allocator)}
	}

	return event
}
