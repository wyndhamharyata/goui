// Keeps one audio path playing. It builds the path again when the output changes, a start fails,
// or the callbacks stop, and it plays the newest sound once the last change has faded.
package engine

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import NS "core:sys/darwin/Foundation"

Status :: enum {
	stopped,
	starting,
	running,
	waiting_to_retry,
}

RETRY_DELAYS_SECONDS := [3]f64{0.3, 1, 3}
REBUILD_WAITS_SECONDS := [5]f64{0.3, 2, 5, 15, 60}
CALLBACK_WATCH_SECONDS :: 2.0
STEADY_RUN_SECONDS :: 20.0
RESTART_SETTLE_SECONDS :: 0.3
FADE_WAIT_SECONDS :: 0.005
// Below this the tap is quiet, at about -80 dBFS.
IDLE_PEAK_LINEAR :: f32(1e-4)
// The level is read at about 20 Hz, so a meter never drains between the frame's builds.
METER_READ_SECONDS :: 0.05

Engine :: struct {
	status:     Status,
	last_error: string,
	sound:      Sound,

	// The built path, owned while it runs.
	path: ^Built_Path,

	// Set by the Core Audio listener thread, read on the app's thread.
	is_output_changed:      b32,
	is_sample_rate_changed: b32,
	overload_count:         int,

	// The build runs on its own thread, because the first one waits at the permission prompt.
	mutex:       sync.Mutex,
	is_building: bool,
	has_result:  bool,
	result_path: ^Built_Path,
	result_error: string,

	// The callback watch.
	watched_callback_count: u64,
	silent_watch_count:     int,
	watch_at:               time.Tick,
	retry_at:               time.Tick,
	running_since:          time.Tick,
	rebuild_count:          int,
	failed_start_count:     int,

	// Meters are read once a frame.
	last_meter_at:       time.Tick,
	last_callback_count: u64,
	callbacks_per_second: f64,
	level_read_at:       time.Tick,
	level_read_db:       f64,

	// A sound change that came while a fade still ran waits here.
	is_sound_pending: b32,
	is_accepting_build: bool,
}

Build_Request :: struct {
	engine:    ^Engine,
	preamp_db: f64,
	enabled:   bool,
	bands:     []Band,
}

init :: proc(engine: ^Engine, sound: Sound) {
	engine.status = .stopped
	engine.sound = sound
	engine.is_accepting_build = true
}

// Starts the path if it is not building or running. The build runs on its own thread.
start :: proc(engine: ^Engine) {
	sync.lock(&engine.mutex)
	is_busy := engine.is_building || engine.path != nil
	if is_busy {
		sync.unlock(&engine.mutex)
		return
	}

	engine.is_accepting_build = true
	engine.status = .starting
	request := new(Build_Request)
	request.engine = engine
	request.preamp_db = engine.sound.preamp_db
	request.enabled = engine.sound.enabled
	request.bands = clone_bands(engine.sound.bands[:])
	engine.is_building = true
	sync.unlock(&engine.mutex)

	thread.create_and_start_with_poly_data(request, build_thread)
}

clone_bands :: proc(bands: []Band) -> []Band {
	if len(bands) == 0 do return nil

	clone := make([]Band, len(bands))
	copy(clone, bands)

	return clone
}

build_thread :: proc(request: ^Build_Request) {
	arena: runtime.Arena
	if arena_err := runtime.arena_init(&arena, 1 << 22, context.allocator); arena_err == .None {
		context.temp_allocator = runtime.arena_allocator(&arena)
	}
	defer runtime.arena_destroy(&arena)

	pool := NS.AutoreleasePool.alloc()->init()

	path, err := build_path(request.preamp_db, request.enabled, request.bands)
	engine := request.engine

	sync.lock(&engine.mutex)
	engine.result_path = path
	if err != "" do engine.result_error = strings.clone(err, context.allocator)
	engine.has_result = true
	engine.is_building = false
	sync.unlock(&engine.mutex)

	pool->drain()
	delete(request.bands)
	free(request)
}

stop :: proc(engine: ^Engine) {
	sync.lock(&engine.mutex)
	engine.is_accepting_build = false
	sync.unlock(&engine.mutex)

	stop_path(engine)
	engine.rebuild_count = 0
	engine.failed_start_count = 0
	engine.status = .stopped
	engine.is_sound_pending = false
}

// Stops the path and frees the sound, for a new sound and a quiet start.
reset :: proc(engine: ^Engine) {
	stop(engine)
	if engine.sound.bands != nil do delete(engine.sound.bands)
	engine.sound = {}
	if engine.last_error != "" do delete(engine.last_error)
	engine.last_error = ""
}

