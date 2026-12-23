package tests

import goui ".."
import "../engine"
import "../thor/headless"
import "../thor/kit"
import "core:encoding/json"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

// Every journey starts the panel the way the app opens it.
open_panel :: proc() {
	os.set_env("GOUI_SUPPORT_FOLDER", "build/test-support")
	headless.close()
	engine.reset(&goui.audio_engine)
	goui.config = goui.new_config(); goui.state = goui.to_default_state()
	goui.presets = {}; clear(&goui.sound_sets)
	goui.library.page = "sets"
	goui.library.open_set_name = ""
	goui.library.is_naming_preset = false
	goui.library.is_naming_set = false
	goui.library.action = .None
	goui.library.row_menu = ""
	goui.library.is_row_menu_open = false
	kit.set_input_text(&goui.library.preset_input, "")
	kit.set_input_text(&goui.library.set_input, "")
	kit.set_input_text(&goui.library.search_input, "")
	// The headless window stays wide enough for both panel widths; the sheet itself is what changes width.
	headless.open(goui.frame, {size = {goui.PANEL_WIDE_WIDTH_PT, goui.PANEL_NARROW_HEIGHT_PT}})
}

close_panel :: proc() {
	headless.close()
	engine.reset(&goui.audio_engine)
}

@(test)
the_power_switch_turns_goui_off_and_the_status_line_says_so :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.add_band(&goui.config, .Headphone, goui.new_band(1000, 6))
	goui.mark_sound_dirty()
	headless.settle()
	testing.expect(t, goui.audio_engine.sound.enabled, "the engine did not play the EQ before the switch")

	headless.click("power")
	headless.settle()
	testing.expect(t, strings.contains(headless.tree(), "text \"goui is off\""), headless.tree())
	testing.expect(t, !goui.audio_engine.sound.enabled, "the engine still plays the EQ after the switch")

	headless.click("power")
	headless.settle()
	testing.expect(t, goui.audio_engine.sound.enabled, "the engine did not play the EQ again")
}

@(test)
a_drag_of_the_bass_slider_changes_its_value_and_a_preamp_drag_turns_auto_off :: proc(
	t: ^testing.T,
) {
	open_panel()
	defer close_panel()

	headless.drag("bass", {200, 0})
	testing.expect(t, strings.contains(headless.tree(), "text \"+24.0 dB\""), headless.tree())

	headless.scroll("tab_content", {0, 300})
	headless.drag("preamp", {-200, 0})
	testing.expect(t, strings.contains(headless.tree(), "text \"-24.0 dB\""), headless.tree())
	testing.expect(t, !strings.contains(headless.tree(), "toggle \"Auto\" on"), headless.tree())
}

@(test)
holding_ab_sets_the_comparing_state_and_letting_go_clears_it :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	headless.hold("ab")
	testing.expect(
		t,
		strings.contains(headless.tree(), "text \"A/B held, EQ off\""),
		headless.tree(),
	)

	headless.release_pointer()
	testing.expect(
		t,
		strings.contains(headless.tree(), "text \"Not playing\""),
		headless.tree(),
	)
}

@(test)
wide_switches_the_panel_between_its_two_widths :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	headless.click("wide")
	headless.settle()
	panel := headless.find("panel").rect
	testing.expect_value(t, panel[2] - panel[0], 1000)
	testing.expect(t, strings.contains(headless.tree(), "toggle \"Wide\" on"), headless.tree())

	headless.click("wide")
	headless.settle()
	panel = headless.find("panel").rect
	testing.expect_value(t, panel[2] - panel[0], 360)
}

