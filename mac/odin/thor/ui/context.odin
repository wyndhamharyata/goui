package ui

import "../platform"
import "base:runtime"
import "core:fmt"
import "core:hash"
import "core:log"
import "core:strings"
import "core:time"

// The longest step a frame may advance animation by, so a stall does not jump it.
_MAX_FRAME_SECONDS :: 1.0 / 30

// A clip that cuts nothing, for the window's own boxes.
_NO_CLIP :: [4]f32{0, 0, 1e9, 1e9}

// The state of one window. Each window has its own, and _state points at the one in use.
Context :: struct {
	_boxes:                 map[u64]^Box,
	_values:                map[u64]_Animated_Value,
	// The last frame of each .Fade_In_Out box, by its key.
	_ghosts:                map[u64]_Ghost,
	// The glass boxes of the last drawn frame, which app passes to platform.
	_glass_areas:           [dynamic]platform.Glass_Area,
	_root:                  ^Box,
	_overlay_root:          ^Box,
	_parents:               [dynamic]^Box,
	_frame_index:           int,
	_px_per_pt:             f32,
	_zoom:                  f32,
	_window_size:           [2]f32,
	_safe_insets:           [4]f32,
	_frame_seconds:         f32,
	_mouse:                 [2]f32,
	_hovered_key:           u64,
	_held_key:              u64,
	// The deepest box under the pointer, plus the keys of it and every box around it.
	_pointer_box:           ^Box,
	// The pointer is in the window, and the top box under it is .Through, or no box is under it.
	_is_pointer_through:    bool,
	_hover_chain:           [dynamic]u64,
	_interaction:           Interaction,
	_scroll_keys:           [2]u64,
	_swipe_axis:            Maybe(Axis),
	_undecided_swipe_delta: [2]f32,
	_activated_key:         u64,
	_activated_count:       int,
	_activated_device:      Device,
	// The box a press began on, on the frame it is released wherever the pointer is, as a slider sets on release.
	_released_key:          u64,
	// The box a drag began on, on the frame the drag ends, so the boxes under the pointer take the drop.
	_dropped_from:          u64,
	// The app menu item picked this frame. shortcut: one per frame; keep a list if two picks can share a frame.
	_menu_pick:             string,
	_secondary_key:         u64,
	_secondary_device:      Device,
	_is_secondary_press:    bool,
	_long_pressed_key:      u64,
	_pressed_at:            [2]f32,
	_is_pressed:            bool,
	_cursor:                platform.Cursor,
	_focused_key:           u64,
	_is_focus_moved:        bool,
	_focus_order:           [dynamic]_Focus_Stop,
	// The last focused box in each group, where Tab enters the group again.
	_group_focus:           map[u64]u64,
	_taken_keys:            bit_set[0 ..< 128],
	_pressed_keys:          bit_set[0 ..< 128],
	// The modifiers of each pressed key, so is_key_pressed can match exactly.
	_press_modifiers:       [128]platform.Modifiers,
	_down_keys:             bit_set[0 ..< 128],
	_is_animating:          bool,
	_is_frame_requested:    bool,
	// Hashes of warnings already printed, so each prints once.
	_warned:                map[u64]bool,
}

_default_context: Context
_state: ^Context
// Boxes and input live past the frame that made them, so they use this allocator, never the caller's.
_heap: runtime.Allocator

@(init)
_start_context :: proc "contextless" () {
	_heap = {
		procedure = runtime.heap_allocator_proc,
	}
	_state = &_default_context
}

// Gives the containers a frame fills their own allocator, the first time it is used.
_keep_state :: proc() {
	if _state._boxes != nil do return

	_state._boxes = make(map[u64]^Box, 64, _heap)
	_state._values = make(map[u64]_Animated_Value, 64, _heap)
	_state._ghosts = make(map[u64]_Ghost, 16, _heap)
	_state._group_focus = make(map[u64]u64, 16, _heap)
	_state._warned = make(map[u64]bool, 8, _heap)
	_state._parents.allocator = _heap
	_state._hover_chain.allocator = _heap
	_state._focus_order.allocator = _heap
	_state._glass_areas.allocator = _heap
}

