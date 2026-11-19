// Builds the audio path the Swift engine proved: a muted tap of every other process, played out
// through an aggregate device with the C render code on the audio thread. Each build runs on its
// own thread, because the first one waits at the system's permission prompt.
package engine

import "base:intrinsics"
import "core:fmt"
import "core:strings"
import NS "core:sys/darwin/Foundation"

Built_Path :: struct {
	output_id:         u32,
	tap_id:            u32,
	aggregate_id:      u32,
	render:            ^Render_State,
	io_proc_id:        rawptr,
	sample_rate_hz:    f64,
	tap_channel_count: u32,
	is_started:        bool,
}

Output_Device :: struct {
	id:  u32,
	uid: string,
}

Tap :: struct {
	id:            u32,
	uuid_text:     string,
	channel_count: u32,
}

// The build reads a sound and returns a path that plays it. The caller frees the path.
build_path :: proc(preamp_db: f64, enabled: bool, bands: []Band) -> (path: ^Built_Path, err: string) {
	built := new(Built_Path)

	output, output_err := read_default_output()
	if output_err != "" {
		free(built)
		return nil, output_err
	}
	built.output_id = output.id

	tap, tap_err := create_tap()
	if tap_err != "" {
		teardown_path(built)
		free(built)
		return nil, tap_err
	}
	built.tap_id = tap.id

	aggregate_id, aggregate_err := create_aggregate(output.uid, tap.uuid_text)
	if aggregate_err != "" {
		teardown_path(built)
		free(built)
		return nil, aggregate_err
	}
	built.aggregate_id = aggregate_id

	built.sample_rate_hz, aggregate_err = read_sample_rate(aggregate_id)
	if aggregate_err != "" || built.sample_rate_hz <= 0 {
		teardown_path(built)
		free(built)
		return nil, "The output reports no sample rate"
	}

	built.tap_channel_count = tap.channel_count

	buffer_index, index_err := find_tap_buffer_index(output.id, aggregate_id, tap.channel_count)
	if index_err != "" {
		teardown_path(built)
		free(built)
		return nil, index_err
	}

	render, start_err := start_render(
		preamp_db,
		enabled,
		bands,
		built.sample_rate_hz,
		tap.channel_count,
		buffer_index,
	)
	if start_err != "" {
		teardown_path(built)
		free(built)
		return nil, start_err
	}
	built.render = render

	callback_err := start_path_callback(built)
	if callback_err != "" {
		teardown_path(built)
		free(built)
		return nil, callback_err
	}

	return built, ""
}

teardown_path :: proc(built: ^Built_Path) {
	if built.is_started {
		AudioDeviceStop(built.aggregate_id, built.io_proc_id)
		built.is_started = false
	}
	if built.io_proc_id != nil {
		AudioDeviceDestroyIOProcID(built.aggregate_id, built.io_proc_id)
		built.io_proc_id = nil
	}
	if built.render != nil {
		render_state_destroy(built.render)
		built.render = nil
	}
	if built.aggregate_id != 0 {
		AudioHardwareDestroyAggregateDevice(built.aggregate_id)
		built.aggregate_id = 0
	}
	if built.tap_id != 0 {
		AudioHardwareDestroyProcessTap(built.tap_id)
		built.tap_id = 0
	}
}

read_default_output :: proc() -> (output: Output_Device, err: string) {
	status := read_property(
		SYSTEM_OBJECT,
		SELECTOR_DEFAULT_OUTPUT_DEVICE,
		SCOPE_GLOBAL,
		ELEMENT_MAIN,
		&output.id,
		size_of(output.id),
	)
	if status != 0 do return {}, fmt.tprintf("Reading the default output failed with status %d", status)

	uid: rawptr
	uid_status := read_property(output.id, SELECTOR_DEVICE_UID, SCOPE_GLOBAL, ELEMENT_MAIN, &uid, size_of(uid))
	if uid_status != 0 do return {}, fmt.tprintf("Reading the output name failed with status %d", uid_status)

	// The string is read into the caller's arena, which outlives the aggregate device call.
	output.uid = ns_text(uid, context.temp_allocator)

	return output, ""
}

// Foundation spells the process identifier through NSProcessInfo, with no header needed.
NSPid :: proc() -> i32 {
	process_info := objc_send(^NS.Object, NS_Process_Info, "processInfo")
	return objc_send(i32, process_info, "processIdentifier")
}

@(objc_class = "NSProcessInfo")
NS_Process_Info :: struct {
	using _: NS.Object,
}

@(objc_class = "CATapDescription")
NS_Tap_Description :: struct {
	using _: NS.Object,
}

@(objc_class = "NSUUID")
NS_UUID :: struct {
	using _: NS.Object,
}

