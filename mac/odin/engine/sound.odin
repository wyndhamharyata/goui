// goui's sound as the engine plays it, checked at the edge and worked out once.
package engine

import "core:math"

PREAMP_MIN_DB :: -24.0
PREAMP_MAX_DB :: 12.0
SWEEP_POINT_COUNT :: 121
FREQUENCY_MIN_HZ :: 20.0
FREQUENCY_MAX_HZ :: 20_000.0
// The extension works its auto preamp out at this rate, whatever the Mac plays at.
AUTO_PREAMP_SAMPLE_RATE_HZ :: 48_000.0

Band_Type :: enum i32 {
	Peak      = 0,
	Low_Shelf = 1,
	High_Shelf = 2,
	Low_Pass  = 3,
	High_Pass = 4,
	Band_Pass = 5,
	Notch     = 6,
	All_Pass  = 7,
}

// Which channel a band plays on. Left is the tap's first channel, Right its second.
Band_Channel :: enum i32 {
	Both  = 0,
	Left  = 1,
	Right = 2,
}

Band :: struct {
	on:           bool,
	type:         Band_Type,
	frequency_hz: f64,
	gain_db:      f64,
	q:            f64,
	channel:      Band_Channel,
}

Sound :: struct {
	enabled:   bool,
	preamp_db: f64,
	bands:     [dynamic]Band,
}

// The sound as the C render code takes it, with the bands that are off left out.
to_render_sound :: proc(
	enabled: bool,
	preamp_db: f64,
	bands: []Band,
	allocator := context.allocator,
) -> (
	played_preamp_db: f64,
	render_bands: []Render_Band,
	ok: bool,
	err: string,
) {
	if preamp_db < PREAMP_MIN_DB || preamp_db > PREAMP_MAX_DB {
		return 0, nil, false, "The preamp must be from -24 to 12 dB"
	}

	played := make([dynamic]Render_Band, 0, MAX_BAND_COUNT, allocator)
	if enabled {
		for band in bands {
			if !band.on do continue

			render_band, band_ok, band_err := to_render_band(band)
			if !band_ok {
				delete(played)
				return 0, nil, false, band_err
			}

			append(&played, render_band)
		}
	}

	if len(played) > MAX_BAND_COUNT {
		delete(played)
		return 0, nil, false, "goui plays up to 32 bands at once"
	}

	// Off plays the sound as it came in, so A/B without Level match hears the preamp go too.
	if !enabled do return 0, played[:], true, ""

	return preamp_db, played[:], true, ""
}

to_render_band :: proc(band: Band) -> (render_band: Render_Band, ok: bool, err: string) {
	if band.frequency_hz <= 0 || math.is_nan(band.frequency_hz) do return {}, false, "A band needs a frequency above 0"
	if band.q <= 0 || math.is_nan(band.q) do return {}, false, "A band needs a Q above 0"
	if math.is_nan(band.gain_db) do return {}, false, "A band needs a finite gain"

	return {kind = i32(band.type), frequency_hz = band.frequency_hz, gain_db = band.gain_db, q = band.q, channel = band.channel}, true, ""
}

// The highest boost either channel reaches, so the preamp turns the sound down enough for both.
auto_preamp_db :: proc(bands: []Band) -> f64 {
	frequencies := make([]f64, SWEEP_POINT_COUNT, context.temp_allocator)
	magnitudes := make([]f64, SWEEP_POINT_COUNT, context.temp_allocator)
	totals_left := make([]f64, SWEEP_POINT_COUNT, context.temp_allocator)
	totals_right := make([]f64, SWEEP_POINT_COUNT, context.temp_allocator)

	ratio := FREQUENCY_MAX_HZ / FREQUENCY_MIN_HZ
	for index in 0 ..< SWEEP_POINT_COUNT {
		frequencies[index] = FREQUENCY_MIN_HZ * math.pow(ratio, f64(index) / f64(SWEEP_POINT_COUNT - 1))
	}

	for band in bands {
		if !band.on do continue

		render_band, ok, _ := to_render_band(band)
		if !ok do continue

		render_band_response(render_band, AUTO_PREAMP_SAMPLE_RATE_HZ, frequencies, magnitudes)
		for ratio_db, index in magnitudes {
			boost_db := 20 * math.log10(max(ratio_db, 1e-9))
			if band.channel != .Right do totals_left[index] += boost_db
			if band.channel != .Left do totals_right[index] += boost_db
		}
	}

	highest := 0.0
	for total in totals_left do highest = max(highest, total)
	for total in totals_right do highest = max(highest, total)

	return 0 - highest
}

to_clamped_preamp_db :: proc(preamp_db: f64) -> f64 {
	return clamp(preamp_db, PREAMP_MIN_DB, PREAMP_MAX_DB)
}
