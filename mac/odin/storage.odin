// The panel's state, kept in the files the Swift app writes, so the sound carries across.
package main

import "core:encoding/json"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"
import "engine"

STORAGE_FILE_NAME :: "storage.json"
CONFIG_FILE_NAME :: "config.json"
STORAGE_SAVE_INTERVAL :: 250 * time.Millisecond

STORED_BAND_TYPE_KEYS := [8]string{"PK", "LSC", "HSC", "LP", "HP", "BP", "NO", "AP"}
LAYER_KEYS := [3]string{"headphone", "ear", "taste"}
PRESET_KEYS := [3]string{"headphonePresets", "earPresets", "tastePresets"}

Stored_Band :: struct {
	on:           bool   `json:"on"`,
	type:         string `json:"type"`,
	frequency_hz: f64    `json:"frequencyHz"`,
	gain_db:      f64    `json:"gainDb"`,
	q:            f64    `json:"q"`,
	channel:      string `json:"channel"`,
}

Stored_Origin :: struct {
	name:   string `json:"name"`,
	path:   string `json:"path"`,
	target: string `json:"target"`,
}

Stored_Layer :: struct {
	on:        bool          `json:"on"`,
	source:    string        `json:"source"`,
	name:      string        `json:"name"`,
	is_edited: bool          `json:"isEdited"`,
	bands:     []Stored_Band `json:"bands"`,
	auto_eq:   Stored_Origin `json:"autoEq"`,
}

Stored_Sliders :: struct {
	bass_db:   f32 `json:"bassDb"`,
	vocals_db: f32 `json:"vocalsDb"`,
	treble_db: f32 `json:"trebleDb"`,
}

Stored_Config :: struct {
	enabled:     bool                     `json:"enabled"`,
	preamp_db:   f32                      `json:"preampDb"`,
	auto_preamp: bool                     `json:"autoPreamp"`,
	sliders:     Stored_Sliders           `json:"sliders"`,
	layers:      map[string]Stored_Layer  `json:"layers"`,
}

Stored_Preset :: struct {
	bands: []Stored_Band `json:"bands"`,
}

Stored_Sound :: struct {
	enabled:   bool          `json:"enabled"`,
	preamp_db: f32           `json:"preampDb"`,
	bands:     []Stored_Band `json:"bands"`,
}

Stored_Config_File :: struct {
	is_on: bool         `json:"isOn"`,
	sound: Stored_Sound `json:"sound"`,
}

Stored_Set :: struct {
	headphone: json.Value     `json:"headphone"`,
	ear:       json.Value     `json:"ear"`,
	taste:     json.Value     `json:"taste"`,
	sliders:   Stored_Sliders `json:"sliders"`,
}

storage_is_dirty: bool
sound_file_is_dirty: bool
last_save_tick: time.Tick

mark_storage_dirty :: proc() {
	storage_is_dirty = true
}

mark_sound_file_dirty :: proc() {
	sound_file_is_dirty = true
}

// GOUI_SUPPORT_FOLDER runs goui on another settings folder, so a test never writes the person's sound.
support_folder :: proc() -> string {
	override := os.get_env_alloc("GOUI_SUPPORT_FOLDER", context.temp_allocator)
	if override != "" do return override

	home := os.get_env_alloc("HOME", context.temp_allocator)
	if home == "" do return ""

	return strings.concatenate({home, "/Library/Application Support/goui"}, context.temp_allocator)
}

support_file_path :: proc(name: string) -> string {
	folder := support_folder()
	if folder == "" do return ""

	return strings.concatenate({folder, "/", name}, context.temp_allocator)
}

// Reads storage.json into the panel's state. A missing or broken file leaves the defaults.
load_storage :: proc() {
	library.page = "sets"

	path := support_file_path(STORAGE_FILE_NAME)
	root, parsed, ok := read_json_object(path, context.allocator)
	if ok {
		defer json.destroy_value(parsed)

		if !load_stored_config(root) do load_sound_fallback()
		load_stored_presets(root)
		load_stored_sets(root)

		// The parsed file is freed below, so state holds a literal, never a slice of it.
		switch read_string(root, "tab", "listen") {
		case "tune":
			state.tab = "tune"
		case "library":
			state.tab = "library"
		case:
			state.tab = "listen"
		}
		state.is_wide = read_string(root, "view", "narrow") == "wide"
		if is_matched, found := root["isLevelMatched"].(json.Boolean); found do state.is_level_matched = bool(is_matched)

		// The parsed file is freed when this block ends, so every key is read here.
		page := read_string(root, "libraryRole", "sets")
		for id in LIBRARY_PAGE_IDS {
			if id == page do library.page = id
		}
	}

	state.is_power_on = read_saved_power()
	last_save_tick = time.tick_now()
}