// Without its own process to leave out, the tap would hear the engine's output and feed it back.
find_own_process :: proc() -> (process: u32, err: string) {
	address := Audio_Object_Property_Address{SELECTOR_TRANSLATE_PID_TO_PROCESS, SCOPE_GLOBAL, ELEMENT_MAIN}
	process_id := NSPid()
	size := u32(size_of(process_id))

	status := AudioObjectGetPropertyData(SYSTEM_OBJECT, &address, size, &process_id, &size, &process)
	if status != 0 do return 0, fmt.tprintf("Finding this process failed with status %d", status)
	if process == OBJECT_UNKNOWN do return 0, "Core Audio does not know this process yet, so the tap would hear its own output"

	return process, ""
}

create_tap :: proc() -> (tap: Tap, err: string) {
	own_process, process_err := find_own_process()
	if process_err != "" do return {}, process_err

	process_number := objc_send(^NS.Object, NS.Number, "numberWithUnsignedInt:", NS.UInteger(own_process))
	excluded_objects := [1]^NS.Object{process_number}
	excluded := NS.Array.alloc()->initWithObjects(&excluded_objects[0], 1)
	defer excluded->release()

	description := objc_send(^NS.Object, NS_Tap_Description, "alloc")
	description = objc_send(^NS.Object, description, "initStereoGlobalTapButExcludeProcesses:", excluded)
	defer objc_send(nil, description, "release")

	uuid := objc_send(^NS.Object, NS_UUID, "UUID")
	uuid_text := objc_send(^NS.String, uuid, "UUIDString")

	name := NS.String.alloc()->initWithOdinString("goui")
	defer name->release()

	objc_send(nil, description, "setName:", name)
	objc_send(nil, description, "setUUID:", uuid)
	objc_send(nil, description, "setPrivate:", NS.BOOL(true))
	objc_send(nil, description, "setMuteBehavior:", TAP_MUTE_BEHAVIOR_MUTED)

	status := AudioHardwareCreateProcessTap(rawptr(description), &tap.id)
	if status != 0 do return {}, fmt.tprintf("Creating the tap failed with status %d", status)

	tap.uuid_text = ns_text(rawptr(uuid_text), context.temp_allocator)

	format: Audio_Stream_Description
	status = read_property(tap.id, SELECTOR_TAP_FORMAT, SCOPE_GLOBAL, ELEMENT_MAIN, &format, size_of(format))
	if status != 0 {
		AudioHardwareDestroyProcessTap(tap.id)
		return {}, fmt.tprintf("Reading the tap format failed with status %d", status)
	}

	is_float := format.format_flags & AUDIO_FORMAT_FLAG_IS_FLOAT != 0
	is_interleaved := format.format_flags & AUDIO_FORMAT_FLAG_IS_NON_INTERLEAVED == 0
	if format.format_id != AUDIO_FORMAT_LINEAR_PCM || !is_float || !is_interleaved || format.bits_per_channel != 32 {
		AudioHardwareDestroyProcessTap(tap.id)
		return {}, "The tap plays more than interleaved 32-bit float"
	}
	if format.channels_per_frame < 1 || format.channels_per_frame > MAX_TAP_CHANNEL_COUNT {
		AudioHardwareDestroyProcessTap(tap.id)
		return {}, "The tap has more channels than the engine takes"
	}

	tap.channel_count = format.channels_per_frame

	return tap, ""
}

// The aggregate's keys are the header's string literals, so they are made here.
create_aggregate :: proc(output_uid: string, tap_uuid: string) -> (aggregate_id: u32, err: string) {
	aggregate_uid := new_uuid_text(context.temp_allocator)

	output_uid_text := ns_string(output_uid)
	defer output_uid_text->release()
	name_text := ns_string("goui")
	defer name_text->release()
	uid_text := ns_string(aggregate_uid)
	defer uid_text->release()
	tap_uid_text := ns_string(tap_uuid)
	defer tap_uid_text->release()

	sub_key := ns_string("uid")
	defer sub_key->release()
	sub_keys := [1]^NS.Object{cast(^NS.Object) sub_key}
	sub_values := [1]^NS.Object{cast(^NS.Object) output_uid_text}
	sub_device := NS.Dictionary_dictionaryWithObjects(&sub_values[0], &sub_keys[0], 1)
	sub_device_list := array_with_object(sub_device)
	defer sub_device_list->release()

	tap_uid_key := ns_string("uid")
	defer tap_uid_key->release()
	drift_key := ns_string("drift")
	defer drift_key->release()

	tap_keys := [2]^NS.Object{cast(^NS.Object) tap_uid_key, cast(^NS.Object) drift_key}
	tap_values := [2]^NS.Object{cast(^NS.Object) tap_uid_text, NS.Number_numberWithBool(NS.BOOL(true))}
	tap_entry := NS.Dictionary_dictionaryWithObjects(&tap_values[0], &tap_keys[0], 2)
	tap_list := array_with_object(tap_entry)
	defer tap_list->release()

	key_texts := [8]string{"name", "uid", "master", "private", "stacked", "tapautostart", "subdevices", "taps"}
	keys: [8]^NS.Object
	for text, index in key_texts do keys[index] = cast(^NS.Object) ns_string(text)
	defer release_objects(keys[:])

	values := [8]^NS.Object {
		cast(^NS.Object) name_text,
		cast(^NS.Object) uid_text,
		cast(^NS.Object) output_uid_text,
		NS.Number_numberWithBool(NS.BOOL(true)),
		NS.Number_numberWithBool(NS.BOOL(false)),
		NS.Number_numberWithBool(NS.BOOL(false)),
		cast(^NS.Object) sub_device_list,
		cast(^NS.Object) tap_list,
	}
	description := NS.Dictionary_dictionaryWithObjects(&values[0], &keys[0], 8)

	status := AudioHardwareCreateAggregateDevice(rawptr(description), &aggregate_id)
	if status != 0 do return 0, fmt.tprintf("Creating the aggregate device failed with status %d", status)

	return aggregate_id, ""
}

