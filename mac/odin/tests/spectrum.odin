package tests

import goui ".."
import "core:fmt"
import "core:math"
import "core:testing"

// The FFT is the one piece of the spectrum that can be checked without a speaker.
@(test)
given_a_1_khz_tone_the_loudest_spectrum_bar_sits_near_1_khz :: proc(t: ^testing.T) {
	samples := make([]f32, goui.SPECTRUM_SIZE)
	bars := make([]f32, goui.SPECTRUM_BAR_COUNT)
	defer {
		delete(samples)
		delete(bars)
	}

	for index in 0 ..< goui.SPECTRUM_SIZE {
		samples[index] = f32(0.5 * math.sin_f64(2 * math.PI * 1000 * f64(index) / 48_000))
	}

	goui.to_spectrum_bars(samples, bars)

	peak := 0
	for value, index in bars {
		if value > bars[peak] do peak = index
	}

	low_hz := 20 * math.pow_f64(1000, f64(peak) / f64(goui.SPECTRUM_BAR_COUNT))
	high_hz := 20 * math.pow_f64(1000, f64(peak + 1) / f64(goui.SPECTRUM_BAR_COUNT))
	fmt.println("spectrum peak bar", peak, "from", low_hz, "to", high_hz)

	testing.expect(t, low_hz <= 1000 && high_hz >= 1000, "the loudest bar does not cover 1 kHz")
}
