package images

import "../platform"
import "base:runtime"
import "core:hash"
import "core:math"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import MTL "vendor:darwin/Metal"

MAX_IMAGE_BYTES :: 64 * 1024 * 1024

WORKER_COUNT :: 6

FAILED_RETRY_WAIT :: 30 * time.Second

FADE_IN_DURATION :: 250 * time.Millisecond

// Texture sizes round up to a multiple of this, so a box that grows a few pixels keeps its texture.
TEXTURE_SIZE_STEP_PX :: 100

_CROP_KEY_STEPS :: 100
_CROP_ASPECT_SHIFT :: 40
_CROP_FOCUS_SHIFT :: 52

_Phase :: enum {
	Waiting,
	Loading,
	Ready,
	Failed,
}

_Entry :: struct {
	phase:            _Phase,
	url:              string,
	size_px:          int,
	texture:          ^MTL.Texture,
	last_drawn_frame: int,
	ready_time:       time.Tick,
	failed_time:      time.Tick,
	family:           u64,
	had_stand_in:     bool,
	color:            Color,
	crop:             Crop,
	bytes:            int,
}

Crop :: struct {
	aspect:  f32,
	focus_y: f32,
}

Color :: struct {
	rgb:       [3]f32,
	vividness: f32,
}

// Runs on a worker thread and returns the path of a file that holds the image at the URL.
Fetch_Proc :: #type proc(url: string) -> (path: string, ok: bool)

// Returns the part of a URL that names the image at any size, so one loaded size can replace another.
Family_Proc :: #type proc(url: string) -> string

// Loads a URL's image. An app that downloads images sets it in main, before app.run.
fetch: Fetch_Proc = read_file

// Names a URL's image family. An app that downloads images sets it in main, before app.run.
to_family: Family_Proc = to_same_family

// The URL as a file path, for images that are files.
read_file :: proc(url: string) -> (path: string, ok: bool) {
	if !strings.has_prefix(url, "/") do return "", false

	return url, true
}

// A URL that names its image at any size, so one loaded size can replace another.
to_same_family :: proc(url: string) -> string {
	return url
}

_Job :: struct {
	key:     u64,
	url:     string,
	size_px: int,
	crop:    Crop,
	texture: ^MTL.Texture,
	color:   Color,
}

_state: struct {
	is_started:    bool,
	// The cache lives past the frame that filled it, so it uses this allocator, never the caller's.
	allocator:     runtime.Allocator,
	entries:       map[u64]^_Entry,
	waiting:       [dynamic]u64,
	loading_count: int,
	pool:          thread.Pool,
	mutex:         sync.Mutex,
	finished:      [dynamic]^_Job,
	families:      map[u64]u64,
	frame_index:   int,
	is_animating:  bool,
}

start :: proc() {
	if _state.is_started do return

	_state.is_started = true
	_state.allocator = runtime.heap_allocator()
	_state.entries = make(map[u64]^_Entry, 64, _state.allocator)
	_state.families = make(map[u64]u64, 32, _state.allocator)
	_state.waiting.allocator = _state.allocator
	_state.finished.allocator = _state.allocator
	thread.pool_init(&_state.pool, _state.allocator, WORKER_COUNT)
	thread.pool_start(&_state.pool)
}

begin_frame :: proc() {
	_state.frame_index += 1
	_state.is_animating = false

	_take_finished()
	for _ in thread.pool_pop_done(&_state.pool) {}
	_start_waiting()
	_unload_extra()
}

is_animating :: proc() -> bool {
	return _state.is_animating
}

// True while an image the frame asked for is still loading.
is_loading :: proc() -> bool {
	return _state.loading_count > 0 || len(_state.waiting) > 0
}

// The image cropped to fill size_px, with the region of the texture that fills it. It loads at
// to_texture_size_px of size_px's longer side, so a box that grows a few pixels keeps its texture.
// focus_y picks the part that stays when the image is cropped: 0 is its top, 0.5 its middle, 1 its bottom.
load_filling_texture :: proc(
	url: string,
	size_px: [2]f32,
	focus_y: f32 = 0.5,
) -> (
	texture: ^MTL.Texture,
	uv: [4]f32,
	opacity: f32,
) {
	if size_px.x <= 0 || size_px.y <= 0 do return

	// The cache keys on the crop, so the aspect snaps to the nearest quarter step; a box that springs past square keeps its square crop.
	aspect := math.round(size_px.x / size_px.y * 4) / 4
	loaded_px := f32(to_texture_size_px(max(size_px.x, size_px.y)))
	texture, opacity = load_texture(url, {loaded_px, loaded_px}, {aspect, focus_y})
	if texture == nil do return

	uv = _to_fill_uv(size_px, f32(texture->width()) / f32(texture->height()), focus_y)

	return
}

