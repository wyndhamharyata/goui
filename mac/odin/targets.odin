// The AutoEQ targets, and the bands that move an AutoEQ file from its own target to another.
package main

import "core:encoding/json"
import "core:math"
import "base:runtime"
import "core:os"
import "engine"
import "thor/app"

AUTOEQ_SWEEP_POINT_COUNT :: 121
AUTOEQ_FIT_TOP_HZ :: 12_000
AUTOEQ_FIT_BOOST_DB :: 6
AUTOEQ_FIT_CUT_DB :: -12
AUTOEQ_PEAK_Q :: 1.4
AUTOEQ_REFINE_ROUNDS :: 80
AUTOEQ_MAX_PEAK_COUNT :: 4
AUTOEQ_CLOSE_ENOUGH_DB :: 0.5
AUTOEQ_SMALLEST_GAIN_DB :: 0.2
AUTOEQ_BASS_SHELF_HZ :: 105

Target_Measurement :: struct {
	source: string `json:"source"`,
	form:   string `json:"form"`,
	rig:    string `json:"rig"`,
}

Target_Set :: struct {
	labels:       []string             `json:"labels"`,
	measurements: []Target_Measurement `json:"measurements"`,
}

Target_Curve :: struct {
	label:    string  `json:"label"`,
	bass_db:  f64     `json:"bassDb"`,
	curve_db: []f64   `json:"curveDb"`,
}

Target_Data :: struct {
	source:      string         `json:"source"`,
	point_count: int            `json:"pointCount"`,
	target_sets: []Target_Set   `json:"targetSets"`,
	targets:     []Target_Curve `json:"targets"`,
}

targets: Target_Data
sweep_hz: [AUTOEQ_SWEEP_POINT_COUNT]f64

load_targets :: proc() {
	// The curves outlive every frame, so they take the heap, whatever the caller's allocator.
	heap := runtime.heap_allocator()
	data, read_err := os.read_entire_file_from_path(app.resource_path("targets.json", heap), heap)
	// A test binary runs from the package folder, where the file is not under its resources.
	if read_err != nil {
		data, read_err = os.read_entire_file_from_path("resources/targets.json", heap)
	}
	if read_err != nil do return

	json.unmarshal(data, &targets, allocator = heap)
	delete(data, heap)

	low_hz := engine.FREQUENCY_MIN_HZ
	high_hz := engine.FREQUENCY_MAX_HZ
	for index in 0 ..< AUTOEQ_SWEEP_POINT_COUNT {
		share := f64(index) / f64(AUTOEQ_SWEEP_POINT_COUNT - 1)
		sweep_hz[index] = low_hz * math.pow(high_hz / low_hz, share)
	}
}

find_target_set :: proc(item: ^AutoEq_Item) -> (set: ^Target_Set, ok: bool) {
	for &target_set in targets.target_sets {
		for measurement in target_set.measurements {
			if measurement.source != item.source || measurement.form != item.form_key do continue
			if measurement.rig != "" && measurement.rig != item.rig do continue

			return &target_set, true
		}
	}

	return nil, false
}

find_target_curve :: proc(label: string) -> (curve: ^Target_Curve, ok: bool) {
	for &target in targets.targets {
		if target.label == label do return &target, true
	}

	return nil, false
}

// The bands that move the sound from AutoEQ's own target to the target the person picks.
fit_target_change :: proc(from, to: ^Target_Curve) -> [dynamic]Band {
	from_db := target_curve_db(from)
	to_db := target_curve_db(to)

	one_khz_index := 0
	for frequency, index in sweep_hz {
		if frequency >= 1000 {
			one_khz_index = index
			break
		}
	}

	level_shift := to_db[one_khz_index] - from_db[one_khz_index]
	curve_db: [AUTOEQ_SWEEP_POINT_COUNT]f64
	for index in 0 ..< AUTOEQ_SWEEP_POINT_COUNT {
		curve_db[index] = min(to_db[index] - from_db[index] - level_shift, AUTOEQ_FIT_BOOST_DB)
	}

	bands := make([dynamic]Band, 0, 6)
	append(&bands, Band{on = true, type = .Low_Shelf, frequency_hz = AUTOEQ_BASS_SHELF_HZ, q = 0.71})
	append(&bands, Band{on = true, type = .High_Shelf, frequency_hz = 10_000, q = 0.71})
	refine_fit(&bands, curve_db[:])

	for _ in 0 ..< AUTOEQ_MAX_PEAK_COUNT {
		played_db := response_db(bands[:])
		worst := 0

		for frequency, index in sweep_hz {
			if frequency > AUTOEQ_FIT_TOP_HZ do break
			if abs(curve_db[index] - played_db[index]) > abs(curve_db[worst] - played_db[worst]) do worst = index
		}

		miss_db := curve_db[worst] - played_db[worst]
		if abs(miss_db) < AUTOEQ_CLOSE_ENOUGH_DB do break

		append(&bands, Band{
			on = true,
			type = .Peak,
			frequency_hz = sweep_hz[worst],
			gain_db = clamp(miss_db, AUTOEQ_FIT_CUT_DB, AUTOEQ_FIT_BOOST_DB),
			q = AUTOEQ_PEAK_Q,
		})
		refine_fit(&bands, curve_db[:])
	}

	kept := make([dynamic]Band, 0, len(bands))
	for &band in bands {
		if abs(band.gain_db) < AUTOEQ_SMALLEST_GAIN_DB do continue

		band.frequency_hz = math.round(band.frequency_hz)
		band.gain_db = math.round(band.gain_db * 10) / 10
		band.q = math.round(band.q * 100) / 100
		append(&kept, band)
	}

	delete(bands)

	return kept
}

