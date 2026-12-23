// The audio thread's render code, ported from the C the Swift app plays (mac/engine/Sources/Render).
// Every sample runs here: no allocation, no lock and no call that can wait.
package engine

import "base:intrinsics"
import "base:runtime"
import "core:math"

FADE_SECONDS :: 0.02
MAX_OUTPUT_BUFFER_COUNT :: 16

// Web Audio reads a band's Q in dB for a low or high pass. goui sends 20 log10(q), so the plain q works.
BIQUAD_SQRT_TWO :: 1.4142135623730951

Biquad_Row :: struct {
	b0, b1, b2, a1, a2: f64,
}

Biquad_State :: struct {
	z1, z2: f64,
}

Chain :: struct {
	preamp_linear: f64,
	band_count:    u32,
	rows:          [MAX_BAND_COUNT]Biquad_Row,
	channels:      [MAX_BAND_COUNT]Band_Channel,
	states:        [MAX_BAND_COUNT][MAX_TAP_CHANNEL_COUNT]Biquad_State,
}

Render_State :: struct {
	// The app writes the chain the audio thread does not play, then publishes its number.
	chains:                 [2]Chain,
	published_chain:        i32,
	settled_chain:          i32,
	sample_rate_hz:         f64,
	fade_frame_count:       u32,
	tap_channel_count:      u32,
	tap_buffer_index:       u32,
	// Only the audio thread reads and writes these three. fading_from_chain is -1 outside a fade.
	playing_chain:          i32,
	fading_from_chain:      i32,
	fade_frame:             u32,
	callback_count:         u64,
	clipped_sample_count:   u64,
	input_buffer_count:     u32,
	tap_channel_count_seen: u32,
	// Floats go through their bit pattern so the atomics stay lock-free.
	input_peak_bits:        u32,
	output_peak_bits:       u32,
	// The loudest tap sample since the watch last read it, so idle tells apart from a hang.
	watch_peak_bits:        u32,
	scope:                  [SCOPE_FRAME_COUNT]u32,
	scope_end:              u32,
}

Output_Buffer :: struct {
	samples:       [^]f32,
	channel_count: u32,
	first_channel: u32,
}

load_bits :: proc(bits: ^u32) -> f32 {
	return transmute(f32)intrinsics.atomic_load(bits)
}

store_bits :: proc(bits: ^u32, value: f32) {
	intrinsics.atomic_store(bits, transmute(u32)value)
}

exchange_bits :: proc(bits: ^u32, value: f32) -> f32 {
	return transmute(f32)intrinsics.atomic_exchange(bits, transmute(u32)value)
}

// A peak only rises. For non-negative floats the bit pattern keeps their order, so u32 compares do.
raise_peak :: proc(bits: ^u32, value: f32) {
	value_bits := transmute(u32)value
	current := intrinsics.atomic_load(bits)

	for value_bits > current {
		old, ok := intrinsics.atomic_compare_exchange_weak(bits, current, value_bits)
		if ok do return
		current = old
	}
}

