// The Library: the presets saved for each layer, the Sets that name them, and the pages that list them.
package main

import "core:fmt"
import "core:slice"
import "core:strings"
import "thor/app"
import "thor/kit"
import "thor/ui"

LAYER_SOURCE_SAVED :: "Saved"
LAYER_SOURCE_DELETED :: "Deleted preset"
LAYER_SOURCE_STARTER :: "Starter sound"

LIBRARY_PAGE_IDS := [4]string{"sets", "headphone", "ear", "taste"}
LIBRARY_PAGE_LABELS := [4]string{"Sets", "Headphone", "My ear", "Taste"}
LIBRARY_ROW_HEIGHT_PT :: 30.0
LIBRARY_PAGES_HEIGHT_PT :: 30.0

Preset :: struct {
	name:  string,
	bands: [dynamic]Band,
}

// One list for each layer, kept in the order the person saved them.
Presets :: struct {
	lists: [3][dynamic]Preset,
}

// A Set slot holds a preset name. "" plays no preset, as a null in the stored Set does.
Set_Slot :: struct {
	name: string,
}

Sound_Set :: struct {
	name:    string,
	slots:   [3]Set_Slot,
	sliders: Sliders,
}

Library_Action :: enum {
	None,
	Delete_Preset,
	Delete_Set,
}

Library_State :: struct {
	page:             string,
	open_set_name:    string,
	open_autoeq_name: string,
	is_naming_preset: bool,
	is_naming_set:    bool,
	naming_role:      Layer_Role,
	preset_input:     kit.Text_Input,
	set_input:        kit.Text_Input,
	search_input:     kit.Text_Input,
	action:           Library_Action,
	action_role:      Layer_Role,
	action_name:      string,
	row_pick:         string,
	row_menu:         string,
	is_row_menu_open: bool,
}

presets: Presets
sound_sets: [dynamic]Sound_Set
library: Library_State

find_preset :: proc(role: Layer_Role, name: string) -> (preset: ^Preset, ok: bool) {
	list := &presets.lists[int(role)]
	for &entry in list^ {
		if entry.name == name do return &entry, true
	}

	return nil, false
}

find_set :: proc(name: string) -> (set: ^Sound_Set, ok: bool) {
	for &entry in sound_sets {
		if entry.name == name do return &entry, true
	}

	return nil, false
}

clone_bands :: proc(bands: []Band) -> [dynamic]Band {
	cloned := make([dynamic]Band, len(bands))
	copy(cloned[:], bands)

	return cloned
}

are_bands_equal :: proc(first, second: []Band) -> bool {
	if len(first) != len(second) do return false

	for band, index in first {
		other := second[index]
		if band.on != other.on do return false
		if band.type != other.type do return false
		if band.frequency_hz != other.frequency_hz do return false
		if band.gain_db != other.gain_db do return false
		if band.q != other.q do return false
	}

	return true
}

// A layer with no bands that play counts as silent, as the extension's isLayerSilent does.
is_layer_silent :: proc(role: Layer_Role) -> bool {
	slot := &config.layers[int(role)]

	return !slot.has_layer || !slot.layer.on || len(slot.layer.bands) == 0
}

is_saved_preset :: proc(role: Layer_Role) -> bool {
	slot := &config.layers[int(role)]
	if !slot.has_layer || slot.layer.source != LAYER_SOURCE_SAVED do return false
	_, ok := find_preset(role, slot.layer.name)

	return ok
}

// A saved preset whose bands changed reads as edited until they are saved again.
is_layer_edited :: proc(role: Layer_Role) -> bool {
	if !is_saved_preset(role) do return false

	slot := &config.layers[int(role)]
	preset, _ := find_preset(role, slot.layer.name)

	return !are_bands_equal(slot.layer.bands[:], preset.bands[:])
}

// The layer plays that preset by name. An edit or a switched-off layer still counts, as in the extension.
is_preset_playing :: proc(role: Layer_Role, name: string) -> bool {
	slot := &config.layers[int(role)]
	if !slot.has_layer || !slot.layer.on do return false
	if slot.layer.source != LAYER_SOURCE_SAVED || slot.layer.name != name do return false

	_, ok := find_preset(role, name)

	return ok
}

