package kit

import "../font"
import "../platform"
import "../ui"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:time"

_EDITOR_PADDING :: 8
_EDITOR_FONT_SIZE :: 13
_EDITOR_BLINK_DURATION :: 500 * time.Millisecond
// The width of a selection that covers only a line break.
_EDITOR_EMPTY_SELECTION_WIDTH :: 6
_EDITOR_GUTTER_GAP :: 12

// The app keeps it outside its frame proc; kit owns the fields after step.
Text_Input :: struct {
	text:                 [dynamic]u8,
	// Byte offsets of the selection start and the caret; equal with no selection.
	anchor:               int,
	caret:                int,
	// The text the input method is composing, shown at the caret until the person confirms it.
	marked:               string,
	is_focused:           bool,
	// Set on the frame the text changed, or the person pressed Return or Escape in a field.
	is_changed:           bool,
	is_submitted:         bool,
	is_cancelled:         bool,
	// Keeps the keyboard when the person clicks elsewhere.
	is_keeping_focus:     bool,
	// Up and Down set step to -1 or 1 for a list beside the field, instead of moving the caret.
	is_taking_up_down:    bool,
	step:                 int,
	_history:             _History,
	_is_hovered:          bool,
	_is_multiline:        bool,
	// The byte offset of each line start. Kit rebuilds them after a change.
	_line_starts:         [dynamic]int,
	_is_line_stale:       bool,
	// The x in pixels that Up and Down hold while moving the caret.
	_goal_x:              f32,
	_has_goal:            bool,
	// Line and page moves wait for the build, which has the shapes of the lines.
	_moved_lines:         int,
	_moved_pages:         int,
	_is_moving_selection: bool,
	// Set when the keyboard or typing moved the caret, so the view scrolls to it.
	_is_caret_moved:      bool,
	// When the caret last moved. It stays steady for a moment after a move.
	_moved_at:            time.Tick,
	// A drag selects by characters (1), words (2) or lines (3), from what the press selected.
	_drag_unit:           int,
	_drag_origin:         [2]int,
}

// A run of text in one color, from a highlighter the app runs.
Span :: struct {
	range: [2]int,
	color: [4]f32,
}

// Tab types a tab and Ctrl-Tab moves focus on. A zero height in style fills the parent.
// label is what VoiceOver calls it.
text_editor :: proc(
	id: string,
	label: string,
	input: ^Text_Input,
	spans: []Span = {},
	is_monospace := false,
	has_line_numbers := false,
	style: ui.Style = {},
) -> ui.Signal {
	_keep_state(_window)
	if !slice.contains(_window.inputs[:], input) {
		_keep_input(input)
		append(&_window.inputs, input)
	}
	input._is_multiline = true

	is_focused := _to_shown_focus(input)
	look := _to_editor_box_style(is_focused, is_monospace, style)

	box := ui.box(id, look)
	box.role, box.label = .Text_Field, label
	box.value = to_input_text(input)
	if len(input.text) > 200 do box.value = fmt.tprintf("%d bytes", len(input.text))

	signal := ui.signal(box)
	input._is_hovered = signal.is_hovered && box.forced == .None
	if box.forced == .None do _follow_input_focus(input, box, signal.is_focused)

	starts := _to_line_starts(input)
	line_height := _to_editor_line_height(look)

	gutter: f32
	if has_line_numbers do gutter = _measure_gutter(len(starts), look)

	text_width := max(0, box.size.x - look.padding.x - look.padding.z - gutter)
	text_look := _to_editor_text_style(look, line_height)
	shaper := _Shaper{ui._read_font(text_look), text_width, line_height}

	_apply_vertical_move(input, shaper, box.size.y)

	paint := _Editor_Paint {
		text_look        = text_look,
		gutter           = gutter,
		shaper           = shaper,
		spans            = spans,
		selection        = _to_selection(input),
		is_focused       = is_focused,
		has_line_numbers = has_line_numbers,
	}
	built := _build_editor_rows(input, box, paint, len(starts))

	if signal.is_held && box.forced == .None do _apply_editor_pointer(input, built, shaper)
	if input._is_caret_moved do _scroll_to_caret(input, box, built, shaper)

	if is_focused && input.is_focused && platform.is_key_window() {
		// The caret blinks, holding steady for a moment after each move.
		moved := time.tick_diff(input._moved_at, platform.now())
		ui.request_frame_after(_EDITOR_BLINK_DURATION - moved % _EDITOR_BLINK_DURATION)
	}

	signal.is_changed = input.is_changed

	return signal
}