// The part of a texture, whose width over its height is texture_ratio, that fills the box.
_to_fill_uv :: proc(size_px: [2]f32, texture_ratio: f32, focus_y: f32 = 0.5) -> [4]f32 {
	box_ratio := size_px.x / size_px.y
	if abs(box_ratio - texture_ratio) < 0.01 do return {0, 0, 1, 1}

	if texture_ratio > box_ratio {
		width := box_ratio / texture_ratio
		return {(1 - width) / 2, 0, (1 + width) / 2, 1}
	}

	height := texture_ratio / box_ratio
	top := (1 - height) * focus_y

	return {0, top, 1, top + height}
}

// The size, in pixels, of the texture load_filling_texture loads for a box box_size_px across: rounded up
// to TEXTURE_SIZE_STEP_PX. An app that puts the size in a URL asks for the same number.
to_texture_size_px :: proc(box_size_px: f32) -> int {
	// Whole pixels first, so float noise just over a step keeps the step.
	px := max(1, int(box_size_px))

	return (px + TEXTURE_SIZE_STEP_PX - 1) / TEXTURE_SIZE_STEP_PX * TEXTURE_SIZE_STEP_PX
}

// The image at url, sized to size_px, with the opacity of its fade in. A square is {n, n}.
load_texture :: proc(
	url: string,
	size_px: [2]f32,
	crop := Crop{},
) -> (
	texture: ^MTL.Texture,
	opacity: f32,
) {
	size := int(math.ceil(max(size_px.x, size_px.y)))
	key := hash.fnv64a(transmute([]u8)url) ~ u64(size) ~ _to_crop_key(crop)
	entry := _watch_entry(key, url, size, crop)
	entry.last_drawn_frame = _state.frame_index

	if entry.phase != .Ready {
		if stand_in, has_stand_in := _find_stand_in(entry.family, key, crop); has_stand_in {
			return _use_stand_in(key, entry, stand_in), 1
		}
	}

	switch entry.phase {
	case .Waiting:
		append(&_state.waiting, key)
	case .Loading:
	case .Failed:
		if time.tick_diff(entry.failed_time, platform.now()) > FAILED_RETRY_WAIT do entry.phase = .Waiting
	case .Ready:
		if entry.had_stand_in do return entry.texture, 1

		return entry.texture, _to_fade_in_opacity(entry)
	}

	return nil, 0
}

// The entry for the key, made when the frame asks for it first.
_watch_entry :: proc(key: u64, url: string, size_px: int, crop: Crop) -> ^_Entry {
	if entry, ok := _state.entries[key]; ok do return entry

	entry := new(_Entry, _state.allocator)
	entry.url = strings.clone(url, _state.allocator)
	entry.size_px = size_px
	entry.crop = crop
	entry.family = _to_family(url)
	_state.entries[key] = entry

	return entry
}

// Draws the stand-in in place of the image that is still loading, and asks for the image.
_use_stand_in :: proc(key: u64, entry: ^_Entry, stand_in: ^_Entry) -> ^MTL.Texture {
	entry.had_stand_in = true
	stand_in.last_drawn_frame = _state.frame_index

	if entry.phase == .Waiting do append(&_state.waiting, key)

	return stand_in.texture
}

// An image that had a stand-in appears at once; one that loads in view fades in.
_to_fade_in_opacity :: proc(entry: ^_Entry) -> f32 {
	opacity := min(1, f32(time.tick_diff(entry.ready_time, platform.now())) / f32(FADE_IN_DURATION))
	if opacity < 1 do _state.is_animating = true

	return opacity
}

// Which crop an entry is for, as the bits of its key.
_to_crop_key :: proc(crop: Crop) -> u64 {
	aspect_bits := u64(crop.aspect * _CROP_KEY_STEPS) << _CROP_ASPECT_SHIFT
	focus_bits := u64(crop.focus_y * _CROP_KEY_STEPS) << _CROP_FOCUS_SHIFT

	return aspect_bits | focus_bits
}

