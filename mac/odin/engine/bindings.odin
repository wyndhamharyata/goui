// The Core Audio calls and the render code the engine builds on, declared for Odin.
package engine

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

foreign import core_audio "system:CoreAudio.framework"

// Core Audio addresses every property with a selector, a scope and an element, each a four-letter code.
SELECTOR_DEFAULT_OUTPUT_DEVICE :: u32(0x644F7574) // 'dOut'
SELECTOR_TRANSLATE_PID_TO_PROCESS :: u32(0x69643270) // 'id2p'
SELECTOR_DEVICE_UID :: u32(0x75696420) // 'uid '
SELECTOR_SAMPLE_RATE :: u32(0x6E737274) // 'nsrt'
SELECTOR_TAP_FORMAT :: u32(0x74666D74) // 'tfmt'
SELECTOR_PROCESSOR_OVERLOAD :: u32(0x6F766572) // 'over'
SELECTOR_STREAM_CONFIGURATION :: u32(0x736C6179) // 'slay'
SELECTOR_BUFFER_FRAME_SIZE :: u32(0x6673697A) // 'fsiz'

SCOPE_GLOBAL :: u32(0x676C6F62) // 'glob'
SCOPE_INPUT :: u32(0x696E7074) // 'inpt'
ELEMENT_MAIN :: u32(0)

SYSTEM_OBJECT :: u32(1)
OBJECT_UNKNOWN :: u32(0)

AUDIO_FORMAT_LINEAR_PCM :: u32(0x6C70636D) // 'lpcm'
AUDIO_FORMAT_FLAG_IS_FLOAT :: u32(1 << 0)
AUDIO_FORMAT_FLAG_IS_NON_INTERLEAVED :: u32(1 << 1)

// CATapMuteBehaviorMuted: the tap hears every process and mutes what it takes.
TAP_MUTE_BEHAVIOR_MUTED :: NS.Integer(1)

MAX_BAND_COUNT :: 32
MAX_TAP_CHANNEL_COUNT :: 16
SCOPE_FRAME_COUNT :: 8192

Audio_Object_Property_Address :: struct {
	selector: u32,
	scope:    u32,
	element:  u32,
}

Audio_Buffer :: struct {
	channel_count: u32,
	byte_size:     u32,
	data:          rawptr,
}

// Only the first buffer is declared. A list with more is read by its count.
Audio_Buffer_List :: struct {
	buffer_count: u32,
	buffers:      [1]Audio_Buffer,
}

Audio_Stream_Description :: struct {
	sample_rate_hz:     f64,
	format_id:          u32,
	format_flags:       u32,
	bytes_per_packet:   u32,
	frames_per_packet:  u32,
	bytes_per_frame:    u32,
	channels_per_frame: u32,
	bits_per_channel:   u32,
	reserved:           u32,
}

Audio_Device_IO_Proc :: proc "c" (
	device: u32,
	now: rawptr,
	input: rawptr,
	input_time: rawptr,
	output: rawptr,
	output_time: rawptr,
	client: rawptr,
) -> i32

Audio_Object_Property_Listener :: proc "c" (
	object: u32,
	count: u32,
	addresses: ^Audio_Object_Property_Address,
	client: rawptr,
) -> i32

Render_Band :: struct {
	kind:         i32,
	frequency_hz: f64,
	gain_db:      f64,
	q:            f64,
	channel:      Band_Channel,
}

Render_Meters :: struct {
	callback_count:       u64,
	clipped_sample_count: u64,
	input_buffer_count:   u32,
	tap_channel_count:    u32,
	input_peak_linear:    f32,
	output_peak_linear:   f32,
}

@(default_calling_convention = "c")
foreign core_audio {
	AudioObjectGetPropertyData :: proc(
		object: u32,
		address: ^Audio_Object_Property_Address,
		qualifier_size: u32,
		qualifier: rawptr,
		io_size: ^u32,
		out: rawptr,
	) -> i32 ---

	AudioObjectGetPropertyDataSize :: proc(
		object: u32,
		address: ^Audio_Object_Property_Address,
		qualifier_size: u32,
		qualifier: rawptr,
		out_size: ^u32,
	) -> i32 ---

	AudioObjectAddPropertyListener :: proc(
		object: u32,
		address: ^Audio_Object_Property_Address,
		listener: Audio_Object_Property_Listener,
		client: rawptr,
	) -> i32 ---

	AudioObjectRemovePropertyListener :: proc(
		object: u32,
		address: ^Audio_Object_Property_Address,
		listener: Audio_Object_Property_Listener,
		client: rawptr,
	) -> i32 ---

	AudioHardwareCreateProcessTap :: proc(description: rawptr, out_tap: ^u32) -> i32 ---
	AudioHardwareDestroyProcessTap :: proc(tap: u32) -> i32 ---
	AudioHardwareCreateAggregateDevice :: proc(description: rawptr, out_device: ^u32) -> i32 ---
	AudioHardwareDestroyAggregateDevice :: proc(device: u32) -> i32 ---
	AudioDeviceCreateIOProcID :: proc(device: u32, io_proc: Audio_Device_IO_Proc, client: rawptr, out_id: ^rawptr) -> i32 ---
	AudioDeviceDestroyIOProcID :: proc(device: u32, io_proc_id: rawptr) -> i32 ---
	AudioDeviceStart :: proc(device: u32, io_proc_id: rawptr) -> i32 ---
	AudioDeviceStop :: proc(device: u32, io_proc_id: rawptr) -> i32 ---
}

@(init)
_find_class_for_objc_send :: proc "contextless" () {
	_ = intrinsics.objc_find_class("NSObject")
}

objc_send :: intrinsics.objc_send

read_property :: proc(
	object: u32,
	selector: u32,
	scope: u32,
	element: u32,
	out: rawptr,
	size: u32,
) -> i32 {
	address := Audio_Object_Property_Address{selector, scope, element}
	io_size := size

	return AudioObjectGetPropertyData(object, &address, 0, nil, &io_size, out)
}