// A person asked for this one, so it starts at once and the waits start over.
restart_by_hand :: proc(engine: ^Engine) {
	engine.rebuild_count = 0
	rebuild(engine, "Restarting by hand", RESTART_SETTLE_SECONDS)
}

set_sound :: proc(engine: ^Engine, sound: Sound) {
	if engine.sound.bands != nil do delete(engine.sound.bands)
	engine.sound = sound

	if engine.path != nil do send_sound(engine)
}

send_sound :: proc(engine: ^Engine) {
	if engine.path == nil do return

	path := engine.path
	played_preamp_db, render_bands, ok, _ := to_render_sound(
		engine.sound.enabled,
		engine.sound.preamp_db,
		engine.sound.bands[:],
		context.temp_allocator,
	)
	if !ok do return

	is_taken := render_try_set_sound(path.render, played_preamp_db, render_bands)
	if !is_taken do engine.is_sound_pending = true
}

rebuild :: proc(engine: ^Engine, reason: string, wait_seconds: f64) {
	if engine.status == .stopped do return

	stop_path(engine)
	engine.status = .waiting_to_retry
	engine.last_error = strings.clone(reason, context.allocator)
	engine.retry_at = time.tick_add(time.tick_now(), time.Duration(wait_seconds * f64(time.Second)))

	fmt.printfln("goui engine: %s Starting again in %.1f s.", reason, wait_seconds)
}

// A path that ran a long time starts over at once. One that stopped straight away waits longer each time.
read_rebuild_wait :: proc(engine: ^Engine) -> f64 {
	ran_seconds := 0.0
	if engine.running_since != {} {
		ran_seconds = time.duration_seconds(time.tick_diff(engine.running_since, time.tick_now()))
	}
	if ran_seconds >= STEADY_RUN_SECONDS do engine.rebuild_count = 0

	index := min(engine.rebuild_count, len(REBUILD_WAITS_SECONDS) - 1)
	engine.rebuild_count += 1

	return REBUILD_WAITS_SECONDS[index]
}

stop_path :: proc(engine: ^Engine) {
	if engine.path == nil do return

	remove_listeners(engine, engine.path)
	teardown_path(engine.path)
	free(engine.path)
	engine.path = nil
	engine.running_since = {}
	engine.silent_watch_count = 0
	engine.is_sound_pending = false
}

// Reads a finished build, retries, and watches the running path. Call it once a frame.
tick :: proc(engine: ^Engine) {
	take_build_result(engine)
	handle_changes(engine)

	switch engine.status {
	case .waiting_to_retry:
		if time.tick_diff(time.tick_now(), engine.retry_at) <= 0 do start(engine)
	case .running:
		watch_callbacks(engine)
		if engine.is_sound_pending do retry_pending_sound(engine)
	case .stopped, .starting:
	}
}

take_build_result :: proc(engine: ^Engine) {
	sync.lock(&engine.mutex)
	if !engine.has_result {
		sync.unlock(&engine.mutex)
		return
	}

	path := engine.result_path
	err := engine.result_error
	is_accepting := engine.is_accepting_build
	engine.result_path = nil
	engine.result_error = ""
	engine.has_result = false
	sync.unlock(&engine.mutex)

	if !is_accepting {
		if path != nil {
			teardown_path(path)
			free(path)
		}
		return
	}

	if path == nil {
		// A failed start retries on a short, growing wait.
		index := min(engine.failed_start_count, len(RETRY_DELAYS_SECONDS) - 1)
		engine.failed_start_count += 1
		engine.status = .waiting_to_retry
		engine.last_error = err
		engine.retry_at = time.tick_add(time.tick_now(), time.Duration(RETRY_DELAYS_SECONDS[index] * f64(time.Second)))
		fmt.printfln("goui engine could not start: %s. Trying again in %.1f s.", err, RETRY_DELAYS_SECONDS[index])
		return
	}

	engine.path = path
	engine.status = .running
	engine.failed_start_count = 0
	engine.silent_watch_count = 0
	engine.watched_callback_count = 0
	engine.running_since = time.tick_now()
	engine.watch_at = time.tick_add(engine.running_since, time.Duration(CALLBACK_WATCH_SECONDS * f64(time.Second)))
	engine.last_meter_at = engine.running_since
	engine.last_callback_count = 0
	engine.callbacks_per_second = 0
	engine.level_read_at = {}
	engine.level_read_db = -60
	add_listeners(engine, path)
	send_sound(engine)

	fmt.printfln(
		"goui engine plays at %.0f Hz, %d channels, %d frame buffer",
		path.sample_rate_hz,
		path.tap_channel_count,
		read_buffer_frame_count(path.aggregate_id),
	)
}

