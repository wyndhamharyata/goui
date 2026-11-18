package kit

import "../ui"

_LIST_EXTRA_ROWS :: 2

_List :: struct {
	// Each row's measured height, 0 until built; only a measured list keeps them.
	heights: [dynamic]f32,
	// Last frame's rows, from first onward.
	first:   int,
	keys:    [dynamic]u64,
}

// The rows a list builds: how many, how big each is and the gap between them.
_List_Layout :: struct {
	count:      int,
	row_height: f32,
	estimate:   f32,
	gap:        f32,
	// 0 for a row of items across, 1 for a column of rows.
	main:       int,
}

// Builds only the rows on screen. The usual style is width = ui.fill(); a list that scrolls itself adds
// height = ui.fill() and flags = {.Scroll, .Clip}, and one inside a box that already scrolls leaves them out.
// With axis = .X the items go across, and row_height is each one's width.
// A zero row_height measures every row, which then needs an id; estimated_row_height stands in until it is built.
@(deferred_out = _end_list)
list :: proc(
	id: string,
	count: int,
	row_height: f32,
	style: ui.Style = {},
	estimated_row_height: f32 = 40,
	starts_at_end := false,
) -> (
	first, last: int,
	ok: bool,
) {
	return _begin_list(id, count, row_height, style, estimated_row_height, starts_at_end)
}

_begin_list :: proc(
	id: string,
	count: int,
	row_height: f32,
	style: ui.Style,
	estimated_row_height: f32,
	starts_at_end: bool,
) -> (
	first, last: int,
	ok: bool,
) {
	look := style
	if look.axis != .X do look.axis = .Y
	layout := _List_Layout {
		count      = count,
		row_height = row_height,
		estimate   = estimated_row_height,
		gap        = look.gap,
		main       = ui._axis_index(look.axis),
	}

	// A list keeps its state by box key, so it keeps the heights it measured.
	is_new := ui.find_box(id, ui.current_parent()) == nil
	box := ui.box(id, look)
	state := _to_list_state(box, layout)

	scroller, visible_top, visible_bottom, is_placed := _to_list_view(box)
	if !is_placed do ui.request_frame()

	is_changed := false
	if layout.row_height == 0 && is_placed {
		shift: f32
		shift, is_changed = _measure_rows(state, layout, visible_top)
		if is_changed {
			ui.request_frame()
			scroller.scroll += shift
			scroller._scroll_target += shift
			if wanted, is_wanted := scroller._scroll_wanted.?; is_wanted {
				scroller._scroll_wanted = wanted + shift
			}
			visible_top += shift
			visible_bottom += shift
		}
	}

	total := _to_list_height(state, layout)

	if starts_at_end && scroller != nil {
		main := ui._axis_index(scroller.style.axis)
		max_scroll := scroller.content_size[main] - scroller.size[main]
		is_at_end := scroller._placed_scroll >= max_scroll - 1

		if is_new || !is_placed || (is_changed && is_at_end) {
			ui.set_scroll(scroller, ui.SCROLL_END)
			visible_bottom = total
			visible_top = total - scroller.size[main]
		}
	}

	// A scroll past the end, like set_scroll(box, ui.SCROLL_END), lands on the end after layout.
	// A scroll of max(f32) loses the view's size in the sum, so clamp to the content first.
	if is_placed && scroller != nil {
		main := layout.main
		visible_top = min(visible_top, max(0, total - scroller.size[main]))
		visible_bottom = visible_top + scroller.size[main]
	}
	if visible_bottom > total && visible_top > 0 {
		shift := min(visible_top, visible_bottom - total)
		visible_top -= shift
		visible_bottom -= shift
	}

	start_offset, end_offset: f32
	first, last, start_offset, end_offset = _to_visible_range(state, layout, visible_top, visible_bottom)
	state.first = first

	_push_list_rows(state, layout, box, first, last, total, start_offset, end_offset)

	return first, last, true
}

// The list's state, found by this frame's box key.
_to_list_state :: proc(box: ^ui.Box, layout: _List_Layout) -> ^_List {
	_keep_state(_window)
	state := _window.lists[box._key] or_else nil
	if state == nil {
		state = new(_List, _heap)
		state.heights.allocator = _heap
		state.keys.allocator = _heap
		_window.lists[box._key] = state
	}

	// shortcut: heights are indexed by row number, so clear them once rows can move.
	if layout.row_height == 0 && len(state.heights) != layout.count do resize(&state.heights, layout.count)

	return state
}

