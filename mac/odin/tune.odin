// The Tune tab: one table of the layers and their bands, and the chosen band's box.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "thor/kit"
import "thor/platform"
import "thor/ui"

TUNE_ROW_HEIGHT_PT :: 26.0
BAND_NUMBER_WIDTH_PT :: 24.0
BAND_HZ_WIDTH_PT :: 40.0
BAND_DB_WIDTH_PT :: 40.0
BAND_Q_WIDTH_PT :: 36.0
BAND_SWITCH_WIDTH_PT :: 22.0
BAND_COLUMN_GAP_PT :: 6.0
STEPPER_WIDTH_PT :: 128.0

build_tune_tab :: proc() {
	build_band_table_head()

	if ui.col("tune_layers", {width = ui.fill(), gap = 12, padding = {0, 0, 0, 0}}) {
		for role in LAYER_ROLES {
			build_layer_table(role)
		}
	}

	// The chosen band's editor sits under its row, so the scroll moves enough to keep the pair in view.
	if state.is_chosen_box_due {
		scroller := ui.current_parent()
		editor_height_pt := 180.0
		row_step_pt := 52.0
		rows_above := f32(state.chosen_band.index) * f32(row_step_pt)
		wanted := max(0, rows_above + 120 + f32(editor_height_pt) - scroller.size.y)
		ui.set_scroll(scroller, wanted)
		state.is_chosen_box_due = false
	}
}

// One head for the whole table, as the design draws: Band, Hz, dB, Q.
build_band_table_head :: proc() {
	// 14 pt meets the layer wash's 8 and the row's 6, so each head lines up with its column.
	if ui.row("band_table_head", {width = ui.fill(), height = ui.points(22), align = .Center, gap = BAND_COLUMN_GAP_PT, padding = {14, 4, 14, 4}}) {
		head_color := kit.with_opacity(kit.colors.base_content, 0.6)
		kit.text("Band", head_color, font_size = 11, width = ui.fill())
		kit.text("Hz", head_color, font_size = 11, width = ui.points(BAND_HZ_WIDTH_PT), align = .End)
		kit.text("dB", head_color, font_size = 11, width = ui.points(BAND_DB_WIDTH_PT), align = .End)
		kit.text("Q", head_color, font_size = 11, width = ui.points(BAND_Q_WIDTH_PT), align = .End)
		ui.box("", {width = ui.points(BAND_SWITCH_WIDTH_PT)})
	}
}

// A semitone, the step the frequency field takes: 2 ** (1 / 12).
SEMITONE_RATIO :: 1.0594630943592953

// The plot numbers every band across the layers, so the table does the same.
global_band_number :: proc(role: Layer_Role, index: int) -> int {
	number := index + 1

	for earlier in LAYER_ROLES {
		if earlier == role do break
		slot := &config.layers[int(earlier)]
		if slot.has_layer do number += len(slot.layer.bands)
	}

	return number
}

