package kit

import "../platform"
import "../ui"
import "core:fmt"
import "core:time/datetime"

_CALENDAR_DAY_SIZE :: 30
_CALENDAR_GAP :: 2
_CALENDAR_WEEKS :: 6

_Calendars :: struct {
	// The month each calendar shows, by its box key, as that month's first day.
	months:    map[u64]datetime.Date,
	// The calendar with this key gives keyboard focus to focus_day as kit builds the day.
	focus_key: u64,
	focus_day: datetime.Date,
}

// Weeks start on the person's first weekday. Left and Right move a day, Up and Down a week.
// Page Up and Page Down move a month. Return picks. Sets is_changed on the frame date^ changes.
calendar :: proc(id: string, label: string, date: ^datetime.Date, prev_label := "Previous Month", next_label := "Next Month") -> ui.Signal {
	_keep_state(_window)
	width: f32 = 7 * _CALENDAR_DAY_SIZE + 6 * _CALENDAR_GAP
	box := ui.box(id, {width = ui.points(width), axis = .Y, gap = 6})
	box.label = label
	state := &_window.calendars
	shown := _to_shown_month(state, box._key, date^)
	is_changed := false

	if ui.scope(box) {
		shown = _build_month_row(shown, prev_label, next_label)

		start := _to_week_start(shown)
		_build_weekday_row(start)

		is_changed, shown = _build_day_grid(box, date, shown, start, state, width)
	}

	state.months[box._key] = shown
	signal := ui.signal(box)
	signal.is_changed = is_changed

	return signal
}

// The month the calendar showed last frame, or date's, as its first day.
_to_shown_month :: proc(state: ^_Calendars, key: u64, date: datetime.Date) -> datetime.Date {
	shown := state.months[key] or_else {}
	if shown == {} {
		shown = date
		if shown == {} do shown = today()
	}
	shown.day = 1

	return shown
}

// The month's name with its arrows; returns the month to show.
_build_month_row :: proc(month: datetime.Date, prev_label, next_label: string) -> datetime.Date {
	shown := month
	if ui.row("month", {width = ui.fill(), align = .Center, gap = 2, padding = {4, 0, 0, 0}}) {
		text(platform.format_date(shown, "yMMMM"), font_size = 13, weight = .Semibold)
		if button("prev_month", prev_label, "chevron.left", variant = .Ghost, icon_size = 12, is_label_hidden = true).is_activated do shown = add_months(shown, -1)
		if button("next_month", next_label, "chevron.right", variant = .Ghost, icon_size = 12, is_label_hidden = true).is_activated do shown = add_months(shown, 1)
	}

	return shown
}

// The first day of the week start's week, on the person's first weekday.
_to_week_start :: proc(shown: datetime.Date) -> datetime.Date {
	return _add_days(shown, -((_to_weekday(shown) - platform.read_first_weekday() + 7) % 7))
}

_build_weekday_row :: proc(start: datetime.Date) {
	if ui.row("weekdays", {gap = _CALENDAR_GAP}) {
		for column in 0 ..< 7 {
			name := platform.format_date(_add_days(start, column), "EEEEEE")
			text(name, with_opacity(colors.base_content, 0.5), 11, .Semibold, ui.points(_CALENDAR_DAY_SIZE), .Center)
		}
	}
}

// Six weeks of days; clicking one picks it, and a key on a focused day moves focus.
// is_changed is set when date^ changes, and shown_month is the month to show next.
_build_day_grid :: proc(box: ^ui.Box, date: ^datetime.Date, shown: datetime.Date, start: datetime.Date, state: ^_Calendars, width: f32) -> (is_changed: bool, shown_month: datetime.Date) {
	shown_month = shown
	days := ui.box("days", {width = ui.points(width), axis = .X, gap = _CALENDAR_GAP, flags = {.Wrap_Children, .Arrow_Keys}})
	today_date := today()

	if ui.scope(days) {
		for index in 0 ..< 7 * _CALENDAR_WEEKS {
			day := _add_days(start, index)
			picked, moved := _build_day(box, day, date^, shown_month, today_date)
			if picked {
				if date^ != day do is_changed = true
				date^ = day
				shown_month = {day.year, day.month, 1}
				ui.request_frame()
			}
			if moved != {} {
				state.focus_key = box._key
				state.focus_day = moved
				shown_month = {moved.year, moved.month, 1}
				ui.request_frame()
			}
		}
	}

	return
}

// is_picked is set on click; moved is the day a key moves focus to, else the zero date.
_build_day :: proc(calendar_box: ^ui.Box, day, picked, shown, today_date: datetime.Date) -> (is_picked: bool, moved: datetime.Date) {
	cell := _build_day_cell(day, picked, shown, today_date)
	signal := ui.signal(cell)

	// Tab enters the days at the picked one, or today.
	if cell.is_on || (picked == {} && day == today_date) do _enter_group_at(cell)
	state := &_window.calendars
	if state.focus_key == calendar_box._key && state.focus_day == day {
		ui.focus(cell)
		state.focus_key = 0
	}

	if signal.is_focused && cell.forced == .None do moved = _to_moved_day(day)

	return signal.is_activated, moved
}

_build_day_cell :: proc(day, picked, shown, today_date: datetime.Date) -> ^ui.Box {
	is_on := day == picked
	is_today := day == today_date
	press_color := with_opacity(colors.base_content, SELECTED_OPACITY)
	if is_on do press_color = _to_darker(colors.primary, _FILL_HOVER_DARKEN)
	hover_color := with_opacity(colors.base_content, HOVER_OPACITY)
	if is_on do hover_color = colors.primary
	look := ui.Style {
		width         = ui.points(_CALENDAR_DAY_SIZE),
		height        = ui.points(_CALENDAR_DAY_SIZE),
		text_align    = .Center,
		corner_radius = _CALENDAR_DAY_SIZE / 2,
		bg            = colors.primary if is_on else {},
		hover_bg      = hover_color,
		press_bg      = press_color,
		text_color    = _to_day_text_color(day, picked, shown, today_date),
		font_size     = 13,
		font_weight   = .Semibold if is_today else .Regular,
		pointer       = .Click,
	}
	name := fmt.tprintf("%04d-%02d-%02d", day.year, day.month, day.day)
	cell := ui.box(name, look, fmt.tprint(day.day))
	cell.role, cell.label, cell.is_on = .Button, platform.format_date(day, "yMMMMEEEEd"), is_on

	return cell
}

_to_day_text_color :: proc(day, picked, shown, today_date: datetime.Date) -> [4]f32 {
	switch {
	case day == picked:
		return colors.primary_content
	case day == today_date:
		return colors.primary
	case day.month != shown.month:
		return with_opacity(colors.base_content, 0.35)
	}

	return colors.base_content
}

// The day the arrow or Page keys on a focused day move to, else the zero date.
_to_moved_day :: proc(day: datetime.Date) -> (moved: datetime.Date) {
	Move :: struct {
		key:          platform.Key,
		days, months: int,
	}
	for move in ([]Move{{.Up, -7, 0}, {.Down, 7, 0}, {.Page_Up, 0, -1}, {.Page_Down, 0, 1}}) {
		if !ui.is_key_pressed(move.key) || ui.is_key_taken(move.key) do continue

		moved = add_months(_add_days(day, move.days), move.months)
		ui._state._taken_keys += {int(move.key)}
	}

	return
}