apply_preset :: proc(role: Layer_Role, name: string) {
	preset, ok := find_preset(role, name)
	if !ok do return

	slot := &config.layers[int(role)]
	slot.has_layer = true
	slot.layer.on = true
	slot.layer.source = LAYER_SOURCE_SAVED
	slot.layer.name = preset.name
	slot.layer.is_edited = false
	slot.layer.auto = {}
	delete(slot.layer.bands)
	slot.layer.bands = clone_bands(preset.bands[:])

	drop_band_choice()
	mark_playback_changed()
}

save_preset :: proc(role: Layer_Role, name: string) {
	slot := &config.layers[int(role)]
	if !slot.has_layer do return

	cloned_name := strings.clone(name)
	if preset, ok := find_preset(role, name); ok {
		delete(preset.bands)
		preset.bands = clone_bands(slot.layer.bands[:])
	} else {
		append(&presets.lists[int(role)], Preset{name = cloned_name, bands = clone_bands(slot.layer.bands[:])})
	}

	slot.layer.source = LAYER_SOURCE_SAVED
	slot.layer.name = cloned_name
	slot.layer.is_edited = false

	mark_playback_changed()
}

delete_preset :: proc(role: Layer_Role, name: string) {
	list := &presets.lists[int(role)]
	kept := make([dynamic]Preset, 0, len(list^))

	for &preset in list^ {
		if preset.name == name do continue
		append(&kept, preset)
	}

	delete(list^)
	list^ = kept

	slot := &config.layers[int(role)]
	if slot.has_layer && slot.layer.source == LAYER_SOURCE_SAVED && slot.layer.name == name {
		slot.layer.source = LAYER_SOURCE_DELETED
	}

	mark_playback_changed()
}

sort_sets :: proc() {
	slice.sort_by(sound_sets[:], proc(first, second: Sound_Set) -> bool {
		return strings.compare(first.name, second.name) < 0
	})
}

// An empty or missing slot plays when its layer is silent, as the extension's isSlotPlaying says.
is_set_slot_playing :: proc(role: Layer_Role, preset_name: string) -> bool {
	slot := &config.layers[int(role)]

	_, has_preset := find_preset(role, preset_name)
	if preset_name == "" || !has_preset do return is_layer_silent(role)

	if !slot.has_layer || !slot.layer.on do return false
	if slot.layer.source != LAYER_SOURCE_SAVED || slot.layer.name != preset_name do return false

	return !is_layer_edited(role)
}

is_set_playing :: proc(set: ^Sound_Set) -> bool {
	for role in LAYER_ROLES {
		if !is_set_slot_playing(role, set.slots[int(role)].name) do return false
	}

	return set.sliders == config.sliders
}

find_playing_set_name :: proc() -> string {
	for &set in sound_sets {
		if is_set_playing(&set) do return set.name
	}

	return ""
}

apply_set_slot :: proc(role: Layer_Role, preset_name: string) {
	preset, ok := find_preset(role, preset_name)
	slot := &config.layers[int(role)]

	if ok {
		slot.has_layer = true
		slot.layer.on = true
		slot.layer.source = LAYER_SOURCE_SAVED
		slot.layer.name = preset.name
		slot.layer.is_edited = false
		slot.layer.auto = {}
		delete(slot.layer.bands)
		slot.layer.bands = clone_bands(preset.bands[:])

		return
	}

	if role == .Headphone {
		slot.has_layer = true
		slot.layer.on = true
		slot.layer.source = LAYER_SOURCE_STARTER
		slot.layer.name = "Flat"
		slot.layer.is_edited = false
		slot.layer.auto = {}
		delete(slot.layer.bands)
		slot.layer.bands = {}

		return
	}

	if slot.has_layer do slot.layer.on = false
}

// A Set with more bands than the engine plays would lose some without a word.
count_set_bands :: proc(set: ^Sound_Set) -> int {
	total := 3

	for role in LAYER_ROLES {
		preset_name := set.slots[int(role)].name
		if preset_name == "" do continue
		preset, ok := find_preset(role, preset_name)
		if ok do total += len(preset.bands)
	}

	return total
}

apply_set :: proc(name: string) {
	set, ok := find_set(name)
	if !ok do return

	if count_set_bands(set) > MAX_PLAYED_BAND_COUNT {
		kit.show_toast(fmt.tprintf("%s has more bands than goui plays at once", name), .Error)
		return
	}

	config.sliders = set.sliders
	for role in LAYER_ROLES {
		apply_set_slot(role, set.slots[int(role)].name)
	}

	drop_band_choice()
	mark_playback_changed()
	if app.is_window_open(app.MAIN_WINDOW) do kit.show_toast(fmt.tprintf("Applied %s", name))
}

