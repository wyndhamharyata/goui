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
PANEL_GAP_PT :: 6.0
// The wide switch resizes over this many seconds, so the pane grows with its content.
PANEL_RESIZE_SECONDS :: 0.3

State :: struct {
	is_power_on:      bool,
	is_comparing:     bool,
	is_level_matched: bool,
	is_wide:          bool,
	is_panel_open:    bool,
	is_sound_dirty:   bool,
	is_solo_on:       bool,
	tab:              string,
	has_chosen_band:  bool,
	is_chosen_box_due: bool,
	chosen_band:      Band_Ref,
	solo_band:        Band_Ref,
	is_plot_dragging: bool,
	is_option_solo:   bool,
	tune_menu_role:   Layer_Role,
	is_tune_menu_open: bool,
	drag_start_frequency_hz: f64,
	drag_start_gain_db:      f64,
	// The size the window is animating toward, in points. Zero when it sits still.
	resize_to:         [2]f32,
	resize_from:       [2]f32,
	resize_started_at: time.Tick,
	// The width the sheet draws at while the window walks, or 0 for the window's width.
	panel_width_pt:    f32,
}

state: State

// The sound the panel edits, and the engine that plays it.
config: Config
audio_engine: engine.Engine

to_default_state :: proc() -> State {
	fresh: State
	fresh.is_power_on = true
	fresh.tab = "listen"
	// Index -1 matches no band, so the empty choice cannot equal band 1's ref.
	fresh.chosen_band = Band_Ref{index = -1}
	fresh.solo_band = Band_Ref{index = -1}

	return fresh
}

main :: proc() {
	kit.appearance = .Dark
	state = to_default_state()
	config = new_config()

	load_storage()
	load_targets()
	load_autoeq_index()

	platform.make_status_item("goui", app.resource_path("icon16.png"))

	engine.init(&audio_engine, to_sound())
	if state.is_power_on do engine.start(&audio_engine)

	window_config := to_panel_config()
	window_config.is_menu_bar_app = true
	app.run(window_config, frame)
}