build_layer_table :: proc(role: Layer_Role) {
	slot := &config.layers[int(role)]
	label := LAYER_LABELS[int(role)]

	if !slot.has_layer {
		if ui.row(fmt.tprintf("add_table_%d", int(role)), {width = ui.fill(), height = ui.points(30), align = .Center}) {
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

	// A layer reads as its own group: a wash of its own colour, no card.
	layer_tint := LAYER_TINTS[int(role)]
	if ui.col(
		fmt.tprintf("layer_group_%d", int(role)),
		{
			width = ui.fill(),
			gap = 2,
			padding = {8, 6, 8, 6},
			bg = kit.with_opacity(layer_tint, 0.07),
			corner_radius = 6,
		},
	) {
		mark_layer_hover(ui.current_parent(), role)
		if ui.row(
			fmt.tprintf("layer_row_%d", int(role)),
			{width = ui.fill(), height = ui.points(30), align = .Center, gap = 8, padding = {6, 0, 6, 0}},
		) {
			on := kit.toggle(fmt.tprintf("layer_on_%d", int(role)), &slot.layer.on, label, is_label_hidden = true)
			if on.is_changed do mark_sound_dirty()
			kit.text(slot.layer.name, width = ui.fill(), weight = .Medium)
			if is_layer_edited(role) {
				save := kit.button(fmt.tprintf("layer_save_%d", int(role)), "Save", size = .Small)
				if save.is_activated do save_preset(role, slot.layer.name)
			}

			add := kit.button(
				fmt.tprintf("add_band_%d", int(role)),
				"",
				"plus",
				variant = .Ghost,
				size = .Small,
			)
			add.box.label = fmt.tprintf("Add a band to %s", label)
			if add.is_activated {
				ref := add_band(&config, role, new_band(1000, 0))
				choose_band(ref)
				mark_sound_dirty()
			}

			build_layer_menu(role)
		}

		if ui.col(fmt.tprintf("bands_%d", int(role)), {width = ui.fill(), gap = 0, padding = {0, 0, 0, 0}}) {
			for index in 0 ..< len(slot.layer.bands) {
				build_band_row(role, index, &slot.layer.bands[index])

				// The editor follows the row it edits, so it never drifts away down the list.
				is_chosen_here := state.has_chosen_band && state.chosen_band == Band_Ref{role = role, index = index}
				if is_chosen_here {
					build_chosen_band_box()
				}
			}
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
			align = .Center,
			padding = {6, 0, 6, 0},
			bg = {1, 1, 1, 0.10} if is_chosen else {},
			corner_radius = 4,
		},
	)
	row.label = fmt.tprintf("%s band at %.0f hertz", BAND_TYPE_LABELS[int(band.type)], band.frequency_hz)
	row.role = .Row
	if ui.scope(row) {
		if ui.here().is_activated {
			if is_chosen do drop_band_choice()
			else do choose_band(ref)
		}

		if ui.row("", {width = ui.fill(), align = .Center, gap = BAND_COLUMN_GAP_PT}) {
			ui.box(
				"",
				{
					width = ui.points(BAND_NUMBER_WIDTH_PT),
					font_family = .Mono,
					font_size = 11,
					text_align = .Center,
					text_color = band_type_color(band.type),
				},
				fmt.tprintf("%d", global_band_number(role, index)),
			)
			ui.box(
				"",
				{
					width = ui.fill(),
					font_size = 12,
					text_fit = .Truncate,
				},
				BAND_TYPE_LABELS[int(band.type)],
			)
			ui.box(
				"",
				{
					width = ui.points(BAND_HZ_WIDTH_PT),
					font_family = .Mono,
					font_size = 12,
					text_align = .End,
				},
				fmt.tprintf("%.0f", band.frequency_hz),
			)
			gain_text := fmt.tprintf("%+.1f", band.gain_db) if band_has_gain(band.type) else ""
			ui.box(
				"",
				{
					width = ui.points(BAND_DB_WIDTH_PT),
					font_family = .Mono,
					font_size = 12,
					text_align = .End,
				},
				gain_text,
			)
			q_text := fmt.tprintf("%.2f", band.q) if band_has_q(band.type) else ""
			ui.box(
				"",
				{
					width = ui.points(BAND_Q_WIDTH_PT),
					font_family = .Mono,
					font_size = 12,
					text_align = .End,
				},
				q_text,
			)

			switch_column := ui.box("", {width = ui.points(BAND_SWITCH_WIDTH_PT), justify = .Center})
			if ui.scope(switch_column) {
				// A small switch, the same shape as the layer's, so a band's on state needs no reading.
				track := ui.box(
					fmt.tprintf("band_on_%d_%d", int(role), index),
					{
						width = ui.points(BAND_SWITCH_WIDTH_PT - 4),
						height = ui.points(13),
						corner_radius = 6.5,
						padding = {1, 1, 1, 1},
						justify = .End if band.on else .Start,
						align = .Center,
						bg = kit.colors.primary if band.on else kit.with_opacity(kit.colors.base_content, 0.25),
					},
				)
				if ui.scope(track) {
					ui.box("", {width = ui.points(11), height = ui.points(11), corner_radius = 5.5, bg = {1, 1, 1, 1}})
				}
				on := kit.as_toggle(track, &band.on, "On")
				if on.is_changed do mark_sound_dirty()
			}
		}
	}
}

build_layer_menu :: proc(role: Layer_Role) {
	more := kit.button(fmt.tprintf("layer_more_%d", int(role)), "", "ellipsis", variant = .Ghost, size = .Small)
	more.box.label = fmt.tprintf("%s menu", LAYER_LABELS[int(role)])
	if more.is_activated {
		state.tune_menu_role = role
		state.is_tune_menu_open = true
	}

	if state.tune_menu_role != role || !state.is_tune_menu_open do return
	if !kit.menu(fmt.tprintf("layer_menu_%d", int(role)), &state.is_tune_menu_open, more.box, ui.points(190)) do return

	save_pick := kit.menu_item("save_new", "Save as new")
	copy_pick := kit.menu_item("copy_layer", "Copy AutoEQ text")
	paste_pick := kit.menu_item("paste_layer", "Paste AutoEQ text")
	import_pick := kit.menu_item("import_layer", "Import file")
	if save_pick.is_activated {
		state.tab = "library"
		library.page = LIBRARY_PAGE_IDS[int(role) + 1]
		library.is_naming_preset = true
		library.naming_role = role
		kit.focus_input(&library.preset_input)
		mark_storage_dirty()
	}
	if copy_pick.is_activated do copy_layer_text(role)
	if paste_pick.is_activated do paste_layer_text(role)
	if import_pick.is_activated do import_layer_file(role)

	if role == .Ear {
		if kit.menu_item("measure_ear", "Measure my ear").is_activated do measure_my_ear()
	}
}

// The test measures what the person hears, so the ear layer comes off first.
measure_my_ear :: proc() {
	slot := &config.layers[int(Layer_Role.Ear)]
	if slot.has_layer && slot.layer.on {
		slot.layer.on = false
		mark_playback_changed()
	}

	platform.open_url("https://eqbyear.com")
	kit.show_toast("My ear is off. Measure it in the browser.")
}

copy_layer_text :: proc(role: Layer_Role) {
	slot := &config.layers[int(role)]
	if !slot.has_layer do return

	platform.set_clipboard(to_layer_auto_eq_text(&slot.layer))
	kit.show_toast("Copied")
}

paste_layer_text :: proc(role: Layer_Role) {
	text := platform.read_clipboard()
	if text == "" do return

	bands, _, ok := parse_autoeq_text(text)
	if !ok {
		kit.show_toast("The clipboard holds no AutoEQ file", .Error)
		return
	}

	apply_layer_bands(role, bands, "Pasted", "Pasted")
	kit.show_toast(fmt.tprintf("Pasted %d bands", len(bands)))
}

import_layer_file :: proc(role: Layer_Role) {
	path := platform.open_file_panel()
	if path == "" do return

	data, read_err := os.read_entire_file_from_path(path, context.temp_allocator)
	if read_err != nil {
		kit.show_toast("That file could not be read", .Error)
		return
	}

	bands, _, ok := parse_autoeq_text(string(data))
	if !ok {
		kit.show_toast("That file holds no AutoEQ bands", .Error)
		return
	}

	apply_layer_bands(role, bands, filepath.base(path), "From a file")
}

apply_layer_bands :: proc(role: Layer_Role, bands: [dynamic]Band, name, source: string) {
	slot := &config.layers[int(role)]
	slot.has_layer = true
	slot.layer.on = true
	slot.layer.source = source
	slot.layer.name = name
	slot.layer.is_edited = false
	slot.layer.auto = {}
	delete(slot.layer.bands)
	slot.layer.bands = bands

	drop_band_choice()
	mark_playback_changed()
}

to_layer_auto_eq_text :: proc(layer: ^Layer) -> string {
	lines := make([dynamic]string, 0, len(layer.bands) + 1, context.temp_allocator)
	append(&lines, "Preamp: 0.0 dB")

	for band, index in layer.bands {
		gain := ""
		has_gain := band.type == .Peak || band.type == .Low_Shelf || band.type == .High_Shelf
		if has_gain do gain = fmt.tprintf(" Gain %.1f dB", band.gain_db)

		append(
			&lines,
			fmt.tprintf(
				"Filter %d: %s %s Fc %.0f Hz%s Q %.2f",
				index + 1,
				"ON" if band.on else "OFF",
				STORED_BAND_TYPE_KEYS[int(band.type)],
				band.frequency_hz,
				gain,
				band.q,
			),
		)
	}

	return strings.join(lines[:], "\n")
}

// The chosen band's box. It draws nothing while no band is chosen.
build_chosen_band_box :: proc() {
	if !state.has_chosen_band do return

	band, ok := find_band(&config, state.chosen_band)
	if !ok do return

	// The band's row above already names it, so the editor starts at its controls.
	if ui.col(
		"chosen_band",
		{
			width = ui.fill(),
			gap = 6,
			padding = {10, 8, 6, 8},
			bg = {1, 1, 1, 0.04},
			corner_radius = 8,
		},
	) {
		if ui.row("chosen_head", {width = ui.fill(), align = .Center, gap = 6}) {
			build_type_select(band)
			ui.box("", {width = ui.fill()})

			is_this_solo := state.is_solo_on && state.solo_band == state.chosen_band
			solo := kit.toggle_chip("solo_chosen", &is_this_solo, "Solo", tone = .Neutral)
			if solo.is_changed {
				state.is_solo_on = is_this_solo
				if is_this_solo do state.solo_band = state.chosen_band
				else do state.solo_band = Band_Ref{index = -1}
				mark_playback_changed()
			}
			delete := kit.button("delete_band", "Delete band", "trash", tone = .Error, variant = .Ghost, size = .Small, is_label_hidden = true)
			if delete.is_activated {
				if state.is_solo_on && state.solo_band == state.chosen_band {
					state.is_solo_on = false
					state.solo_band = Band_Ref{index = -1}
				}
				remove_band(&config, state.chosen_band)
				drop_band_choice()
				mark_sound_dirty()
			}
		}

		build_stepper_row("frequency", "Frequency", "Hz", fmt.tprintf("%.0f", band.frequency_hz), proc(direction: int) {
			band, found := find_band(&config, state.chosen_band)
			if !found do return
			band.frequency_hz = clamp(
				band.frequency_hz * (SEMITONE_RATIO if direction > 0 else 1 / SEMITONE_RATIO),
				BAND_FREQUENCY_MIN_HZ,
				BAND_FREQUENCY_MAX_HZ,
			)
			mark_sound_dirty()
		})
		if band_has_gain(band.type) {
			build_stepper_row("gain", "Gain", "dB", fmt.tprintf("%+.1f", band.gain_db), proc(direction: int) {
				band, found := find_band(&config, state.chosen_band)
				if !found do return
				band.gain_db = clamp(band.gain_db + 0.5 * f64(direction), BAND_GAIN_MIN_DB, BAND_GAIN_MAX_DB)
				mark_sound_dirty()
			})
		}
		if band_has_q(band.type) {
			build_stepper_row("q", "Q", "", fmt.tprintf("%.2f", band.q), proc(direction: int) {
				band, found := find_band(&config, state.chosen_band)
				if !found do return
				band.q = clamp(band.q * (1.12 if direction > 0 else 1 / 1.12), BAND_Q_MIN, BAND_Q_MAX)
				mark_sound_dirty()
			})
		}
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

// One label, then the value between its two steps, as one control on the right edge.
build_stepper_row :: proc(id, label, unit, value_text: string, on_step: proc(direction: int)) {
	if ui.row(fmt.tprintf("step_%s", id), {width = ui.fill(), height = ui.points(24), align = .Center, gap = 8}) {
		kit.text(label, width = ui.fill(), color = kit.with_opacity(kit.colors.base_content, 0.7))

		stepper := ui.Style{width = ui.points(STEPPER_WIDTH_PT), height = ui.fill(), align = .Center, corner_radius = 6, border_color = kit.colors.line, border_width = 1}
		if ui.row(fmt.tprintf("stepper_%s", id), stepper) {
			minus := kit.button(fmt.tprintf("%s_minus", id), fmt.tprintf("Lower %s", label), "minus", variant = .Ghost, size = .Small, is_label_hidden = true)
			if minus.is_activated do on_step(-1)

			value := strings.trim_space(fmt.tprintf("%s %s", value_text, unit))
			ui.box("", {width = ui.fill(), font_family = .Mono, font_size = 12, text_align = .Center}, value)

			plus := kit.button(fmt.tprintf("%s_plus", id), fmt.tprintf("Raise %s", label), "plus", variant = .Ghost, size = .Small, is_label_hidden = true)
			if plus.is_activated do on_step(1)
		}
	}
}