new_uuid_text :: proc(allocator := context.temp_allocator) -> string {
	uuid := objc_send(^NS.Object, NS_UUID, "UUID")
	text := objc_send(^NS.String, uuid, "UUIDString")

	return ns_text(rawptr(text), allocator)
}

array_with_object :: proc(object: ^NS.Object) -> ^NS.Array {
	objects := [1]^NS.Object{object}

	return NS.Array.alloc()->initWithObjects(&objects[0], 1)
}

release_objects :: proc(objects: []^NS.Object) {
	for object in objects do object->release()
}

ns_string :: proc(text: string) -> ^NS.String {
	return NS.String.alloc()->initWithOdinString(text)
}

// Reads an NSString the way the engine keeps it. The string is cloned, so it outlives the object.
ns_text :: proc(ns_object: rawptr, allocator := context.temp_allocator) -> string {
	if ns_object == nil do return ""

	text := cast(^NS.String) ns_object
	odin_text := text->odinString()
	if len(odin_text) == 0 do return ""

	return strings.clone(odin_text, allocator)
}

read_sample_rate :: proc(device: u32) -> (sample_rate_hz: f64, err: string) {
	status := read_property(
		device,
		SELECTOR_SAMPLE_RATE,
		SCOPE_GLOBAL,
		ELEMENT_MAIN,
		&sample_rate_hz,
		size_of(sample_rate_hz),
	)
	if status != 0 do return 0, fmt.tprintf("Reading the sample rate failed with status %d", status)

	return sample_rate_hz, ""
}

// The aggregate lists the output device's own inputs first, such as a headset mic, then the tap.
find_tap_buffer_index :: proc(output_id: u32, aggregate_id: u32, tap_channel_count: u32) -> (index: u32, err: string) {
	output_channels, output_err := read_input_channel_counts(output_id)
	if output_err != "" do return 0, output_err

	aggregate_channels, aggregate_err := read_input_channel_counts(aggregate_id)
	if aggregate_err != "" do return 0, aggregate_err

	tap_index := u32(len(output_channels))
	is_tap_at_index := int(tap_index) < len(aggregate_channels) && aggregate_channels[tap_index] == tap_channel_count
	if !is_tap_at_index do return 0, "The tap is not the input after the output's own inputs"

	return tap_index, ""
}

// Core Audio answers a stream configuration in two calls: the size, then the list itself.
read_input_channel_counts :: proc(device: u32) -> (counts: []u32, err: string) {
	address := Audio_Object_Property_Address{SELECTOR_STREAM_CONFIGURATION, SCOPE_INPUT, ELEMENT_MAIN}
	byte_size: u32

	status := AudioObjectGetPropertyDataSize(device, &address, 0, nil, &byte_size)
	if status != 0 do return nil, fmt.tprintf("Reading the input size failed with status %d", status)

	// A device with no inputs still answers with one buffer.
	allocated_size := max(int(byte_size), size_of(Audio_Buffer_List))
	buffer := make([]u8, allocated_size, context.temp_allocator)
	byte_size = u32(allocated_size)

	status = AudioObjectGetPropertyData(device, &address, 0, nil, &byte_size, raw_data(buffer))
	if status != 0 do return nil, fmt.tprintf("Reading the inputs failed with status %d", status)

	list := cast(^Audio_Buffer_List) raw_data(buffer)
	counts = make([]u32, list.buffer_count, context.temp_allocator)
	first_buffer := uintptr(&list.buffers[0])

	for buffer_index in 0 ..< int(list.buffer_count) {
		entry := cast(^Audio_Buffer)(first_buffer + uintptr(buffer_index) * size_of(Audio_Buffer))
		counts[buffer_index] = entry.channel_count
	}

	return counts, ""
}