load_stored_config :: proc(root: json.Object) -> bool {
	stored: Stored_Config
	if !read_object_into(root, "config", &stored) do return false

	loaded := new_config()
	loaded.preamp_db = f32(clamp(stored.preamp_db, engine.PREAMP_MIN_DB, engine.PREAMP_MAX_DB))
	loaded.auto_preamp = stored.auto_preamp
	loaded.sliders = to_sliders(stored.sliders)
	loaded.layers = {}

	for key, role_index in LAYER_KEYS {
		layer, has_layer := stored.layers[key]
		if !has_layer do continue

		name := layer.name
		if name == "" do name = EMPTY_LAYER_NAMES[role_index]
		source := layer.source
		if source == "" do source = "Sound"

		loaded.layers[role_index] = {
			has_layer = true,
			layer = {
				on = layer.on,
				source = strings.clone(source),
				name = strings.clone(name),
				is_edited = layer.is_edited,
				bands = to_bands(layer.bands),
				auto = {
					has = layer.auto_eq.name != "",
					name = strings.clone(layer.auto_eq.name),
					path = strings.clone(layer.auto_eq.path),
					target = strings.clone(layer.auto_eq.target),
				},
			},
		}
	}

	if !loaded.layers[0].has_layer do loaded.layers[0] = new_config().layers[0]
	config = loaded

	return true
}

// A sound file without the panel's storage: the played sound becomes the headphone layer.
load_sound_fallback :: proc() {
	path := support_file_path(CONFIG_FILE_NAME)
	root, parsed, ok := read_json_object(path, context.allocator)
	if !ok do return
	defer json.destroy_value(parsed)

	stored: Stored_Config_File
	if !read_object_into(root, "sound", &stored.sound) do return

	config.layers[0] = {
		has_layer = true,
		layer = {
			on = true,
			source = "Sound",
			name = "Saved sound",
			bands = to_bands(stored.sound.bands),
		},
	}
	config.preamp_db = stored.sound.preamp_db
	config.auto_preamp = false
}

load_stored_presets :: proc(root: json.Object) {
	for key, role_index in PRESET_KEYS {
		entries: map[string]Stored_Preset
		if !read_object_into(root, key, &entries) do continue

		names := make([dynamic]string, 0, len(entries), context.temp_allocator)
		for name in entries do append(&names, name)
		slice.sort(names[:])

		list := &presets.lists[role_index]
		for name in names {
			append(list, Preset{name = strings.clone(name), bands = to_bands(entries[name].bands)})
		}
	}
}

load_stored_sets :: proc(root: json.Object) {
	entries: map[string]Stored_Set
	if !read_object_into(root, "sets", &entries) do return

	for name, stored in entries {
		set := Sound_Set{name = strings.clone(name), sliders = to_sliders(stored.sliders)}
		values := [3]json.Value{stored.headphone, stored.ear, stored.taste}
		for value, role_index in values {
			text, is_text := value.(json.String)
			if is_text do set.slots[role_index].name = strings.clone(string(text))
		}
		append(&sound_sets, set)
	}

	sort_sets()
}

read_saved_power :: proc() -> bool {
	path := support_file_path(CONFIG_FILE_NAME)
	root, parsed, ok := read_json_object(path, context.allocator)
	if !ok do return true
	defer json.destroy_value(parsed)

	is_on, found := root["isOn"].(json.Boolean)

	return bool(is_on) if found else true
}

read_json_object :: proc(path: string, allocator: mem.Allocator) -> (root: json.Object, parsed: json.Value, ok: bool) {
	data, read_err := os.read_entire_file_from_path(path, context.temp_allocator)
	if read_err != nil do return {}, {}, false

	value, parse_err := json.parse(data, allocator = allocator)
	if parse_err != .None do return {}, value, false

	object, is_object := value.(json.Object)
	if !is_object do return {}, value, false

	return object, value, true
}

