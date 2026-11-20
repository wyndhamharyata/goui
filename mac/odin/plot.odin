// The curve: the played bands summed, drawn on a log frequency axis with draggable points.
package main

import "core:fmt"
import "core:math"
import "engine"
import "thor/kit"
import "thor/render"
import "thor/ui"

PLOT_LABEL_GUTTER_PT :: 22.0
PLOT_MIN_DB :: -15.0
PLOT_MAX_DB :: 15.0
PLOT_CURVE_POINT_COUNT :: 1536
// The spectrum fill, as --spectrum holds it in the extension's stylesheet.
PLOT_SPECTRUM_TINT :: [4]f32{160.0 / 255.0, 170.0 / 255.0, 200.0 / 255.0, 1.0}
PLOT_CURVE_THICKNESS_PT :: 2.0
PLOT_CURVE_HALO_THICKNESS_PT :: 3.5
PLOT_POINT_RADIUS_PT :: 9.0
PLOT_POINT_HIT_PT :: 14.0
Q_HANDLE_HALF_WIDTH_PT :: 34.0
Q_HANDLE_SIZE_PT :: 10.0

Zoom :: enum {
	All,
	Lows,
	Mids,
	Highs,
}

ZOOM_RANGES_HZ := [4][2]f64{{20, 20_000}, {20, 250}, {250, 2000}, {2000, 20_000}}
ZOOM_LABELS := [4]string{"All", "Lows", "Mids", "Highs"}
ZOOM_IDS := [4]string{"all", "lows", "mids", "highs"}

REGION_LABELS := [6]string{"Sub", "Bass", "Low mids", "Mids", "Presence", "Treble"}
REGION_FREQUENCIES_HZ := [6][2]f64 {
	{20, 60},
	{60, 250},
	{250, 500},
	{500, 2000},
	{2000, 6000},
	{6000, 20_000},
}
FREQUENCY_TICKS_HZ := [10]f64{20, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000}
STRONG_TICKS_HZ := [3]f64{100, 1000, 10_000}

plot_state: struct {
	zoom:               Zoom,
	role:               Layer_Role,
	is_dragging:        bool,
	drag_handle:        int,
	dragged_band:       Band_Ref,
	readout_text:       string,
	readout_at:         [2]f32,
	menu_ref:           Band_Ref,
	is_menu_open:       bool,
	menu_anchor:        [2]f32,
	// The layer under the pointer in Listen, Tune or on a graph point, which the graph draws stronger. -1 is none.
	hovered_layer:      int,
	hovered_layer_next: int,
}

@(private = "file")
plot_cache: struct {
	is_valid: bool,
	version:  u64,
	zoom:     Zoom,
	paint:    Plot_Paint,
}

Plot_Paint :: struct {
	range_hz:         [2]f64,
	samples_hz:       [PLOT_CURVE_POINT_COUNT]f64,
	samples_db:       [PLOT_CURVE_POINT_COUNT]f64,
	// Each on layer's own curve, dashed under the total. A/B, solo and the power switch draw none.
	layer_samples_db: [3][PLOT_CURVE_POINT_COUNT]f64,
	has_layer_curve:  [3]bool,
	// Off draws a flat grey line. A/B draws the curve in grey, so it shows what the EQ would play.
	is_curve_grey:    bool,
}

build_plot :: proc() {
	plot := ui.box(
		"plot",
		{
			width = ui.fill(),
			height = ui.fill(),
			corner_radius = 10,
			bg = {0, 0, 0, 0.16},
			pointer = .Click,
			cursor = .Crosshair,
		},
	)
	plot.label = "EQ curve"

	paint := new(Plot_Paint, context.temp_allocator)
	if plot_cache.is_valid &&
	   plot_cache.version == sound_version &&
	   plot_cache.zoom == plot_state.zoom {
		paint^ = plot_cache.paint
	} else {
		paint^ = {
			range_hz = ZOOM_RANGES_HZ[int(plot_state.zoom)],
		}
		build_plot_samples(paint)
		plot_cache.is_valid = true
		plot_cache.version = sound_version
		plot_cache.zoom = plot_state.zoom
		plot_cache.paint = paint^
	}
	plot.draw, plot.data = draw_plot, paint

	handle_plot_input(plot)

	if ui.scope(plot) {
		build_plot_labels(plot)
	}

	if plot_state.is_menu_open {
		build_point_menu()
	}
}

