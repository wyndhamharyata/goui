package dev

import "../images"
import "../platform"
import "../ui"
import "core:fmt"
import "core:math"
import "core:slice"
import "core:time"

BENCH_DELAY :: 1 * time.Second

BENCH_SPEED :: 1500

// For THOR_BENCH, scrolls the scroll area with the most to scroll. Time sets the place, so slow frames keep the speed.
_bench_scroll :: proc() {
	if !is_bench || _first_frame_end == {} do return

	box := _to_longest_scroll_box()
	if box == nil do return
	max_scroll := box.content_size.y - box.size.y
	if max_scroll <= 0 do return
	if time.tick_diff(_first_frame_end, _frame_start) < BENCH_DELAY do return

	_start_bench(box, max_scroll)

	seconds := f32(time.duration_seconds(time.tick_diff(_bench_start, _frame_start)))
	pos := _bench_from + _bench_direction * seconds * BENCH_SPEED
	ui.set_scroll(box, _to_bounced(pos, max_scroll))
}

// The column with the most to scroll.
_to_longest_scroll_box :: proc() -> ^ui.Box {
	box: ^ui.Box
	for _, candidate in ui._state._boxes {
		is_column := .Scroll in candidate.style.flags && candidate.style.axis == .Y
		is_longer := box == nil || candidate.content_size.y - candidate.size.y > box.content_size.y - box.size.y
		if is_column && is_longer do box = candidate
	}

	return box
}

// The first scrolling frame sets where the run starts and which way it goes.
_start_bench :: proc(box: ^ui.Box, max_scroll: f32) {
	if _bench_start != {} do return

	_bench_start = _frame_start
	_bench_from = box.scroll
	_bench_direction = -1
	if box.scroll < max_scroll / 2 do _bench_direction = 1
}

// Folds a position into 0..max_scroll so the scroll turns back at each end.
_to_bounced :: proc(pos, max_scroll: f32) -> f32 {
	period := 2 * max_scroll
	folded := math.mod(pos, period)
	if folded < 0 do folded += period

	if folded <= max_scroll do return folded

	return period - folded
}

end_bench :: proc() {
	first := 0
	for time.tick_diff(_bench_start, frame_starts[first]) < 0 do first += 1

	starts := frame_starts[first:]
	builds := build_durations[first:]

	for start in starts {
		microseconds := time.duration_microseconds(time.tick_diff(_bench_start, start))
		fmt.printfln("frame %d", i64(microseconds))
	}

	slice.sort(builds)
	gaps: [dynamic]time.Duration
	for index in 1 ..< len(starts) {
		append(&gaps, time.tick_diff(starts[index - 1], starts[index]))
	}
	slice.sort(gaps[:])

	_print_bench_stats("build per frame ms", builds)

	ready, total := images.list_counts()
	fmt.printfln("images on the GPU %d, known %d", ready, total)

	_print_bench_stats("gap between frames ms", gaps[:])
	fmt.println("done")

	platform.quit()
}

_print_bench_stats :: proc(label: string, sorted: []time.Duration) {
	fmt.printfln(
		"%s: p50 %.2f p99 %.2f max %.2f",
		label,
		_to_percentile_ms(sorted, 0.5),
		_to_percentile_ms(sorted, 0.99),
		_to_percentile_ms(sorted, 1),
	)
}

_to_percentile_ms :: proc(sorted: []time.Duration, fraction: f64) -> f64 {
	return time.duration_milliseconds(sorted[int(math.floor(f64(len(sorted) - 1) * fraction))])
}
