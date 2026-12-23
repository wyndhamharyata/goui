// The graph with L / R bands: split curves, their end labels, and the hovers that pick one out.
package tests

import goui ".."
import "../engine"
import "../thor/headless"
import "core:strings"
import "core:testing"

add_split_bands :: proc() {
	goui.config.layers[0].layer.bands = {}
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Low_Shelf, frequency_hz = 105, gain_db = 4.5, q = 0.7, channel = .Left})
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 2600, gain_db = -5, q = 1.4, channel = .Right})
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 620, gain_db = 2, q = 1.0, channel = .Both})
	goui.mark_sound_dirty()
}

@(test)
split_channel_curves_show_l_and_r_end_labels_and_follow_hover :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	add_split_bands()
	headless.settle()

	tree := headless.tree()
	testing.expect(t, strings.contains(tree, "text \"L\""), tree)
	testing.expect(t, strings.contains(tree, "text \"R\""), tree)

	// Hovering an end label picks that channel's curve.
	headless.hover("curve_label_left")
	testing.expect_value(t, goui.plot_state.hovered_channel, .Left)
	headless.hover("power")
	testing.expect_value(t, goui.plot_state.hovered_channel, .Both)

	// Hovering the chosen band's channel picker picks the channel the band plays on.
	headless.click("band_0_0")
	headless.settle()
	headless.hover("band_channel")
	testing.expect_value(t, goui.plot_state.hovered_channel, .Left)
}

@(test)
both_channel_bands_show_the_single_curve_and_no_end_labels :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	add_split_bands()
	for &band in goui.config.layers[0].layer.bands do band.channel = .Both
	goui.mark_sound_dirty()
	headless.settle()

	testing.expect_value(t, len(headless.find_all("curve_label_left")), 0)
	testing.expect_value(t, len(headless.find_all("curve_label_right")), 0)
}

@(test)
a_flat_side_has_no_curve_label :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	add_split_bands()
	for &band in goui.config.layers[0].layer.bands do band.channel = .Left
	goui.mark_sound_dirty()
	headless.settle()

	testing.expect_value(t, len(headless.find_all("curve_label_left")), 1)
	testing.expect_value(t, len(headless.find_all("curve_label_right")), 0)
}

@(test)
graph_shows_only_the_active_layer_and_a_hovered_layer_replaces_it :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	goui.config.layers[0].layer.bands = {}
	goui.config.layers[1].layer.bands = {}
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 1000, gain_db = 2, q = 1})
	goui.add_band(&goui.config, .Ear, {on = true, type = .Peak, frequency_hz = 4000, gain_db = -3, q = 1})
	goui.mark_sound_dirty()
	headless.settle()

	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 0)
	testing.expect_value(t, len(headless.find_all("point_number_1_0")), 0)

	headless.hover("plot")
	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 1)
	testing.expect_value(t, len(headless.find_all("point_number_1_0")), 0)

	headless.hover("power")
	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 0)

	headless.hover("layer_group_1")
	testing.expect_value(t, goui.plot_state.hovered_layer, 1)
	testing.expect_value(t, len(headless.find_all("point_number_1_0")), 1)
	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 0)
	testing.expect_value(t, goui.played_curve_alpha(.Both), f32(0.2))
}

@(test)
crowded_points_hide_their_numbers_until_chosen :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	goui.config.layers[0].layer.bands = {}
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 1000, gain_db = 0, q = 1})
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 1005, gain_db = 0, q = 1})
	goui.mark_sound_dirty()
	headless.settle()
	headless.hover("plot")

	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 0)
	testing.expect_value(t, len(headless.find_all("point_number_0_1")), 0)

	goui.choose_band(goui.Band_Ref{role = .Headphone, index = 0})
	headless.settle()
	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 1)
	testing.expect_value(t, len(headless.find_all("point_number_0_1")), 0)
}

@(test)
hovering_a_band_row_highlights_its_point_and_shows_its_number :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	goui.config.layers[0].layer.bands = {}
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 1000, gain_db = 0, q = 1})
	goui.add_band(&goui.config, .Headphone, {on = true, type = .Peak, frequency_hz = 1005, gain_db = 0, q = 1})
	goui.mark_sound_dirty()
	headless.settle()

	headless.hover("band_0_1")
	testing.expect(t, goui.plot_state.has_hovered_point)
	testing.expect_value(t, goui.plot_state.hovered_point, goui.Band_Ref{role = .Headphone, index = 1})
	testing.expect_value(t, len(headless.find_all("point_number_0_0")), 0)
	testing.expect_value(t, len(headless.find_all("point_number_0_1")), 1)
	testing.expect_value(t, goui.played_curve_alpha(.Both), f32(0.2))
}

@(test)
eight_channel_colors_are_distinct_and_six_digit_hex_keeps_full_alpha :: proc(t: ^testing.T) {
	testing.expect_value(t, goui.band_type_color(.Peak), [4]f32{0x8f / 255.0, 0x7b / 255.0, 1, 1})

	colors := [8][4]f32 {
		goui.PLAYED_L_COLOR,
		goui.PLAYED_R_COLOR,
		goui.LAYER_L_COLORS[0],
		goui.LAYER_R_COLORS[0],
		goui.LAYER_L_COLORS[1],
		goui.LAYER_R_COLORS[1],
		goui.LAYER_L_COLORS[2],
		goui.LAYER_R_COLORS[2],
	}
	for i in 0 ..< len(colors) {
		for j in i + 1 ..< len(colors) {
			testing.expect(t, colors[i] != colors[j])
		}
	}
}

@(test)
hovering_a_band_lifts_its_layers_own_channel_curve :: proc(t: ^testing.T) {
	open_panel()
	defer close_panel()

	goui.state.is_wide = true
	goui.state.tab = "tune"
	add_split_bands()
	headless.settle()

	channel, highlighted := goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, !highlighted)
	_ = channel

	headless.hover("band_0_0")
	channel, highlighted = goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, highlighted)
	testing.expect_value(t, channel, engine.Band_Channel.Left)
	testing.expect_value(t, goui.focus_layer(), 0)

	headless.hover("band_0_1")
	channel, highlighted = goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, highlighted)
	testing.expect_value(t, channel, engine.Band_Channel.Right)

	headless.hover("band_0_2")
	channel, highlighted = goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, highlighted)
	testing.expect_value(t, channel, engine.Band_Channel.Both)

	headless.hover("layer_row_0")
	channel, highlighted = goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, highlighted)
	testing.expect_value(t, channel, engine.Band_Channel.Both)
	testing.expect_value(t, goui.played_curve_alpha(.Both), f32(0.2))

	headless.hover("power")
	channel, highlighted = goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, !highlighted)
	_ = channel

	// A chosen band in Tune lifts its layer's matching channel curve too, so the shown dots and curves agree.
	goui.choose_band(goui.Band_Ref{role = .Headphone, index = 1})
	headless.settle()
	channel, highlighted = goui.layer_curve_highlight_channel(.Headphone)
	testing.expect(t, highlighted)
	testing.expect_value(t, channel, engine.Band_Channel.Right)
	testing.expect_value(t, goui.played_curve_alpha(.Both), f32(0.6))
}
