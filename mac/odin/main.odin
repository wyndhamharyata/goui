// goui for Mac: a menu bar item, one panel, and the engine that plays the Mac's sound.
package main

import "core:fmt"
import "core:math"
import "core:strings"
import "core:time"
import "engine"
import "thor/app"
import "thor/kit"
import "thor/platform"
import "thor/ui"

PANEL_NARROW_WIDTH_PT :: 360.0
PANEL_WIDE_WIDTH_PT :: 1000.0
PANEL_NARROW_HEIGHT_PT :: 680.0
PANEL_WIDE_HEIGHT_PT :: 680.0
// The wide switch resizes over this long, so the pane grows with its content.
PANEL_RESIZE_DURATION :: 300 * time.Millisecond

State :: struct {
	is_power_on:             bool,
	is_comparing:            bool,
	is_level_matched:        bool,
	is_wide:                 bool,
	is_sound_dirty:          bool,
	is_solo_on:              bool,
	tab:                     string,
	has_chosen_band:         bool,
	is_chosen_box_due:       bool,
	chosen_band:             Band_Ref,
	frequency_input:         kit.Text_Input,
	gain_input:              kit.Text_Input,
	q_input:                 kit.Text_Input,
	solo_band:               Band_Ref,
	is_plot_dragging:        bool,
	is_option_solo:          bool,
	// The width the sheet draws at, or 0 before its first frame.
	panel_width_pt:          f32,
	tune_menu_role:          Layer_Role,
	is_tune_menu_open:       bool,
	drag_start_frequency_hz: f64,
	drag_start_gain_db:      f64,
}

state: State

// Increments whenever the played sound changes, so the graph can reuse its curve.
sound_version: u64

// The sound the panel edits, and the engine that plays it.
config: Config
audio_engine: engine.Engine

to_default_state :: proc() -> State {
	fresh: State
	fresh.is_power_on = true
	fresh.tab = "listen"
	// Index -1 matches no band, so the empty choice cannot equal band 1's ref.
	fresh.chosen_band = Band_Ref {
		index = -1,
	}
	fresh.solo_band = Band_Ref {
		index = -1,
	}

	return fresh
}

main :: proc() {
	kit.appearance = .Dark
	state = to_default_state()
	config = new_config()

	load_storage()
	load_targets()
	load_autoeq_index()

	engine.init(&audio_engine, to_sound())
	if state.is_power_on do engine.start(&audio_engine)

	app.run(to_panel_config(), frame)
}

// The menu bar's items: the power switch, the panel, and one row per Set with the playing one ticked.
build_status_menu :: proc() -> []platform.Menu_Item {
	items := make([dynamic]platform.Menu_Item, 0, 4, context.temp_allocator)
	append(
		&items,
		platform.Menu_Item {
			id = "turn_goui_off",
			label = "Turn goui off" if state.is_power_on else "Turn goui on",
		},
	)
	append(&items, platform.Menu_Item{id = "open_panel", label = "Open panel"})

	if len(sound_sets) > 0 {
		playing := find_playing_set_name()
		children := make([]platform.Menu_Item, len(sound_sets), context.temp_allocator)
		for &set, index in sound_sets {
			children[index] = platform.Menu_Item {
				id         = fmt.tprintf("set_%d", index),
				label      = set.name,
				is_checked = set.name == playing,
			}
		}
		append(&items, platform.Menu_Item{id = "sets", label = "Sets", children = children})
	}

	append(
		&items,
		platform.Menu_Item{id = "wide_panel", label = "Wide panel", is_checked = state.is_wide},
	)
	append(&items, platform.Menu_Item{id = "find_headphone", label = "Find headphone"})
	append(&items, platform.Menu_Item{id = "copy_sound", label = "Copy whole sound"})
	append(&items, platform.Menu_Item{id = "restart_engine", label = "Restart engine"})
	append(&items, platform.Menu_Item{id = "help", label = "Help"})
	append(&items, platform.Menu_Item{id = "update", label = "Update"})

	return items[:]
}

// The played sound as AutoEQ text, for the clipboard.
to_auto_eq_text :: proc() -> string {
	sound := to_sound()
	defer delete(sound.bands)

	lines := make([dynamic]string, 0, len(sound.bands) + 1, context.temp_allocator)
	append(&lines, fmt.tprintf("Preamp: %.1f dB", sound.preamp_db))

	for band, index in sound.bands {
		gain := ""
		has_gain := band.type == .Peak || band.type == .Low_Shelf || band.type == .High_Shelf
		if has_gain do gain = fmt.tprintf(" Gain %.1f dB", band.gain_db)

		append(
			&lines,
			fmt.tprintf(
				"Filter %d: ON %s Fc %.0f Hz%s Q %.2f",
				index + 1,
				STORED_BAND_TYPE_KEYS[int(band.type)],
				band.frequency_hz,
				gain,
				band.q,
			),
		)
	}

	return strings.join(lines[:], "\n")
}

