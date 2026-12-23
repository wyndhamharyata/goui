package tests

import goui ".."
import "../engine"
import "core:encoding/json"
import "core:os"
import "core:testing"

@(test)
a_stored_panel_opens_on_its_tab_page_and_sound :: proc(t: ^testing.T) {
	os.set_env("GOUI_SUPPORT_FOLDER", "build/test-support")
	_ = os.make_directory("build/test-support")

	stored := `{"tab":"library","libraryRole":"headphone","view":"wide","isLevelMatched":false,` +
		`"autoEqIndexAt":123,"hasCaptured":true,` +
		`"config":{"preampDb":-3,"autoPreamp":true,"sliders":{"bassDb":2,"vocalsDb":0,"trebleDb":-1},` +
		`"layers":{"headphone":{"on":true,"source":"Saved","name":"Stored","bands":[{"on":true,"type":"PK","frequencyHz":1000,"gainDb":3,"q":1}]}}},` +
		`"headphonePresets":{"Stored":{"bands":[{"on":true,"type":"PK","frequencyHz":1000,"gainDb":3,"q":1}]}},` +
		`"earPresets":{},"tastePresets":{},"sets":{}}`
	_ = os.write_entire_file("build/test-support/storage.json", stored)

	goui.state = goui.to_default_state()
	goui.config = goui.new_config()
	goui.load_storage()

	testing.expect(t, goui.state.tab == "library", "the stored tab did not load")
	testing.expect(t, goui.library.page == "headphone", "the stored Library page did not load")
	testing.expect(t, goui.state.is_wide, "the stored wide form did not load")
	testing.expect(t, !goui.state.is_level_matched, "the stored level match did not load")
	testing.expect(t, goui.config.sliders.bass_db == 2, "the stored bass slider did not load")
	testing.expect(t, goui.config.layers[0].layer.name == "Stored", "the stored headphone did not load")
	testing.expect(t, len(goui.config.layers[0].layer.bands) == 1, "the stored band did not load")

	goui.write_storage()

	rewritten, read_err := os.read_entire_file_from_path("build/test-support/storage.json", context.temp_allocator)
	testing.expect(t, read_err == nil, "the stored file could not be read back")
	if read_err != nil do return

	value, parse_err := json.parse(rewritten)
	testing.expect(t, parse_err == .None, "the stored file is not valid JSON")
	if parse_err != .None do return

	root, is_object := value.(json.Object)
	testing.expect(t, is_object, "the stored file holds no object")
	if !is_object do return

	_, has_index_at := root["autoEqIndexAt"]
	_, has_captured := root["hasCaptured"]
	testing.expect(t, has_index_at, "a key the app does not own was dropped from storage.json")
	testing.expect(t, has_captured, "a key the app does not own was dropped from storage.json")

}

@(test)
a_left_band_plays_only_on_the_left :: proc(t: ^testing.T) {
	chain: engine.Chain
	bands := []engine.Render_Band{{kind = i32(engine.Band_Type.Peak), frequency_hz = 1000, gain_db = 12, q = 1, channel = .Left}}
	engine.write_chain(&chain, 0, bands, 48_000)

	testing.expect(t, engine.run_chain(&chain, 0, 1) != 1)
	testing.expect_value(t, engine.run_chain(&chain, 1, 1), 1)
}

@(test)
auto_preamp_covers_the_louder_channel_alone :: proc(t: ^testing.T) {
	bands := []engine.Band{
		{on = true, type = .Peak, frequency_hz = 1000, gain_db = 6, q = 1, channel = .Left},
		{on = true, type = .Peak, frequency_hz = 1000, gain_db = -3, q = 1, channel = .Right},
	}
	preamp_db := engine.auto_preamp_db(bands)

	testing.expect(t, preamp_db < -5.5 && preamp_db > -6.5, "the preamp did not cover the left channel's +6 dB")
}