handle_plot_input :: proc(plot: ^ui.Box) {
	signal := ui.signal(plot)
	// The bottom 15 points hold the frequency labels, so the curve's area ends above them.
	rect := to_chart_rect(plot.rect)

	pointer := ui.pointer_pos()
	pointer_hz := to_pointer_hz(pointer.x, rect, ZOOM_RANGES_HZ[int(plot_state.zoom)])
	pointer_db := to_pointer_db(pointer.y, rect)
	hit, has_hit := find_point_at(pointer, rect)
	if signal.is_hovered && has_hit {
		plot_state.hovered_layer_next = int(hit.role)
	} else if signal.is_hovered {
		if role, ok := find_layer_curve_at(pointer.y, pointer_hz, rect); ok do plot_state.hovered_layer_next = int(role)
	}

	if signal.is_activated && !state.is_plot_dragging {
		if has_hit {
			choose_band(hit)
		} else if signal.count >= 2 {
			ref := add_band(&config, plot_state.role, new_band(pointer_hz, pointer_db))
			choose_band(ref)
			mark_sound_dirty()
		} else {
			drop_band_choice()
		}
	}

	if signal.is_secondary && has_hit {
		plot_state.menu_ref = hit
		plot_state.is_menu_open = true
		plot_state.menu_anchor = pointer
	}

	if signal.is_dragged && state.has_chosen_band {
		if !state.is_plot_dragging {
			state.is_plot_dragging = true
			state.drag_start_frequency_hz = band_frequency(state.chosen_band)
			state.drag_start_gain_db = band_gain(state.chosen_band)

			// Option plays the dragged band alone, as the extension does.
			state.is_option_solo = ui.is_key_down(.Option) || ui.is_key_down(.Right_Option)
			if state.is_option_solo {
				state.is_solo_on = true
				state.solo_band = state.chosen_band
				mark_playback_changed()
			}
		}
		move_chosen_band(signal.drag, pointer, rect)
	}
	if state.is_plot_dragging && !signal.is_held {
		state.is_plot_dragging = false
		if state.is_option_solo {
			state.is_option_solo = false
			state.is_solo_on = false
			state.solo_band = Band_Ref {
				index = -1,
			}
			mark_playback_changed()
		}
		mark_sound_dirty()
	}
}

build_plot_samples :: proc(paint: ^Plot_Paint) {
	for index in 0 ..< PLOT_CURVE_POINT_COUNT {
		share := f32(index) / f32(PLOT_CURVE_POINT_COUNT - 1)
		paint.samples_hz[index] =
			paint.range_hz[0] * math.pow(paint.range_hz[1] / paint.range_hz[0], f64(share))
	}

	paint.is_curve_grey = !state.is_power_on || state.is_comparing
	if state.is_power_on do add_band_responses(paint, list_played_bands(&config), &paint.samples_db)

	is_layer_shown := state.is_power_on && !state.is_comparing && !state.is_solo_on
	if !is_layer_shown do return

	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer || !slot.layer.on do continue

		bands := make([dynamic]engine.Band, 0, len(slot.layer.bands), context.temp_allocator)
		for band in slot.layer.bands {
			if band.on do append(&bands, to_config_band(band))
		}
		paint.has_layer_curve[int(role)] = true
		add_band_responses(paint, bands[:], &paint.layer_samples_db[int(role)])
	}
}

// Each band answers all the frequencies in one call, which works out its filter once.
add_band_responses :: proc(
	paint: ^Plot_Paint,
	bands: []engine.Band,
	samples_db: ^[PLOT_CURVE_POINT_COUNT]f64,
) {
	magnitudes := make([]f64, PLOT_CURVE_POINT_COUNT, context.temp_allocator)

	for band in bands {
		render_band, ok, _ := engine.to_render_band(band)
		if !ok do continue

		engine.render_band_response(render_band, 48_000, paint.samples_hz[:], magnitudes)
		for index in 0 ..< PLOT_CURVE_POINT_COUNT do samples_db[index] += 20 * math.log10(max(magnitudes[index], 1e-9))
	}
}