// The scroll box around the list and the visible range in its rows, from the places they had last frame.
_to_list_view :: proc(box: ^ui.Box) -> (scroller: ^ui.Box, visible_top, visible_bottom: f32, is_placed: bool) {
	scroller = box
	for scroller != nil && (.Scroll not_in scroller.style.flags) do scroller = scroller.parent

	// The rows box and the scroll box keep the places they had last frame.
	rows_box := ui.find_box("rows", box)
	if scroller == nil || rows_box == nil do return scroller, 0, 0, false

	// The list's own axis, not the scroller's: a list across inside a column that scrolls does not scroll.
	main := ui._axis_index(box.style.axis)
	if !(scroller.size[main] > 0) do return scroller, 0, 0, false

	scroll: f32
	if ui._axis_index(scroller.style.axis) == main do scroll = scroller.scroll - scroller._placed_scroll
	visible_top = scroller.rect[main] - rows_box.rect[main] + scroll
	visible_bottom = visible_top + scroller.size[main]

	return scroller, visible_top, visible_bottom, true
}

// A row's height: the fixed one, else what it measured last frame, else the estimate.
_to_row_height :: proc(state: ^_List, layout: _List_Layout, index: int) -> f32 {
	if layout.row_height > 0 do return layout.row_height
	if state.heights[index] > 0 do return state.heights[index]

	return layout.estimate
}

// The height of every row, with the gaps between them.
_to_list_height :: proc(state: ^_List, layout: _List_Layout) -> f32 {
	total: f32
	for index in 0 ..< layout.count do total += _to_row_height(state, layout, index)
	if layout.count > 1 do total += layout.gap * f32(layout.count - 1)

	return total
}

// Takes the height each row measured last frame. A row above the view that grew taller moves the scroll with it.
_measure_rows :: proc(state: ^_List, layout: _List_Layout, visible_top: f32) -> (shift: f32, is_changed: bool) {
	top: f32
	for index in 0 ..< min(state.first, layout.count) {
		top += _to_row_height(state, layout, index) + layout.gap
	}

	for key, offset in state.keys {
		index := state.first + offset
		if index >= layout.count do break

		height := _to_row_height(state, layout, index)
		row: ^ui.Box
		if key != 0 do row = ui._find_box_with_key(key)

		row_size: f32
		if row != nil do row_size = row.size[layout.main]
		if row_size > 0 && row_size != height {
			// A row above the view grew, so the scroll follows it to keep the view still.
			if top < visible_top do shift += row_size - height
			state.heights[index] = row_size
			is_changed = true
		}

		top += height + layout.gap
	}

	return
}

// The rows in view, from first, with the offset of the first row and of the end.
_to_visible_range :: proc(
	state: ^_List,
	layout: _List_Layout,
	visible_top, visible_bottom: f32,
) -> (
	first, last: int,
	start_offset, end_offset: f32,
) {
	index := 0
	offset: f32

	for index < layout.count {
		height := _to_row_height(state, layout, index)
		if offset + height > visible_top do break

		offset += height + layout.gap
		index += 1
	}

	for _ in 0 ..< _LIST_EXTRA_ROWS {
		if index == 0 do break

		index -= 1
		offset -= _to_row_height(state, layout, index) + layout.gap
	}

	first = index
	start_offset = offset

	for index < layout.count && offset < visible_bottom {
		offset += _to_row_height(state, layout, index) + layout.gap
		index += 1
	}

	last = min(layout.count, index + _LIST_EXTRA_ROWS)
	for row in index ..< last do offset += _to_row_height(state, layout, row) + layout.gap
	end_offset = offset

	return
}

// The rows box, sized to every row, with the padding that keeps a growing first row in view.
_push_list_rows :: proc(
	state: ^_List,
	layout: _List_Layout,
	box: ^ui.Box,
	first, last: int,
	total, start_offset, end_offset: f32,
) {
	// A first row with no size yet grows back, keeping the rows in view still.
	is_growing_up := layout.row_height == 0 && first < last && state.heights[first] == 0 && state.heights[last - 1] > 0
	padding := [4]f32{}
	if is_growing_up {
		padding[layout.main + 2] = total - (end_offset - layout.gap)
	} else {
		padding[layout.main] = start_offset
	}

	look := ui.Style {
		width   = ui.fill(),
		height  = ui.points(total),
		axis    = .Y,
		gap     = layout.gap,
		padding = padding,
		justify = .End if is_growing_up else .Start,
		flags   = {.Arrow_Keys},
	}
	if layout.main == 0 {
		look.width = ui.points(total)
		look.height = ui.fill()
		look.axis = .X
	}

	ui.push_parent(box)
	rows := ui.box("rows", look)
	ui.push_parent(rows)
}

_end_list :: proc(first, last: int, ok: bool) {
	rows := ui.current_parent()
	state := _window.lists[rows.parent._key]

	clear(&state.keys)
	for row := rows.first; row != nil; row = row.next do append(&state.keys, row._key)

	ui.pop_parent()
	ui.pop_parent()
}
