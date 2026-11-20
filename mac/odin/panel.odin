// The panel: one glass sheet holding the header, the curve, the tabs and the footer.
package main

// The sheet's material, from design/mac-proposals.css.
SHEET_TINT :: [4]f32{18 / 255.0, 18 / 255.0, 22 / 255.0, 0.46}
SHEET_CORNER_RADIUS_PT :: 22.0

import "core:fmt"
import "engine"
import "thor/kit"
import "thor/ui"

PLOT_HEIGHT_NARROW_PT :: 168.0
PLOT_HEIGHT_WIDE_PT :: 270.0

TAB_IDS := [3]string{"listen", "tune", "library"}
TAB_LABELS := [3]string{"Listen", "Tune", "Library"}

// The window keeps the wide size. A click beside a narrower sheet goes to the window below.
build_panel :: proc(is_visible: bool) {
	if ui.row("panel_slot", {width = ui.fill(), height = ui.fill()}) {
		ui.box("beside", {width = ui.fill(), height = ui.fill(), pointer = .Through})
		if ui.col("sheet_slot", {width = ui.points(read_panel_width()), height = ui.fill()}) do build_sheet(is_visible)
	}
}

build_sheet :: proc(is_visible: bool) {
	if ui.col(
		"panel",
		{
			width = ui.fill(),
			height = ui.fill(),
			gap = 8,
			padding = {0, 12, 0, 0},
			bg = SHEET_TINT,
			glass = .Regular,
			corner_radius = SHEET_CORNER_RADIUS_PT,
			shadows = {{color = {1, 1, 1, 0.45}, offset = {0, 1}, blur = 0, is_inset = true}},
		},
	) {
		// Hidden frames still build the glass box, so the window shows the narrow sheet at once.
		if is_visible {
			build_header()
			build_zoom_row()

			area := ui.box(
				"plot_area",
				{
					width = ui.fill(),
					height = ui.points(to_plot_height()),
					padding = {12, 0, 12, 0},
				},
			)
			if ui.scope(area) {
				build_plot()
			}

			if is_wide_layout() {
				build_wide_top()
				build_wide_columns()
			} else {
				build_tab_row()
				build_tab_content()
			}

			kit.divider()
			build_footer()
			kit.toast()
		}
	}
}

build_header :: proc() {
	if ui.row(
		"header",
		{
			width = ui.fill(),
			height = ui.points(26),
			align = .Center,
			gap = 8,
			padding = {12, 0, 12, 0},
		},
	) {
		// The switch flips a copy: set_power acts only on a change from the state it finds.
		is_on := state.is_power_on
		power := kit.toggle("power", &is_on, "Power", is_label_hidden = true)
		if power.is_changed do set_power(is_on)
		kit.text(to_status_text(), kit.with_opacity(kit.colors.base_content, 0.7))
		build_level()
	}
}

to_status_text :: proc() -> string {
	if !state.is_power_on do return "goui is off"
	if state.is_comparing do return "A/B held, EQ off"
	if state.is_plot_dragging do return plot_state.readout_text

	switch audio_engine.status {
	case .starting:
		return "Starting goui"
	case .running:
		return "Playing all Mac audio"
	case .waiting_to_retry:
		return "Starting again shortly"
	case .stopped:
		return "Not playing"
	}

	return ""
}

build_level :: proc() {
	level_db, has_level := engine.read_level_db(&audio_engine)
	is_clipped := engine.read_clipped(&audio_engine)

	if ui.row("level", {align = .Center, gap = 6}) {
		bar_ratio := f32(clamp((level_db + 60) / 60, 0, 1)) if has_level else 0
		bar := ui.box(
			"level_bar",
			{
				width = ui.points(LEVEL_BAR_WIDTH_PT),
				height = ui.points(SLIDER_TRACK_HEIGHT_PT),
				corner_radius = 2,
				bg = kit.with_opacity(kit.colors.base_content, kit.TRACK_OPACITY),
				flags = {.Clip},
			},
		)
		if ui.scope(bar) {
			ui.box(
				"",
				{
					width = ui.points(LEVEL_BAR_WIDTH_PT * bar_ratio),
					height = ui.fill(),
					bg = kit.colors.base_content,
				},
			)
		}

		value_text := "-- dB" if !has_level else fmt.tprintf("%.1f dB", level_db)
		ui.box(
			"level_value",
			{
				width = ui.points(LEVEL_VALUE_WIDTH_PT),
				font_family = .Mono,
				font_size = 12,
				text_align = .End,
			},
			value_text,
		)

		clip_color := kit.with_opacity(kit.colors.base_content, kit.TRACK_OPACITY)
		if is_clipped do clip_color = kit.colors.error
		clip := ui.box(
			"clip_light",
			{width = ui.points(7), height = ui.points(7), corner_radius = 3.5, bg = clip_color},
		)
		clip.label = "Clip"
	}
}