// The curve as short floating segments, drawn in the UI's own coordinates.
// The axis labels and the point numbers sit over the curve as floating text boxes.
build_plot_labels :: proc(plot: ^ui.Box) {
	// plot.size is last frame's, which lags the walking sheet by a frame.
	size := plot_box_size()
	dim := kit.with_opacity(kit.colors.base_content, 0.7)

	chart_height := size.y - PLOT_LABEL_GUTTER_PT
	db_ticks := [5]f64{-12, -6, 0, 6, 12}
	for db in db_ticks {
		share := f32((db - PLOT_MIN_DB) / (PLOT_MAX_DB - PLOT_MIN_DB))
		y := clamp((1 - share) * chart_height - 6, 4, chart_height - 22)
		text := "0" if db == 0 else fmt.tprintf("%+.0f", db)
		ui.box(
			"",
			{
				flags = {.Floating},
				pos = {3, y},
				width = ui.points(24),
				font_family = .Mono,
				font_size = 9,
				text_color = dim,
				text_align = .Start,
			},
			text,
		)
	}

	range_hz := ZOOM_RANGES_HZ[int(plot_state.zoom)]
	for tick_hz in FREQUENCY_TICKS_HZ {
		if tick_hz < range_hz[0] || tick_hz > range_hz[1] do continue

		share := f32(math.ln(tick_hz / range_hz[0]) / math.ln(range_hz[1] / range_hz[0]))
		x := clamp(share * size.x - 10, 0, size.x - 20)
		label :=
			fmt.tprintf("%.0f", tick_hz) if tick_hz < 1000 else fmt.tprintf("%.0fk", tick_hz / 1000)
		ui.box(
			"",
			{
				flags = {.Floating},
				pos = {x, size.y - 13},
				width = ui.points(20),
				font_family = .Mono,
				font_size = 9,
				text_color = dim,
				text_align = .Center,
			},
			label,
		)
	}

	band_number := 0
	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer do continue

		for band in slot.layer.bands {
			band_number += 1
			share := f32(
				math.ln(band.frequency_hz / range_hz[0]) / math.ln(range_hz[1] / range_hz[0]),
			)
			x := clamp(share * size.x, PLOT_POINT_RADIUS_PT, size.x - PLOT_POINT_RADIUS_PT)
			share_db := f32((band.gain_db - PLOT_MIN_DB) / (PLOT_MAX_DB - PLOT_MIN_DB))
			y := clamp(
				(1 - share_db) * chart_height,
				PLOT_POINT_RADIUS_PT,
				chart_height - PLOT_POINT_RADIUS_PT,
			)

			number_opacity: f32 = 1
			if !slot.layer.on || !band.on do number_opacity = 0.45
			number_color := kit.with_opacity(kit.colors.base_content, number_opacity)
			if is_layer_dimmed(role) do number_color = kit.with_opacity(to_dimmed(kit.colors.base_content), number_opacity)

			ui.box(
				"",
				{
					flags = {.Floating},
					pos = {x - 12, y - 6},
					width = ui.points(24),
					font_family = .Mono,
					font_size = 9,
					text_color = number_color,
					text_align = .Center,
				},
				fmt.tprintf("%d", band_number),
			)
		}
	}
}

// The plot is inset by 12 pt each side, so its width is the sheet less 24.
plot_box_size :: proc() -> [2]f32 {
	return {read_panel_width() - 24, to_plot_height()}
}