// A Set names its presets, so every layer with bands must be a saved preset with no edits.
list_set_save_blocker :: proc() -> string {
	for role in LAYER_ROLES {
		if is_layer_silent(role) do continue
		if is_saved_preset(role) && !is_layer_edited(role) do continue

		return LAYER_LABELS[int(role)]
	}

	return ""
}

save_set :: proc(name: string) {
	blocker := list_set_save_blocker()
	if blocker != "" {
		kit.show_toast(fmt.tprintf("Save %s as a preset first", blocker), .Error)
		return
	}

	set := Sound_Set{sliders = config.sliders}
	set.name = strings.clone(name)
	total_bands := 3
	for role in LAYER_ROLES {
		if is_layer_silent(role) do continue
		set.slots[int(role)] = {name = config.layers[int(role)].layer.name}
		total_bands += len(config.layers[int(role)].layer.bands)
	}

	if total_bands > MAX_PLAYED_BAND_COUNT {
		kit.show_toast(fmt.tprintf("%s has more bands than goui plays at once", name), .Error)
		return
	}

	existing, is_update := find_set(name)
	if is_update {
		existing^ = set
	} else {
		append(&sound_sets, set)
	}

	sort_sets()
	mark_storage_dirty()
	kit.show_toast(fmt.tprintf("%s %s", "Updated" if is_update else "Saved", name))
}

delete_set :: proc(name: string) {
	kept := make([dynamic]Sound_Set, 0, len(sound_sets))
	for &set in sound_sets {
		if set.name == name do continue
		append(&kept, set)
	}

	delete(sound_sets)
	sound_sets = kept
	if library.open_set_name == name do library.open_set_name = ""

	mark_storage_dirty()
}

library_page_role :: proc(page: string) -> Layer_Role {
	switch page {
	case "headphone":
		return .Headphone
	case "ear":
		return .Ear
	case "taste":
		return .Taste
	}

	return .Headphone
}

layer_color :: proc(role: Layer_Role) -> [4]f32 {
	switch role {
	case .Headphone:
		return kit.to_color(0x6fb7ff)
	case .Ear:
		return kit.to_color(0x8f7bff)
	case .Taste:
		return kit.to_color(0xb3ff9f)
	}

	return {1, 1, 1, 1}
}

request_library_action :: proc(action: Library_Action, role: Layer_Role, name: string) {
	library.action = action
	library.action_role = role
	library.action_name = name
}

take_library_action :: proc() {
	action := library.action
	library.action = .None

	switch action {
	case .Delete_Preset:
		delete_preset(library.action_role, library.action_name)
	case .Delete_Set:
		delete_set(library.action_name)
	case .None:
	}
}

build_library_tab :: proc() {
	take_library_action()

	if ui.col("library", {width = ui.fill(), gap = 12}) {
		build_library_pages()

		switch library.page {
		case "sets":
			build_sets_page()
		case:
			build_presets_page(library_page_role(library.page))
		}
	}
}

build_library_pages :: proc() {
	row := ui.box("library_pages_row", {width = ui.fill(), height = ui.points(LIBRARY_PAGES_HEIGHT_PT), padding = {0, 0, 0, 0}})
	if ui.scope(row) {
		page := library.page
		options: [4]kit.Option
		for id, index in LIBRARY_PAGE_IDS do options[index] = {id = id, label = LIBRARY_PAGE_LABELS[index]}

		signal := kit.segmented("library_pages", &page, options[:], size = .Small, width = ui.fill())
		signal.box.label = "Library page"
		if signal.is_changed {
			library.page = page
			mark_storage_dirty()
		}
	}
}