// The input's text. Typing changes it, so copy the result to keep it.
to_input_text :: proc(input: ^Text_Input) -> string {
	return string(input.text[:])
}

// The input's buffers live past the frame that made them, so they use kit's own allocator.
_keep_input :: proc "contextless" (input: ^Text_Input) {
	if input.text.allocator.procedure != nil do return

	input.text.allocator = _heap
	input._line_starts.allocator = _heap
	input._history.undo.allocator = _heap
	input._history.redo.allocator = _heap
}

// ⌘Z cannot undo this change. The caret goes to the end of the text.
set_input_text :: proc(input: ^Text_Input, text: string) {
	_keep_input(input)
	_clear_edits(&input._history.undo)
	_clear_edits(&input._history.redo)
	clear(&input.text)
	append(&input.text, text)
	input.anchor, input.caret = len(input.text), len(input.text)
	input._is_line_stale = true
}

// Frees the input's text and history.
destroy_input :: proc(input: ^Text_Input) {
	delete(input.text)
	delete(input._line_starts)
	delete(input.marked, _heap)
	_destroy_history(&input._history)
	input^ = {}
}

// The focus the box shows, which a forced state sets without taking the keyboard.
_to_shown_focus :: proc(input: ^Text_Input) -> bool {
	if ui.forced_state != .None do return ui.forced_state == .Focus

	return input.is_focused
}

// The editor's look before the app's style is merged over it.
_to_editor_style :: proc(is_monospace: bool) -> ui.Style {
	font_family := font.Family.System
	if is_monospace do font_family = .Mono

	return {
		width         = ui.fill(),
		height        = ui.fill(),
		axis          = .Y,
		padding       = _EDITOR_PADDING,
		corner_radius = shape.radius_field,
		bg            = with_opacity(colors.base_content, HOVER_OPACITY),
		hover_bg      = with_opacity(colors.base_content, HOVER_OPACITY),
		font_size     = _EDITOR_FONT_SIZE,
		font_family   = font_family,
		cursor        = .I_Beam,
		pointer       = .Click,
		flags         = {.No_Focus_Ring, .Scroll, .Clip, .Keeps_Tab},
	}
}

// The editor's look at the box: a border shows only while it is focused.
_to_editor_box_style :: proc(is_focused, is_monospace: bool, style: ui.Style) -> ui.Style {
	look := ui.merge(_to_editor_style(is_monospace), style)
	look.border_width = 0
	look.border_color = with_opacity(colors.primary, _FOCUS_BORDER_ALPHA)
	if is_focused do look.border_width = shape.border

	return look
}

// A line's height, from the style's font size.
_to_editor_line_height :: proc(look: ui.Style) -> f32 {
	line_height := to_line_height(look.font_size)
	if line_height == 0 do line_height = math.ceil(look.font_size * 1.4)

	return line_height
}

// The style of the text inside the editor, which wraps to the box's width.
_to_editor_text_style :: proc(look: ui.Style, line_height: f32) -> ui.Style {
	return {
		width       = ui.fill(),
		min_size    = {0, line_height},
		font_size   = look.font_size,
		font_family = look.font_family,
		line_height = line_height,
		text_fit    = .Wrap,
	}
}

_follow_input_focus :: proc(input: ^Text_Input, box: ^ui.Box, has_ui_focus: bool) {
	switch {
	case _window.focus_request == input:
		ui.focus(box)
		_window.focus_request = nil
	case has_ui_focus && !input.is_focused:
		_take_keyboard(input)
		ui.request_frame()
	case !has_ui_focus && input.is_focused && !input.is_keeping_focus:
		input.is_focused = false
		delete(input.marked, _heap)
		input.marked = ""
		ui.request_frame()
	}
}

_take_keyboard :: proc(input: ^Text_Input) {
	for other in _window.inputs do other.is_focused = false

	input.is_focused = true
	input._moved_at = platform.now()
}

_find_focused_input :: proc() -> (^Text_Input, bool) {
	for input in _window.inputs do if input.is_focused do return input, true

	return nil, false
}