// The bars behind the curve: the music at each pitch, drawn under the labels.
draw_spectrum :: proc(rect_px, clip_px: [4]f32, opacity: f32) {
	if !spectrum.is_updated do return

	bar_color := kit.with_opacity(PLOT_SPECTRUM_TINT, 0.18 * opacity)
	bar_count := len(spectrum.bars)
	width := (rect_px.z - rect_px.x) / f32(bar_count)

	for bar in 0 ..< bar_count {
		height := spectrum.bars[bar] * (rect_px.w - rect_px.y)
		if height < 1 do continue

		x := rect_px.x + f32(bar) * width
		render.push(
			{
				rect = {x, rect_px.w - height, x + width + 0.5, rect_px.w},
				color = bar_color,
				clip = clip_px,
			},
		)
	}
}

// The chosen band's own gain, filled between its response and 0 dB, so its shape reads on its own.
draw_chosen_region :: proc(rect_px, clip_px: [4]f32, opacity: f32, paint: ^Plot_Paint) {
	if !state.has_chosen_band do return

	band, ok := find_band(&config, state.chosen_band)
	if !ok do return
	if band.type != .Peak && band.type != .Low_Shelf && band.type != .High_Shelf do return

	render_band, has_band, _ := engine.to_render_band(to_config_band(band^))
	if !has_band do return

	zero_y := to_db_px(0, rect_px)
	color := kit.with_opacity(band_type_color(band.type), 0.10 * opacity)
	column_width := (rect_px.z - rect_px.x) / f32(PLOT_CURVE_POINT_COUNT - 1) + 1

	magnitudes := make([dynamic]f64, PLOT_CURVE_POINT_COUNT, context.temp_allocator)
	engine.render_band_response(render_band, 48_000, paint.samples_hz[:], magnitudes[:])

	for index in 0 ..< PLOT_CURVE_POINT_COUNT {
		level_db := 20 * math.log10(max(magnitudes[index], 1e-9))
		y := to_db_px(level_db, rect_px)
		top := min(zero_y, y)
		bottom := max(zero_y, y)
		if bottom - top < 1 do continue

		x := rect_px.x + f32(index) / f32(PLOT_CURVE_POINT_COUNT - 1) * (rect_px.z - rect_px.x)
		render.push({rect = {x - column_width, top, x + 1, bottom}, color = color, clip = clip_px})
	}
}

// The drawing area above the frequency labels, in the plot's points.
to_chart_rect :: proc(rect: [4]f32) -> [4]f32 {
	return {rect.x, rect.y, rect.z, rect.w - PLOT_LABEL_GUTTER_PT}
}

// The curve, the grid and the points, in pixels, after the frame is built.
draw_plot :: proc(box: ^ui.Box, rect_px, clip_px: [4]f32, opacity: f32) {
	paint := cast(^Plot_Paint)box.data
	range_hz := paint.range_hz
	chart_px := [4]f32{rect_px.x, rect_px.y, rect_px.z, rect_px.w - ui.to_px(PLOT_LABEL_GUTTER_PT)}

	// The curve and its points stay inside the plot, whatever the window clip gives.
	plot_clip := [4]f32 {
		max(clip_px.x, chart_px.x),
		max(clip_px.y, chart_px.y),
		min(clip_px.z, chart_px.z),
		min(clip_px.w, chart_px.w),
	}

	draw_grid(chart_px, plot_clip, opacity, range_hz)
	draw_spectrum(chart_px, plot_clip, opacity)
	draw_chosen_region(chart_px, plot_clip, opacity, paint)
	draw_curve(chart_px, plot_clip, opacity, paint)
	draw_region_labels(chart_px, plot_clip, opacity, range_hz)
	draw_points(chart_px, plot_clip, opacity, range_hz)

	if state.has_chosen_band {
		draw_q_handles(chart_px, plot_clip, opacity, range_hz, state.chosen_band)
	}
}