build_presets_page :: proc(role: Layer_Role) {
	if role == .Headphone {
		build_auto_target_picker()
		build_headphone_search()

		query := strings.trim_space(kit.to_input_text(&library.search_input))
		if query != "" {
			build_autoeq_results(query)
			return
		}
	}

	kit.divider()

	if ui.row("preset_header", {width = ui.fill(), height = ui.points(LIBRARY_PAGES_HEIGHT_PT), align = .Center, gap = 8, padding = {12, 0, 12, 0}}) {
		slot := &config.layers[int(role)]
		layer_name := "No sound yet"
		if slot.has_layer do layer_name = slot.layer.name

		kit.text(layer_name, width = ui.fill(), color = kit.with_opacity(kit.colors.base_content, 0.7))
		build_preset_save_button(role)
	}

	if ui.col(fmt.tprintf("preset_rows_%d", int(role)), {width = ui.fill(), gap = 4, padding = {12, 8, 12, 8}, bg = {1, 1, 1, 0.05}, corner_radius = 8}) {
		if len(presets.lists[int(role)]) == 0 do build_library_none("Nothing saved yet")

		for index in 0 ..< len(presets.lists[int(role)]) {
			build_preset_row(role, index)
		}
	}

	if role != .Headphone do return

	kit.divider()
	build_starter_rows()
}

STARTER_NAMES := [4]string{"Flat", "Warm", "Clear vocals", "Night listening"}

// The four simple sounds that come with goui, for a headphone AutoEQ does not list.
starter_bands :: proc(name: string) -> [dynamic]Band {
	bands := make([dynamic]Band, 0, 2)

	switch name {
	case "Warm":
		append(&bands, Band{on = true, type = .Low_Shelf, frequency_hz = 120, gain_db = 3, q = BUTTERWORTH_Q})
		append(&bands, Band{on = true, type = .High_Shelf, frequency_hz = 8000, gain_db = -2, q = BUTTERWORTH_Q})
	case "Clear vocals":
		append(&bands, Band{on = true, type = .Peak, frequency_hz = 2500, gain_db = 3, q = 1})
	case "Night listening":
		append(&bands, Band{on = true, type = .Low_Shelf, frequency_hz = 100, gain_db = -3, q = BUTTERWORTH_Q})
		append(&bands, Band{on = true, type = .High_Shelf, frequency_hz = 6000, gain_db = -3, q = BUTTERWORTH_Q})
	}

	return bands
}

BUTTERWORTH_Q :: 0.71

is_starter_playing :: proc(name: string) -> bool {
	slot := &config.layers[0]

	return slot.has_layer && slot.layer.on && slot.layer.source == LAYER_SOURCE_STARTER && slot.layer.name == name
}

apply_starter :: proc(name: string) {
	slot := &config.layers[0]
	slot.has_layer = true
	slot.layer.on = true
	slot.layer.source = LAYER_SOURCE_STARTER
	slot.layer.name = name
	slot.layer.is_edited = false
	slot.layer.auto = {}
	delete(slot.layer.bands)
	slot.layer.bands = starter_bands(name)

	drop_band_choice()
	mark_playback_changed()
}

build_starter_rows :: proc() {
	kit.text("Starter sounds", color = kit.with_opacity(kit.colors.base_content, 0.7), font_size = 11)

	if ui.col("starter_rows", {width = ui.fill(), gap = 4, padding = {12, 8, 12, 8}, bg = {1, 1, 1, 0.05}, corner_radius = 8}) {
		for name, index in STARTER_NAMES {
			id := fmt.tprintf("starter_%d", index)
			library.row_pick = ""

			if kit.list_row(id, &library.row_pick, name, is_label_hidden = true, style = {height = ui.points(LIBRARY_ROW_HEIGHT_PT)}) {
				is_picked := library.row_pick == id

				if is_starter_playing(name) {
					kit.icon_box("checkmark", 12, kit.colors.primary, {width = ui.points(16)})
				} else {
					ui.box("", {width = ui.points(16)})
				}
				kit.text(name, width = ui.fill())

				if is_picked do apply_starter(name)
			}
		}
	}
}

// The targets of the AutoEQ headphone that plays, so the same file can be tuned to another one.
build_auto_target_picker :: proc() {
	slot := &config.layers[0]
	if !slot.has_layer || !slot.layer.auto.has do return

	item := to_auto_eq_item(slot.layer.auto.name, slot.layer.auto.path)
	target_set, ok := find_target_set(&item)
	if !ok || len(target_set.labels) < 2 do return

	if ui.row("auto_target_row", {width = ui.fill(), height = ui.points(32), align = .Center, gap = 8, padding = {8, 2, 8, 2}}) {
		kit.text("Target", width = ui.points(48))
		selected := slot.layer.auto.target
		options := make([]kit.Option, len(target_set.labels), context.temp_allocator)
		for label, index in target_set.labels do options[index] = {id = label, label = label}

		picker := kit.select("auto_target", &selected, options[:], size = .Small, width = ui.fill())
		picker.box.label = "Target"
		if picker.is_changed {
			item_copy := item
			start_autoeq_fetch(&item_copy, selected)
		}
	}
}