new_biquad_row :: proc(band: Render_Band, sample_rate_hz: f64) -> Biquad_Row {
	amplitude := math.pow(10, band.gain_db / 40)

	if band.frequency_hz >= sample_rate_hz / 2 {
		#partial switch Band_Type(band.kind) {
		case .Low_Shelf:
			return {b0 = amplitude * amplitude}
		case .Low_Pass, .Band_Pass:
			return {b0 = 0}
		case:
			return {b0 = 1}
		}
	}

	omega_rad := 2 * math.PI * band.frequency_hz / sample_rate_hz
	cosine := math.cos(omega_rad)
	alpha_q := math.sin(omega_rad) / (2 * band.q)
	// A Web Audio shelf takes no Q. Its slope S is 1, so its alpha is sin(w0) / 2 * sqrt(2).
	alpha_shelf := (math.sin(omega_rad) / 2) * BIQUAD_SQRT_TWO
	shelf_term := 2 * math.sqrt(amplitude) * alpha_shelf
	plus := amplitude + 1
	minus := amplitude - 1

	#partial switch Band_Type(band.kind) {
	case .Peak:
		return divide_by_a0(
			1 + (alpha_q * amplitude),
			-2 * cosine,
			1 - (alpha_q * amplitude),
			1 + (alpha_q / amplitude),
			-2 * cosine,
			1 - (alpha_q / amplitude),
		)
	case .Low_Shelf:
		return divide_by_a0(
			amplitude * (plus - (minus * cosine) + shelf_term),
			2 * amplitude * (minus - (plus * cosine)),
			amplitude * (plus - (minus * cosine) - shelf_term),
			plus + (minus * cosine) + shelf_term,
			-2 * (minus + (plus * cosine)),
			plus + (minus * cosine) - shelf_term,
		)
	case .High_Shelf:
		return divide_by_a0(
			amplitude * (plus + (minus * cosine) + shelf_term),
			-2 * amplitude * (minus + (plus * cosine)),
			amplitude * (plus + (minus * cosine) - shelf_term),
			plus - (minus * cosine) + shelf_term,
			2 * (minus - (plus * cosine)),
			plus - (minus * cosine) - shelf_term,
		)
	case .Low_Pass:
		return divide_by_a0(
			(1 - cosine) / 2,
			1 - cosine,
			(1 - cosine) / 2,
			1 + alpha_q,
			-2 * cosine,
			1 - alpha_q,
		)
	case .High_Pass:
		return divide_by_a0(
			(1 + cosine) / 2,
			-(1 + cosine),
			(1 + cosine) / 2,
			1 + alpha_q,
			-2 * cosine,
			1 - alpha_q,
		)
	case .Band_Pass:
		return divide_by_a0(alpha_q, 0, -alpha_q, 1 + alpha_q, -2 * cosine, 1 - alpha_q)
	case .Notch:
		return divide_by_a0(1, -2 * cosine, 1, 1 + alpha_q, -2 * cosine, 1 - alpha_q)
	case .All_Pass:
		return divide_by_a0(
			1 - alpha_q,
			-2 * cosine,
			1 + alpha_q,
			1 + alpha_q,
			-2 * cosine,
			1 - alpha_q,
		)
	}

	return {b0 = 1}
}

divide_by_a0 :: proc(b0, b1, b2, a0, a1, a2: f64) -> Biquad_Row {
	return {b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0}
}

// Transposed direct form II, https://en.wikipedia.org/wiki/Digital_biquad_filter#Transposed_direct_forms
run_biquad :: proc(row: ^Biquad_Row, state: ^Biquad_State, sample: f64) -> f64 {
	result := (row.b0 * sample) + state.z1
	state.z1 = (row.b1 * sample) - (row.a1 * result) + state.z2
	state.z2 = (row.b2 * sample) - (row.a2 * result)

	return result
}

write_chain :: proc(chain: ^Chain, preamp_db: f64, bands: []Render_Band, sample_rate_hz: f64) {
	chain.preamp_linear = math.pow(10, preamp_db / 20)
	chain.band_count = u32(len(bands))
	for band, index in bands {
		chain.rows[index] = new_biquad_row(band, sample_rate_hz)
		chain.channels[index] = band.channel
	}
	chain.states = {}
}

render_state_create :: proc(
	preamp_db: f64,
	bands: []Render_Band,
	sample_rate_hz: f64,
	tap_channel_count: u32,
	tap_buffer_index: u32,
) -> (
	state: ^Render_State,
	ok: bool,
) {
	if tap_channel_count < 1 || tap_channel_count > MAX_TAP_CHANNEL_COUNT do return nil, false
	if len(bands) > MAX_BAND_COUNT do return nil, false
	if !intrinsics.atomic_type_is_lock_free(u32) || !intrinsics.atomic_type_is_lock_free(u64) do return nil, false

	state = new(Render_State)
	state.sample_rate_hz = sample_rate_hz
	state.fade_frame_count = u32(max(1, math.round(FADE_SECONDS * sample_rate_hz)))
	state.tap_channel_count = tap_channel_count
	state.tap_buffer_index = tap_buffer_index
	state.fading_from_chain = -1
	write_chain(&state.chains[0], preamp_db, bands, sample_rate_hz)

	return state, true
}

