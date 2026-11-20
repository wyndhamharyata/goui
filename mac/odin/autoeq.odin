// The AutoEQ list and the headphone search: one measurement at a time, over GitHub.
package main

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "engine"
import "thor/kit"
import "thor/ui"

AUTOEQ_INDEX_FILE_NAME :: "autoeq-index.json"
AUTOEQ_BASE_URL :: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/"
AUTOEQ_MAX_RESULTS :: 20
AUTOEQ_FORMS := [3]string{"over-ear", "in-ear", "earbud"}
AUTOEQ_FORM_LABELS := [3]string{"Over-ear", "In-ear", "Earbud"}

AutoEq_Item :: struct {
	name:        string,
	// The index holds this path percent-encoded, as the download URL needs it.
	path:        string,
	search_name: string,
	source:      string,
	form:        string,
	form_key:    string,
	rig:         string,
	is_pick:     bool,
}

AutoEq_Fetch :: struct {
	process:     os.Process,
	is_running:  bool,
	item_name:   string,
	item_path:   string,
	target:      string,
	output_path: string,
}

autoeq_items: [dynamic]AutoEq_Item
autoeq_fetch: AutoEq_Fetch

// The index is a Markdown list. A line reads "- [Name](./source/folder/Name) by source".
load_autoeq_index :: proc() {
	path := support_file_path(AUTOEQ_INDEX_FILE_NAME)
	data, read_err := os.read_entire_file_from_path(path, context.allocator)
	if read_err != nil {
		// A first run has no list, so the app fetches AutoEQ's own INDEX.md once and keeps it.
		data = fetch_autoeq_index()
		if len(data) == 0 do return
		// The Swift app reads this file as JSON, so a fetched list is stored as a JSON string.
		stored, marshal_err := json.marshal(json.String(string(data)), allocator = context.temp_allocator)
		if marshal_err == nil do _ = os.write_entire_file(path, stored)
	}

	text := string(data)
	// The Swift app writes the index as one JSON string, so the list is decoded first.
	parsed, parse_err := json.parse(data)
	if parse_err == .None {
		if stored, is_text := parsed.(json.String); is_text do text = string(stored)
	}

	parse_autoeq_index(text)
	json.destroy_value(parsed)
	delete(data)
}

parse_autoeq_index :: proc(text: string) {
	lines := strings.split_lines(text, context.temp_allocator)
	counts := make(map[string]int, context.temp_allocator)
	seen := make(map[string]bool, context.temp_allocator)

	for line in lines {
		if !strings.has_prefix(line, "- [") do continue

		name_end := strings.index(line, "](./")
		path_end := strings.last_index(line, ") by ")
		if name_end <= 0 || path_end <= name_end do continue

		name := line[3:name_end]
		encoded_path := line[name_end + 4:path_end]
		decoded_path := percent_decode(encoded_path)

		item := AutoEq_Item {
			name        = strings.clone(name),
			path        = strings.clone(encoded_path),
			search_name = strings.to_lower(name),
		}

		segments := strings.split(decoded_path, "/", context.temp_allocator)
		if len(segments) > 0 do item.source = strings.clone(segments[0])
		folder: string
		if len(segments) > 1 do folder = segments[1]

		for form, index in AUTOEQ_FORMS {
			if !strings.has_suffix(folder, form) do continue

			item.form = AUTOEQ_FORM_LABELS[index]
			item.form_key = form
			rig := folder[:len(folder) - len(form)]
			item.rig = strings.clone(strings.trim_space(rig))
			break
		}

		append(&autoeq_items, item)
		counts[item.name] += 1
	}

	// The first measurement of a name is the one AutoEQ recommends, when the name has more than one.
	for &item in autoeq_items {
		is_pick := counts[item.name] > 1 && !seen[item.name]
		item.is_pick = is_pick
		seen[item.name] = true
	}
}

fetch_autoeq_index :: proc() -> []byte {
	state, stdout, stderr, exec_err := os.process_exec(
		{command = []string{"/usr/bin/curl", "-fsSL", "--max-time", "30", "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/INDEX.md"}},
		context.allocator,
	)
	delete(stderr)

	if exec_err != nil || state.exit_code != 0 {
		delete(stdout)
		return nil
	}

	return stdout
}