// The panel's frame. The menu bar item lives outside every window, so its state is read here.
frame :: proc() {
	engine.tick(&audio_engine)

	goui_item := app.status_item(
		"goui",
		"icon16.png",
		"goui",
		build_status_menu(),
		is_dimmed = !state.is_power_on,
	)
	if goui_item.is_activated do show_panel()

	if ui.is_menu_picked("turn_goui_off") {
		set_power(!state.is_power_on)
	}
	if ui.is_menu_picked("open_panel") do show_panel()

	for &set, index in sound_sets {
		if ui.is_menu_picked(fmt.tprintf("set_%d", index)) do apply_set(set.name)
	}

	if ui.is_menu_picked("wide_panel") {
		state.is_wide = !state.is_wide
		mark_storage_dirty()
	}
	if ui.is_menu_picked("find_headphone") {
		state.tab = "library"
		library.page = "headphone"
		mark_storage_dirty()
		show_panel()
		kit.focus_input(&library.search_input)
	}
	if ui.is_menu_picked("copy_sound") do platform.set_clipboard(to_auto_eq_text())
	if ui.is_menu_picked("restart_engine") do engine.restart_by_hand(&audio_engine)
	if ui.is_menu_picked("help") do app.open_url("https://goui.mwyndham.dev/mac")
	if ui.is_menu_picked("update") do app.open_url("https://goui.mwyndham.dev/mac#install")

	poll_set_request()

	// A hidden panel still takes frames for the icon, menus and settings. It keeps the glass box,
	// so opening shows the sheet at its settled width, but skips the graph and the spectrum.
	is_panel_open := app.is_window_open(app.MAIN_WINDOW)
	tick_panel_width()
	// The window is only as wide as the sheet needs. It widens at once for Wide, and narrows
	// after the sheet has walked back, so a settled narrow panel keeps small drawables.
	if is_panel_open && !platform.is_headless() {
		want_window_w: f32 = f32(PANEL_WIDE_WIDTH_PT) if state.is_wide || state.panel_width_pt > PANEL_NARROW_WIDTH_PT + 0.5 else f32(PANEL_NARROW_WIDTH_PT)
		app.set_window_size(app.MAIN_WINDOW, {want_window_w, f32(PANEL_NARROW_HEIGHT_PT)})
	}
	build_panel(is_panel_open)
	if is_panel_open {
		build_spectrum_bars()
		plot_state.hovered_layer, plot_state.hovered_layer_next = plot_state.hovered_layer_next, -1
		plot_state.hovered_channel, plot_state.hovered_channel_next = plot_state.hovered_channel_next, .Both
		plot_state.hovered_point = plot_state.hovered_point_next
		plot_state.has_hovered_point = plot_state.has_hovered_point_next
		plot_state.has_hovered_point_next = false
		plot_state.is_graph_hovered, plot_state.is_graph_hovered_next = plot_state.is_graph_hovered_next, false
	}

	if state.is_sound_dirty {
		state.is_sound_dirty = false
		sound_version += 1
		engine.set_sound(&audio_engine, to_sound())
	}

	tick_autoeq_fetch()
	save_pending_state()

	// The panel draws at the screen's rate so every 30 Hz step shows, with or without hover.
	// Frames between steps are identical and skip the present.
	if is_panel_open && !platform.is_headless() {
		ui.request_frame()
	} else if is_panel_open {
		ui.request_frame_after(16 * time.Millisecond)
	} else if state.is_power_on {
		ui.request_frame_after(100 * time.Millisecond)
	}
}

set_power :: proc(is_on: bool) {
	is_changed := state.is_power_on != is_on
	state.is_power_on = is_on
	if !is_changed do return

	if is_on do engine.start(&audio_engine)
	else do engine.stop(&audio_engine)
	state.is_sound_dirty = true
	mark_sound_file_dirty()
}

show_panel :: proc() {
	app.open_window(app.MAIN_WINDOW, to_panel_config(), frame)
}

to_panel_config :: proc() -> app.Config {
	height: f32 = f32(PANEL_WIDE_HEIGHT_PT if state.is_wide else PANEL_NARROW_HEIGHT_PT)

	// A resized window shows its new frame a frame before its picture, so only the sheet changes width.
	return {
		title = "goui",
		size = {f32(PANEL_WIDE_WIDTH_PT) if platform.is_headless() || state.is_wide else f32(PANEL_NARROW_WIDTH_PT), height},
		min_size = {f32(PANEL_NARROW_WIDTH_PT), f32(PANEL_NARROW_HEIGHT_PT)},
		kind = .Status_Panel,
		is_hidden = true,
		is_blurred = true,
		activation = .Accessory,
	}
}

to_panel_width :: proc(is_wide: bool) -> f32 {
	return PANEL_WIDE_WIDTH_PT if is_wide else PANEL_NARROW_WIDTH_PT
}

// The sheet springs to its wanted width. Whole points keep its edge on a pixel.
tick_panel_width :: proc() {
	motion := ui.Motion {
		duration = PANEL_RESIZE_DURATION,
	}
	state.panel_width_pt = math.round(
		ui.animate("panel_width", to_panel_width(state.is_wide), motion),
	)
}

// The sheet keeps to the window's right edge, under the menu bar item.
read_panel_width :: proc() -> f32 {
	if state.panel_width_pt > 0 do return state.panel_width_pt

	return to_panel_width(state.is_wide)
}
