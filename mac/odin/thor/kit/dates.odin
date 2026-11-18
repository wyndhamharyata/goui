package kit

import "../platform"
import "core:time/datetime"

// Today's date in the person's time zone.
today :: proc() -> datetime.Date {
	return platform.read_today()
}

// Clamps the day to the last day of a shorter month.
add_months :: proc(date: datetime.Date, months: int) -> datetime.Date {
	index := int(date.year) * 12 + int(date.month) - 1 + months
	year, month := index / 12, index % 12 + 1
	last, _ := datetime.last_day_of_month(year, i8(month))

	return {i64(year), i8(month), min(date.day, last)}
}

// 1 for Sunday through 7 for Saturday.
_to_weekday :: proc(date: datetime.Date) -> int {
	ordinal, _ := datetime.date_to_ordinal(date)

	return int(datetime.day_of_week(ordinal)) + 1
}

// The calendar's days are always valid, so the error is never set.
_add_days :: proc(date: datetime.Date, days: int) -> datetime.Date {
	moved, _ := datetime.add_days_to_date(date, i64(days))

	return moved
}