draw_grid :: proc(rect_px, clip_px: [4]f32, opacity: f32, range_hz: [2]f64) {
	line_color := kit.with_opacity(kit.colors.base_content, 0.12 * opacity)
	strong_color := kit.with_opacity(kit.colors.base_content, 0.22 * opacity)
	zero_color := kit.with_opacity(kit.colors.base_content, 0.3 * opacity)
	thickness := ui.to_px(1)

	for tick_hz in FREQUENCY_TICKS_HZ {
		if tick_hz < range_hz[0] || tick_hz > range_hz[1] do continue

		x := to_frequency_px(tick_hz, rect_px, range_hz)
		is_strong := tick_hz == 100 || tick_hz == 1000 || tick_hz == 10_000
		color := strong_color if is_strong else line_color
		push_line({x, rect_px.y}, {x, rect_px.w}, thickness, color, clip_px)
	}

	db_ticks := [5]f64{-12, -6, 0, 6, 12}
	for db in db_ticks {
		y := to_db_px(db, rect_px)
		color := zero_color if db == 0 else line_color
		push_line({rect_px.x, y}, {rect_px.z, y}, thickness, color, clip_px)
	}
}

draw_curve :: proc(rect_px, clip_px: [4]f32, opacity: f32, paint: ^Plot_Paint) {
	for role in LAYER_ROLES {
		if !paint.has_layer_curve[int(role)] do continue

		// The same colour as the layer's wash on the Tune tab. The hovered layer draws stronger and the rest fade.
		tint :=
			to_dimmed(LAYER_TINTS[int(role)]) if is_layer_dimmed(role) else LAYER_TINTS[int(role)]
		color := kit.with_opacity(tint, opacity)
		if plot_state.hovered_layer == int(role) {
			draw_samples(rect_px, clip_px, &paint.layer_samples_db[int(role)], 2.5, color, {6, 3})
		} else {
			draw_samples(rect_px, clip_px, &paint.layer_samples_db[int(role)], 1.5, color, {2, 5})
		}
	}

	if paint.is_curve_grey {
		grey := kit.with_opacity(kit.colors.base_content, 0.45 * opacity)
		draw_samples(rect_px, clip_px, &paint.samples_db, PLOT_CURVE_THICKNESS_PT, grey, {2, 4})
		return
	}

	// The acid of goui's icon marks the played curve, and nothing else in the panel.
	shadow_px := [4]f32{rect_px.x, rect_px.y + 1, rect_px.z, rect_px.w + 1}
	draw_samples(
		shadow_px,
		clip_px,
		&paint.samples_db,
		PLOT_CURVE_THICKNESS_PT,
		{0, 0, 0, 0.5 * opacity},
		{},
	)
	draw_samples(
		rect_px,
		clip_px,
		&paint.samples_db,
		PLOT_CURVE_THICKNESS_PT,
		kit.with_opacity(kit.to_color(0xd4ff3fff), opacity),
		{},
	)
}

// dash_pt is the length drawn, then the length left out, in points. Zero draws one solid line.
draw_samples :: proc(
	rect_px, clip_px: [4]f32,
	samples_db: ^[PLOT_CURVE_POINT_COUNT]f64,
	thickness_pt: f32,
	color: [4]f32,
	dash_pt: [2]f32,
) {
	dash_px := [2]f32{ui.to_px(dash_pt[0]), ui.to_px(dash_pt[1])}
	period_px := dash_px[0] + dash_px[1]
	walked_px: f32 = 0

	previous := [2]f32{rect_px.x, to_db_px(samples_db[0], rect_px)}
	for index in 1 ..< PLOT_CURVE_POINT_COUNT {
		share := f32(index) / f32(PLOT_CURVE_POINT_COUNT - 1)
		next := [2]f32 {
			rect_px.x + share * (rect_px.z - rect_px.x),
			to_db_px(samples_db[index], rect_px),
		}
		is_drawn := period_px == 0 || math.mod(walked_px, period_px) < dash_px[0]

		if is_drawn do push_line(previous, next, ui.to_px(thickness_pt), color, clip_px)
		walked_px += math.sqrt(
			(next.x - previous.x) * (next.x - previous.x) +
			(next.y - previous.y) * (next.y - previous.y),
		)
		previous = next
	}
}

draw_region_labels :: proc(rect_px, clip_px: [4]f32, opacity: f32, range_hz: [2]f64) {
	// The labels sit under the plot, so the frame draws them outside the curve's area.
	_ = rect_px
	_ = clip_px
	_ = opacity
	_ = range_hz
}