// "%20" reads as a space. A "%" that does not start a pair stays as it is.
percent_decode :: proc(text: string) -> string {
	if !strings.contains(text, "%") do return text

	builder := strings.builder_make()
	for index := 0; index < len(text); index += 1 {
		if text[index] != '%' || index + 2 >= len(text) {
			strings.write_byte(&builder, text[index])
			continue
		}

		high, high_ok := hex_value(text[index + 1])
		low, low_ok := hex_value(text[index + 2])
		if !high_ok || !low_ok {
			strings.write_byte(&builder, text[index])
			continue
		}

		strings.write_byte(&builder, high * 16 + low)
		index += 2
	}

	return strings.to_string(builder)
}

hex_value :: proc(letter: byte) -> (value: byte, ok: bool) {
	switch letter {
	case '0' ..= '9':
		return letter - '0', true
	case 'a' ..= 'f':
		return letter - 'a' + 10, true
	case 'A' ..= 'F':
		return letter - 'A' + 10, true
	}

	return 0, false
}

// Keeps the letters and digits and encodes the rest, as the download URL needs.
percent_encode :: proc(text: string, allocator := context.temp_allocator) -> string {
	builder := strings.builder_make(allocator)
	digits := "0123456789ABCDEF"

	for letter in transmute([]byte) text {
		is_plain := (letter >= 'a' && letter <= 'z') || (letter >= 'A' && letter <= 'Z') || (letter >= '0' && letter <= '9')
		if is_plain || letter == '-' || letter == '_' || letter == '.' || letter == '~' {
			strings.write_byte(&builder, letter)
			continue
		}

		strings.write_byte(&builder, '%')
		strings.write_byte(&builder, digits[letter >> 4])
		strings.write_byte(&builder, digits[letter & 0xf])
	}

	return strings.to_string(builder)
}

// has_target adds the measurement's first target. The results leave it to the target picker.
to_measurement_text :: proc(item: ^AutoEq_Item, has_target := true) -> string {
	parts := make([dynamic]string, 0, 5, context.temp_allocator)
	if item.source != "" do append(&parts, item.source)
	if item.form != "" do append(&parts, item.form)
	if item.rig != "" do append(&parts, item.rig)

	if target_set, ok := find_target_set(item); ok && has_target && len(target_set.labels) > 0 do append(&parts, target_set.labels[0])

	return strings.join(parts[:], " · ", context.temp_allocator)
}

// Start the download of one measurement. The frame loop polls it, so the panel keeps drawing.
start_autoeq_fetch :: proc(item: ^AutoEq_Item, target: string) {
	if autoeq_fetch.is_running {
		kit.show_toast("Still loading the last headphone", .Error)
		return
	}

	output_path := support_file_path("headphone-download.txt")
	file_name := fmt.tprintf("%s ParametricEQ.txt", item.name)
	url := strings.concatenate({AUTOEQ_BASE_URL, item.path, "/", percent_encode(file_name)}, context.allocator)

	desc := os.Process_Desc {
		command = []string{"/usr/bin/curl", "-fsSL", "--max-time", "20", "-o", output_path, url},
	}
	process, start_err := os.process_start(desc)
	if start_err != nil {
		kit.show_toast(fmt.tprintf("Could not load %s", item.name), .Error)
		return
	}

	autoeq_fetch = {
		process     = process,
		is_running  = true,
		item_name   = item.name,
		item_path   = item.path,
		target      = target,
		output_path = strings.clone(output_path),
	}
	kit.show_toast(fmt.tprintf("Loading %s", item.name))
}

// Runs each frame while a download is out. A finished download becomes the headphone layer.
tick_autoeq_fetch :: proc() {
	if !autoeq_fetch.is_running do return

	state, wait_err := os.process_wait(autoeq_fetch.process, 0)
	// A process that still runs answers with a timeout, not a finished state.
	if wait_err == .Timeout {
		ui.request_frame_after(100 * time.Millisecond)
		return
	}
	if wait_err != nil {
		finish_autoeq_fetch(false)
		return
	}
	if !state.exited {
		ui.request_frame_after(100 * time.Millisecond)
		return
	}

	finish_autoeq_fetch(state.exit_code == 0)
}

finish_autoeq_fetch :: proc(is_downloaded: bool) {
	name := autoeq_fetch.item_name
	is_loaded := false

	if is_downloaded {
		data, read_err := os.read_entire_file_from_path(autoeq_fetch.output_path, context.temp_allocator)
		if read_err == nil {
			bands, preamp_db, ok := parse_autoeq_text(string(data))
			if ok {
				apply_autoeq_headphone(name, autoeq_fetch.item_path, autoeq_fetch.target, bands, preamp_db)
				is_loaded = true
			}
		}
	}

	if !is_loaded do kit.show_toast(fmt.tprintf("Could not load %s", name), .Error)

	os.remove(autoeq_fetch.output_path)
	delete(autoeq_fetch.output_path)
	autoeq_fetch = {}
}