build_zoom_row :: proc() {
	if ui.row(
		"zoom_row",
		{width = ui.fill(), align = .Center, justify = .End, padding = {12, 0, 12, 0}},
	) {
		zoom_id := ZOOM_IDS[int(plot_state.zoom)]
		options := make([]kit.Option, 4, context.temp_allocator)
		for label, index in ZOOM_LABELS do options[index] = {
			id    = ZOOM_IDS[index],
			label = label,
		}
		zoom_signal := kit.segmented("zoom", &zoom_id, options[:], size = .Small)
		zoom_signal.box.label = "Zoom"
		if zoom_signal.is_changed {
			for id, index in ZOOM_IDS {
				if id == zoom_id do plot_state.zoom = Zoom(index)
			}
		}
	}
}

// The columns show as soon as the sheet leaves the narrow width, so they walk with it.
is_wide_layout :: proc() -> bool {
	return to_wide_share() > 0
}

// How far the sheet is from the narrow width to the wide one, from 0 to 1.
to_wide_share :: proc() -> f32 {
	width := read_panel_width()

	return clamp(
		(width - PANEL_NARROW_WIDTH_PT) / (PANEL_WIDE_WIDTH_PT - PANEL_NARROW_WIDTH_PT),
		0,
		1,
	)
}

// The plot grows with the sheet, so the columns appear at the height they keep.
to_plot_height :: proc() -> f32 {
	return PLOT_HEIGHT_NARROW_PT + (PLOT_HEIGHT_WIDE_PT - PLOT_HEIGHT_NARROW_PT) * to_wide_share()
}

build_tab_content :: proc() {
	content := ui.box(
		"tab_content",
		{
			axis = .Y,
			width = ui.fill(),
			height = ui.fill(),
			flags = {.Scroll, .Clip},
			padding = {12, 0, 12, 0},
		},
	)
	if ui.scope(content) {
		ui.current_parent().label = "Tab content"

		switch state.tab {
		case "listen":
			build_listen_tab()
		case "tune":
			build_tune_tab()
		case "library":
			build_library_tab()
		case:
		}

		build_scrollbar(content)
	}
}

// The wide columns' share of the room, after the insets and the two dividers.
WIDE_COLUMN_WEIGHTS := [3]f32{1, 1, 1.2}
WIDE_INSET_PT :: 12.0
TAB_ROW_HEIGHT_PT :: 34.0

// The columns' widths while the sheet walks: the open one goes from the narrow width to its own.
to_wide_column_widths :: proc(share: f32) -> (widths: [3]f32, open_left_pt: f32) {
	room_pt := f32(PANEL_WIDE_WIDTH_PT) - (2 * WIDE_INSET_PT) - 2
	narrow_room_pt := f32(PANEL_NARROW_WIDTH_PT) - (2 * WIDE_INSET_PT)
	open_index := read_tab_index()
	weight_sum := WIDE_COLUMN_WEIGHTS[0] + WIDE_COLUMN_WEIGHTS[1] + WIDE_COLUMN_WEIGHTS[2]

	for weight, index in WIDE_COLUMN_WEIGHTS do widths[index] = room_pt * weight / weight_sum
	for index in 0 ..< open_index do open_left_pt += widths[index] + 1
	widths[open_index] = narrow_room_pt + (widths[open_index] - narrow_room_pt) * share

	return
}

// The tabs fold into the line above the columns as the sheet widens, and ride along with the open column.
build_wide_top :: proc() {
	share := to_wide_share()
	_, open_left_pt := to_wide_column_widths(share)
	height_pt := TAB_ROW_HEIGHT_PT + (1 - TAB_ROW_HEIGHT_PT) * share

	top := ui.box(
		"wide_top",
		{
			axis = .Y,
			width = ui.fill(),
			height = ui.points(height_pt),
			justify = .End,
			flags = {.Clip},
		},
	)
	if ui.scope(top) {
		if share < 1 {
			build_tab_row(
				{
					width = ui.points(PANEL_NARROW_WIDTH_PT),
					pos = {open_left_pt * share, 0},
					fade = share,
					flags = {.Floating},
				},
			)
		}
		kit.divider({fade = 1 - share})
	}
}

// While the sheet walks, the open tab's column slides to its place and the others come in beside it.
build_wide_columns :: proc() {
	share := to_wide_share()
	widths, open_left_pt := to_wide_column_widths(share)
	row_width_pt := (2 * WIDE_INSET_PT) + 2 + widths[0] + widths[1] + widths[2]
	slide_pt := -open_left_pt * (1 - share)

	style := ui.Style {
		width   = ui.points(row_width_pt),
		height  = ui.fill(),
		padding = {WIDE_INSET_PT, 0, WIDE_INSET_PT, 0},
		pos     = {slide_pt, 0},
	}
	clip := ui.box("wide_clip", {width = ui.fill(), height = ui.fill(), flags = {.Clip}})
	if ui.scope(clip) {
		if ui.row("wide_columns", style) {
			build_wide_pane("listen", "Listen", build_listen_tab, widths[0], share)
			build_pane_divider()
			build_wide_pane("tune", "Tune", build_tune_tab, widths[1], share)
			build_pane_divider()
			build_wide_pane("library", "Library", build_library_tab, widths[2], share)
		}
	}
}