render_state_destroy :: proc(state: ^Render_State) {
	free(state)
}

// The new chain takes the old one's filter memory, so a small change carries straight on.
start_fade_if_published :: proc(state: ^Render_State) {
	if state.fading_from_chain >= 0 do return

	published := intrinsics.atomic_load(&state.published_chain)
	if published == state.playing_chain do return

	from := &state.chains[state.playing_chain]
	to := &state.chains[published]
	shared_band_count := min(from.band_count, to.band_count)
	for band in 0 ..< shared_band_count {
		to.states[band] = from.states[band]
	}

	state.fading_from_chain = state.playing_chain
	state.playing_chain = published
	state.fade_frame = 0
}

run_chain :: proc(chain: ^Chain, channel: u32, sample: f64) -> f64 {
	result := sample * chain.preamp_linear
	for band in 0 ..< chain.band_count {
		if chain.channels[band] == .Left && channel != 0 do continue
		if chain.channels[band] == .Right && channel != 1 do continue
		result = run_biquad(&chain.rows[band], &chain.states[band][channel], result)
	}

	return result
}

advance_fade :: proc(state: ^Render_State) {
	if state.fading_from_chain < 0 do return

	state.fade_frame += 1
	if state.fade_frame < state.fade_frame_count do return

	state.fading_from_chain = -1
	intrinsics.atomic_store(&state.settled_chain, state.playing_chain)
}

// Fades to the new sound over 20 ms. False while the last change still fades, so the caller tries again.
render_try_set_sound :: proc(state: ^Render_State, preamp_db: f64, bands: []Render_Band) -> bool {
	if len(bands) > MAX_BAND_COUNT do return false

	published := intrinsics.atomic_load(&state.published_chain)
	settled := intrinsics.atomic_load(&state.settled_chain)
	if settled != published do return false

	next := 1 - published
	write_chain(&state.chains[next], preamp_db, bands, state.sample_rate_hz)
	intrinsics.atomic_store(&state.published_chain, next)

	return true
}

render_read_callback_count :: proc(state: ^Render_State) -> u64 {
	return intrinsics.atomic_load(&state.callback_count)
}

// Reads the meters and starts the peaks again from silence.
render_read_meters :: proc(state: ^Render_State) -> (meters: Render_Meters) {
	meters.callback_count = intrinsics.atomic_load(&state.callback_count)
	meters.clipped_sample_count = intrinsics.atomic_load(&state.clipped_sample_count)
	meters.input_buffer_count = intrinsics.atomic_load(&state.input_buffer_count)
	meters.tap_channel_count = intrinsics.atomic_load(&state.tap_channel_count_seen)
	meters.input_peak_linear = exchange_bits(&state.input_peak_bits, 0)
	meters.output_peak_linear = exchange_bits(&state.output_peak_bits, 0)

	return meters
}

// Copies the last SCOPE_FRAME_COUNT frames played, mixed to mono, oldest first.
render_read_scope :: proc(state: ^Render_State, samples: []f32) {
	end := intrinsics.atomic_load(&state.scope_end)
	for index in 0 ..< min(len(samples), SCOPE_FRAME_COUNT) {
		entry := intrinsics.atomic_load(&state.scope[(end + u32(index)) % SCOPE_FRAME_COUNT])
		samples[index] = transmute(f32)entry
	}
}

// The loudest tap sample since the last read, started again from silence.
render_read_watch_peak :: proc(state: ^Render_State) -> f32 {
	return exchange_bits(&state.watch_peak_bits, 0)
}