target_curve_db :: proc(target: ^Target_Curve) -> [AUTOEQ_SWEEP_POINT_COUNT]f64 {
	result: [AUTOEQ_SWEEP_POINT_COUNT]f64
	bass := [1]Band{{on = true, type = .Low_Shelf, frequency_hz = AUTOEQ_BASS_SHELF_HZ, gain_db = target.bass_db, q = 0.71}}
	bass_db := response_db(bass[:])

	for index in 0 ..< AUTOEQ_SWEEP_POINT_COUNT {
		level := 0.0
		if index < len(target.curve_db) do level = target.curve_db[index]
		result[index] = level + bass_db[index]
	}

	return result
}

// The summed gain of the bands at the sweep's points.
response_db :: proc(bands: []Band) -> [AUTOEQ_SWEEP_POINT_COUNT]f64 {
	totals: [AUTOEQ_SWEEP_POINT_COUNT]f64

	for band in bands {
		if !band.on do continue

		render_band, ok, _ := engine.to_render_band(to_config_band(band))
		if !ok do continue

		magnitudes: [AUTOEQ_SWEEP_POINT_COUNT]f64
		engine.render_band_response(render_band, 48_000, sweep_hz[:], magnitudes[:])
		for magnitude, index in magnitudes do totals[index] += 20 * math.log10(max(magnitude, 1e-9))
	}

	return totals
}

Knob_Key :: enum {
	Gain,
	Frequency,
	Q,
}

Fit_Knob :: struct {
	band:   ^Band,
	key:    Knob_Key,
	min:    f64,
	max:    f64,
	step:   f64,
	is_log: bool,
}

// Each knob tries a step each way and keeps one that helps, or halves its step.
refine_fit :: proc(bands: ^[dynamic]Band, curve_db: []f64) {
	knobs := make([dynamic]Fit_Knob, 0, len(bands) * 3, context.temp_allocator)
	for &band in bands {
		append(&knobs, Fit_Knob{band = &band, key = .Gain, min = AUTOEQ_FIT_CUT_DB, max = AUTOEQ_FIT_BOOST_DB, step = 1})
		if band.type == .Peak {
			append(&knobs, Fit_Knob{band = &band, key = .Frequency, min = 20, max = 10_000, step = 0.25, is_log = true})
			append(&knobs, Fit_Knob{band = &band, key = .Q, min = 0.4, max = 4, step = 0.25, is_log = true})
		}
		if band.type == .High_Shelf {
			append(&knobs, Fit_Knob{band = &band, key = .Frequency, min = 5000, max = AUTOEQ_FIT_TOP_HZ, step = 0.25, is_log = true})
		}
	}

	error := fit_error(bands[:], curve_db)
	for _ in 0 ..< AUTOEQ_REFINE_ROUNDS {
		is_any_large := false
		for &knob in knobs {
			if knob.step <= 0.01 do continue
			is_any_large = true
			if try_knob(knob, bands, curve_db, &error) do continue
			knob.step /= 2
		}
		if !is_any_large do break
	}
}

try_knob :: proc(knob: Fit_Knob, bands: ^[dynamic]Band, curve_db: []f64, error: ^f64) -> bool {
	before := read_knob(knob)

	for direction in ([2]f64{1, -1}) {
		write_knob(knob, move_knob(knob, before, direction))
		next := fit_error(bands[:], curve_db)
		if next < error^ {
			error^ = next
			return true
		}
	}

	write_knob(knob, before)

	return false
}

read_knob :: proc(knob: Fit_Knob) -> f64 {
	switch knob.key {
	case .Gain:
		return knob.band.gain_db
	case .Frequency:
		return knob.band.frequency_hz
	case .Q:
		return knob.band.q
	}

	return 0
}

write_knob :: proc(knob: Fit_Knob, value: f64) {
	switch knob.key {
	case .Gain:
		knob.band.gain_db = value
	case .Frequency:
		knob.band.frequency_hz = value
	case .Q:
		knob.band.q = value
	}
}

move_knob :: proc(knob: Fit_Knob, value, direction: f64) -> f64 {
	moved := value + direction * knob.step
	if knob.is_log do moved = value * math.pow(2, direction * knob.step)

	return clamp(moved, knob.min, knob.max)
}

fit_error :: proc(bands: []Band, curve_db: []f64) -> f64 {
	played_db := response_db(bands)
	total := 0.0
	count := 0

	for frequency, index in sweep_hz {
		if frequency > AUTOEQ_FIT_TOP_HZ do break
		miss := curve_db[index] - played_db[index]
		total += miss * miss
		count += 1
	}

	if count == 0 do return 0

	return total / f64(count)
}