_to_family :: proc(url: string) -> u64 {
	family := url
	if !strings.has_prefix(url, "/") do family = to_family(url)

	return hash.fnv64a(transmute([]u8)family)
}

// The loaded entry of the same family and crop, which draws until the image asked for is ready.
_find_stand_in :: proc(family, key: u64, crop: Crop) -> (^_Entry, bool) {
	stand_in_key, ok := _state.families[family]
	if !ok || stand_in_key == key do return nil, false

	stand_in := _state.entries[stand_in_key]
	if stand_in.crop != crop do return nil, false

	return stand_in, true
}

_start_waiting :: proc() {
	#reverse for key in _state.waiting {
		if _state.loading_count >= WORKER_COUNT do break

		entry := _state.entries[key] or_else nil
		is_wanted := entry != nil && entry.phase == .Waiting && _is_on_screen(entry)
		if !is_wanted do continue

		entry.phase = .Loading
		_state.loading_count += 1
		thread.pool_add_task(&_state.pool, _state.allocator, _fetch_image, _to_job(entry, key))
	}

	clear(&_state.waiting)
}

_to_job :: proc(entry: ^_Entry, key: u64) -> ^_Job {
	job := new(_Job, _state.allocator)
	job^ = _Job {
		key     = key,
		url     = strings.clone(entry.url, _state.allocator),
		size_px = entry.size_px,
		crop    = entry.crop,
	}

	return job
}

_take_finished :: proc() {
	sync.guard(&_state.mutex)

	for job in _state.finished {
		_state.loading_count -= 1
		entry := _state.entries[job.key]

		if job.texture == nil {
			entry.phase = .Failed
			entry.failed_time = platform.now()
		} else {
			_mark_loaded(entry, job)
		}

		delete(job.url, _state.allocator)
		free(job, _state.allocator)
	}

	clear(&_state.finished)
}

_mark_loaded :: proc(entry: ^_Entry, job: ^_Job) {
	entry.phase = .Ready
	entry.texture = job.texture
	entry.bytes = int(job.texture->width() * job.texture->height()) * _BYTES_PER_PIXEL
	entry.color = job.color
	entry.ready_time = platform.now()
	_state.families[entry.family] = job.key
}

_Eviction_Candidate :: struct {
	key:              u64,
	last_drawn_frame: int,
}

_unload_extra :: proc() {
	ready_bytes := 0
	for _, entry in _state.entries do if entry.phase == .Ready do ready_bytes += entry.bytes

	if ready_bytes <= MAX_IMAGE_BYTES do return

	for candidate in _to_eviction_candidates() {
		if ready_bytes <= MAX_IMAGE_BYTES do break

		ready_bytes -= _unload_entry(candidate.key)
	}
}

// The ready images that are off screen, the one unneeded the longest first.
_to_eviction_candidates :: proc() -> []_Eviction_Candidate {
	candidates := make([dynamic]_Eviction_Candidate, context.temp_allocator)
	for key, entry in _state.entries {
		if entry.phase == .Ready && !_is_on_screen(entry) {
			append(&candidates, {key, entry.last_drawn_frame})
		}
	}

	slice.sort_by(
		candidates[:],
		proc(a, b: _Eviction_Candidate) -> bool {return a.last_drawn_frame < b.last_drawn_frame},
	)

	return candidates[:]
}

// Frees a ready image and returns the bytes its texture held.
_unload_entry :: proc(key: u64) -> int {
	entry := _state.entries[key]
	bytes := entry.bytes
	if _state.families[entry.family] == key do delete_key(&_state.families, entry.family)

	// A command buffer keeps the textures it draws alive until the GPU finishes.
	entry.texture->release()
	delete(entry.url, _state.allocator)
	free(entry, _state.allocator)
	delete_key(&_state.entries, key)

	return bytes
}

_is_on_screen :: proc(entry: ^_Entry) -> bool {
	return entry.last_drawn_frame >= _state.frame_index - 1
}

list_counts :: proc() -> (ready, total: int) {
	for _, entry in _state.entries do if entry.phase == .Ready do ready += 1

	return ready, len(_state.entries)
}

find_color :: proc(url: string) -> (Color, bool) {
	key, ok := _state.families[_to_family(url)]
	if !ok do return {}, false

	return _state.entries[key].color, true
}