read_object_into :: proc(root: json.Object, key: string, out: ^$T) -> bool {
	value, found := root[key]
	if !found do return false

	data, marshal_err := json.marshal(value, allocator = context.temp_allocator)
	if marshal_err != nil do return false

	return json.unmarshal(data, out) == nil
}

read_string :: proc(root: json.Object, key, fallback: string) -> string {
	value, found := root[key]
	if !found do return fallback

	text, is_text := value.(json.String)
	if !is_text do return fallback

	return string(text)
}

to_band_type :: proc(key: string) -> (kind: engine.Band_Type, ok: bool) {
	switch key {
	case "PK":
		return .Peak, true
	case "LSC", "LSF":
		return .Low_Shelf, true
	case "HSC", "HSF":
		return .High_Shelf, true
	case "LP":
		return .Low_Pass, true
	case "HP":
		return .High_Pass, true
	case "BP":
		return .Band_Pass, true
	case "NO":
		return .Notch, true
	case "AP":
		return .All_Pass, true
	}

	return .Peak, false
}

to_bands :: proc(stored: []Stored_Band) -> [dynamic]Band {
	bands := make([dynamic]Band, 0, len(stored))

	for entry in stored {
		kind, ok := to_band_type(entry.type)
		if !ok do kind = .Peak

		frequency_hz := entry.frequency_hz
		if frequency_hz <= 0 do frequency_hz = 1000
		q := entry.q
		if q <= 0 do q = 1

		append(
			&bands,
			Band{
				on = entry.on,
				type = kind,
				frequency_hz = clamp(frequency_hz, BAND_FREQUENCY_MIN_HZ, BAND_FREQUENCY_MAX_HZ),
				gain_db = clamp(entry.gain_db, BAND_GAIN_MIN_DB, BAND_GAIN_MAX_DB),
				q = clamp(q, BAND_Q_MIN, BAND_Q_MAX),
				channel = .Left if entry.channel == "L" else .Right if entry.channel == "R" else .Both,
			},
		)
	}

	return bands
}

to_sliders :: proc(stored: Stored_Sliders) -> Sliders {
	return {
		bass_db = clamp(stored.bass_db, f32(SLIDER_MIN_DB), f32(SLIDER_MAX_DB)),
		vocals_db = clamp(stored.vocals_db, f32(SLIDER_MIN_DB), f32(SLIDER_MAX_DB)),
		treble_db = clamp(stored.treble_db, f32(SLIDER_MIN_DB), f32(SLIDER_MAX_DB)),
	}
}

save_pending_state :: proc() {
	if !storage_is_dirty && !sound_file_is_dirty do return
	if time.tick_since(last_save_tick) < STORAGE_SAVE_INTERVAL do return
	last_save_tick = time.tick_now()

	if storage_is_dirty {
		storage_is_dirty = false
		write_storage()
	}
	if sound_file_is_dirty {
		sound_file_is_dirty = false
		write_sound_file()
	}
}

write_storage :: proc() {
	path := support_file_path(STORAGE_FILE_NAME)
	if path == "" do return

	// The file is small, and the frame's scratch allocator frees its values at the next frame.
	kept_allocator := context.allocator
	context.allocator = context.temp_allocator
	defer context.allocator = kept_allocator

	root := read_root_for_write(path)

	root["config"] = to_config_value()
	root["tab"] = json.String(state.tab)
	root["libraryRole"] = json.String(library.page)
	root["view"] = json.String("wide" if state.is_wide else "narrow")
	root["isLevelMatched"] = json.Boolean(state.is_level_matched)
	root["sets"] = to_sets_value()
	for key, role_index in PRESET_KEYS do root[key] = to_presets_value(Layer_Role(role_index))

	write_json_object(path, root)
}

// A file the app cannot read is copied aside, so the first save does not lose it.
read_root_for_write :: proc(path: string) -> json.Object {
	root, _, ok := read_json_object(path, context.temp_allocator)
	if ok do return root
	if os.exists(path) do _ = os.rename(path, strings.concatenate({path, ".bad"}, context.temp_allocator))

	return {}
}

write_sound_file :: proc() {
	path := support_file_path(CONFIG_FILE_NAME)
	if path == "" do return

	kept_allocator := context.allocator
	context.allocator = context.temp_allocator
	defer context.allocator = kept_allocator

	sound := to_played_sound(&config, state.is_power_on, false, state.is_level_matched)

	object := json.Object{}
	object["isOn"] = json.Boolean(state.is_power_on)

	sound_object := json.Object{}
	sound_object["enabled"] = json.Boolean(sound.enabled)
	sound_object["preampDb"] = json.Float(sound.preamp_db)
	sound_object["bands"] = to_engine_bands_value(sound.bands[:])
	object["sound"] = sound_object

	write_json_object(path, object)
}