build_preset_save_button :: proc(role: Layer_Role) {
	slot := &config.layers[int(role)]
	is_saved := is_saved_preset(role)
	is_disabled := !slot.has_layer || (is_saved && !is_layer_edited(role))
	label := "Save changes" if is_saved else "Save"

	save := kit.button(fmt.tprintf("save_preset_%d", int(role)), label, size = .Small, is_disabled = is_disabled)
	if save.is_activated {
		if is_saved {
			save_preset(role, slot.layer.name)
		} else {
			library.is_naming_preset = true
			library.naming_role = role
			kit.focus_input(&library.preset_input)
		}
	}

	if library.is_naming_preset && library.naming_role == role {
		if kit.popover("preset_name", &library.is_naming_preset, save.box, width = ui.points(220)) {
			if ui.col("preset_name_form", {width = ui.fill(), gap = 8}) {
				kit.text_field("preset_name_field", &library.preset_input, "Name", size = .Small)
				save_name := kit.button("preset_name_save", "Save", size = .Small)
				if library.preset_input.is_submitted || save_name.is_activated do save_named_preset(role)
			}
		}
	}
}

save_named_preset :: proc(role: Layer_Role) {
	name := strings.trim_space(kit.to_input_text(&library.preset_input))
	if name == "" {
		kit.show_toast("Give the preset a name first", .Error)
		return
	}

	if _, exists := find_preset(role, name); exists {
		kit.show_toast(fmt.tprintf("A preset named %s exists", name), .Error)
		return
	}

	save_preset(role, name)
	kit.set_input_text(&library.preset_input, "")
	library.is_naming_preset = false
}

build_preset_row :: proc(role: Layer_Role, index: int) {
	preset := &presets.lists[int(role)][index]
	id := fmt.tprintf("preset_%d_%d", int(role), index)

	library.row_pick = ""
	if kit.list_row(id, &library.row_pick, preset.name, is_label_hidden = true, style = {height = ui.points(LIBRARY_ROW_HEIGHT_PT)}) {
		is_picked := library.row_pick == id

		if is_preset_playing(role, preset.name) {
			kit.icon_box("checkmark", 12, kit.colors.primary, {width = ui.points(16)})
		} else {
			ui.box("", {width = ui.points(16)})
		}
		kit.text(preset.name, width = ui.fill())

		if is_picked do apply_preset(role, preset.name)
		build_row_menu(id, preset.name, .Delete_Preset, role, preset.name)
	}
}

build_sets_page :: proc() {
	kit.divider()

	if ui.row("set_header", {width = ui.fill(), height = ui.points(LIBRARY_PAGES_HEIGHT_PT), align = .Center, gap = 8, padding = {12, 0, 12, 0}}) {
		// The Set that plays now, as the preset pages name the layer's sound.
		playing := find_playing_set_name()
		if playing == "" do playing = "No Set plays now"
		kit.text(playing, width = ui.fill(), color = kit.with_opacity(kit.colors.base_content, 0.7))
		save := kit.button("save_set", "Save as Set", size = .Small)
		if save.is_activated {
			blocker := list_set_save_blocker()
			if blocker != "" {
				kit.show_toast(fmt.tprintf("Save %s as a preset first", blocker), .Error)
			} else {
				library.is_naming_set = true
				kit.focus_input(&library.set_input)
			}
		}

		if library.is_naming_set {
			if kit.popover("set_name", &library.is_naming_set, save.box, width = ui.points(220)) {
				if ui.col("set_name_form", {width = ui.fill(), gap = 8}) {
					kit.text_field("set_name_field", &library.set_input, "Name", size = .Small)
					save_name := kit.button("set_name_save", "Save", size = .Small)
					if library.set_input.is_submitted || save_name.is_activated do save_named_set()
				}
			}
		}
	}

	if len(sound_sets) == 0 do build_library_none("Nothing saved yet")

	if ui.col("set_rows", {width = ui.fill(), gap = 4, padding = {12, 8, 12, 8}, bg = {1, 1, 1, 0.05}, corner_radius = 8}) {
		for index in 0 ..< len(sound_sets) {
			build_set_row(index)
		}
	}
}

