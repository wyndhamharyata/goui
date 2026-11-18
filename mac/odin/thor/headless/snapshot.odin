package headless

import "../app"
import "../images"
import "../render"
import "base:runtime"
import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

// A pixel differs when any channel is off by more than this, out of 255.
PIXEL_TOLERANCE :: 8

// Compares tree(with_rects, window) against snapshots/<name>.txt beside the test file.
// Writes the file and passes when it is missing or THOR_UPDATE_SNAPSHOTS=1.
expect_tree :: proc(
	t: ^testing.T,
	name: string,
	with_rects := false,
	window := app.MAIN_WINDOW,
	loc := #caller_location,
) -> bool {
	actual := tree(with_rects, window)
	path := _to_snapshot_path(name, ".txt", loc)
	if _should_write_snapshot(path) {
		_ = os.write_entire_file(path, actual)
		log.infof("headless: wrote %s", path)
		return true
	}

	expected, error := os.read_entire_file(path, context.temp_allocator)
	if error != nil {
		log.errorf("headless: can't read %s: %v", path, error, location = loc)
		return false
	}
	if string(expected) == actual do return true

	actual_path := _to_snapshot_path(name, ".actual.txt", loc)
	_ = os.write_entire_file(actual_path, actual)
	log.errorf("headless: the tree differs from %s. The new tree is in %s:\n%s", path, actual_path, _to_line_diff(string(expected), actual), location = loc)

	return false
}

// Compares a window against snapshots/<name>.png, under the same file rules as expect_tree.
// On a mismatch it writes <name>.actual.png and <name>.diff.png, with changed pixels in red.
expect_snapshot :: proc(t: ^testing.T, name: string, window := app.MAIN_WINDOW, loc := #caller_location) -> bool {
	settle()
	if !app._use_headless_window(window) {
		log.errorf("headless: no window %q is open", window, location = loc)
		return false
	}

	actual, size := render.read_pixels(context.temp_allocator)
	path := _to_snapshot_path(name, ".png", loc)
	if _should_write_snapshot(path) {
		if !images.write_png(path, actual, size) {
			log.errorf("headless: can't write %s", path, location = loc)
			return false
		}
		log.infof("headless: wrote %s", path)
		return true
	}

	expected, expected_size, ok := images.read_png(path)
	if !ok {
		log.errorf("headless: can't read %s", path, location = loc)
		return false
	}
	if expected_size != size {
		actual_path := _to_snapshot_path(name, ".actual.png", loc)
		images.write_png(actual_path, actual, size)
		log.errorf("headless: %s is %v pixels, and the window is %v (see %s)", path, expected_size, size, actual_path, location = loc)
		return false
	}

	diff := make([]u8, len(actual), context.temp_allocator)
	differing := _to_diff(expected, actual, diff)
	if differing == 0 do return true

	actual_path, diff_path := _write_diff_pngs(name, actual, diff, size, loc)
	log.errorf("headless: %d pixels differ from %s (see %s and %s)", differing, path, actual_path, diff_path, location = loc)

	return false
}

// Writes a window as a PNG.
snapshot :: proc(path: string, window := app.MAIN_WINDOW) -> bool {
	settle()
	if !app._use_headless_window(window) do return false
	pixels, size := render.read_pixels(context.temp_allocator)

	return images.write_png(path, pixels, size)
}

// The window and the marked difference, beside the expected snapshot.
_write_diff_pngs :: proc(
	name: string,
	actual, diff: []u8,
	size: [2]int,
	loc: runtime.Source_Code_Location,
) -> (
	actual_path: string,
	diff_path: string,
) {
	actual_path = _to_snapshot_path(name, ".actual.png", loc)
	diff_path = _to_snapshot_path(name, ".diff.png", loc)
	images.write_png(actual_path, actual, size)
	images.write_png(diff_path, diff, size)

	return
}

_to_snapshot_path :: proc(name, extension: string, loc: runtime.Source_Code_Location) -> string {
	folder := strings.concatenate({filepath.dir(loc.file_path), "/snapshots"}, context.temp_allocator)
	if !os.exists(folder) do _ = os.make_directory(folder)

	return strings.concatenate({folder, "/", name, extension}, context.temp_allocator)
}

// Writes when the snapshot is missing or the run asked to update it.
_should_write_snapshot :: proc(path: string) -> bool {
	return !os.exists(path) || os.get_env("THOR_UPDATE_SNAPSHOTS", context.temp_allocator) == "1"
}

// Counts the pixels that differ. In diff, it paints them red and the rest as a dim copy of actual.
_to_diff :: proc(expected, actual, diff: []u8) -> (differing: int) {
	for index := 0; index < len(actual); index += 4 {
		if _is_pixel_different(expected[index:index + 4], actual[index:index + 4]) {
			differing += 1
			// BGRA: red, opaque.
			diff[index], diff[index + 1], diff[index + 2], diff[index + 3] = 0, 0, 255, 255
			continue
		}
		for channel in 0 ..< 4 do diff[index + channel] = actual[index + channel] / 4
		diff[index + 3] = 255
	}

	return
}

// Out of 255, on any channel.
_is_pixel_different :: proc(expected, actual: []u8) -> bool {
	for channel in 0 ..< 4 {
		if abs(int(expected[channel]) - int(actual[channel])) > PIXEL_TOLERANCE do return true
	}

	return false
}

// Lines only in expected get -, lines only in actual get +, in order. Skips the longest common run.
_to_line_diff :: proc(expected, actual: string) -> string {
	old := strings.split_lines(expected, context.temp_allocator)
	new := strings.split_lines(actual, context.temp_allocator)
	// common[i][j] holds the length of the longest common run of old[i:] and new[j:].
	width := len(new) + 1
	common := make([]int, (len(old) + 1) * width, context.temp_allocator)
	#reverse for _, i in old {
		#reverse for _, j in new {
			at := i * width + j
			if old[i] == new[j] {
				common[at] = common[at + width + 1] + 1
			} else {
				common[at] = max(common[at + width], common[at + 1])
			}
		}
	}

	builder := strings.builder_make(context.temp_allocator)
	i, j := 0, 0
	for i < len(old) || j < len(new) {
		switch {
		case i < len(old) && j < len(new) && old[i] == new[j]:
			i += 1
			j += 1
		case i < len(old) && (j == len(new) || common[(i + 1) * width + j] >= common[i * width + j + 1]):
			fmt.sbprintf(&builder, "- %s\n", old[i])
			i += 1
		case:
			fmt.sbprintf(&builder, "+ %s\n", new[j])
			j += 1
		}
	}

	return strings.to_string(builder)
}
