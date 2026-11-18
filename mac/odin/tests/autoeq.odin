package tests

import goui ".."
import "core:os"
import "core:strings"
import "core:testing"
import "../thor/headless"

@(test)
typing_a_headphone_name_lists_its_measurements :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	clear(&goui.autoeq_items)
	index_bytes, read_err := os.read_entire_file_from_path("tests/fixtures/autoeq-index.md", context.temp_allocator)
	testing.expect(t, read_err == nil, "the AutoEQ index fixture could not be read")
	if read_err != nil do return

	goui.parse_autoeq_index(string(index_bytes))

	headless.click("Library")
	headless.click("Headphone")
	headless.click("headphone_search")
	headless.type_text("hd 600")

	tree := headless.tree()
	testing.expect(t, strings.contains(tree, "Sennheiser HD 600"), tree)
	testing.expect(t, strings.contains(tree, "crinacle"), tree)
	testing.expect(t, strings.contains(tree, "oratory1990"), tree)
	testing.expect(t, strings.contains(tree, "AutoEQ's pick"), tree)
}

@(test)
an_autoeq_file_gives_the_headphone_its_preamp_and_bands :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	file_bytes, read_err := os.read_entire_file_from_path("tests/fixtures/hd600-parametric.txt", context.temp_allocator)
	testing.expect(t, read_err == nil, "the AutoEQ file fixture could not be read")
	if read_err != nil do return

	bands, preamp_db, ok := goui.parse_autoeq_text(string(file_bytes))
	testing.expect(t, ok, "the AutoEQ file did not parse")
	testing.expect(t, preamp_db == -6.5, "the preamp is not -6.5 dB")
	testing.expect(t, len(bands) == 2, "the file did not give two bands")

	goui.apply_autoeq_headphone("Sennheiser HD 600", "", "", bands, preamp_db)

	sound := goui.to_sound()
	defer delete(sound.bands)

	has_peak := false
	for band in sound.bands {
		if band.type == .Peak && band.frequency_hz == 1000 && band.gain_db == 6 do has_peak = true
	}

	testing.expect(t, has_peak, "the 1 kHz peak is not in the played sound")
	testing.expect(t, goui.config.layers[0].layer.source == "AutoEQ", "the headphone does not read as an AutoEQ sound")
}
