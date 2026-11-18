package kit

import "../font"
import "../platform"
import "../ui"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:time"
import "core:unicode/utf8"

_Line_Paint :: struct {
	shown:      string,
	line_start: int,
	// The composing text's range in shown; no span colors it.
	marked:     [2]int,
	is_ascii:   bool,
	spans:      []Span,
	color:      [4]f32,
}

// A line that kit built this frame. Clicks use it.
_Built_Line :: struct {
	index:   int,
	content: ^ui.Box,
	shaped:  ^font.Shaped_Text,
	shown:   string,
}

_Shaper :: struct {
	font:        font.Font,
	// In points. Before the first layout it is 0, so no line wraps.
	width:       f32,
	line_height: f32,
}

// What every line of the editor draws with, built once a frame.
_Editor_Paint :: struct {
	text_look:        ui.Style,
	gutter:           f32,
	shaper:           _Shaper,
	spans:            []Span,
	selection:        [2]int,
	is_focused:       bool,
	has_line_numbers: bool,
}

// The lines on screen, each a box that a click can find.
_build_editor_rows :: proc(input: ^Text_Input, box: ^ui.Box, paint: _Editor_Paint, count: int) -> []_Built_Line {
	built := make([dynamic]_Built_Line, context.temp_allocator)
	if ui.scope(box) {
		if first, last, ok := list("lines", count, 0, {width = ui.fill()}, paint.shaper.line_height); ok {
			for index in first ..< last do append(&built, _build_editor_row(input, index, paint))
		}
	}

	return built[:]
}

// One line of the editor: its number, its text and its caret.
_build_editor_row :: proc(input: ^Text_Input, index: int, paint: _Editor_Paint) -> _Built_Line {
	row := ui.box(fmt.tprint(index), {width = ui.fill(), axis = .X})
	ui.push_parent(row)
	defer ui.pop_parent()

	if paint.has_line_numbers do _build_line_number(index, paint.gutter, paint.text_look)

	return _build_line(input, index, paint)
}

// The gutter's number for the line.
_build_line_number :: proc(index: int, gutter: f32, text_look: ui.Style) {
	number_look := text_look
	number_look.width = ui.points(gutter)
	number_look.text_align = .End
	number_look.padding = {0, 0, _EDITOR_GUTTER_GAP, 0}
	number_look.text_color = with_opacity(colors.base_content, 0.35)
	number_look.flags = {}
	number_look.cursor = .Arrow
	ui.box("", number_look, fmt.tprint(index + 1))
}

// Wide enough for the highest line number.
_measure_gutter :: proc(line_count: int, look: ui.Style) -> f32 {
	digits := strings.repeat("0", len(fmt.tprint(line_count)), context.temp_allocator)

	return _measure_text_width(digits, look) + _EDITOR_GUTTER_GAP
}

_shape :: proc(shaper: _Shaper, text: string) -> ^font.Shaped_Text {
	px_per_pt := ui.to_px(1)

	return font.shape_text(text, shaper.font, shaper.width * px_per_pt, .Wrap, shaper.line_height * px_per_pt)
}

_measure_text_width :: proc(text: string, look: ui.Style) -> f32 {
	shaped := font.shape_text(text, ui._read_font(look))

	return math.ceil(shaped.size_px.x / ui.to_px(1))
}

// The line's text with any composing text at the caret, and the range of that text.
_to_shown_line :: proc(input: ^Text_Input, index: int, is_focused: bool) -> (shown: string, marked: [2]int) {
	start, end := _to_line_range(input, index)
	text := string(input.text[start:end])
	marked = {-1, -1}
	if !is_focused || input.marked == "" || input.caret < start || input.caret > end do return text, marked

	at := input.caret - start
	shown = strings.concatenate({text[:at], input.marked, text[at:]}, context.temp_allocator)

	return shown, {at, at + len(input.marked)}
}

_build_line :: proc(input: ^Text_Input, index: int, paint: _Editor_Paint) -> _Built_Line {
	start, end := _to_line_range(input, index)
	shown, marked := _to_shown_line(input, index, paint.is_focused)
	shaped := _shape(paint.shaper, shown)
	px_per_pt := ui.to_px(1)

	content := ui.box("content", {width = ui.fill(), axis = .Y})
	ui.push_parent(content)
	defer ui.pop_parent()

	_build_line_selection(shaped, shown, start, end, paint, px_per_pt)
	_build_line_text(shown, marked, start, end, paint)
	_build_line_composing_underline(shaped, shown, marked, px_per_pt)
	_build_line_caret(input, shaped, shown, start, end, marked, content, paint)

	return {index, content, shaped, shown}
}

