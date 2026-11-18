// The Odin render against the C the Swift app plays: the same filters at every frequency, and the
// same samples through a sound change and its fade. The C goes when the Swift app goes.
package tests

import "../engine"
import "core:fmt"
import "core:math"
import "core:testing"

foreign import c_render "../engine/c/libgouirender.a"

@(default_calling_convention = "c")
foreign c_render {
	renderBandResponse :: proc(
		band: engine.Render_Band,
		sample_rate_hz: f64,
		frequencies_hz: [^]f64,
		magnitudes: [^]f64,
		count: u32,
	) ---
	renderStateCreate :: proc(
		preamp_db: f64,
		bands: ^engine.Render_Band,
		band_count: u32,
		sample_rate_hz: f64,
		tap_channel_count: u32,
		tap_buffer_index: u32,
	) -> rawptr ---
	renderStateDestroy :: proc(state: rawptr) ---
	renderTrySetSound :: proc(
		state: rawptr,
		preamp_db: f64,
		bands: ^engine.Render_Band,
		band_count: u32,
	) -> bool ---
	renderAudio :: proc "c" (
		device: u32,
		now: rawptr,
		input: rawptr,
		input_time: rawptr,
		output: rawptr,
		output_time: rawptr,
		client: rawptr,
	) -> i32 ---
}

SAMPLE_RATE_HZ :: 48_000.0
FRAME_COUNT :: 1024
SWEEP_POINT_COUNT :: 121

@(test)
the_odin_biquads_match_the_c_render_at_every_frequency :: proc(t: ^testing.T) {
	frequencies := make([]f64, SWEEP_POINT_COUNT)
	odin_magnitudes := make([]f64, SWEEP_POINT_COUNT)
	c_magnitudes := make([]f64, SWEEP_POINT_COUNT)
	defer {
		delete(frequencies)
		delete(odin_magnitudes)
		delete(c_magnitudes)
	}

	for index in 0 ..< SWEEP_POINT_COUNT {
		frequencies[index] = 20 * math.pow(1000, f64(index) / f64(SWEEP_POINT_COUNT - 1))
	}

	bands := [?]engine.Render_Band {
		{kind = i32(engine.Band_Type.Peak), frequency_hz = 1000, gain_db = 6, q = 1},
		{kind = i32(engine.Band_Type.Low_Shelf), frequency_hz = 105, gain_db = -4, q = 0.71},
		{kind = i32(engine.Band_Type.High_Shelf), frequency_hz = 3500, gain_db = 3, q = 0.71},
		{kind = i32(engine.Band_Type.Low_Pass), frequency_hz = 800, gain_db = 0, q = 0.71},
		{kind = i32(engine.Band_Type.High_Pass), frequency_hz = 5000, gain_db = 0, q = 0.71},
		{kind = i32(engine.Band_Type.Band_Pass), frequency_hz = 2400, gain_db = 0, q = 2},
		{kind = i32(engine.Band_Type.Notch), frequency_hz = 60, gain_db = 0, q = 8},
		{kind = i32(engine.Band_Type.All_Pass), frequency_hz = 700, gain_db = 0, q = 1.4},
	}

	for band in bands {
		engine.render_band_response(band, SAMPLE_RATE_HZ, frequencies, odin_magnitudes)
		renderBandResponse(band, SAMPLE_RATE_HZ, raw_data(frequencies), raw_data(c_magnitudes), SWEEP_POINT_COUNT)

		for odin_magnitude, index in odin_magnitudes {
			c_magnitude := c_magnitudes[index]
			tolerance := max(1e-9, math.abs(c_magnitude) * 1e-9)
			if math.abs(odin_magnitude - c_magnitude) > tolerance {
				testing.fail_now(
					t,
					fmt.tprintf("the Odin and C filters differ for band kind %d at point %d", band.kind, index),
				)
			}
		}
	}
}

@(test)
the_odin_render_plays_the_same_samples_as_the_c_render_through_a_change :: proc(t: ^testing.T) {
	frames := FRAME_COUNT
	input_samples := make([]f32, frames * 2)
	odin_output := make([]f32, frames * 2)
	c_output := make([]f32, frames * 2)
	defer {
		delete(input_samples)
		delete(odin_output)
		delete(c_output)
	}

	// A 1 kHz tone at half scale, the same in both channels.
	for frame in 0 ..< frames {
		sample := f32(math.sin(2 * math.PI * 1000 * f64(frame) / SAMPLE_RATE_HZ) * 0.5)
		input_samples[frame * 2] = sample
		input_samples[frame * 2 + 1] = sample
	}

	first_sound := [?]engine.Render_Band {
		{kind = i32(engine.Band_Type.Peak), frequency_hz = 1000, gain_db = 6, q = 1},
		{kind = i32(engine.Band_Type.Low_Shelf), frequency_hz = 105, gain_db = 2, q = 0.71},
	}
	second_sound := [?]engine.Render_Band {
		{kind = i32(engine.Band_Type.Peak), frequency_hz = 4000, gain_db = -6, q = 2.5},
	}

	odin_state, is_created := engine.render_state_create(
		-3,
		first_sound[:],
		SAMPLE_RATE_HZ,
		2,
		0,
	)
	c_state := renderStateCreate(-3, &first_sound[0], u32(len(first_sound)), SAMPLE_RATE_HZ, 2, 0)
	defer {
		engine.render_state_destroy(odin_state)
		renderStateDestroy(c_state)
	}
	if !is_created || c_state == nil do testing.fail_now(t, "the render states were not created")

	input_list := engine.Audio_Buffer_List {
		buffer_count = 1,
		buffers      = {{channel_count = 2, byte_size = u32(frames * 2 * size_of(f32)), data = raw_data(input_samples)}},
	}
	odin_list := engine.Audio_Buffer_List {
		buffer_count = 1,
		buffers      = {{channel_count = 2, byte_size = u32(frames * 2 * size_of(f32)), data = raw_data(odin_output)}},
	}
	c_list := engine.Audio_Buffer_List {
		buffer_count = 1,
		buffers      = {{channel_count = 2, byte_size = u32(frames * 2 * size_of(f32)), data = raw_data(c_output)}},
	}

	run_both := proc(odin_state: ^engine.Render_State, c_state: rawptr, input_list: ^engine.Audio_Buffer_List, odin_list: ^engine.Audio_Buffer_List, c_list: ^engine.Audio_Buffer_List) {
		engine.render_audio(0, nil, rawptr(input_list), nil, rawptr(odin_list), nil, rawptr(odin_state))
		renderAudio(0, nil, rawptr(input_list), nil, rawptr(c_list), nil, c_state)
	}

	compare_outputs :: proc(t: ^testing.T, odin_output, c_output: []f32, stage: string) {
		for odin_sample, index in odin_output {
			c_sample := c_output[index]
			tolerance := max(f32(1e-6), math.abs(c_sample) * 1e-6)
			if math.abs(odin_sample - c_sample) > tolerance {
				testing.fail_now(t, fmt.tprintf("the Odin and C renders differ %s at sample %d", stage, index))
			}
		}
	}

	run_both(odin_state, c_state, &input_list, &odin_list, &c_list)
	compare_outputs(t, odin_output, c_output, "on the first sound")
	// A change on both states, then the second buffer plays through the 20 ms fade.
	engine.render_try_set_sound(odin_state, -6, second_sound[:])
	renderTrySetSound(c_state, -6, &second_sound[0], u32(len(second_sound)))

	run_both(odin_state, c_state, &input_list, &odin_list, &c_list)
	compare_outputs(t, odin_output, c_output, "through the fade")
}