read_buffer_frame_count :: proc(device: u32) -> u32 {
	frame_count: u32
	status := read_property(
		device,
		SELECTOR_BUFFER_FRAME_SIZE,
		SCOPE_GLOBAL,
		ELEMENT_MAIN,
		&frame_count,
		size_of(frame_count),
	)
	if status != 0 do return 0

	return frame_count
}

handle_changes :: proc(engine: ^Engine) {
	if engine.status != .running do return

	was_output := sync.atomic_load(&engine.is_output_changed)
	was_sample_rate := sync.atomic_load(&engine.is_sample_rate_changed)
	if !was_output && !was_sample_rate do return

	sync.atomic_store(&engine.is_output_changed, false)
	sync.atomic_store(&engine.is_sample_rate_changed, false)

	if was_output do rebuild(engine, "The default output changed.", RESTART_SETTLE_SECONDS)
	else do rebuild(engine, "The sample rate of the output changed.", RESTART_SETTLE_SECONDS)
}

watch_callbacks :: proc(engine: ^Engine) {
	if time.tick_diff(time.tick_now(), engine.watch_at) > 0 do return

	count := render_read_callback_count(engine.path.render)
	// The peak is read every window, so a stall is judged on this window's sound alone.
	peak := render_read_watch_peak(engine.path.render)

	if count != engine.watched_callback_count {
		engine.silent_watch_count = 0
		engine.watched_callback_count = count
		engine.watch_at = time.tick_add(time.tick_now(), time.Duration(CALLBACK_WATCH_SECONDS * f64(time.Second)))
		return
	}

	// The Mac plays nothing, so it stops the device. The callback is started again in place,
	// which keeps the filters and catches the sound the moment it returns.
	if peak <= IDLE_PEAK_LINEAR {
		if !restart_io_proc(engine.path) {
			rebuild(engine, "Starting the audio callback failed.", read_rebuild_wait(engine))
			return
		}

		engine.watch_at = time.tick_add(time.tick_now(), time.Duration(CALLBACK_WATCH_SECONDS * f64(time.Second)))
		return
	}

	// Sound still flows with no callbacks. A device that wakes or settles on a new rate can miss
	// one window, so only the second means a hang.
	engine.silent_watch_count += 1
	if engine.silent_watch_count < 2 {
		engine.watch_at = time.tick_add(time.tick_now(), time.Duration(CALLBACK_WATCH_SECONDS * f64(time.Second)))
		return
	}

	rebuild(engine, "The audio callbacks stopped.", read_rebuild_wait(engine))
}

retry_pending_sound :: proc(engine: ^Engine) {
	engine.is_sound_pending = false
	send_sound(engine)
}

// The output peak in dBFS, for the level bar. A frame that builds twice, as one with mouse
// events does, must not empty the peak on its second read, so the reading is kept for a while.
read_level_db :: proc(engine: ^Engine) -> (level_db: f64, ok: bool) {
	if engine.path == nil do return 0, false

	now := time.tick_now()
	if time.duration_seconds(time.tick_diff(engine.level_read_at, now)) < METER_READ_SECONDS {
		return engine.level_read_db, true
	}

	meters := render_read_meters(engine.path.render)

	elapsed_seconds := time.duration_seconds(time.tick_diff(engine.last_meter_at, now))
	if elapsed_seconds > 0 {
		callbacks := meters.callback_count - engine.last_callback_count
		engine.callbacks_per_second = f64(callbacks) / elapsed_seconds
	}
	engine.last_meter_at = now
	engine.last_callback_count = meters.callback_count

	peak := f64(meters.output_peak_linear)
	level_db = -60 if peak <= 0.000001 else 20 * math.log10(peak)

	engine.level_read_db = level_db
	engine.level_read_at = now

	return level_db, true
}

// Copies the last frames the engine played, mixed to mono, for the spectrum.
read_scope :: proc(engine: ^Engine, samples: []f32) -> bool {
	if engine.path == nil do return false

	render_read_scope(engine.path.render, samples)

	return true
}

read_clipped :: proc(engine: ^Engine) -> bool {
	if engine.path == nil do return false

	meters := render_read_meters(engine.path.render)

	return meters.clipped_sample_count > 0
}

read_callbacks_per_second :: proc(engine: ^Engine) -> f64 {
	return engine.callbacks_per_second
}