draw_points :: proc(rect_px, clip_px: [4]f32, opacity: f32, range_hz: [2]f64) {
	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer do continue

		point_opacity := opacity
		if !slot.layer.on do point_opacity *= 0.45

		for band, index in slot.layer.bands {
			radius := ui.to_px(PLOT_POINT_RADIUS_PT)
			x := clamp(
				to_frequency_px(band.frequency_hz, rect_px, range_hz),
				rect_px.x + radius,
				rect_px.z - radius,
			)
			y := clamp(to_db_px(band.gain_db, rect_px), rect_px.y + radius, rect_px.w - radius)
			ref := Band_Ref{role, index}
			is_chosen := ref == state.chosen_band
			type_color := band_type_color(band.type)
			if is_layer_dimmed(role) do type_color = to_dimmed(type_color)
			ring := [4]f32{1, 1, 1, 1} if is_chosen else type_color
			band_opacity := point_opacity if band.on else point_opacity * 0.45
			if state.is_plot_dragging && !is_chosen do band_opacity *= 0.35

			// A dark disc with a ring in the type colour, so the number reads over the curve and the spectrum.
			render.push(
				{
					rect = {x - radius, y - radius, x + radius, y + radius},
					color = kit.with_opacity(PLOT_POINT_FILL, band_opacity),
					border_color = kit.with_opacity(ring, band_opacity),
					border_width = ui.to_px(1.5),
					corner_radius = {radius, radius, radius, radius},
					clip = clip_px,
				},
			)
		}
	}
}

draw_q_handles :: proc(rect_px, clip_px: [4]f32, opacity: f32, range_hz: [2]f64, ref: Band_Ref) {
	band, ok := find_band(&config, ref)
	if !ok || band.type != .Peak do return

	half := ui.to_px(Q_HANDLE_SIZE_PT) / 2
	x := clamp(
		to_frequency_px(band.frequency_hz, rect_px, range_hz),
		rect_px.x + half,
		rect_px.z - half,
	)
	y := clamp(to_db_px(band.gain_db, rect_px), rect_px.y + half, rect_px.w - half)
	offset := ui.to_px(Q_HANDLE_HALF_WIDTH_PT)
	color := [4]f32{1, 1, 1, 0.9 * opacity}

	sides := [2]f32{-1, 1}
	for side in sides {
		center := x + side * offset
		render.push(
			{
				rect = {center - half, y - half, center + half, y + half},
				color = color,
				corner_radius = {1, 1, 1, 1},
				clip = clip_px,
			},
		)
	}
}

build_point_menu :: proc() {
	band, ok := find_band(&config, plot_state.menu_ref)
	if !ok {
		plot_state.is_menu_open = false
		return
	}

	anchor := ui.Target(plot_state.menu_anchor)
	if kit.menu("point_menu", &plot_state.is_menu_open, anchor, ui.points(180)) {
		is_solo := state.is_solo_on && state.solo_band == plot_state.menu_ref
		if kit.menu_item("solo", "End Solo" if is_solo else "Solo this band").is_activated {
			state.is_solo_on = !is_solo
			state.solo_band = plot_state.menu_ref if !is_solo else Band_Ref{index = -1}
			mark_playback_changed()
		}
		on_label := "Turn off" if band.on else "Turn on"
		if kit.menu_item("on", on_label).is_activated {
			band.on = !band.on
			mark_sound_dirty()
		}
		if kit.submenu("point_type", "Type") {
			for kind, index in BAND_TYPES {
				if kit.menu_item(fmt.tprintf("point_type_%d", index), BAND_TYPE_LABELS[index], is_checked = band.type == kind).is_activated {
					band.type = kind
					mark_sound_dirty()
				}
			}
		}
		if kit.menu_item("delete", "Delete", tone = .Error).is_activated {
			if state.is_solo_on && state.solo_band == plot_state.menu_ref {
				state.is_solo_on = false
				state.solo_band = Band_Ref {
					index = -1,
				}
			}
			remove_band(&config, plot_state.menu_ref)
			drop_band_choice()
			mark_sound_dirty()
		}
	}
}