save_named_set :: proc() {
	name := strings.trim_space(kit.to_input_text(&library.set_input))
	if name == "" {
		kit.show_toast("Give the Set a name first", .Error)
		return
	}

	save_set(name)
	kit.set_input_text(&library.set_input, "")
	library.is_naming_set = false
}

build_set_row :: proc(index: int) {
	set := &sound_sets[index]
	id := fmt.tprintf("set_%d", index)
	is_open := library.open_set_name == set.name
	was_open := is_open

	library.row_pick = ""
	if kit.tree_row(id, &library.row_pick, set.name, 0, &is_open, is_label_hidden = true, style = {height = ui.points(LIBRARY_ROW_HEIGHT_PT)}) {
		kit.text(set.name, width = ui.fill())
		if is_set_playing(set) do kit.icon_box("checkmark", 12, kit.colors.primary, {width = ui.points(16)})

		if library.row_pick == id do apply_set(set.name)
		build_row_menu(id, set.name, .Delete_Set, .Headphone, set.name)
	}

	if is_open != was_open {
		library.open_set_name = set.name if is_open else ""
	}
	if !is_open do return

	for role in LAYER_ROLES {
		build_set_slot_row(role, set.slots[int(role)].name)
	}
}

// A Set's preset, under its name: the layer's colour where the chevron is, the preset in line with the Set's name.
build_set_slot_row :: proc(role: Layer_Role, preset_name: string) {
	_, has_preset := find_preset(role, preset_name)
	label := preset_name
	if preset_name == "" do label = EMPTY_LAYER_NAMES[int(role)]

	if ui.row(
		fmt.tprintf("set_slot_%d_%s", int(role), preset_name),
		{width = ui.fill(), height = ui.points(22), align = .Center, gap = 4, padding = {6, 0, 12, 0}},
	) {
		if ui.row("", {width = ui.points(14), justify = .Center}) {
			ui.box("", {width = ui.points(3), height = ui.points(12), corner_radius = 1.5, bg = LAYER_TINTS[int(role)]})
		}
		kit.text(label, width = ui.fill(), font_size = 12, color = kit.with_opacity(kit.colors.base_content, 0.6))
		if preset_name != "" && !has_preset do kit.badge("Missing", .Error, size = .Small)
	}
}

build_row_menu :: proc(id, row_name: string, action: Library_Action, role: Layer_Role, name: string) {
	menu_id := fmt.tprintf("%s_menu", id)
	more := kit.button(fmt.tprintf("%s_more", id), "", "ellipsis", variant = .Ghost, size = .Small)
	more.box.label = row_name

	if more.is_activated {
		library.row_menu = menu_id
		library.is_row_menu_open = true
	}

	if library.row_menu == menu_id {
		if kit.menu(menu_id, &library.is_row_menu_open, more.box, width = ui.points(150)) {
			if kit.menu_item("delete", "Delete", tone = .Error).is_activated do request_library_action(action, role, name)
		}
	}
}

build_library_none :: proc(text: string) {
	if ui.row("library_none", {width = ui.fill(), height = ui.points(34), align = .Center, padding = {0, 0, 0, 0}}) {
		kit.text(text, color = kit.with_opacity(kit.colors.base_content, 0.5))
	}
}

// The Listen Set row: the Set that plays, or a press to pick one, and the way to save the sound as a Set.
build_listen_set_row :: proc() {
	playing := find_playing_set_name()
	selected := playing

	if ui.row("listen_set", {width = ui.fill(), height = ui.points(34), align = .Center, gap = 8, padding = {2, 0, 2, 0}}) {
		options := make([dynamic]kit.Option, 0, context.temp_allocator)
		if playing == "" do append(&options, kit.Option{id = "", label = "No Set plays now"})
		for &set in sound_sets do append(&options, kit.Option{id = set.name, label = set.name})

		picker := kit.select("set_picker", &selected, options[:], size = .Small, width = ui.fill())
		picker.box.label = "Set"
		if picker.is_changed {
			if selected != "" do apply_set(selected)
		}

		save := kit.button("listen_save_set", "Save as Set", size = .Small)
		if save.is_activated {
			state.tab = "library"
			library.page = "sets"
			library.is_naming_set = true
			kit.focus_input(&library.set_input)
			mark_storage_dirty()
		}
	}
}