// Boxes and input use this context until the next call.
_use_context :: proc(ui_context: ^Context) {
	_state = ui_context
}

_destroy_context :: proc(ui_context: ^Context) {
	delete(ui_context._glass_areas)
	for _, ghost in ui_context._ghosts do delete(ghost.pushed)
	delete(ui_context._ghosts)
	for _, box in ui_context._boxes do free(box, _heap)
	delete(ui_context._boxes)
	delete(ui_context._values)
	delete(ui_context._parents)
	delete(ui_context._focus_order)
	delete(ui_context._hover_chain)
	delete(ui_context._group_focus)
	delete(ui_context._warned)
	ui_context^ = {}
	if _state == ui_context do _state = &_default_context
}

_begin_frame :: proc(
	window_size: [2]f32,
	px_per_pt, zoom, frame_seconds: f32,
	events: []platform.Event,
) {
	_keep_state()
	_state._frame_index += 1
	_state._zoom = zoom
	_state._window_size = window_size / zoom
	_state._safe_insets = platform.safe_insets() / zoom
	_state._px_per_pt = px_per_pt * zoom
	_state._frame_seconds = min(frame_seconds, _MAX_FRAME_SECONDS)

	_clear_frame_input()
	_apply_events(events)

	// Both roots take the whole window; the overlay one draws last.
	clear(&_state._parents)
	_make_roots(_state._window_size)
	append(&_state._parents, _state._root)
}

// Clears what this frame's input sets.
_clear_frame_input :: proc() {
	_state._activated_key = 0
	_state._activated_count = 0
	_state._activated_device = .None
	_state._released_key = 0
	_state._dropped_from = 0
	_state._menu_pick = ""
	_state._secondary_key = 0
	_state._secondary_device = .None
	_state._long_pressed_key = 0
	_state._taken_keys = {}
	_state._pressed_keys = {}
	_state._is_pressed = false
	_state._is_animating = false
	_state._is_frame_requested = false
}

_make_roots :: proc(window_size: [2]f32) {
	window := Style {
		width  = points(window_size.x),
		height = points(window_size.y),
	}

	_state._root = _make_box(0, window)
	_state._overlay_root = _make_box(0, window)
	_state._overlay_root._seed = _OVERLAY_SEED
}

_OVERLAY_SEED :: 0x6f7665726c6179

// The topmost modal box: it and the overlays above it take the input.
_find_modal :: proc() -> ^Box {
	modal: ^Box

	for child := _state._overlay_root.first; child != nil; child = child.next {
		if .Modal in child.style.flags do modal = child
	}

	return modal
}

// The search covers every container, so give this box an id that no other box uses.
_find_box_by_id :: proc(id: string) -> ^Box {
	id_hash := hash.fnv64a(transmute([]u8)id)
	found: ^Box

	for _, candidate in _state._boxes {
		if candidate._id_hash != id_hash || candidate._last_built_frame < _state._frame_index - 1 do continue

		if found != nil {
			// Map order picks the match, so the caller may get either box from one frame to the next.
			_warn(
				candidate,
				"two boxes have the id \"%s\", so a lookup by it finds either one. Give each box its own id.",
				id,
			)

			return found
		}
		found = candidate
	}

	return found
}

// Where either mouse button went down this frame.
_pressed_at :: proc() -> ([2]f32, bool) {
	return _state._pressed_at, _state._is_pressed
}

// The pointer shape the box under the mouse asks for.
_cursor :: proc() -> platform.Cursor {
	return _state._cursor
}

// Set by app at launch and on System Settings changes; shared by every window.
_preferences: Preferences

// The person's accessibility display settings, which motion, contrast and glass follow.
preferences :: proc() -> Preferences {
	return _preferences
}

// Points at the current zoom, so zooming in shrinks it. Lay out by it, never by the zoom.
window_size :: proc() -> [2]f32 {
	return _state._window_size
}

// The part of the window the title bar and its traffic lights cover, as padding: left, top, right, bottom.
safe_insets :: proc() -> [4]f32 {
	return _state._safe_insets
}