write_json_object :: proc(path: string, root: json.Object) {
	data, marshal_err := json.marshal(root)
	if marshal_err != nil do return

	folder := filepath.dir(path)
	if !os.exists(folder) do os.make_directory(folder)

	temp_path := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if os.write_entire_file(temp_path, data) != nil do return

	_ = os.rename(temp_path, path)
}

to_config_value :: proc() -> json.Value {
	object := json.Object{}
	object["enabled"] = json.Boolean(true)
	object["preampDb"] = json.Float(f64(config.preamp_db))
	object["autoPreamp"] = json.Boolean(config.auto_preamp)

	sliders := json.Object{}
	sliders["bassDb"] = json.Float(f64(config.sliders.bass_db))
	sliders["vocalsDb"] = json.Float(f64(config.sliders.vocals_db))
	sliders["trebleDb"] = json.Float(f64(config.sliders.treble_db))
	object["sliders"] = sliders

	layers := json.Object{}
	for key, role_index in LAYER_KEYS {
		slot := &config.layers[role_index]
		if !slot.has_layer do continue
		layers[key] = to_layer_value(&slot.layer)
	}
	object["layers"] = layers

	return object
}

to_layer_value :: proc(layer: ^Layer) -> json.Value {
	object := json.Object{}
	object["on"] = json.Boolean(layer.on)
	object["source"] = json.String(layer.source)
	object["name"] = json.String(layer.name)
	object["isEdited"] = json.Boolean(layer.is_edited)
	object["bands"] = to_bands_value(layer.bands[:])
	if layer.auto.has {
		origin := json.Object{}
		origin["name"] = json.String(layer.auto.name)
		origin["path"] = json.String(layer.auto.path)
		origin["target"] = json.String(layer.auto.target)
		object["autoEq"] = origin
	}

	return object
}

to_bands_value :: proc(bands: []Band) -> json.Array {
	values := make(json.Array, len(bands))
	for band, index in bands {
		engine_band := to_config_band(band)
		values[index] = make_band_value(engine_band.on, engine_band.type, engine_band.frequency_hz, engine_band.gain_db, engine_band.q, engine_band.channel)
	}

	return values
}

to_engine_bands_value :: proc(bands: []engine.Band) -> json.Array {
	values := make(json.Array, len(bands))
	for band, index in bands {
		values[index] = make_band_value(band.on, band.type, band.frequency_hz, band.gain_db, band.q, band.channel)
	}

	return values
}

make_band_value :: proc(on: bool, kind: engine.Band_Type, frequency_hz, gain_db, q: f64, channel: engine.Band_Channel) -> json.Value {
	object := json.Object{}
	object["on"] = json.Boolean(on)
	object["type"] = json.String(STORED_BAND_TYPE_KEYS[int(kind)])
	object["frequencyHz"] = json.Float(frequency_hz)
	object["gainDb"] = json.Float(gain_db)
	object["q"] = json.Float(q)
	if channel != .Both do object["channel"] = json.String("L" if channel == .Left else "R")

	return object
}

to_presets_value :: proc(role: Layer_Role) -> json.Value {
	object := json.Object{}
	for &preset in presets.lists[int(role)] {
		preset_object := json.Object{}
		preset_object["bands"] = to_bands_value(preset.bands[:])
		object[preset.name] = preset_object
	}

	return object
}

to_sets_value :: proc() -> json.Value {
	object := json.Object{}
	for &set in sound_sets {
		set_object := json.Object{}

		sliders := json.Object{}
		sliders["bassDb"] = json.Float(f64(set.sliders.bass_db))
		sliders["vocalsDb"] = json.Float(f64(set.sliders.vocals_db))
		sliders["trebleDb"] = json.Float(f64(set.sliders.treble_db))
		set_object["sliders"] = sliders

		for key, role_index in LAYER_KEYS {
			name := set.slots[role_index].name
			if name == "" do set_object[key] = json.Null(nil)
			else do set_object[key] = json.String(name)
		}

		object[set.name] = set_object
	}

	return object
}