// |H(z)| at z = e^(jw), the filter's gain at one frequency.
render_band_response :: proc(
	band: Render_Band,
	sample_rate_hz: f64,
	frequencies_hz: []f64,
	magnitudes: []f64,
) {
	row := new_biquad_row(band, sample_rate_hz)

	for frequency_hz, index in frequencies_hz {
		omega_rad := 2 * math.PI * frequency_hz / sample_rate_hz
		cosine := math.cos(omega_rad)
		sine := math.sin(omega_rad)
		// delay is z^-1, and delay2 is z^-2.
		numerator := complex_add(
			complex_add({row.b0, 0}, complex_mul({row.b1, 0}, {cosine, -sine})),
			complex_mul_delay2({row.b2, 0}, cosine, sine),
		)
		denominator := complex_add(
			complex_add({1, 0}, complex_mul({row.a1, 0}, {cosine, -sine})),
			complex_mul_delay2({row.a2, 0}, cosine, sine),
		)

		magnitudes[index] = complex_abs(numerator) / complex_abs(denominator)
	}
}

Complex :: struct {
	re, im: f64,
}

complex_add :: proc(a, b: Complex) -> Complex {
	return {a.re + b.re, a.im + b.im}
}

complex_mul :: proc(a, b: Complex) -> Complex {
	return {a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re}
}

complex_mul_delay2 :: proc(value: Complex, cosine, sine: f64) -> Complex {
	// z^-2 = cos(2w) - i sin(2w).
	return complex_mul(value, {cosine * cosine - sine * sine, -2 * cosine * sine})
}

complex_abs :: proc(value: Complex) -> f64 {
	return math.sqrt(value.re * value.re + value.im * value.im)
}

silence :: proc(output: ^Audio_Buffer_List) {
	for index in 0 ..< output.buffer_count {
		buffer := buffer_at(output, index)
		if buffer.data != nil do intrinsics.mem_zero(buffer.data, int(buffer.byte_size))
	}
}

buffer_at :: proc(list: ^Audio_Buffer_List, index: u32) -> ^Audio_Buffer {
	first := uintptr(&list.buffers[0])

	return cast(^Audio_Buffer)(first + uintptr(index) * size_of(Audio_Buffer))
}

// Lowers frame_count to the shortest output buffer. Returns the buffers written to.
describe_output :: proc(
	output: ^Audio_Buffer_List,
	buffers: []Output_Buffer,
	frame_count: ^u32,
) -> u32 {
	buffer_count := u32(0)
	first_channel := u32(0)

	for index in 0 ..< output.buffer_count {
		if buffer_count >= u32(len(buffers)) do break

		buffer := buffer_at(output, index)
		channel_count := buffer.channel_count
		is_writable := buffer.data != nil && channel_count > 0
		if is_writable {
			buffer_frame_count := buffer.byte_size / (channel_count * size_of(f32))
			if buffer_frame_count < frame_count^ do frame_count^ = buffer_frame_count
			buffers[buffer_count] = {cast([^]f32)buffer.data, channel_count, first_channel}
			buffer_count += 1
		}
		first_channel += channel_count
	}

	return buffer_count
}

// Output channels take tap channels by number, wrapping round, so a stereo tap fills any device.
write_frame :: proc(
	buffers: []Output_Buffer,
	buffer_count: u32,
	frame: u32,
	processed: []f32,
	channel_count: u32,
) {
	for index in 0 ..< buffer_count {
		buffer := &buffers[index]
		frame_samples := cast([^]f32)(&buffer.samples[int(frame * buffer.channel_count)])
		for channel in 0 ..< buffer.channel_count {
			frame_samples[channel] = processed[(buffer.first_channel + channel) % channel_count]
		}
	}
}