start_render :: proc(
	preamp_db: f64,
	enabled: bool,
	bands: []Band,
	sample_rate_hz: f64,
	tap_channel_count: u32,
	tap_buffer_index: u32,
) -> (render: ^Render_State, err: string) {
	played_preamp_db, render_bands, ok, sound_err := to_render_sound(
		enabled,
		preamp_db,
		bands,
		context.temp_allocator,
	)
	if !ok do return nil, sound_err

	create_ok: bool
	render, create_ok = render_state_create(
		played_preamp_db,
		render_bands,
		sample_rate_hz,
		tap_channel_count,
		tap_buffer_index,
	)
	if !create_ok do return nil, "Creating the render state failed"

	return render, ""
}

// The tap and the render start together: the aggregate device owns the callback.
start_path_callback :: proc(built: ^Built_Path) -> (err: string) {
	io_proc := Audio_Device_IO_Proc(render_audio)
	status := AudioDeviceCreateIOProcID(built.aggregate_id, io_proc, rawptr(built.render), &built.io_proc_id)
	if status != 0 || built.io_proc_id == nil {
		return fmt.tprintf("Creating the audio callback failed with status %d", status)
	}

	status = AudioDeviceStart(built.aggregate_id, built.io_proc_id)
	if status != 0 {
		AudioDeviceDestroyIOProcID(built.aggregate_id, built.io_proc_id)
		built.io_proc_id = nil
		return fmt.tprintf("Starting the aggregate device failed with status %d", status)
	}
	built.is_started = true

	return ""
}

// The Mac stops the device while it plays nothing, and a start that already runs does no harm.
restart_io_proc :: proc(path: ^Built_Path) -> bool {
	if !path.is_started do return true

	return AudioDeviceStart(path.aggregate_id, path.io_proc_id) == 0
}

// The listener callbacks only set a flag; the panel's frame reads it on the next tick.
@(private)
on_output_changed :: proc "c" (
	object: u32,
	count: u32,
	addresses: ^Audio_Object_Property_Address,
	client: rawptr,
) -> i32 {
	if client == nil do return 0
	engine := cast(^Engine) client
	engine.is_output_changed = true

	return 0
}

@(private)
on_sample_rate_changed :: proc "c" (
	object: u32,
	count: u32,
	addresses: ^Audio_Object_Property_Address,
	client: rawptr,
) -> i32 {
	if client == nil do return 0
	engine := cast(^Engine) client
	engine.is_sample_rate_changed = true

	return 0
}

@(private)
on_overload :: proc "c" (
	object: u32,
	count: u32,
	addresses: ^Audio_Object_Property_Address,
	client: rawptr,
) -> i32 {
	if client == nil do return 0
	engine := cast(^Engine) client
	engine.overload_count += 1

	return 0
}

add_listeners :: proc(engine: ^Engine, built: ^Built_Path) {
	output_address := Audio_Object_Property_Address{SELECTOR_DEFAULT_OUTPUT_DEVICE, SCOPE_GLOBAL, ELEMENT_MAIN}
	AudioObjectAddPropertyListener(SYSTEM_OBJECT, &output_address, on_output_changed, rawptr(engine))

	rate_address := Audio_Object_Property_Address{SELECTOR_SAMPLE_RATE, SCOPE_GLOBAL, ELEMENT_MAIN}
	AudioObjectAddPropertyListener(built.output_id, &rate_address, on_sample_rate_changed, rawptr(engine))

	overload_address := Audio_Object_Property_Address{SELECTOR_PROCESSOR_OVERLOAD, SCOPE_GLOBAL, ELEMENT_MAIN}
	AudioObjectAddPropertyListener(built.aggregate_id, &overload_address, on_overload, rawptr(engine))
}

remove_listeners :: proc(engine: ^Engine, built: ^Built_Path) {
	output_address := Audio_Object_Property_Address{SELECTOR_DEFAULT_OUTPUT_DEVICE, SCOPE_GLOBAL, ELEMENT_MAIN}
	AudioObjectRemovePropertyListener(SYSTEM_OBJECT, &output_address, on_output_changed, rawptr(engine))

	rate_address := Audio_Object_Property_Address{SELECTOR_SAMPLE_RATE, SCOPE_GLOBAL, ELEMENT_MAIN}
	AudioObjectRemovePropertyListener(built.output_id, &rate_address, on_sample_rate_changed, rawptr(engine))

	overload_address := Audio_Object_Property_Address{SELECTOR_PROCESSOR_OVERLOAD, SCOPE_GLOBAL, ELEMENT_MAIN}
	AudioObjectRemovePropertyListener(built.aggregate_id, &overload_address, on_overload, rawptr(engine))
}
