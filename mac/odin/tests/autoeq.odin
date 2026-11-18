package tests

import goui ".."
import "core:os"
import "core:strings"
import "core:testing"
import "../thor/headless"
import "../thor/kit"

@(test)
typing_a_headphone_name_lists_its_measurements :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	clear(&goui.autoeq_items)
	index_bytes, read_err := os.read_entire_file_from_path("tests/fixtures/autoeq-index.md", context.temp_allocator)
	testing.expect(t, read_err == nil, "the AutoEQ index fixture could not be read")
	if read_err != nil do return

	goui.parse_autoeq_index(string(index_bytes))

	kit.set_input_text(&goui.library.search_input, "hd 600")
	headless.click("Library")
	headless.click("Headphone")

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

@(test)
picking_another_target_adds_the_bands_that_move_the_curve :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.load_targets()

	file_bytes, read_err := os.read_entire_file_from_path("tests/fixtures/hd600-parametric.txt", context.temp_allocator)
	testing.expect(t, read_err == nil, "the AutoEQ file fixture could not be read")
	if read_err != nil do return

	bands, preamp_db, ok := goui.parse_autoeq_text(string(file_bytes))
	testing.expect(t, ok, "the AutoEQ file did not parse")
	if !ok do return

	item := goui.to_auto_eq_item("Sennheiser HD 600", "crinacle/GRAS%2043AG-7%20over-ear/Sennheiser%20HD%20600")
	target_set, has_set := goui.find_target_set(&item)
	testing.expect(t, has_set && len(target_set.labels) > 1, "the measurement has no target set")
	if !has_set || len(target_set.labels) < 2 do return

	goui.apply_autoeq_headphone("Sennheiser HD 600", item.path, target_set.labels[1], bands, preamp_db)

	layer := &goui.config.layers[0].layer
	testing.expect(t, len(layer.bands) > 2, "the fitted bands are missing")
	testing.expect(t, layer.auto.target == target_set.labels[1], "the chosen target is not kept")
}

@(test)
copying_a_layer_and_pasting_it_back_keeps_its_bands :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.config.layers[0].layer.bands = goui.clone_bands([]goui.Band{goui.new_band(1000, 6)}[0:1])

	goui.copy_layer_text(.Headphone)
	clear(&goui.config.layers[0].layer.bands)
	goui.paste_layer_text(.Headphone)

	testing.expect(t, len(goui.config.layers[0].layer.bands) == 1, "the pasted layer has no band")
	if len(goui.config.layers[0].layer.bands) != 1 do return

	band := goui.config.layers[0].layer.bands[0]
	testing.expect(t, band.frequency_hz == 1000 && band.gain_db == 6, "the pasted band is not the copied one")
}