// The selection sits under the text. A selection that runs past the line also covers its end.
_build_line_selection :: proc(
	shaped: ^font.Shaped_Text,
	shown: string,
	start, end: int,
	paint: _Editor_Paint,
	px_per_pt: f32,
) {
	selection := paint.selection
	if selection[0] == selection[1] || selection[0] > end || selection[1] < start do return

	from := font.to_utf16_index(shown, max(selection[0], start) - start)
	to := font.to_utf16_index(shown, min(selection[1], end) - start)
	runs_on := selection[1] > end
	color := with_opacity(colors.primary, HOVER_OPACITY)
	if paint.is_focused do color = with_opacity(colors.primary, SOFT_OPACITY)

	if len(shaped.lines) == 0 && runs_on {
		ui.box("", {width = ui.points(_EDITOR_EMPTY_SELECTION_WIDTH), height = ui.points(paint.shaper.line_height), bg = color, flags = {.Floating}})
	}
	for line, visual in shaped.lines {
		if to < line.utf16_range[0] || from > line.utf16_range[1] do continue

		left := font.caret_x(line, max(from, line.utf16_range[0])) / px_per_pt
		right := font.caret_x(line, min(to, line.utf16_range[1])) / px_per_pt
		is_last := visual == len(shaped.lines) - 1
		if runs_on && is_last do right = max(right + _EDITOR_EMPTY_SELECTION_WIDTH, left)
		if right <= left do continue

		top := f32(visual) * paint.shaper.line_height
		ui.box("", {width = ui.points(right - left), height = ui.points(paint.shaper.line_height), bg = color, pos = {left, top}, flags = {.Floating}})
	}
}

// The line's text, colored by the spans that overlap it.
_build_line_text :: proc(shown: string, marked: [2]int, start, end: int, paint: _Editor_Paint) {
	line_paint := new(_Line_Paint, context.temp_allocator)
	line_paint^ = {
		shown      = shown,
		line_start = start,
		marked     = marked,
		is_ascii   = len(shown) == utf8.rune_count_in_string(shown),
		color      = colors.base_content,
	}
	for span in paint.spans {
		if span.range[1] > start && span.range[0] < end {
			if line_paint.spans == nil do line_paint.spans = make([]Span, 0, context.temp_allocator)
			line_paint.spans = _append_span(line_paint.spans, span)
		}
	}

	text_box := ui.box("text", paint.text_look, shown)
	if len(line_paint.spans) > 0 {
		text_box.color_of = _to_span_color
		text_box.data = line_paint
	}
}

// A line under the input method's composing text.
_build_line_composing_underline :: proc(shaped: ^font.Shaped_Text, shown: string, marked: [2]int, px_per_pt: f32) {
	if marked[0] < 0 do return

	from := font.to_utf16_index(shown, marked[0])
	to := font.to_utf16_index(shown, marked[1])
	for line in shaped.lines {
		if to <= line.utf16_range[0] || from >= line.utf16_range[1] do continue

		left := font.caret_x(line, max(from, line.utf16_range[0])) / px_per_pt
		right := font.caret_x(line, min(to, line.utf16_range[1])) / px_per_pt
		top := line.baseline_y_px / px_per_pt + 2
		ui.box("", {width = ui.points(right - left), height = ui.points(1), bg = colors.base_content, pos = {left, top}, flags = {.Floating}})
	}
}

_build_line_caret :: proc(
	input: ^Text_Input,
	shaped: ^font.Shaped_Text,
	shown: string,
	start, end: int,
	marked: [2]int,
	content: ^ui.Box,
	paint: _Editor_Paint,
) {
	is_caret_here := input.caret >= start && input.caret <= end
	if !paint.is_focused || !is_caret_here || !_is_caret_shown(input) do return

	at := input.caret - start + _to_marked_shift(marked)
	left, top := _to_caret_place(shaped, shown, at, paint.shaper.line_height)
	ui.box("", {width = ui.points(1.5), height = ui.points(paint.shaper.line_height), bg = colors.primary, pos = {left, top}, flags = {.Floating}})
	// Only real focus moves the input method window, never a forced state.
	if !input.is_focused do return

	_window.caret_rect = ui._to_window_space([4]f32{content.rect.x + left, content.rect.y + top, content.rect.x + left + 2, content.rect.y + top + paint.shaper.line_height})
}

// Spans come in any order and can be many. Each line keeps only the spans it overlaps.
_append_span :: proc(spans: []Span, span: Span) -> []Span {
	grown := make([]Span, len(spans) + 1, context.temp_allocator)
	copy(grown, spans)
	grown[len(spans)] = span

	return grown
}

_to_span_color :: proc(utf16_index: int, data: rawptr) -> [4]f32 {
	paint := cast(^_Line_Paint)data
	at := utf16_index
	if !paint.is_ascii do at = font.to_byte_index(paint.shown, utf16_index)

	if paint.marked[0] >= 0 {
		if at >= paint.marked[0] && at < paint.marked[1] do return paint.color
		if at >= paint.marked[1] do at -= paint.marked[1] - paint.marked[0]
	}

	offset := paint.line_start + at
	color := paint.color
	for span in paint.spans {
		if offset >= span.range[0] && offset < span.range[1] do color = span.color
	}

	return color
}

// The caret before byte at, in points from the top left; at a wrap it starts the next line.
_to_caret_place :: proc(shaped: ^font.Shaped_Text, shown: string, at: int, line_height: f32) -> (left, top: f32) {
	if len(shaped.lines) == 0 do return 0, 0

	index := font.to_utf16_index(shown, at)
	visual := len(shaped.lines) - 1
	for line, place in shaped.lines {
		if index < line.utf16_range[1] {
			visual = place
			break
		}
	}

	return font.caret_x(shaped.lines[visual], index) / ui.to_px(1), f32(visual) * line_height
}

_is_caret_shown :: proc(input: ^Text_Input) -> bool {
	if !platform.is_key_window() do return false

	moved := time.tick_diff(input._moved_at, platform.now())

	return moved / _EDITOR_BLINK_DURATION % 2 == 0
}
