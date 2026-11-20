// The Listen tab: the layer chain, then the four dB sliders that fill from 0 dB.
package main

import "core:fmt"
import "engine"
import "thor/kit"
import "thor/render"
import "thor/ui"

SLIDER_LABEL_WIDTH_PT :: 78.0
SLIDER_VALUE_WIDTH_PT :: 62.0
SLIDER_ROW_HEIGHT_PT :: 26.0
SLIDER_HEIGHT_PT :: 20.0
SLIDER_KNOB_PT :: 16.0
SLIDER_TRACK_HEIGHT_PT :: 4.0
SLIDER_ZERO_TICK_PT :: 10.0
SLIDER_RANGE_DB :: [2]f32{-24, 24}
PREAMP_RANGE_DB :: [2]f32{-24, 12}

LEVEL_BAR_WIDTH_PT :: 52.0
LEVEL_VALUE_WIDTH_PT :: 62.0

Db_Slider_Paint :: struct {
	ratio:      f32,
	zero_ratio: f32,
	color:      [4]f32,
}

build_listen_tab :: proc() {
	if ui.col("listen_sections", {width = ui.fill(), gap = 12}) {
		build_listen_set_row()

		kit.divider()

		if ui.col("layer_chain", {width = ui.fill(), gap = 8}) {
			for role in LAYER_ROLES {
				build_layer_chain_row(role)
			}
		}

		kit.divider()

		build_sliders()
	}
}

build_layer_chain_row :: proc(role: Layer_Role) {
	slot := &config.layers[int(role)]
	label := LAYER_LABELS[int(role)]

	if !slot.has_layer {
		if ui.row(fmt.tprintf("add_chain_%d", int(role)), {width = ui.fill(), height = ui.points(30), align = .Center, padding = {0, 0, 0, 0}}) {
			added := kit.button(
				fmt.tprintf("add_layer_%d", int(role)),
				fmt.tprintf("Add %s", label),
				size = .Small,
				variant = .Outline,
			)
			if added.is_activated {
				slot.has_layer = true
				slot.layer = {on = true, source = "Sound", name = EMPTY_LAYER_NAMES[int(role)]}
				mark_sound_dirty()
			}
		}

		return
	}

	if ui.row(
		fmt.tprintf("chain_%d", int(role)),
		{width = ui.fill(), height = ui.points(26), align = .Center, gap = 10, padding = {0, 0, 0, 0}},
	) {
		mark_layer_hover(ui.current_parent(), role)
		kit.text(label, width = ui.points(SLIDER_LABEL_WIDTH_PT), weight = .Medium)

		// The first option is the layer's own sound, so an unsaved layer still shows its name.
		selected := ""

		options := make([dynamic]kit.Option, 0, context.temp_allocator)
		append(&options, kit.Option{id = "", label = slot.layer.name})
		for &preset in presets.lists[int(role)] {
			if preset.name == slot.layer.name && is_saved_preset(role) do continue
			append(&options, kit.Option{id = preset.name, label = preset.name})
		}

		picker := kit.select(fmt.tprintf("chain_preset_%d", int(role)), &selected, options[:], size = .Small, width = ui.fill())
		picker.box.label = fmt.tprintf("%s preset", label)
		if picker.is_changed && selected != "" do apply_preset(role, selected)

		on := kit.toggle(fmt.tprintf("chain_on_%d", int(role)), &slot.layer.on, label, is_label_hidden = true)
		if on.is_changed do mark_sound_dirty()
	}
}

build_sliders :: proc() {
	// Auto drives the preamp, so the row shows the value the engine plays.
	played := list_played_bands(&config)
	if config.auto_preamp do config.preamp_db = f32(engine.auto_preamp_db(played))

	if ui.col("sliders", {width = ui.fill(), gap = 8, padding = {0, 0, 0, 0}}) {
		track := build_db_slider("bass", &config.sliders.bass_db, "Bass", SLIDER_RANGE_DB)
		if track.is_changed do mark_playback_changed()
		track = build_db_slider("vocals", &config.sliders.vocals_db, "Vocals", SLIDER_RANGE_DB)
		if track.is_changed do mark_playback_changed()
		track = build_db_slider("treble", &config.sliders.treble_db, "Treble", SLIDER_RANGE_DB)
		if track.is_changed do mark_playback_changed()
		kit.divider()
		build_preamp()
	}
}

build_db_slider :: proc(id: string, value: ^f32, label: string, range: [2]f32) -> ui.Signal {
	if ui.row(
		"",
		{width = ui.fill(), height = ui.points(SLIDER_ROW_HEIGHT_PT), align = .Center, gap = 10},
	) {
		kit.text(label, width = ui.points(SLIDER_LABEL_WIDTH_PT), weight = .Medium)
		track := build_db_track(id, value, label, range)
		build_db_value(value^)
		return track
	}

	return {}
}

