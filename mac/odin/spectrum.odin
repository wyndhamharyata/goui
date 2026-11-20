// The spectrum behind the curve: the last 4096 frames the engine played, through an FFT.
package main

import "core:math"
import "engine"
import "thor/ui"

SPECTRUM_SIZE :: 4096
SPECTRUM_BAR_COUNT :: 128
// Below this the bars stay empty. The floor matches the extension's -100 dB, so the bars read as they do there.
SPECTRUM_FLOOR_DB :: -96.0
// A full-scale sine reads 0 dB at its peak bin after the Hann window.
SPECTRUM_FULL_SCALE :: f32(SPECTRUM_SIZE) / 4
// The FFT runs at this rate; the bars interpolate between its readings at the screen's rate.
SPECTRUM_SAMPLE_SECONDS :: 1.0 / 30.0
// The share of the way to the new reading in one 60 fps frame. Other frame rates scale by time,
// so moving the pointer cannot make the bars settle faster.
SPECTRUM_BLEND_PER_60FPS :: 0.12
TWO_PI_F32 :: f32(6.283185307179586)

Spectrum :: struct {
	bars:           [SPECTRUM_BAR_COUNT]f32,
	targets:        [SPECTRUM_BAR_COUNT]f32,
	samples:        [SPECTRUM_SIZE]f32,
	real:           [SPECTRUM_SIZE]f32,
	imaginary:      [SPECTRUM_SIZE]f32,
	magnitudes:     [SPECTRUM_SIZE / 2]f32,
	sample_elapsed: f64,
	is_updated:     bool,
}

spectrum: Spectrum

// Reads the engine's scope and works out a bar per log-spaced frequency band.
build_spectrum_bars :: proc() {
	if audio_engine.path == nil {
		spectrum.is_updated = false
		return
	}

	if !engine.read_scope(&audio_engine, spectrum.samples[:]) {
		spectrum.is_updated = false
		return
	}

	spectrum.sample_elapsed += f64(ui.frame_seconds())
	if spectrum.sample_elapsed >= SPECTRUM_SAMPLE_SECONDS {
		spectrum.sample_elapsed -= SPECTRUM_SAMPLE_SECONDS
		to_spectrum_bars(spectrum.samples[:], spectrum.targets[:])
	}

	frames_at_60fps := f64(ui.frame_seconds()) * 60
	blend := 1 - math.pow(1 - SPECTRUM_BLEND_PER_60FPS, frames_at_60fps)
	for bar in 0 ..< SPECTRUM_BAR_COUNT {
		spectrum.bars[bar] += (spectrum.targets[bar] - spectrum.bars[bar]) * f32(blend)
	}

	spectrum.is_updated = true
}

// The loudest gain across each bar's frequency range, normalised to 0..1.
to_spectrum_bars :: proc(samples: []f32, bars: []f32) {
	size := SPECTRUM_SIZE
	for index in 0 ..< size {
		// A Hann window keeps the tone's skirt narrow.
		window := 0.5 - 0.5 * math.cos_f32(TWO_PI_F32 * f32(index) / f32(size - 1))
		spectrum.real[index] = samples[index] * window
		spectrum.imaginary[index] = 0
	}

	fft(spectrum.real[:], spectrum.imaginary[:])

	range_hz := ZOOM_RANGES_HZ[int(plot_state.zoom)]
	for bar in 0 ..< len(bars) {
		low_hz := range_hz[0] * math.pow(range_hz[1] / range_hz[0], f64(bar) / f64(len(bars)))
		high_hz := range_hz[0] * math.pow(range_hz[1] / range_hz[0], f64(bar + 1) / f64(len(bars)))
		first_bin := max(int(low_hz / 48_000 * f64(size)), 1)
		last_bin := max(min(int(high_hz / 48_000 * f64(size)), size / 2 - 1), first_bin)

		loudest := 0.0
		for bin in first_bin ..= last_bin {
			magnitude := math.sqrt(
				spectrum.real[bin] * spectrum.real[bin] +
				spectrum.imaginary[bin] * spectrum.imaginary[bin],
			)
			loudest = max(loudest, f64(magnitude))
		}

		level_db := 20 * math.log10(max(loudest / f64(SPECTRUM_FULL_SCALE), 1e-9))
		bars[bar] = f32(clamp((level_db - SPECTRUM_FLOOR_DB) / (0 - SPECTRUM_FLOOR_DB), 0, 1))
	}
}

// In-place iterative radix-2 Cooley-Tukey FFT.
fft :: proc(real, imaginary: []f32) {
	size := len(real)

	// Bit-reverse order first.
	j := 0
	for i in 1 ..< size {
		bit := size >> 1
		for j & bit != 0 {
			j ~= bit
			bit >>= 1
		}
		j |= bit
		if i < j {
			real[i], real[j] = real[j], real[i]
			imaginary[i], imaginary[j] = imaginary[j], imaginary[i]
		}
	}

	length := 2
	for length <= size {
		angle_share := -TWO_PI_F32 / f32(length)
		for start := 0; start < size; start += length {
			step := length / 2
			for k in 0 ..< step {
				angle := angle_share * f32(k)
				twiddle_real := math.cos_f32(angle)
				twiddle_imaginary := math.sin_f32(angle)

				even := start + k
				odd := even + step
				odd_real := real[odd] * twiddle_real - imaginary[odd] * twiddle_imaginary
				odd_imaginary := real[odd] * twiddle_imaginary + imaginary[odd] * twiddle_real

				real[odd] = real[even] - odd_real
				imaginary[odd] = imaginary[even] - odd_imaginary
				real[even] += odd_real
				imaginary[even] += odd_imaginary
			}
		}
		length *= 2
	}

}
