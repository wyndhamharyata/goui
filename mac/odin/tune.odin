// The Tune tab: one table of the layers and their bands, and the chosen band's box.
package main

import "core:fmt"
import "thor/kit"
import "thor/ui"

TUNE_ROW_HEIGHT_PT :: 26.0

build_tune_tab :: proc() {
	for role in LAYER_ROLES {
		build_layer_table(role)
	}

	if ui.col("chosen_holder", {width = ui.fill(), padding = {6, 0, 6, 0}}) {
		build_chosen_band_box()
	}

	// The chosen band's box sits under the table, so the scroll moves to it at the press.
	if state.is_chosen_box_due {
		ui.set_scroll(ui.current_parent(), ui.SCROLL_END)
		state.is_chosen_box_due = false
	}
}

build_layer_table :: proc(role: Layer_Role) {
	slot := &config.layers[int(role)]
	label := LAYER_LABELS[int(role)]

	if !slot.has_layer {
		if ui.row(fmt.tprintf("add_table_%d", int(role)), {width = ui.fill(), height = ui.points(30), align = .Center, padding = {12, 0, 12, 0}}) {
			added := kit.button(
				fmt.tprintf("add_table_layer_%d", int(role)),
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
		fmt.tprintf("layer_row_%d", int(role)),
		{width = ui.fill(), height = ui.points(30), align = .Center, gap = 8, padding = {12, 2, 12, 2}},
	) {
		on := kit.toggle(fmt.tprintf("layer_on_%d", int(role)), &slot.layer.on, label, is_label_hidden = true)
		if on.is_changed do mark_sound_dirty()
		kit.text(slot.layer.name, width = ui.fill(), weight = .Medium)
		add := kit.button(
			fmt.tprintf("add_band_%d", int(role)),
			"Add band",
			size = .Small,
			variant = .Outline,
		)
		if add.is_activated {
			ref := add_band(&config, role, new_band(1000, 0))
			choose_band(ref)
			mark_sound_dirty()
		}
	}

	if ui.col(fmt.tprintf("bands_%d", int(role)), {width = ui.fill(), gap = 0, padding = {6, 0, 6, 0}}) {
		for index in 0 ..< len(slot.layer.bands) {
			build_band_row(role, index, &slot.layer.bands[index])
		}
	}
}

build_band_row :: proc(role: Layer_Role, index: int, band: ^Band) {
	ref := Band_Ref{role, index}
	is_chosen := ref == state.chosen_band

	row := ui.box(
		fmt.tprintf("band_%d_%d", int(role), index),
		{
			width = ui.fill(),
			height = ui.points(TUNE_ROW_HEIGHT_PT),
			pointer = .Click,
			padding = {6, 0, 6, 0},
			bg = {1, 1, 1, 0.10} if is_chosen else {},
			corner_radius = 4,
		},
	)
	row.label = fmt.tprintf("%s band at %.0f hertz", BAND_TYPE_LABELS[int(band.type)], band.frequency_hz)
	if ui.scope(row) {
		if ui.here().is_activated do choose_band(ref)

		if ui.row("", {width = ui.fill(), align = .Center, gap = 8}) {
			ui.box(
				"",
				{
					width = ui.points(18),
					font_family = .Mono,
					font_size = 11,
					text_color = band_type_color(band.type),
					text_align = .Center,
				},
				fmt.tprintf("%d", index + 1),
			)
			ui.box(
				"",
				{
					width = ui.points(64),
					font_family = .Mono,
					font_size = 12,
					text_align = .End,
				},
				fmt.tprintf("%.0f", band.frequency_hz),
			)
			ui.box(
				"",
				{
					width = ui.points(56),
					font_family = .Mono,
					font_size = 12,
					text_align = .End,
				},
				fmt.tprintf("%+.1f", band.gain_db),
			)
			ui.box(
				"",
				{
					width = ui.points(48),
					font_family = .Mono,
					font_size = 12,
					text_align = .End,
				},
				fmt.tprintf("%.2f", band.q),
			)

			on := kit.toggle(
				fmt.tprintf("band_on_%d_%d", int(role), index),
				&band.on,
				"On",
				is_label_hidden = true,
			)
			if on.is_changed do mark_sound_dirty()
		}
	}
}

// The chosen band's box. It draws nothing while no band is chosen.
build_chosen_band_box :: proc() {
	band, ok := find_band(&config, state.chosen_band)
	if !ok do return

	if ui.col(
		"chosen_band",
		{
			width = ui.fill(),
			gap = 4,
			padding = {10, 4, 10, 4},
			bg = {1, 1, 1, 0.07},
			corner_radius = 8,
		},
	) {
		if ui.row("chosen_head", {width = ui.fill(), align = .Center, gap = 8}) {
			kit.text(
				fmt.tprintf("%d %s", state.chosen_band.index + 1, BAND_TYPE_LABELS[int(band.type)]),
				width = ui.fill(),
				weight = .Medium,
			)
			is_this_solo := state.is_solo_on && state.solo_band == state.chosen_band
			solo := kit.toggle_chip("solo_chosen", &is_this_solo, "Solo", tone = .Neutral)
			if solo.is_changed {
				state.is_solo_on = is_this_solo
				if is_this_solo do state.solo_band = state.chosen_band
				else do state.solo_band = {}
				mark_playback_changed()
			}
			delete := kit.button("delete_band", "Delete", size = .Small, tone = .Error, variant = .Ghost)
			if delete.is_activated {
				if state.is_solo_on && state.solo_band == state.chosen_band {
					state.is_solo_on = false
					state.solo_band = {}
				}
				remove_band(&config, state.chosen_band)
				drop_band_choice()
				mark_sound_dirty()
			}
		}

		build_type_select(band)
		build_stepper_row("frequency", "Hz", fmt.tprintf("%.0f", band.frequency_hz), proc(direction: int) {
			band, found := find_band(&config, state.chosen_band)
			if !found do return
			band.frequency_hz = clamp(
				band.frequency_hz * (1.05 if direction > 0 else 1 / 1.05),
				BAND_FREQUENCY_MIN_HZ,
				BAND_FREQUENCY_MAX_HZ,
			)
			mark_sound_dirty()
		})
		build_stepper_row("gain", "dB", fmt.tprintf("%+.1f", band.gain_db), proc(direction: int) {
			band, found := find_band(&config, state.chosen_band)
			if !found do return
			band.gain_db = clamp(band.gain_db + 0.1 * f64(direction), -24, 24)
			mark_sound_dirty()
		})
		build_stepper_row("q", "Q", fmt.tprintf("%.2f", band.q), proc(direction: int) {
			band, found := find_band(&config, state.chosen_band)
			if !found do return
			band.q = clamp(band.q * (1.1 if direction > 0 else 1 / 1.1), BAND_Q_MIN, BAND_Q_MAX)
			mark_sound_dirty()
		})
	}
}

build_type_select :: proc(band: ^Band) {
	type_id := BAND_TYPE_LABELS[int(band.type)]
	options := make([]kit.Option, len(BAND_TYPES), context.temp_allocator)
	for label, index in BAND_TYPE_LABELS do options[index] = {id = label, label = label}

	picker := kit.select("band_type", &type_id, options[:], size = .Small)
	picker.box.label = "Type"
	if picker.is_changed {
		for label, index in BAND_TYPE_LABELS {
			if label == type_id do band.type = BAND_TYPES[index]
		}
		mark_sound_dirty()
	}
}

build_stepper_row :: proc(id, unit, value_text: string, on_step: proc(direction: int)) {
	if ui.row(fmt.tprintf("step_%s", id), {width = ui.fill(), align = .Center, gap = 8}) {
		kit.text(id, width = ui.fill())
		ui.box(
			"",
			{
				width = ui.points(78),
				font_family = .Mono,
				font_size = 12,
				text_align = .End,
			},
			fmt.tprintf("%s %s", value_text, unit),
		)
		minus := kit.button(fmt.tprintf("%s_minus", id), "-", size = .Small, variant = .Outline)
		if minus.is_activated do on_step(-1)
		plus := kit.button(fmt.tprintf("%s_plus", id), "+", size = .Small, variant = .Outline)
		if plus.is_activated do on_step(1)
	}
}