// Runs on the audio thread. The aggregate device calls it for every buffer.
render_audio :: proc "c" (
	device: u32,
	now: rawptr,
	input: rawptr,
	input_time: rawptr,
	output: rawptr,
	output_time: rawptr,
	client: rawptr,
) -> i32 {
	state := cast(^Render_State)client
	input_list := cast(^Audio_Buffer_List)input
	output_list := cast(^Audio_Buffer_List)output
	// The audio thread allocates nothing, so the default context is only there for slice checks.
	context = runtime.default_context()

	input_buffer_count := u32(0)
	if input_list != nil do input_buffer_count = input_list.buffer_count

	intrinsics.atomic_add(&state.callback_count, 1)
	intrinsics.atomic_store(&state.input_buffer_count, input_buffer_count)
	silence(output_list)
	if state.tap_buffer_index >= input_buffer_count do return 0

	tap := buffer_at(input_list, state.tap_buffer_index)
	tap_channel_count := tap.channel_count
	intrinsics.atomic_store(&state.tap_channel_count_seen, tap_channel_count)
	if tap.data == nil || tap_channel_count == 0 do return 0

	start_fade_if_published(state)
	output_buffers: [MAX_OUTPUT_BUFFER_COUNT]Output_Buffer
	frame_count := tap.byte_size / (tap_channel_count * size_of(f32))
	output_buffer_count := describe_output(output_list, output_buffers[:], &frame_count)
	channel_count := min(tap_channel_count, state.tap_channel_count)
	samples := cast([^]f32)tap.data
	input_peak_linear := f32(0)
	output_peak_linear := f32(0)
	clipped_sample_count := u64(0)
	scope_end := intrinsics.atomic_load(&state.scope_end)
	processed: [MAX_TAP_CHANNEL_COUNT]f32

	// Nothing playing sends silence through the tap. Filtering zeroes changes no sound, so skip the chain.
	is_silent := true
	for index in 0 ..< int(frame_count * tap_channel_count) {
		if samples[index] != 0 {
			is_silent = false
			break
		}
	}

	if is_silent {
		for _ in 0 ..< frame_count {
			intrinsics.atomic_store(&state.scope[scope_end], 0)
			scope_end = (scope_end + 1) % SCOPE_FRAME_COUNT
			advance_fade(state)
		}
		intrinsics.atomic_store(&state.scope_end, scope_end)

		return 0
	}

	for frame in 0 ..< frame_count {
		mono := f32(0)
		is_fading := state.fading_from_chain >= 0
		fade_share := f64(state.fade_frame + 1) / f64(state.fade_frame_count)

		for channel in 0 ..< channel_count {
			sample := samples[int((frame * tap_channel_count) + channel)]
			result := run_chain(&state.chains[state.playing_chain], channel, f64(sample))
			if is_fading {
				fading_result := run_chain(
					&state.chains[state.fading_from_chain],
					channel,
					f64(sample),
				)
				result = fading_result + ((result - fading_result) * fade_share)
			}

			processed[channel] = f32(result)
			output_level := abs(processed[channel])
			mono += processed[channel]
			if output_level > 1.0 do clipped_sample_count += 1
			input_peak_linear = max(input_peak_linear, abs(sample))
			output_peak_linear = max(output_peak_linear, output_level)
		}

		write_frame(output_buffers[:], output_buffer_count, frame, processed[:], channel_count)
		intrinsics.atomic_store(&state.scope[scope_end], transmute(u32)(mono / f32(channel_count)))
		scope_end = (scope_end + 1) % SCOPE_FRAME_COUNT
		advance_fade(state)
	}

	intrinsics.atomic_store(&state.scope_end, scope_end)
	raise_peak(&state.input_peak_bits, input_peak_linear)
	raise_peak(&state.output_peak_bits, output_peak_linear)
	raise_peak(&state.watch_peak_bits, input_peak_linear)
	intrinsics.atomic_add(&state.clipped_sample_count, clipped_sample_count)

	return 0
}
