package kit

import "../platform"
import "../ui"
import "core:fmt"

_RESIZE_GRAB_WIDTH :: 8
_RESIZE_KEY_STEP_DISTANCE :: 10

_TABLE_HEADER_HEIGHT :: 28
_TABLE_MIN_COLUMN_WIDTH :: 60
_CELL_PADDING :: 12
// Matches a list_row's height.
_TABLE_ROW_HEIGHT :: 34

// Which box owns the size: Before for a left sidebar, After for a right one.
Side :: enum {
	Before,
	After,
}

Column :: struct {
	// The id that cell takes and Sort.column keeps.
	id:          string,
	label:       string,
	// A click on the title sorts by this column; zero draws a plain title.
	is_sortable: bool,
	// In points. A drag on the header edge sets it; zero takes what the other columns leave.
	width:       f32,
	// Zero means _TABLE_MIN_COLUMN_WIDTH.
	min_width:   f32,
}

Sort :: struct {
	// The id of the column the rows sort by.
	column:        string,
	is_descending: bool,
	// Set on the frame a header click changed the sort, so the app sorts its rows again.
	is_changed:    bool,
}

_Placed_Column :: struct {
	id:          string,
	label:       string,
	is_sortable: bool,
	x, width:    f32,
}

// Each row is a list_row of cells; the app re-sorts its rows when sort.is_changed.
// The table's list keeps the id, so ui.set_scroll(ui.find_box(id, parent), ui.SCROLL_END) scrolls it.
@(deferred_out = _end_table)
table :: proc(
	id: string,
	columns: []Column,
	count: int,
	sort: ^Sort,
	row_height: f32 = _TABLE_ROW_HEIGHT,
	// What VoiceOver reads for the edge that resizes a column; %s is the column's label.
	width_label := "%s width",
) -> (
	first, last: int,
	ok: bool,
) {
	sort.is_changed = false

	// The width from the last frame. On the first frame the columns take their own widths.
	last_box := ui.find_box(id, ui.current_parent())
	width: f32
	if last_box != nil do width = last_box.size.x
	placed := _place_columns(columns, width)

	ui.push_parent(ui.box("", {width = ui.fill(), height = ui.fill(), axis = .Y}))
	header := fmt.tprintf("%s_header", id)
	if ui.scope(ui.box(header, {width = ui.fill(), height = ui.points(_TABLE_HEADER_HEIGHT)})) {
		_build_header(columns, placed, sort, width_label)
	}
	divider()
	_window.columns = placed

	rows := ui.Style {
		width  = ui.fill(),
		height = ui.fill(),
		flags  = {.Scroll, .Clip},
	}

	return _begin_list(id, count, row_height, rows, 40, false)
}

_build_header :: proc(columns: []Column, placed: []_Placed_Column, sort: ^Sort, width_label: string) {
	for column in placed do _build_column_title(column, sort)

	for index in 0 ..< len(placed) - 1 {
		table_end := placed[len(placed) - 1].x + placed[len(placed) - 1].width
		_build_column_edge(&columns[index], placed[index], width_label, table_end)
	}
}

_end_table :: proc(first, last: int, ok: bool) {
	_end_list(first, last, ok)
	ui.pop_parent()
	_window.columns = nil
}

// Places the cell under the column with this id, in any build order.
@(deferred_none = ui.pop_parent)
cell :: proc(column_id: string) -> bool {
	placed: _Placed_Column
	for candidate in _window.columns {
		if candidate.id == column_id do placed = candidate
	}
	if placed.width == 0 do ui._warn(ui.current_parent(), "the table has no column with the id \"%s\".", column_id)

	look := ui.Style {
		width   = ui.points(placed.width),
		height  = ui.fill(),
		axis    = .X,
		align   = .Center,
		gap     = 8,
		padding = {_CELL_PADDING, 0, _CELL_PADDING, 0},
		pos     = {placed.x, 0},
		flags   = {.Floating, .Clip},
	}
	ui.push_parent(ui.box("", look))

	return true
}

// In the temp allocator. Zero-width columns share whatever space the others leave.
_place_columns :: proc(columns: []Column, width: f32) -> []_Placed_Column {
	fixed: f32
	fill_count := 0
	for column in columns {
		if column.width > 0 {
			fixed += column.width
		} else {
			fill_count += 1
		}
	}
	fill_width := max(0, width - fixed) / f32(max(1, fill_count))

	placed := make([]_Placed_Column, len(columns), context.temp_allocator)
	x: f32
	for column, index in columns {
		least := column.min_width
		if least <= 0 do least = _TABLE_MIN_COLUMN_WIDTH

		column_width := fill_width
		if column.width > 0 do column_width = column.width
		column_width = max(column_width, least)

		placed[index] = {column.id, column.label, column.is_sortable, x, column_width}
		x += column_width
	}

	return placed
}

