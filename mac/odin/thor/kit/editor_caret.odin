package kit

import "../font"
import "../platform"
import "../ui"

// The caret while it walks up or down lines; it needs the shape of each line it crosses.
_Vertical_Caret :: struct {
	line:   int,
	start:  int,
	shown:  string,
	shaped: ^font.Shaped_Text,
	visual: int,
}

// Up, Down, Page Up and Page Down move the caret here, since they need the line shapes.
_apply_vertical_move :: proc(input: ^Text_Input, shaper: _Shaper, view_height: f32) {
	lines := input._moved_lines
	if input._moved_pages != 0 {
		page := max(1, int(view_height / shaper.line_height) - 1)
		lines += input._moved_pages * page
	}
	if lines == 0 do return

	input._moved_lines, input._moved_pages = 0, 0
	line := _to_line_of(input, input.caret)
	start, _ := _to_line_range(input, line)
	shown, _ := _to_shown_line(input, line, false)
	shaped := _shape(shaper, shown)
	caret_left, caret_top := _to_caret_place(shaped, shown, input.caret - start, shaper.line_height)
	if !input._has_goal {
		input._goal_x = caret_left * ui.to_px(1)
		input._has_goal = true
	}

	caret := _Vertical_Caret {
		line   = line,
		start  = start,
		shown  = shown,
		shaped = shaped,
		visual = int(caret_top / shaper.line_height),
	}
	offset := _to_walked_offset(input, shaper, caret, lines)

	input.caret = offset
	if !input._is_moving_selection do input.anchor = offset
	input._is_caret_moved = true
	input._moved_at = platform.now()
}

// Walks the caret across the given number of visual lines, keeping its x.
_to_walked_offset :: proc(input: ^Text_Input, shaper: _Shaper, caret: _Vertical_Caret, lines: int) -> int {
	line, start, shown, shaped, visual := caret.line, caret.start, caret.shown, caret.shaped, caret.visual
	step := -1
	if lines > 0 do step = 1

	offset := input.caret
	for _ in 0 ..< abs(lines) {
		visual += step
		if visual < 0 || visual >= max(1, len(shaped.lines)) {
			line += step
			if line < 0 {
				offset = 0
				break
			}
			if line >= len(input._line_starts) {
				offset = len(input.text)
				break
			}

			shown, _ = _to_shown_line(input, line, false)
			shaped = _shape(shaper, shown)
			start, _ = _to_line_range(input, line)
			visual = 0
			if step < 0 do visual = max(0, len(shaped.lines) - 1)
		}

		if len(shaped.lines) == 0 {
			offset = start
			continue
		}

		offset = start + _to_offset_at_goal(shaped.lines[visual], shown, input._goal_x, visual == len(shaped.lines) - 1)
	}

	return offset
}

// The byte offset at the goal x on a visual line. A wrapped line ends where the next one starts.
_to_offset_at_goal :: proc(line: font.Shaped_Line, shown: string, goal_x: f32, is_last_visual: bool) -> int {
	index := font.index_at_x(line, goal_x)
	if !is_last_visual && index >= line.utf16_range[1] do index -= 1

	return font.to_byte_index(shown, index)
}

// The byte offset of the caret place nearest point, among the lines built this frame.
_to_offset_at_point :: proc(input: ^Text_Input, built: []_Built_Line, point: [2]f32, shaper: _Shaper) -> int {
	if len(built) == 0 do return len(input.text)

	line := built[_to_built_line_at(built, point)]
	start, _ := _to_line_range(input, line.index)
	if len(line.shaped.lines) == 0 do return start

	local := point - {line.content.rect.x, line.content.rect.y}
	visual := clamp(int(local.y / shaper.line_height), 0, len(line.shaped.lines) - 1)
	if point.y < built[0].content.rect.y do visual = 0
	index := font.index_at_x(line.shaped.lines[visual], local.x * ui.to_px(1))

	return start + font.to_byte_index(line.shown, index)
}

// The built line whose box holds the point, or the last one when it is below them all.
_to_built_line_at :: proc(built: []_Built_Line, point: [2]f32) -> int {
	for line, index in built {
		if point.y < line.content.rect.w do return index
	}

	return len(built) - 1
}

_scroll_to_caret :: proc(input: ^Text_Input, box: ^ui.Box, built: []_Built_Line, shaper: _Shaper) {
	input._is_caret_moved = false
	view_top := box.rect.y + box.style.padding.y
	view_bottom := box.rect.w - box.style.padding.w
	if view_bottom <= view_top do return

	line := _to_line_of(input, input.caret)
	for candidate in built {
		if candidate.index != line do continue

		start, _ := _to_line_range(input, line)
		_, top := _to_caret_place(candidate.shaped, candidate.shown, input.caret - start, shaper.line_height)
		caret_top := candidate.content.rect.y + top
		caret_bottom := caret_top + shaper.line_height
		if caret_top < view_top do ui.set_scroll(box, box.scroll - (view_top - caret_top))
		if caret_bottom > view_bottom do ui.set_scroll(box, box.scroll + (caret_bottom - view_bottom))
		ui.request_frame()
		return
	}

	_scroll_to_unbuilt_line(input, box, shaper, line, view_bottom - view_top)
}

// The line is off screen, so center its estimated top in the view.
_scroll_to_unbuilt_line :: proc(input: ^Text_Input, box: ^ui.Box, shaper: _Shaper, line: int, view_height: f32) {
	estimated := f32(line) * shaper.line_height
	if list_box := ui.find_box("lines", box); list_box != nil {
		if state := _window.lists[list_box._key] or_else nil; state != nil {
			estimated = _to_rows_top(state, line, shaper.line_height)
		}
	}

	ui.set_scroll(box, estimated - view_height / 2)
	input._is_caret_moved = true
	ui.request_frame()
}

// The height of every row above the given line, from the heights measured last frame.
_to_rows_top :: proc(state: ^_List, line: int, line_height: f32) -> f32 {
	top: f32
	for height, index in state.heights {
		if index >= line do break

		if height > 0 {
			top += height
		} else {
			top += line_height
		}
	}

	return top
}