// The chosen band, or a zero ref when none is.
choose_band :: proc(ref: Band_Ref) {
	state.chosen_band = ref
	state.has_chosen_band = true
	state.is_chosen_box_due = true
}

drop_band_choice :: proc() {
	// Index -1 matches no band, so the empty choice cannot equal band 1's ref.
	state.chosen_band = Band_Ref {
		index = -1,
	}
	state.has_chosen_band = false
}

mark_sound_dirty :: proc() {
	mark_playback_changed()
}

band_frequency :: proc(ref: Band_Ref) -> f64 {
	band, ok := find_band(&config, ref)
	if !ok do return 0

	return band.frequency_hz
}

band_gain :: proc(ref: Band_Ref) -> f64 {
	band, ok := find_band(&config, ref)
	if !ok do return 0

	return band.gain_db
}

move_chosen_band :: proc(drag: [2]f32, pointer: [2]f32, rect: [4]f32) {
	band, ok := find_band(&config, state.chosen_band)
	if !ok do return

	shift_held := ui.is_key_down(.Shift) || ui.is_key_down(.Right_Shift)
	fine := 0.25 if shift_held else 1.0
	range_hz := ZOOM_RANGES_HZ[int(plot_state.zoom)]

	pointer_hz := to_pointer_hz(pointer.x, rect, range_hz)
	is_fine := fine < 1

	if is_fine {
		band.frequency_hz =
			state.drag_start_frequency_hz *
			math.pow(pointer_hz / max(state.drag_start_frequency_hz, 1e-6), 0.25)
	} else {
		band.frequency_hz = clamp(pointer_hz, BAND_FREQUENCY_MIN_HZ, BAND_FREQUENCY_MAX_HZ)
	}

	pointer_db := to_pointer_db(pointer.y, rect)
	if is_fine {
		band.gain_db = state.drag_start_gain_db + (pointer_db - state.drag_start_gain_db) * 0.25
	} else {
		band.gain_db = clamp(pointer_db, PLOT_MIN_DB, PLOT_MAX_DB)
	}

	plot_state.readout_text = fmt.tprintf(
		"%.0f Hz  %+.1f dB  Q %.2f",
		band.frequency_hz,
		band.gain_db,
		band.q,
	)
	plot_state.readout_at = pointer
}

find_point_at :: proc(pointer: [2]f32, rect: [4]f32) -> (ref: Band_Ref, ok: bool) {
	best_distance := ui.to_px(PLOT_POINT_HIT_PT)
	range_hz := ZOOM_RANGES_HZ[int(plot_state.zoom)]

	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer do continue

		for band, index in slot.layer.bands {
			x := to_frequency_px(band.frequency_hz, rect, range_hz)
			y := to_db_px(band.gain_db, rect)
			distance := math.sqrt(
				(pointer.x - x) * (pointer.x - x) + (pointer.y - y) * (pointer.y - y),
			)
			if distance <= best_distance {
				best_distance = distance
				ref = {role, index}
				ok = true
			}
		}
	}

	return
}

to_frequency_px :: proc(frequency_hz: f64, rect: [4]f32, range_hz: [2]f64) -> f32 {
	share := math.ln(frequency_hz / range_hz[0]) / math.ln(range_hz[1] / range_hz[0])

	return rect.x + f32(clamp(share, 0, 1)) * (rect.z - rect.x)
}

to_db_px :: proc(db: f64, rect: [4]f32) -> f32 {
	share := (db - PLOT_MIN_DB) / (PLOT_MAX_DB - PLOT_MIN_DB)

	return rect.w - f32(clamp(share, 0, 1)) * (rect.w - rect.y)
}

to_pointer_hz :: proc(pointer_x: f32, rect: [4]f32, range_hz: [2]f64) -> f64 {
	share := clamp((pointer_x - rect.x) / max(rect.z - rect.x, 1), 0, 1)

	return range_hz[0] * math.pow(range_hz[1] / range_hz[0], f64(share))
}