_build_column_title :: proc(column: _Placed_Column, sort: ^Sort) {
	is_sorted := sort.column == column.id
	title := ui.box(column.id, _to_column_title_style(column, column.is_sortable))

	// A plain title takes the Text role from its text.
	if column.is_sortable do title.role, title.label, title.is_on = .Button, column.label, is_sorted
	if is_sorted do title.value = "descending" if sort.is_descending else "ascending"

	if ui.signal(title).is_activated && column.is_sortable do _apply_column_title_click(sort, column, is_sorted)

	color := with_opacity(colors.base_content, 0.7)
	if is_sorted do color = colors.base_content
	if ui.scope(title) {
		ui.box("", {text_color = color, font_size = 12, font_weight = .Semibold, text_fit = .Truncate}, column.label)
		if is_sorted do icon_box("chevron.down" if sort.is_descending else "chevron.up", 9, color)
	}
}

// A title is passive until the table can sort, then it takes a hover and a click.
_to_column_title_style :: proc(column: _Placed_Column, is_sortable: bool) -> ui.Style {
	look := ui.Style {
		width         = ui.points(column.width),
		height        = ui.fill(),
		axis          = .X,
		align         = .Center,
		gap           = 4,
		padding       = {_CELL_PADDING, 0, _CELL_PADDING, 0},
		pos           = {column.x, 0},
		corner_radius = shape.radius_field - _FIELD_INSET_RADIUS,
		pointer       = .Passive,
		flags         = {.Floating},
	}
	if is_sortable {
		look.hover_bg = with_opacity(colors.base_content, HOVER_OPACITY)
		look.press_bg = with_opacity(colors.base_content, SELECTED_OPACITY)
		look.pointer = .Click
	}

	return look
}

// A click on a title sorts by its column, or turns the order around.
_apply_column_title_click :: proc(sort: ^Sort, column: _Placed_Column, is_sorted: bool) {
	if is_sorted {
		sort.is_descending = !sort.is_descending
	} else {
		sort.column = column.id
		sort.is_descending = false
	}
	sort.is_changed = true
	ui.request_frame()
}

_build_column_edge :: proc(column: ^Column, placed: _Placed_Column, width_label: string, table_width: f32) {
	edge := ui.box(fmt.tprintf("%s_edge", placed.id), _to_column_edge_style(placed))
	signal := ui.signal(edge)

	if column.width == 0 && signal.is_held do column.width = placed.width
	_apply_resize_drag(edge, signal, &column.width, .X, 1)

	least := column.min_width
	if least <= 0 do least = _TABLE_MIN_COLUMN_WIDTH
	if signal.is_focused && edge.forced == .None do _apply_column_edge_keys(column, placed, edge)

	if column.width != 0 do column.width = max(column.width, least)
	edge.style.cursor = _to_resize_cursor(.X, column.width if column.width != 0 else placed.width, 1, {least, max(f32)})
	edge.role, edge.label, edge.value = .Splitter, fmt.tprintf(width_label, column.label if column.label != "" else edge.id), fmt.tprintf("%.0f", placed.width)
	edge.step_keys = {.Left, .Right}
	edge.number, edge.range = placed.width, {least, max(least, table_width)}
	_set_edge_track(edge, placed, table_width, least)

	is_active := signal.is_held || edge._hot_fraction > 0.5
	if ui.scope(edge) {
		line := colors.line
		if is_active do line = colors.primary
		ui.box("", {width = ui.points(1), height = ui.fill(), bg = line})
	}
}

// A column edge takes the pointer area just before its column's right end.
_to_column_edge_style :: proc(placed: _Placed_Column) -> ui.Style {
	return {
		width   = ui.points(_RESIZE_GRAB_WIDTH),
		height  = ui.fill(),
		justify = .Center,
		pos     = {placed.x + placed.width - _RESIZE_GRAB_WIDTH / 2, 0},
		pointer = .Click,
		flags   = {.Floating, .No_Focus_Ring},
	}
}

// An arrow key resizes the column by a step, the first key shrinking it.
_apply_column_edge_keys :: proc(column: ^Column, placed: _Placed_Column, edge: ^ui.Box) {
	for key, index in ([2]platform.Key{.Left, .Right}) {
		if !ui.is_key_pressed(key) || ui.is_key_taken(key) do continue

		if column.width == 0 do column.width = placed.width
		column.width += _RESIZE_KEY_STEP_DISTANCE * (-1 if index == 0 else 1)
		ui._state._taken_keys += {int(key)}
	}
}

// The track runs from the column's least width to the table's end, as for resize_handle.
_set_edge_track :: proc(edge: ^ui.Box, placed: _Placed_Column, table_width, least: f32) {
	header_x := edge.rect.x - (placed.x + placed.width - _RESIZE_GRAB_WIDTH / 2)
	edge.a11y_rect = edge.rect
	edge.a11y_rect.x = header_x + placed.x + least - _RESIZE_GRAB_WIDTH / 2
	edge.a11y_rect.z = max(edge.a11y_rect.x, header_x + table_width) + _RESIZE_GRAB_WIDTH / 2
}