build_preamp :: proc() {
	if ui.row(
		"",
		{width = ui.fill(), height = ui.points(SLIDER_ROW_HEIGHT_PT), align = .Center, gap = 10},
	) {
		kit.text("Preamp", width = ui.points(SLIDER_LABEL_WIDTH_PT), weight = .Medium)
		track := build_db_track("preamp", &config.preamp_db, "Preamp", PREAMP_RANGE_DB)
		if track.is_changed {
			config.auto_preamp = false
			mark_playback_changed()
		}
		// Auto ends where the three tone tracks end, so the values keep one right edge.
		auto := kit.toggle_chip("auto_preamp", &config.auto_preamp, "Auto")
		if auto.is_changed do mark_playback_changed()
		build_db_value(config.preamp_db)
	}
}

// The slider box, which takes the pointer and draws its own track so the fill runs from 0 dB.
build_db_track :: proc(id: string, value: ^f32, label: string, range: [2]f32) -> ui.Signal {
	look := ui.Style {
		width         = ui.fill(),
		height        = ui.points(SLIDER_HEIGHT_PT),
		corner_radius = SLIDER_HEIGHT_PT / 2,
	}
	box := ui.box(id, look)
	signal := kit.as_slider(box, value, label, range, step = 0.1, thumb = SLIDER_KNOB_PT)

	paint := new(Db_Slider_Paint, context.temp_allocator)
	paint^ = {to_slider_ratio(value^, range), to_slider_ratio(0, range), kit.colors.primary}
	box.draw, box.data = draw_db_slider, paint

	return signal
}

build_db_value :: proc(value_db: f32) {
	ui.box(
		"",
		{
			width = ui.points(SLIDER_VALUE_WIDTH_PT),
			font_family = .Mono,
			font_size = 12,
			text_align = .End,
		},
		fmt.tprintf("%s%.1f dB", "+" if value_db > 0 else "", value_db),
	)
}

to_slider_ratio :: proc(value_db: f32, range: [2]f32) -> f32 {
	span := range[1] - range[0]
	if span == 0 do return 0

	return (value_db - range[0]) / span
}

// A dB slider fills from 0 dB, so a boost and a cut read apart at a glance.
draw_db_slider :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^Db_Slider_Paint) box.data
	knob := ui.to_px(SLIDER_KNOB_PT)
	track_height := ui.to_px(SLIDER_TRACK_HEIGHT_PT)
	middle := (rect_px.y + rect_px.w) / 2
	x := rect_px.x + knob / 2 + (rect_px.z - rect_px.x - knob) * paint.ratio

	track := [4]f32{rect_px.x, middle - track_height / 2, rect_px.z, middle + track_height / 2}

	zero_x := rect_px.x + knob / 2 + (rect_px.z - rect_px.x - knob) * paint.zero_ratio
	filled := track
	if x >= zero_x {
		filled.x = zero_x
		filled.z = x
	} else {
		filled.x = x
		filled.z = zero_x
	}

	render.push(
		{
			rect = track,
			color = kit.with_opacity(kit.colors.base_content, kit.TRACK_OPACITY * opacity),
			corner_radius = track_height / 2,
			clip = clip_px,
		},
	)
	render.push(
		{
			rect = filled,
			color = kit.with_opacity(paint.color, opacity),
			corner_radius = track_height / 2,
			clip = clip_px,
		},
	)

	// The zero line stays visible past the knob, so a small cut still reads against it.
	tick_height := ui.to_px(SLIDER_ZERO_TICK_PT)
	tick_width := ui.to_px(1.5)
	render.push(
		{
			rect = {
				zero_x - tick_width / 2,
				middle - tick_height / 2,
				zero_x + tick_width / 2,
				middle + tick_height / 2,
			},
			color = kit.with_opacity(kit.colors.base_content, 0.55 * opacity),
			corner_radius = tick_width / 2,
			clip = clip_px,
		},
	)

	knob_rect := [4]f32{x - knob / 2, middle - knob / 2, x + knob / 2, middle + knob / 2}
	shadow_offset := ui.to_px(1)
	render.push(
		{
			rect = knob_rect + {0, shadow_offset, 0, shadow_offset},
			color = {0, 0, 0, 0.35 * opacity},
			corner_radius = knob / 2,
			softness = ui.to_px(3),
			clip = clip_px,
		},
	)
	render.push(
		{rect = knob_rect, color = {1, 1, 1, opacity}, corner_radius = knob / 2, clip = clip_px},
	)
}