// True while a spring, fade or scroll is still moving.
// Seconds since the previous frame, capped to keep a long pause from jumping an animation.
frame_seconds :: proc() -> f32 {
	return _state._frame_seconds
}

is_animating :: proc() -> bool {
	return _state._is_animating
}

// For a change that no input caused; a frame with input already builds twice.
request_frame :: proc() {
	_state._is_frame_requested = true
}

// Asks for a frame after this long, for clocks and delays.
request_frame_after :: proc(after: time.Duration) {
	platform._request_frame_after(after)
}

_is_frame_requested :: proc() -> bool {
	return _state._is_frame_requested
}

_is_frame_wanted :: proc() -> bool {
	return _state._is_animating || _state._is_frame_requested
}

_end_frame :: proc() {
	_remove_unbuilt()
	_layout_roots()
	_finish_focus()
	_apply_mouse_to_boxes()
	_draw_roots()
}

// Measures, places and draws the window's boxes, then the overlay's over them.
_layout_roots :: proc() {
	window_clip := [4]f32{0, 0, _state._window_size.x, _state._window_size.y}

	for root in ([]^Box{_state._root, _state._overlay_root}) {
		_measure(root)
		_resolve(root)
		_place(root, {0, 0}, window_clip)
		_spring_places(root)
	}
}

_draw_roots :: proc() {
	clear(&_state._glass_areas)
	_draw(_state._root, _NO_CLIP, 1, {})
	_draw(_state._overlay_root, _NO_CLIP, 1, {})
	_draw_ghosts()
}

// Headless runs call it to start from the state of a fresh window.
_reset :: proc() {
	for _, ghost in _state._ghosts do delete(ghost.pushed)
	clear(&_state._ghosts)
	for _, box in _state._boxes do free(box, _heap)
	clear(&_state._boxes)
	clear(&_state._values)
	clear(&_state._parents)
	clear(&_state._focus_order)
	clear(&_state._group_focus)
	clear(&_state._hover_chain)

	kept := _state^
	_state^ = {
		_boxes       = kept._boxes,
		_values      = kept._values,
		_parents     = kept._parents,
		_focus_order = kept._focus_order,
		_group_focus = kept._group_focus,
		_hover_chain = kept._hover_chain,
		_warned      = kept._warned,
		_frame_index = kept._frame_index,
		_mouse       = {-1, -1},
	}
	forced_state = .None
}

_remove_unbuilt :: proc() {
	for key, box in _state._boxes {
		if box._last_built_frame == _state._frame_index do continue

		free(box, _heap)
		delete_key(&_state._boxes, key)
	}

	for key, value in _state._values {
		if value._last_built_frame != _state._frame_index do delete_key(&_state._values, key)
	}
}

// Converts points to pixels on the window's screen.
to_px :: proc(length: f32) -> f32 {
	return length * _state._px_per_pt
}

// Zoom scales the boxes, while AppKit places views in the window's own points.
_to_window_space :: proc(rect: [4]f32) -> [4]f32 {
	return rect * _state._zoom
}

_warn :: proc(box: ^Box, format: string, args: ..any) {
	path := _to_box_path(box)
	// Hash the format, not the message, since the numbers change as the window resizes.
	key := hash.fnv64a(transmute([]u8)path) ~ hash.fnv64a(transmute([]u8)format)
	if _state._warned[key] do return

	_state._warned[key] = true
	log.warnf("thor: %s: %s", path, fmt.tprintf(format, ..args))
}

// Like "page > header > \"Title\"": each box's id, or its text, from the window down.
_to_box_path :: proc(box: ^Box) -> string {
	names: [dynamic]string
	names.allocator = context.temp_allocator

	for at := box; at != nil && at != _state._root; at = at.parent {
		name := at.id

		if name == "" {
			name = "_"
			if at.text != "" do name = fmt.tprintf("\"%s\"", _to_short(at.text))
		}
		inject_at(&names, 0, name)
	}
	if len(names) == 0 do return "window"

	return strings.join(names[:], " > ", context.temp_allocator)
}

_to_short :: proc(text: string) -> string {
	count := 0

	for _, index in text {
		if count == 24 do return fmt.tprintf("%s…", text[:index])
		count += 1
	}

	return text
}
