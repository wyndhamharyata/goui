package ui

import "core:hash"
import "core:mem"
import "core:reflect"
import "core:slice"

// Adds a box to the current parent. An id keeps its state between frames; "" keeps none.
box :: proc(id: string, style: Style, text: string = "") -> ^Box {
	parent := current_parent()
	key := _to_child_key(parent, id)
	cached, is_cached := _state._boxes[key]

	was_built_last_frame :=
		key != 0 && is_cached && cached._last_built_frame == _state._frame_index - 1
	child := _make_box(key, style)
	child._was_built_last_frame = was_built_last_frame

	_spring_box(child, key, style)
	_set_box_identity(child, parent, key, id, text)
	_append_child(parent, child)

	return child
}

// The key a child keeps its state by, or 0 for a box without an id or with a sibling's id.
_to_child_key :: proc(parent: ^Box, id: string) -> u64 {
	if id == "" do return 0

	key := _to_key(id, parent._seed)
	cached, is_cached := _state._boxes[key]
	if is_cached && cached._last_built_frame == _state._frame_index {
		_warn(
			parent,
			"two children have the id \"%s\". The second one keeps no state, so it gets no clicks, scroll or animation. Give each child its own id.",
			id,
		)
		key = 0
	}

	if _is_text_like_id(id) {
		_warn(parent, "the id \"%s\" looks like a label. Use snake_case, such as sort_menu.", id)
	}

	return key
}

// Springs the box's size and its fade in, when it asks for either.
_spring_box :: proc(child: ^Box, key: u64, style: Style) {
	if key != 0 && style.motion != {} do _spring_size(child)

	if key != 0 && .Fade_In_Out in style.flags {
		appear := &child._appear
		if !child._was_built_last_frame do appear^ = {}
		appear.value, appear.velocity = _spring(appear.value, appear.velocity, 1, _FADE_MOTION)
		child.style.fade = 1 - (1 - child.style.fade) * appear.value
	}
}

_set_box_identity :: proc(child, parent: ^Box, key: u64, id: string, text: string) {
	child.id = id
	if id != "" do child._id_hash = hash.fnv64a(transmute([]u8)id)
	child._seed = key if key != 0 else parent._seed
	child.text = text
	child.parent = parent
}

_append_child :: proc(parent, child: ^Box) {
	if parent.last == nil {
		parent.first = child
	} else {
		parent.last.next = child
	}
	parent.last = child
}

// The box a frame reuses for key, or a fresh one; its state from last frame stays as it was.
_make_box :: proc(key: u64, style: Style) -> ^Box {
	box, is_cached := _state._boxes[key]

	if key == 0 {
		box = new(Box, context.temp_allocator)
	} else if !is_cached {
		box = new(Box, _heap)
		box._key = key
		_state._boxes[key] = box
	}

	box.style = style
	// The app's slices often live on its stack, so the box keeps copies until it draws.
	box.style.shadows = slice.clone(style.shadows, context.temp_allocator)
	box.style.layers = slice.clone(style.layers, context.temp_allocator)
	box.first = nil
	box.last = nil
	box.next = nil
	box.text = ""
	box.shaped = nil
	box.draw = nil
	box.color_of = nil
	box.data = nil
	box.role = .None
	box.label = ""
	box.value = ""
	box.is_on = false
	box.step_keys = {}
	box.number = 0
	box.range = {}
	box.a11y_rect = {}
	box.forced = forced_state
	box._last_built_frame = _state._frame_index

	return box
}

// Makes box the parent of the boxes built inside the if block.
@(deferred_none = pop_parent)
scope :: proc(box: ^Box) -> bool {
	push_parent(box)

	return true
}

// Lays out the if block's children left to right.
@(deferred_none = pop_parent)
row :: proc(id: string, style: Style = {}) -> bool {
	style := style
	style.axis = .X
	push_parent(box(id, style))

	return true
}

// Lays out the if block's children top to bottom.
@(deferred_none = pop_parent)
col :: proc(id: string, style: Style = {}) -> bool {
	style := style
	style.axis = .Y
	push_parent(box(id, style))

	return true
}

// An empty box this many points long along the parent's axis, for a gap unlike the parent's own.
space :: proc(length: f32) {
	if current_parent().style.axis == .Y {
		box("", Style{height = points(length)})
	} else {
		box("", Style{width = points(length)})
	}
}

// Draws last and takes the mouse first; nothing around the call clips or scrolls it.
// style.pos is in window points.
@(deferred_none = pop_parent)
overlay :: proc(id: string, style: Style) -> bool {
	floating := style
	floating.flags += {.Floating}

	push_parent(_state._overlay_root)
	layer_box := box(id, floating)
	pop_parent()

	push_parent(layer_box)

	return true
}

// The box that newly built boxes go into.
current_parent :: proc() -> ^Box {
	return _state._parents[len(_state._parents) - 1]
}

// Makes box the parent of the boxes built next, until pop_parent. scope does both.
push_parent :: proc(box: ^Box) {
	append(&_state._parents, box)
}

// Ends the last push_parent.
pop_parent :: proc() {
	pop(&_state._parents)
}

// Each field changes sets replaces the base, and flags add up, so callers set only what differs.
// shortcut: a zero field is skipped, so merge can't set anything back to zero, like axis .Auto.
merge :: proc(base, changes: Style) -> Style {
	merged, changes := base, changes

	for field in reflect.struct_fields_zipped(Style) {
		from := mem.byte_slice(rawptr(uintptr(&changes) + field.offset), field.type.size)
		if mem.check_zero(from) do continue

		mem.copy(rawptr(uintptr(&merged) + field.offset), raw_data(from), field.type.size)
	}

	merged.flags = base.flags + changes.flags

	return merged
}

// The box with this id under parent, from this frame or the last, or nil.
find_box :: proc(id: string, parent: ^Box) -> ^Box {
	return _state._boxes[_to_key(id, parent._seed)] or_else nil
}

_find_box_with_key :: proc(key: u64) -> ^Box {
	return _state._boxes[key] or_else nil
}

// Scroll far enough to reach the end of the content, however long it grows.
SCROLL_END :: max(f32)

// Scrolls to the offset, and keeps asking for it until the content is long enough to reach it.
// Layout then clamps both, as it does for any scroll.
set_scroll :: proc(box: ^Box, scroll: f32) {
	if box == nil do return

	box.scroll = scroll
	box._scroll_target = scroll
	box._scroll_wanted = scroll
}

// True the frame the person scrolled it. A scroll set_scroll asked for is not the person's.
is_scrolled :: proc(box: ^Box) -> bool {
	return box != nil && box._scrolled_frame == _state._frame_index
}

_to_key :: proc(id: string, seed: u64) -> u64 {
	// FNV-1a 64-bit: 0x100000001b3 is the prime, 0xcbf29ce484222325 the offset basis.
	return hash.fnv64a(transmute([]u8)id, seed * 0x100000001b3 + 0xcbf29ce484222325)
}

// An id names what an element is for. Labels such as "Save" change with the language.
// Capitals alone do not count, because data ids such as "i.Kv8JsA" or a UUID have them too.
_is_text_like_id :: proc(id: string) -> bool {
	is_word := len(id) > 1 && id[0] >= 'A' && id[0] <= 'Z'

	for letter, index in id {
		if letter == ' ' || letter > 0x7f do return true
		if index > 0 && (letter < 'a' || letter > 'z') do is_word = false
	}

	return is_word
}