// The menu bar's items: the power switch, the panel, and one row per Set with the playing one ticked.
build_status_menu :: proc() -> []platform.Menu_Item {
	items := make([dynamic]platform.Menu_Item, 0, 4, context.temp_allocator)
	append(&items, platform.Menu_Item{id = "turn_goui_off", label = "Turn goui off" if state.is_power_on else "Turn goui on"})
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

	append(&items, platform.Menu_Item{id = "wide_panel", label = "Wide panel", is_checked = state.is_wide})
	append(&items, platform.Menu_Item{id = "find_headphone", label = "Find headphone"})
	append(&items, platform.Menu_Item{id = "copy_sound", label = "Copy whole sound"})
	append(&items, platform.Menu_Item{id = "restart_engine", label = "Restart engine"})
	append(&items, platform.Menu_Item{id = "help", label = "Help"})
	append(&items, platform.Menu_Item{id = "about", label = "About goui"})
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

	// The panel's close button closes its window, so the open state follows the window.
	if !app.is_window_open(app.MAIN_WINDOW) do state.is_panel_open = false

	platform.set_status_menu(build_status_menu())
	platform.set_status_item_dimmed(!state.is_power_on)

	if platform.is_status_clicked() do toggle_panel()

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
		rebuild_panel()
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
	if ui.is_menu_picked("help") do platform.open_url("https://goui.mwyndham.dev/mac")
	if ui.is_menu_picked("about") do platform.show_about_panel()
	if ui.is_menu_picked("update") do platform.open_url("https://goui.mwyndham.dev/mac#install")

	poll_set_request()

	build_spectrum_bars()
	build_panel()

	// The window walks to its wanted size, so the content grows with it.
	tick_panel_resize()

	if state.is_sound_dirty {
		state.is_sound_dirty = false
		engine.set_sound(&audio_engine, to_sound())
	}

	tick_autoeq_fetch()
	save_pending_state()

	// The panel draws at the frame rate while it shows, so the meters and the spectrum read smooth.
	// Closed, only the engine's watch needs a frame now and then.
	if state.is_panel_open {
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

toggle_panel :: proc() {
	if state.is_panel_open {
		app.hide_window(app.MAIN_WINDOW)
		state.is_panel_open = false
		return
	}

	show_panel()
}

show_panel :: proc() {
	app.open_window(app.MAIN_WINDOW, to_panel_config(), frame)
	if origin, ok := to_panel_origin(to_panel_config().size.x); ok do app.place_window(app.MAIN_WINDOW, origin)
	state.is_panel_open = true
}

rebuild_panel :: proc() {
	state.resize_from = ui.window_size()
	state.resize_to = to_panel_config().size
	state.resize_started_at = time.tick_now()
}

// The window walks to its wanted size over PANEL_RESIZE_SECONDS, timed by the clock so a late
// frame covers more ground instead of more frames covering the same ground twice.
tick_panel_resize :: proc() {
	if state.resize_to == {} do return

	if platform.is_headless() {
		app.resize_window(app.MAIN_WINDOW, state.resize_to)
		state.resize_to = {}

		return
	}

	now := time.tick_now()
	elapsed_seconds := time.duration_seconds(time.tick_diff(state.resize_started_at, now))
	share := clamp(elapsed_seconds / PANEL_RESIZE_SECONDS, 0, 1)

	start := state.resize_from
	wanted := state.resize_to
	// Whole points keep the window's edge on a pixel, instead of flickering between two.
	next := [2]f32 {
		math.round(start.x + (wanted.x - start.x) * f32(share)),
		math.round(start.y + (wanted.y - start.y) * f32(share)),
	}

	is_arrived := share >= 1
	size := wanted if is_arrived else next

	// The window takes the larger width at once and only the sheet walks. A moving window shows its
	// new frame a frame before its new picture and glass, which flickers at the edge.
	window_size := wanted if is_arrived else [2]f32{max(start.x, wanted.x), max(start.y, wanted.y)}
	if window_size != ui.window_size() {
		app.resize_window(app.MAIN_WINDOW, window_size)

		// The window keeps its right edge under the item's right edge, so it grows and shrinks in place.
		if origin, ok := to_panel_origin(window_size.x); ok do app.place_window(app.MAIN_WINDOW, origin)
	}

	state.panel_width_pt = 0 if is_arrived else size.x
	if is_arrived do state.resize_to = {}

	ui.request_frame_after(16 * time.Millisecond)
}

to_panel_config :: proc() -> app.Config {
	width := to_panel_width(state.is_wide)
	height: f32 = f32(PANEL_WIDE_HEIGHT_PT if state.is_wide else PANEL_NARROW_HEIGHT_PT)

	return {
		title = "goui",
		size = {width, height},
		// The window resizes between the two forms, so the smaller form is the floor it never dips under.
		min_size = {PANEL_NARROW_WIDTH_PT, PANEL_NARROW_HEIGHT_PT},
		kind = .Panel,
		is_blurred = true,
	}
}

to_panel_width :: proc(is_wide: bool) -> f32 {
	return PANEL_WIDE_WIDTH_PT if is_wide else PANEL_NARROW_WIDTH_PT
}

// The panel's top left: its right edge under the item's, its top edge under the menu bar.
// The rect holds x, y, width and height.
// The sheet keeps to the window's right edge, under the menu bar item.
read_panel_width :: proc() -> f32 {
	if state.panel_width_pt > 0 do return state.panel_width_pt

	return ui.window_size().x
}

to_panel_origin :: proc(panel_width: f32) -> ([2]f32, bool) {
	item, ok := platform.status_item_rect()
	if !ok do return {}, false
	item_x, item_y, item_width, item_height := item[0], item[1], item[2], item[3]

	return {
			item_x + item_width - panel_width,
			item_y + item_height + PANEL_GAP_PT,
		},
		true
}
