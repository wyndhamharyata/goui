package kit

import "../ui"

_PALETTE_WIDTH :: 560
_PALETTE_ROW_HEIGHT :: 32
_PALETTE_SHOWN_ROWS :: 8
// The palette's top edge as a share of the window's height.
_PALETTE_TOP_SHARE :: 0.18

_Palette :: struct {
	input:       Text_Input,
	highlighted: int,
}

// The panel a command palette sits in: near the top of the window, with tight padding, over the dimmed
// page. Escape or a press outside it closes it. Build a search field and rows inside the if.
@(deferred_out = _end_dialog)
palette_dialog :: proc(id: string, is_open: ^bool, width: f32 = _PALETTE_WIDTH) -> bool {
	if is_open^ do _close_palette_on_press(id, is_open)
	top := ui.window_size().y * _PALETTE_TOP_SHARE

	return _begin_dialog(id, is_open, width, 6, 4, top)
}

// Returns the id of the option the person runs this frame; disabled options never show.
command_palette :: proc(
	id: string,
	is_open: ^bool,
	options: []Option,
	placeholder := "Type a command",
	empty_text := "No commands match",
) -> (
	picked: string,
) {
	state := &_window.palette
	field := &state.input

	// Its scope is the whole procedure, so the dialog ends as command_palette returns.
	is_shown := palette_dialog(id, is_open)
	if !is_shown {
		if len(field.text) > 0 do set_input_text(field, "")
		state.highlighted = 0
		return ""
	}

	_build_palette_search(field, placeholder, state)

	shown := _to_shown_options(options)
	ranked := _to_ranked_indexes(_to_labels(shown[:]), to_input_text(field))
	if len(ranked) == 0 {
		ui.box("", {width = ui.fill(), padding = {12, 8, 12, 8}, text_color = with_opacity(colors.base_content, 0.5)}, empty_text)
		return ""
	}
	state.highlighted = clamp(state.highlighted + field.step, 0, len(ranked) - 1)

	picked = _build_palette_results(shown, ranked, state.highlighted, field.step)
	if field.is_submitted do picked = shown[ranked[state.highlighted]].id
	if picked != "" {
		is_open^ = false
		ui.request_frame()
	}

	return picked
}

// A press outside the palette closes it, as a press outside a popover does.
_close_palette_on_press :: proc(id: string, is_open: ^bool) {
	last := ui.find_box(id, ui._state._overlay_root)
	panel: ^ui.Box
	if last != nil do panel = ui.find_box("panel", last)
	press, is_pressed := ui._pressed_at()
	if panel != nil && is_pressed && !_is_point_in(panel.rect, press) do is_open^ = false
}

_build_palette_search :: proc(field: ^Text_Input, placeholder: string, state: ^_Palette) {
	field.is_taking_up_down = true
	field_look := ui.Style {
		height    = ui.points(36),
		font_size = 15,
		flags     = {.Tab_As_Arrows},
	}
	text_field("search", field, placeholder, "magnifyingglass", variant = .Ghost, style = field_look)
	if field.is_changed do state.highlighted = 0
}

// The options that are not disabled, in the temp allocator.
_to_shown_options :: proc(options: []Option) -> [dynamic]Option {
	shown := make([dynamic]Option, 0, len(options), context.temp_allocator)
	for option in options do if !option.is_disabled do append(&shown, option)

	return shown
}

// The ranked rows, scrolling to keep the highlighted one in view; returns the row activated by a click.
_build_palette_results :: proc(shown: [dynamic]Option, ranked: []int, highlighted: int, step: int) -> (picked: string) {
	divider()
	list_look := ui.Style {
		width    = ui.fill(),
		max_size = {0, _PALETTE_SHOWN_ROWS * (_PALETTE_ROW_HEIGHT + 1)},
		gap      = 1,
		flags    = {.Scroll, .Clip},
	}
	if ui.col("results", list_look) {
		list := ui.current_parent()
		for index, place in ranked {
			option := shown[index]
			if _build_command_row(option, place == highlighted) do picked = option.id
		}
		if step != 0 do _scroll_to_row(list, highlighted)
	}

	return
}

_build_command_row :: proc(command: Option, is_highlighted: bool) -> bool {
	hover_bg := with_opacity(colors.base_content, HOVER_OPACITY)
	if is_highlighted do hover_bg = colors.primary
	look := ui.Style {
		width         = ui.fill(),
		height        = ui.points(_PALETTE_ROW_HEIGHT),
		axis          = .X,
		align         = .Center,
		gap           = 10,
		padding       = {10, 0, 10, 0},
		corner_radius = shape.radius_field - _FIELD_INSET_RADIUS,
		bg            = colors.primary if is_highlighted else {},
		hover_bg      = hover_bg,
		press_bg      = _to_darker(colors.primary, _FILL_HOVER_DARKEN),
		pointer       = .Click,
		flags         = {.No_Focus_Ring},
	}
	row := ui.box(command.id, look)
	row.role, row.label, row.is_on = .Menu_Item, command.label, is_highlighted

	if ui.scope(row) {
		_build_command_row_body(command, is_highlighted)
	}

	return ui.signal(row).is_activated
}

_build_command_row_body :: proc(command: Option, is_highlighted: bool) {
	text_color := colors.primary_content if is_highlighted else colors.base_content
	icon_color := with_opacity(colors.base_content, 0.7)
	if is_highlighted do icon_color = text_color
	if command.icon != "" do icon_box(command.icon, 14, icon_color)
	ui.box("", {width = ui.fill(), text_color = text_color, font_size = 13, text_fit = .Truncate}, command.label)
	if command.hint != "" {
		ui.box("", {text_color = with_opacity(text_color, 0.6), font_size = 12}, command.hint)
	}
}

_scroll_to_row :: proc(list: ^ui.Box, index: int) {
	row_top := f32(index) * (_PALETTE_ROW_HEIGHT + 1)
	row_bottom := row_top + _PALETTE_ROW_HEIGHT
	height := list.size.y
	if row_top < list.scroll do ui.set_scroll(list, row_top)
	if row_bottom > list.scroll + height do ui.set_scroll(list, row_bottom - height)
}