// The file is tuned to AutoEQ's own target. Another target adds the fitted bands to it.
apply_autoeq_headphone :: proc(
	name: string,
	path: string,
	target: string,
	bands: [dynamic]Band,
	preamp_db: f32,
) {
	item := to_auto_eq_item(name, path)
	chosen := target
	all_bands := bands

	target_set, has_target_set := find_target_set(&item)
	if has_target_set && len(target_set.labels) > 0 {
		if chosen == "" do chosen = target_set.labels[0]

		is_known := false
		for label in target_set.labels {
			if label == chosen do is_known = true
		}
		if !is_known do chosen = target_set.labels[0]

		if chosen != target_set.labels[0] {
			from, has_from := find_target_curve(target_set.labels[0])
			to, has_to := find_target_curve(chosen)
			if has_from && has_to {
				fitted := fit_target_change(from, to)
				for band in fitted {
					if len(all_bands) >= MAX_PLAYED_BAND_COUNT - 3 do break
					append(&all_bands, band)
				}
				delete(fitted)
			}
		}
	}

	slot := &config.layers[0]
	slot.has_layer = true
	slot.layer.on = true
	slot.layer.source = "AutoEQ"
	slot.layer.name = name
	slot.layer.is_edited = false
	delete(slot.layer.bands)
	slot.layer.bands = all_bands
	slot.layer.auto = {has = true, name = name, path = path, target = chosen}

	config.preamp_db = preamp_db
	drop_band_choice()
	mark_playback_changed()
}

// Builds an index entry from a stored name and path, so a restored headphone finds its targets.
to_auto_eq_item :: proc(name, encoded_path: string) -> AutoEq_Item {
	decoded_path := percent_decode(encoded_path)
	item := AutoEq_Item{name = name, path = encoded_path}
	segments := strings.split(decoded_path, "/", context.temp_allocator)
	if len(segments) > 0 do item.source = segments[0]
	folder: string
	if len(segments) > 1 do folder = segments[1]

	for form, index in AUTOEQ_FORMS {
		if !strings.has_suffix(folder, form) do continue
		item.form = AUTOEQ_FORM_LABELS[index]
		item.form_key = form
		item.rig = strings.trim_space(folder[:len(folder) - len(form)])
		break
	}

	return item
}

// An AutoEQ file reads "Preamp: -6.5 dB" and "Filter 1: ON PK Fc 105 Hz Gain 6.5 dB Q 0.70".
parse_autoeq_text :: proc(text: string) -> (bands: [dynamic]Band, preamp_db: f32, ok: bool) {
	bands = make([dynamic]Band, 0, 12)
	has_band := false

	for line in strings.split_lines(text, context.temp_allocator) {
		words := strings.split(line, " ", context.temp_allocator)
		trimmed := make([dynamic]string, 0, len(words), context.temp_allocator)
		for word in words {
			if word != "" do append(&trimmed, word)
		}
		if len(trimmed) == 0 do continue

		if trimmed[0] == "Preamp:" && len(trimmed) >= 2 {
			if value, parse_ok := strconv.parse_f64(trimmed[1]); parse_ok do preamp_db = f32(clamp(value, -24, 12))
			continue
		}

		if trimmed[0] != "Filter" || len(trimmed) < 4 do continue

		kind, kind_ok := autoeq_band_type(trimmed[3])
		frequency := word_after(trimmed[:], "Fc")
		if !kind_ok || frequency <= 0 do continue
		if len(bands) >= MAX_PLAYED_BAND_COUNT - 3 do continue

		gain := word_after(trimmed[:], "Gain")
		q := word_after(trimmed[:], "Q")
		if q <= 0 do q = 0.71

		append(
			&bands,
			Band {
				on = strings.to_upper(trimmed[2]) == "ON",
				type = kind,
				frequency_hz = clamp(frequency, BAND_FREQUENCY_MIN_HZ, BAND_FREQUENCY_MAX_HZ),
				gain_db = clamp(gain, BAND_GAIN_MIN_DB, BAND_GAIN_MAX_DB),
				q = clamp(q, BAND_Q_MIN, BAND_Q_MAX),
			},
		)
		has_band = true
	}

	return bands, preamp_db, has_band
}

word_after :: proc(words: []string, name: string) -> f64 {
	for word, index in words {
		if !strings.equal_fold(word, name) || index + 1 >= len(words) do continue
		value, ok := strconv.parse_f64(words[index + 1])
		if ok do return value
	}

	return 0
}

