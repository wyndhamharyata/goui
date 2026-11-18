package kit

import "../platform"
import "../ui"
import "core:fmt"
import "core:time/datetime"

// Shows date^ in the person's short format, or the placeholder; label names it. Picking a day closes the calendar.
date_picker :: proc(
	id: string,
	label: string,
	date: ^datetime.Date,
	placeholder := "No date",
	prev_label := "Previous Month",
	next_label := "Next Month",
) -> ui.Signal {
	look := _to_date_picker_style()
	box := ui.box(id, look)
	shown := placeholder
	if date^ != {} do shown = platform.format_date(date^, "yMMMd")
	box.role, box.label = .Pop_Up, label
	if date^ != {} do box.value = shown
	trigger := ui.signal(box)

	if ui.scope(box) do _build_date_picker_body(date^, look.text_color, shown)

	is_open := _window.open_pop_up == box._key
	if trigger.is_activated do is_open = !is_open
	is_changed := false
	if popover(fmt.tprintf("%s_calendar", id), &is_open, box) {
		if ui.col("padding", {padding = 6}) {
			if _window.popover.is_focusing_first do _focus_calendar(date^)
			if calendar("calendar", label, date, prev_label, next_label).is_changed {
				is_changed = true
				is_open = false
			}
		}
	}
	_set_open_pop_up(box, is_open)

	signal := trigger
	signal.is_changed = is_changed

	return signal
}

_to_date_picker_style :: proc() -> ui.Style {
	look, _ := _tone_style(.Base, .Solid)
	look.height = ui.points(_BUTTON_HEIGHT)
	look.axis = .X
	look.align = .Center
	look.gap = 8
	look.padding = {10, 0, 12, 0}
	look.corner_radius = shape.radius_field
	look.pointer = .Click

	return look
}

// The calendar icon and the date, or the placeholder in fainter text.
_build_date_picker_body :: proc(date: datetime.Date, text_color: [4]f32, shown: string) {
	icon_box("calendar", 12, with_opacity(text_color, 0.7))
	color := text_color
	if date == {} do color = with_opacity(text_color, 0.5)
	ui.box("", {text_color = color, font_size = 13, font_weight = .Medium}, shown)
}

// When the keyboard opens the picker, focus lands on the picked day, or today.
_focus_calendar :: proc(date: datetime.Date) {
	_window.popover.is_focusing_first = false
	_window.calendars.focus_key = ui._to_key("calendar", ui.current_parent()._seed)
	focus_day := date
	if focus_day == {} do focus_day = today()
	_window.calendars.focus_day = focus_day
}