read_tab_index :: proc() -> int {
	for id, index in TAB_IDS {
		if id == state.tab do return index
	}

	return 0
}

build_pane_divider :: proc() {
	kit.divider({width = ui.points(1), height = ui.fill()})
}

// Each column's head grows in with the sheet, so the open column starts where the tab content was.
build_wide_pane :: proc(id, title: string, build: proc(), width_pt, share: f32) {
	pane := ui.box(
		fmt.tprintf("pane_%s", id),
		{
			axis = .Y,
			width = ui.points(width_pt),
			height = ui.fill(),
			gap = 2 * share,
			flags = {.Scroll, .Clip},
			padding = {12 * share, 0, 16 * share, 16 * share},
		},
	)
	if ui.scope(pane) {
		ui.current_parent().label = fmt.tprintf("%s column", title)
		head_style := ui.Style {
			width  = ui.fill(),
			height = ui.points(20 * share),
			align  = .Center,
			fade   = 1 - share,
			flags  = {.Clip},
		}
		if ui.row(fmt.tprintf("pane_head_%s", id), head_style) {
			kit.text(title, weight = .Semibold)
		}

		build()
		build_scrollbar(pane)
	}
}

// A thumb over a scrolling box's right edge, so the pane says there is more below.
// The box holds the last frame's size and scroll, so the thumb follows one frame behind.
// A thin bar on the right edge of scroller. A press or a drag on it scrolls there.
build_scrollbar :: proc(scroller: ^ui.Box) {
	track_length := scroller.size.y
	offset, length := kit.to_scroll_thumb(scroller, track_length)
	if length == 0 do return

	track := ui.box(
		"scrollbar",
		{
			flags = {.Floating},
			pos = {scroller.size.x - 8, 0},
			width = ui.points(8),
			height = ui.points(track_length),
		},
	)
	kit.as_scrollbar(track, scroller)
	if ui.scope(track) {
		thumb := ui.Style {
			flags         = {.Floating},
			pos           = {4, offset},
			width         = ui.points(3),
			height        = ui.points(length),
			corner_radius = 1.5,
			bg            = kit.with_opacity(kit.colors.base_content, 0.3),
		}
		ui.box("thumb", thumb)
	}
}

build_tab_row :: proc(style: ui.Style = {}) {
	look := ui.Style {
		width   = ui.fill(),
		height  = ui.points(TAB_ROW_HEIGHT_PT),
		padding = {12, 0, 12, 0},
	}
	tab_row := ui.box("tab_row", ui.merge(look, style))
	if ui.scope(tab_row) {
		tab := state.tab
		options := make([]kit.Option, 3, context.temp_allocator)
		for label, index in TAB_LABELS do options[index] = {
			id    = TAB_IDS[index],
			label = label,
		}
		tabs_signal := kit.segmented("tabs", &tab, options[:], size = .Medium)
		tabs_signal.box.label = "Tabs"
		if tabs_signal.is_changed {
			state.tab = tab
			mark_storage_dirty()
		}
	}
}

build_footer :: proc() {
	if ui.row("footer", {width = ui.fill(), align = .Center, gap = 8, padding = {12, 8, 12, 12}}) {
		// A/B and Level match are one feature: the hold that compares, and how it levels.
		// A short gap keeps them apart from the Wide switch, which is a layout control.
		ab := kit.button(
			"ab",
			"A/B",
			size = .Small,
			style = {height = ui.points(24), width = ui.points(90), corner_radius = 12},
		)
		if ab.is_held != state.is_comparing {
			state.is_comparing = ab.is_held
			state.is_sound_dirty = true
		}

		level_match := kit.toggle_chip("level_match", &state.is_level_matched, "Level match")
		if level_match.is_changed {
			state.is_sound_dirty = true
			mark_storage_dirty()
		}

		ui.box("", {width = ui.fill(), height = ui.points(1)})

		wide := kit.toggle_chip("wide", &state.is_wide, "Wide")
		if wide.is_changed do mark_storage_dirty()
	}
}

// The sound the engine plays: the layers, the sliders, the preamp, and Solo over the lot.
to_sound :: proc() -> engine.Sound {
	if state.is_solo_on {
		band, ok := find_band(&config, state.solo_band)
		if ok {
			played := [1]engine.Band{to_config_band(band^)}
			preamp_db := f64(config.preamp_db)
			if config.auto_preamp do preamp_db = engine.auto_preamp_db(played[:])

			return {
				enabled = state.is_power_on,
				preamp_db = engine.to_clamped_preamp_db(preamp_db),
				bands = clone_played(played[:]),
			}
		}
	}

	return to_played_sound(&config, state.is_power_on, state.is_comparing, state.is_level_matched)
}

clone_played :: proc(bands: []engine.Band) -> [dynamic]engine.Band {
	cloned := make([dynamic]engine.Band, len(bands))
	copy(cloned[:], bands)

	return cloned
}

mark_playback_changed :: proc() {
	state.is_sound_dirty = true
	mark_sound_file_dirty()
	mark_storage_dirty()
}