@(test)
pressing_a_set_plays_the_presets_and_sliders_it_names :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	headphone_preset := goui.Preset{name = "Everyday"}
	append(&headphone_preset.bands, goui.new_band(1000, 6))
	append(&goui.presets.lists[0], headphone_preset)

	ear_preset := goui.Preset{name = "Bright ear"}
	append(&ear_preset.bands, goui.new_band(3000, -3))
	append(&goui.presets.lists[1], ear_preset)

	set := goui.Sound_Set{name = "Commute"}
	set.slots[0] = {name = "Everyday"}
	set.slots[1] = {name = "Bright ear"}
	set.sliders.bass_db = 3
	append(&goui.sound_sets, set)

	headless.click("Library")
	headless.click("set_0")

	sound := goui.to_sound()
	defer delete(sound.bands)

	found_peak := false
	found_cut := false
	for band in sound.bands {
		if band.frequency_hz == 1000 && band.gain_db == 6 do found_peak = true
		if band.frequency_hz == 3000 && band.gain_db == -3 do found_cut = true
	}

	testing.expect(t, found_peak, "the headphone preset's 1 kHz boost is not in the played sound")
	testing.expect(t, found_cut, "the ear preset's 3 kHz cut is not in the played sound")
	testing.expect(t, goui.config.sliders.bass_db == 3, "the Set's bass slider is not applied")
	testing.expect(t, goui.find_playing_set_name() == "Commute", "the applied Set does not read as playing")

	// The next frame is past the save interval, so the stored file holds the Set and the played sound.
	goui.last_save_tick = time.tick_add(time.tick_now(), -time.Second)
	headless.wait(50 * time.Millisecond)

	stored_bytes, read_err := os.read_entire_file_from_path("build/test-support/storage.json", context.temp_allocator)
	testing.expect(t, read_err == nil, "storage.json was not written")
	if read_err != nil do return

	stored_value, parse_err := json.parse(stored_bytes)
	testing.expect(t, parse_err == .None, "storage.json is not valid JSON")
	if parse_err != .None do return

	stored, is_object := stored_value.(json.Object)
	testing.expect(t, is_object, "storage.json holds no object")
	if !is_object do return

	sets_value, has_sets := stored["sets"].(json.Object)
	testing.expect(t, has_sets, "storage.json holds no Sets")
	if !has_sets do return

	set_value, has_set := sets_value["Commute"].(json.Object)
	testing.expect(t, has_set, "the applied Set is not in storage.json")
	if !has_set do return

	headphone_value, has_headphone := set_value["headphone"].(json.String)
	testing.expect(t, has_headphone && string(headphone_value) == "Everyday", "the stored Set does not name its headphone preset")

	config_value, has_config := stored["config"].(json.Object)
	testing.expect(t, has_config, "storage.json holds no config")
	if !has_config do return

	layers_value, has_layers := config_value["layers"].(json.Object)
	testing.expect(t, has_layers, "the stored config holds no layers")
	if !has_layers do return

	cheadphone_value, has_cheadphone := layers_value["headphone"].(json.Object)
	testing.expect(t, has_cheadphone, "the stored config holds no headphone layer")
	if !has_cheadphone do return

	cheadphone_name, has_name := cheadphone_value["name"].(json.String)
	testing.expect(t, has_name && string(cheadphone_name) == "Everyday", "the stored config does not hold the applied preset")
}

@(test)
pressing_a_starter_sound_gives_the_headphone_a_low_shelf_and_a_high_shelf :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	headless.click("Library")
	headless.click("Headphone")
	headless.scroll("tab_content", {0, 120})
	headless.click("starter_1")

	sound := goui.to_sound()
	defer delete(sound.bands)

	has_low_shelf := false
	has_high_shelf := false
	for band in sound.bands {
		if band.type == .Low_Shelf && band.frequency_hz == 120 && band.gain_db == 3 do has_low_shelf = true
		if band.type == .High_Shelf && band.frequency_hz == 8000 && band.gain_db == -2 do has_high_shelf = true
	}

	testing.expect(t, has_low_shelf, "the starter sound's 120 Hz shelf is not in the played sound")
	testing.expect(t, has_high_shelf, "the starter sound's 8 kHz shelf is not in the played sound")
	testing.expect(t, goui.is_starter_playing("Warm"), "the starter sound does not read as playing")
}

@(test)
given_a_boost_held_a_b_plays_the_preamp_only_with_level_match_on :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.add_band(&goui.config, .Headphone, goui.new_band(1000, 6))
	goui.config.auto_preamp = true
	goui.state.is_comparing = true

	goui.state.is_level_matched = false
	sound := goui.to_sound()
	preamp_db, _, _, _ := engine.to_render_sound(sound.enabled, sound.preamp_db, sound.bands[:], context.temp_allocator)
	testing.expect_value(t, preamp_db, 0)

	goui.state.is_level_matched = true
	sound = goui.to_sound()
	preamp_db, _, _, _ = engine.to_render_sound(sound.enabled, sound.preamp_db, sound.bands[:], context.temp_allocator)
	testing.expect(t, preamp_db < -5, "Level match did not keep the preamp while A/B was held")

	goui.state.is_comparing = false
}