autoeq_band_type :: proc(word: string) -> (kind: engine.Band_Type, ok: bool) {
	switch strings.to_upper(word) {
	case "PK", "PEAK", "PEAKING":
		return .Peak, true
	case "LSC", "LSF", "LOWSHELF":
		return .Low_Shelf, true
	case "HSC", "HSF", "HIGHSHELF":
		return .High_Shelf, true
	case "LP", "LOWPASS":
		return .Low_Pass, true
	case "HP", "HIGHPASS":
		return .High_Pass, true
	case "BP", "BANDPASS":
		return .Band_Pass, true
	case "NO", "NOTCH":
		return .Notch, true
	case "AP", "ALLPASS":
		return .All_Pass, true
	}

	return .Peak, false
}

// The measurements whose name holds every word of the query, in the index's order.
find_autoeq_matches :: proc(query: string, limit := AUTOEQ_MAX_RESULTS) -> []int {
	matches := make([dynamic]int, 0, limit, context.temp_allocator)
	lower_query := strings.to_lower(query, context.temp_allocator)
	words := strings.split(lower_query, " ", context.temp_allocator)

	for &item, index in autoeq_items {
		has_every_word := true
		for word in words {
			if word == "" do continue
			if !strings.contains(item.search_name, word) {
				has_every_word = false
				break
			}
		}

		if has_every_word do append(&matches, index)
		if len(matches) >= limit do break
	}

	return matches[:]
}

// One tree row per headphone, which plays AutoEQ's pick. Its chevron opens the other measurements.
build_autoeq_results :: proc(query: string) {
	matches := find_autoeq_matches(query)
	if len(matches) == 0 {
		build_library_none("No headphone matches")
		return
	}

	// The first headphone opens until another is opened, so its measurements show at once.
	is_open_listed := false
	for index in matches {
		if autoeq_items[index].name == library.open_autoeq_name do is_open_listed = true
	}
	if !is_open_listed do library.open_autoeq_name = autoeq_items[matches[0]].name

	if ui.col("autoeq_rows", {width = ui.fill(), gap = 2, padding = {4, 6, 4, 6}, bg = {1, 1, 1, 0.05}, corner_radius = 8}) {
		start := 0
		for start < len(matches) {
			end := start + 1
			for end < len(matches) && autoeq_items[matches[end]].name == autoeq_items[matches[start]].name do end += 1

			build_autoeq_headphone(matches[start:end])
			start = end
		}
	}
}

build_autoeq_headphone :: proc(indexes: []int) {
	first := &autoeq_items[indexes[0]]
	pick := first
	for index in indexes {
		if autoeq_items[index].is_pick do pick = &autoeq_items[index]
	}

	id := fmt.tprintf("autoeq_head_%d", indexes[0])
	is_open := library.open_autoeq_name == first.name
	was_open := is_open
	has_choice := len(indexes) > 1
	muted := kit.with_opacity(kit.colors.base_content, 0.55)

	library.row_pick = ""
	expanded: ^bool = &is_open if has_choice else nil
	if kit.tree_row(id, &library.row_pick, first.name, 0, expanded, is_label_hidden = true) {
		kit.text(first.name, width = ui.fill(), weight = .Medium)
		count_text := fmt.tprintf("%d", len(indexes)) if has_choice else to_measurement_text(first, false)
		kit.text(count_text, muted, font_size = 12, width = {})

		if library.row_pick == id do start_autoeq_fetch(pick, "")
	}

	if is_open != was_open do library.open_autoeq_name = first.name if is_open else ""
	if !is_open || !has_choice do return

	for index in indexes {
		item := &autoeq_items[index]
		row_id := fmt.tprintf("autoeq_%d", index)
		library.row_pick = ""

		if kit.tree_leaf(row_id, &library.row_pick, to_measurement_text(item, false), 1, is_label_hidden = true) {
			kit.text(to_measurement_text(item, false), muted, font_size = 12, width = ui.fill())
			if item.is_pick do kit.badge("AutoEQ's pick", size = .Small)

			if library.row_pick == row_id do start_autoeq_fetch(item, "")
		}
	}
}

build_headphone_search :: proc() {
	if ui.row("headphone_search_row", {width = ui.fill(), height = ui.points(36), align = .Center, padding = {8, 2, 8, 2}}) {
		kit.text_field("headphone_search", &library.search_input, "Find headphone", "magnifyingglass", size = .Small)
	}
}
