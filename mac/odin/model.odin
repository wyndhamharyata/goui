// The sound the panel edits: three layers of bands, the three sliders and the preamp.
package main

import "engine"

Layer_Role :: enum int {
	Headphone = 0,
	Ear       = 1,
	Taste     = 2,
}

LAYER_ROLES := [3]Layer_Role{.Headphone, .Ear, .Taste}
LAYER_LABELS := [3]string{"Headphone", "My ear", "Taste"}
EMPTY_LAYER_NAMES := [3]string{"Flat", "No ear tuning", "No taste"}
// Each layer's own colour, as --layer-headphone and its kin hold in src/base.css.
LAYER_TINTS := [3][4]f32{
	{0x9f / 255.0, 0xb0 / 255.0, 0xff / 255.0, 1.0},
	{0xff / 255.0, 0xd1 / 255.0, 0x66 / 255.0, 1.0},
	{0xff / 255.0, 0x8f / 255.0, 0xb1 / 255.0, 1.0},
}

BAND_TYPES := [8]engine.Band_Type{.Peak, .Low_Shelf, .High_Shelf, .Low_Pass, .High_Pass, .Band_Pass, .Notch, .All_Pass}
BAND_TYPE_LABELS := [8]string{"Peak", "Low shelf", "High shelf", "Low pass", "High pass", "Band pass", "Notch", "All pass"}

// Web Audio reads the Q of a low pass or a high pass in dB, so the engine converts it when it plays.
band_reads_q_in_db :: proc(kind: engine.Band_Type) -> bool {
	return kind == .Low_Pass || kind == .High_Pass
}

band_has_gain :: proc(kind: engine.Band_Type) -> bool {
	return kind == .Peak || kind == .Low_Shelf || kind == .High_Shelf
}

band_has_q :: proc(kind: engine.Band_Type) -> bool {
	return kind == .Peak || kind == .Low_Pass || kind == .High_Pass || kind == .Band_Pass || kind == .Notch || kind == .All_Pass
}

Band :: struct {
	on:           bool,
	type:         engine.Band_Type,
	frequency_hz: f64,
	gain_db:      f64,
	q:            f64,
}

// Where an AutoEQ headphone came from, so its target can be picked again.
AutoEq_Origin :: struct {
	has:    bool,
	name:   string,
	path:   string,
	target: string,
}

Layer :: struct {
	on:        bool,
	source:    string,
	name:      string,
	is_edited: bool,
	bands:     [dynamic]Band,
	auto:      AutoEq_Origin,
}

// A layer the person has not added yet keeps its place in the chain with nothing in it.
Layer_Slot :: struct {
	has_layer: bool,
	layer:     Layer,
}

Sliders :: struct {
	bass_db:   f32,
	vocals_db: f32,
	treble_db: f32,
}

Config :: struct {
	enabled:     bool,
	preamp_db:   f32,
	auto_preamp: bool,
	sliders:     Sliders,
	layers:      [3]Layer_Slot,
}

SLIDER_MIN_DB :: -24.0
SLIDER_MAX_DB :: 24.0
BAND_Q_MIN :: 0.1
BAND_Q_MAX :: 24.0
BAND_GAIN_MIN_DB :: -20.0
BAND_GAIN_MAX_DB :: 20.0
BAND_FREQUENCY_MIN_HZ :: 20.0
BAND_FREQUENCY_MAX_HZ :: 20_000.0

new_band :: proc(frequency_hz: f64, gain_db: f64) -> Band {
	return {on = true, type = .Peak, frequency_hz = frequency_hz, gain_db = gain_db, q = 1}
}

new_config :: proc() -> Config {
	config := Config {
		enabled     = true,
		preamp_db   = 0,
		auto_preamp = true,
	}
	config.layers[0] = {
		has_layer = true,
		layer     = {on = true, source = "Starter sound", name = "Flat"},
	}

	return config
}

to_config_band :: proc(band: Band) -> engine.Band {
	return {on = band.on, type = band.type, frequency_hz = band.frequency_hz, gain_db = band.gain_db, q = band.q}
}

// Every layer that is on, in the fixed order, then the sliders on top.
list_played_bands :: proc(config: ^Config, allocator := context.temp_allocator) -> []engine.Band {
	bands := make([dynamic]engine.Band, 0, MAX_PLAYED_BAND_COUNT, allocator)

	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer || !slot.layer.on do continue

		for band in slot.layer.bands {
			if !band.on do continue
			if len(bands) >= MAX_PLAYED_BAND_COUNT do return bands[:]
			append(&bands, to_config_band(band))
		}
	}

	for band in list_slider_bands(config) {
		if len(bands) >= MAX_PLAYED_BAND_COUNT do return bands[:]
		append(&bands, band)
	}

	return bands[:]
}

MAX_PLAYED_BAND_COUNT :: 32

list_slider_bands :: proc(config: ^Config) -> [3]engine.Band {
	return {
		{
			on = true,
			type = .Low_Shelf,
			frequency_hz = 105,
			gain_db = f64(config.sliders.bass_db),
			q = 0.71,
		},
		{on = true, type = .Peak, frequency_hz = 1500, gain_db = f64(config.sliders.vocals_db), q = 0.7},
		{
			on = true,
			type = .High_Shelf,
			frequency_hz = 3500,
			gain_db = f64(config.sliders.treble_db),
			q = 0.71,
		},
	}
}

// The sound the engine plays: the layers, the sliders, the preamp, and A/B with Level match.
to_played_sound :: proc(config: ^Config, is_power_on: bool, is_comparing: bool, is_level_matched: bool) -> engine.Sound {
	played := list_played_bands(config)

	preamp_db := f64(config.preamp_db)
	if config.auto_preamp do preamp_db = engine.auto_preamp_db(played)
	preamp_db = engine.to_clamped_preamp_db(preamp_db)

	bands := make([dynamic]engine.Band, len(played))
	copy(bands[:], played)

	if !is_power_on do return {enabled = false, preamp_db = preamp_db, bands = bands}
	if is_comparing && is_level_matched {
		delete(bands)
		return {enabled = true, preamp_db = preamp_db}
	}
	if is_comparing do return {enabled = false, preamp_db = preamp_db, bands = bands}

	return {enabled = true, preamp_db = preamp_db, bands = bands}
}

// The chosen band: the layer it lives in and its index there.
Band_Ref :: struct {
	role:  Layer_Role,
	index: int,
}

find_band :: proc(config: ^Config, ref: Band_Ref) -> (band: ^Band, ok: bool) {
	slot := &config.layers[int(ref.role)]
	if !slot.has_layer do return nil, false
	if ref.index < 0 || ref.index >= len(slot.layer.bands) do return nil, false

	return &slot.layer.bands[ref.index], true
}

add_band :: proc(config: ^Config, role: Layer_Role, band: Band) -> Band_Ref {
	slot := &config.layers[int(role)]
	if !slot.has_layer {
		slot.has_layer = true
		slot.layer = {on = true, source = "Sound", name = EMPTY_LAYER_NAMES[int(role)]}
	}

	append(&slot.layer.bands, band)

	return {role = role, index = len(slot.layer.bands) - 1}
}

remove_band :: proc(config: ^Config, ref: Band_Ref) {
	_, ok := find_band(config, ref)
	if !ok do return

	slot := &config.layers[int(ref.role)]
	ordered := make([dynamic]Band, len(slot.layer.bands) - 1, context.temp_allocator)
	for existing, index in slot.layer.bands {
		if index == ref.index do continue
		append(&ordered, existing)
	}
	slot.layer.bands = ordered
}
