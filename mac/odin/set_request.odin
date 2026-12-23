// `goui set` leaves a request in the support folder. The app takes it and answers by name.
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

SET_REQUEST_FILE_NAME :: "set-requests/set-request"
set_request_has_started := false
set_request_read_at: time.Tick
// `goui set` waits 3 seconds for pickup, so reading the file 4 times a second is enough.
SET_REQUEST_READ_SECONDS :: 0.25

// Runs each frame. A request from before this launch is stale and is dropped without a word.
poll_set_request :: proc() {
	path := support_file_path(SET_REQUEST_FILE_NAME)

	if !set_request_has_started {
		set_request_has_started = true
		if os.exists(path) do _ = os.remove(path)
		return
	}

	now := time.tick_now()
	if time.duration_seconds(time.tick_diff(set_request_read_at, now)) < SET_REQUEST_READ_SECONDS do return
	set_request_read_at = now

	data, read_err := os.read_entire_file_from_path(path, context.temp_allocator)
	if read_err != nil do return

	// Taking the file away at once tells the command the app heard it.
	_ = os.remove(path)

	lines := strings.split(string(data), "\n", context.temp_allocator)
	if len(lines) < 2 do return

	id := strings.trim_space(lines[0])
	name := strings.trim_space(lines[1])
	if !is_set_request_id(id) do return

	set, has_set := find_set(name)
	answer := "refused"

	if has_set {
		if count_set_bands(set) > MAX_PLAYED_BAND_COUNT {
			answer = "tooManyBands"
		} else {
			apply_set(name)
			answer = "applied"
		}
	} else {
		answer = "unknown"
	}

	names := make([dynamic]string, 0, len(sound_sets), context.temp_allocator)
	if !has_set {
		for &entry in sound_sets do append(&names, entry.name)
	}

	write_set_result(id, answer, names[:])
}

is_set_request_id :: proc(id: string) -> bool {
	if id == "" do return false

	for letter in transmute([]byte) id {
		is_digit := letter >= '0' && letter <= '9'
		if !is_digit && letter != '-' do return false
	}

	return true
}

write_set_result :: proc(id, answer: string, names: []string) {
	lines := make([dynamic]string, 0, len(names) + 1, context.temp_allocator)
	append(&lines, answer)
	for name in names do append(&lines, name)

	text := strings.concatenate({strings.join(lines[:], "\n"), "\n"}, context.temp_allocator)
	path := support_file_path(fmt.tprintf("set-result-%s", id))
	part_path := strings.concatenate({path, ".part"}, context.temp_allocator)

	_ = os.write_entire_file(part_path, text)
	_ = os.rename(part_path, path)
}