// Sets size^, the pane's width (.X) or height (.Y) in points, by dragging or by arrow keys while focused.
resize_handle :: proc(id: string, label: string, size: ^f32, range: [2]f32, axis := ui.Axis.X, side := Side.Before) -> ui.Signal {
	is_across := axis == .X
	sign: f32 = 1
	if side == .After do sign = -1

	line := ui.box(id, _to_resize_line_style(is_across))

	ui.push_parent(line)
	grab := ui.box("grab", _to_resize_grab_style(is_across))
	ui.pop_parent()

	signal := ui.signal(grab)
	_apply_resize_drag(grab, signal, size, axis, sign)

	keys := [2]platform.Key{.Up, .Down}
	if is_across do keys = {.Left, .Right}
	if signal.is_focused && grab.forced == .None do _apply_resize_keys(grab, size, keys, sign)

	size^ = clamp(size^, range[0], range[1])
	grab.style.cursor = _to_resize_cursor(axis, size^, sign, range)
	_set_resize_track(grab, line, size^, range, sign, is_across)

	is_active := signal.is_held || signal.is_focused || grab._hot_fraction > 0.5
	line.style.bg = colors.line
	if is_active do line.style.bg = colors.primary

	grab.role, grab.label, grab.value = .Splitter, label, fmt.tprintf("%.0f", size^)
	// Increment grows the size, which is the splitter's value.
	grab.step_keys = keys if sign > 0 else {keys[1], keys[0]}
	grab.number, grab.range = size^, range

	return signal
}

// The line that marks the edge. A horizontal pane gets a horizontal line.
_to_resize_line_style :: proc(is_across: bool) -> ui.Style {
	look := ui.Style{}
	if is_across {
		look.width = ui.points(1)
		look.height = ui.fill()
	} else {
		look.width = ui.fill()
		look.height = ui.points(1)
	}

	return look
}

// The grab area sits over the line, wider than it so the pointer can find it.
_to_resize_grab_style :: proc(is_across: bool) -> ui.Style {
	offset: f32 = -(_RESIZE_GRAB_WIDTH - 1) / 2.0
	look := ui.Style {
		// Focus is shown by the line's color instead of a ring.
		pointer = .Click,
		flags   = {.Floating, .No_Focus_Ring},
	}
	if is_across {
		look.width = ui.points(_RESIZE_GRAB_WIDTH)
		look.height = ui.fill()
		look.pos = {offset, 0}
	} else {
		look.width = ui.fill()
		look.height = ui.points(_RESIZE_GRAB_WIDTH)
		look.pos = {0, offset}
	}

	return look
}

// An arrow key moves the size by a step, the first key shrinking it.
_apply_resize_keys :: proc(grab: ^ui.Box, size: ^f32, keys: [2]platform.Key, sign: f32) {
	for key, index in keys {
		if !ui.is_key_pressed(key) || ui.is_key_taken(key) do continue

		step: f32 = _RESIZE_KEY_STEP_DISTANCE * sign
		if index == 0 do step = -step
		size^ += step
		ui._state._taken_keys += {int(key)}
	}
}

// VoiceOver's outline stays where it first measured the edge, so it outlines the edge's whole track.
_set_resize_track :: proc(grab, line: ^ui.Box, size: f32, range: [2]f32, sign: f32, is_across: bool) {
	along := 0
	if !is_across do along = 1

	travel := range[1] - size
	if sign > 0 do travel = size - range[0]
	grab.a11y_rect = line.rect
	grab.a11y_rect[along] = line.rect[along] - travel - _RESIZE_GRAB_WIDTH / 2
	grab.a11y_rect[along + 2] = grab.a11y_rect[along] + range[1] - range[0] + _RESIZE_GRAB_WIDTH
}

// At a limit the cursor shows only the way the size can move, as macOS does. A positive sign grows the size to the right or down.
_to_resize_cursor :: proc(axis: ui.Axis, size, sign: f32, range: [2]f32) -> platform.Cursor {
	both, forward, back := platform.Cursor.Resize_Left_Right, platform.Cursor.Resize_Right, platform.Cursor.Resize_Left
	if axis == .Y do both, forward, back = .Resize_Up_Down, .Resize_Down, .Resize_Up

	grow, shrink := forward, back
	if sign < 0 do grow, shrink = back, forward
	if size <= range[0] do return grow
	if size >= range[1] do return shrink

	return both
}

// While held, size^ tracks the pointer along axis from where the press began.
_apply_resize_drag :: proc(box: ^ui.Box, signal: ui.Signal, size: ^f32, axis: ui.Axis, sign: f32) {
	if box.forced != .None do return
	if !signal.is_held {
		if _window.drag._key == box._key do _window.drag = {}
		return
	}

	if _window.drag._key != box._key do _window.drag = {box._key, size^}
	side := ui._axis_index(axis)
	dragged := _window.drag.start + (ui.pointer_pos()[side] - ui.interaction().start[side]) * sign
	if dragged != size^ {
		size^ = dragged
		// Boxes built before this one already used the old size.
		ui.request_frame()
	}
}
