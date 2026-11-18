package tests

import goui ".."
import "../engine"
import "../thor/headless"
import "core:strings"
import "core:testing"

// Every journey starts the panel the way the app opens it.
open_panel :: proc() {
	engine.reset(&goui.audio_engine)
	goui.config = goui.new_config(); goui.state = goui.to_default_state()
	headless.open(goui.frame, {size = {goui.PANEL_NARROW_WIDTH_PT, goui.PANEL_NARROW_HEIGHT_PT}})
}

close_panel :: proc() {
	headless.close()
	engine.reset(&goui.audio_engine)
}

@(test)
the_power_switch_turns_goui_off_and_the_status_line_says_so :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	headless.click("power")
	testing.expect(t, strings.contains(headless.tree(), "text \"goui is off\""), headless.tree())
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
	testing.expect(t, strings.has_prefix(headless.tree(), "window 1000×"), headless.tree())
	testing.expect(t, strings.contains(headless.tree(), "toggle \"Wide\" on"), headless.tree())

	headless.click("wide")
	testing.expect(t, strings.has_prefix(headless.tree(), "window 360×"), headless.tree())
}