to_pointer_db :: proc(pointer_y: f32, rect: [4]f32) -> f64 {
	share := clamp((rect.w - pointer_y) / max(rect.w - rect.y, 1), 0, 1)

	return PLOT_MIN_DB + f64(share) * (PLOT_MAX_DB - PLOT_MIN_DB)
}

push_line :: proc(from, to: [2]f32, thickness: f32, color: [4]f32, clip: [4]f32) {
	dx := to.x - from.x
	dy := to.y - from.y
	length := math.sqrt(dx * dx + dy * dy)
	if length <= 0 do return

	half_thickness := thickness / 2
	center := [2]f32{(from.x + to.x) / 2, (from.y + to.y) / 2}

	// Each end reaches half the thickness past its point, so joints between segments stay full width.
	render.push(
		{
			rect = {
				center.x - length / 2 - half_thickness,
				center.y - half_thickness,
				center.x + length / 2 + half_thickness,
				center.y + half_thickness,
			},
			color = color,
			corner_radius = {half_thickness, half_thickness, half_thickness, half_thickness},
			rotation = math.atan2(dy, dx),
			clip = clip,
		},
	)
}

band_type_color :: proc(kind: engine.Band_Type) -> [4]f32 {
	switch kind {
	case .Peak:
		return kit.to_color(0x8f7bff)
	case .Low_Shelf:
		return kit.to_color(0x6fb7ff)
	case .High_Shelf:
		return kit.to_color(0x6fd0ff)
	case .Low_Pass:
		return kit.to_color(0x7fd8ff)
	case .High_Pass:
		return kit.to_color(0xffb36f)
	case .Band_Pass:
		return kit.to_color(0xff8fb3)
	case .Notch:
		return kit.to_color(0xffd36f)
	case .All_Pass:
		return kit.to_color(0xb3ff9f)
	}

	return {1, 1, 1, 1}
}

// Call it with a layer's row or group: while the pointer is over it, the graph draws that layer stronger.
mark_layer_hover :: proc(box: ^ui.Box, role: Layer_Role) {
	if ui.signal(box).is_hovered do plot_state.hovered_layer_next = int(role)
}

// A faded layer mixes its colours this far toward the plot's dark, so it stays solid instead of see-through.
LAYER_DIM_SHARE :: 0.72
PLOT_DIM_COLOR := [4]f32{0.16, 0.16, 0.17, 1}
PLOT_POINT_FILL := [4]f32{0.09, 0.09, 0.1, 1}
LAYER_CURVE_HIT_PT :: 6.0

to_dimmed :: proc(color: [4]f32) -> [4]f32 {
	mixed := color + (PLOT_DIM_COLOR - color) * LAYER_DIM_SHARE

	return {mixed.r, mixed.g, mixed.b, color.a}
}

// While one layer is hovered, the others fade: their curves, points and numbers.
is_layer_dimmed :: proc(role: Layer_Role) -> bool {
	return plot_state.hovered_layer >= 0 && plot_state.hovered_layer != int(role)
}

// The on layer whose own curve passes nearest the pointer, within LAYER_CURVE_HIT_PT.
find_layer_curve_at :: proc(
	pointer_y: f32,
	pointer_hz: f64,
	rect: [4]f32,
) -> (
	role: Layer_Role,
	ok: bool,
) {
	if !state.is_power_on || state.is_comparing || state.is_solo_on do return

	best_distance: f32 = LAYER_CURVE_HIT_PT
	hz := []f64{pointer_hz}
	magnitude := []f64{0}

	for candidate in LAYER_ROLES {
		slot := &config.layers[int(candidate)]
		if !slot.has_layer || !slot.layer.on do continue

		curve_db: f64 = 0
		for band in slot.layer.bands {
			render_band, is_valid, _ := engine.to_render_band(to_config_band(band))
			if !band.on || !is_valid do continue

			engine.render_band_response(render_band, 48_000, hz, magnitude)
			curve_db += 20 * math.log10(max(magnitude[0], 1e-9))
		}

		distance := abs(to_db_px(curve_db, rect) - pointer_y)
		if distance <= best_distance {
			best_distance, role, ok = distance, candidate, true
		}
	}

	return
}
