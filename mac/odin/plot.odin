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
PLOT_CURVE_POINT_COUNT :: 384
// The spectrum fill, as --spectrum holds it in the extension's stylesheet.
PLOT_SPECTRUM_TINT :: [4]f32{160.0 / 255.0, 170.0 / 255.0, 200.0 / 255.0, 1.0}
PLOT_CURVE_THICKNESS_PT :: 2.0
PLOT_CURVE_HALO_THICKNESS_PT :: 3.5
PLOT_POINT_RADIUS_PT :: 6.0
PLOT_POINT_HIT_PT :: 14.0
Q_HANDLE_HALF_WIDTH_PT :: 34.0
Q_HANDLE_SIZE_PT :: 8.0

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
	hovered_layer:          int,
	hovered_layer_next:     int,
	// The channel whose curve label or channel picker is hovered, which keeps that played curve strongest.
	hovered_channel:        engine.Band_Channel,
	hovered_channel_next:   engine.Band_Channel,
	// The point under the pointer on the graph, which shows its number and full strength.
	hovered_point:          Band_Ref,
	has_hovered_point:      bool,
	hovered_point_next:     Band_Ref,
	has_hovered_point_next: bool,
	// True while the pointer is over the graph, which brings the band points out.
	is_graph_hovered:       bool,
	is_graph_hovered_next:  bool,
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
	// The played curve per channel, drawn instead of samples_db once any band plays on one side only.
	samples_db_left:  [PLOT_CURVE_POINT_COUNT]f64,
	samples_db_right: [PLOT_CURVE_POINT_COUNT]f64,
	has_channel_split: bool,
	// A side with no on band of its own or on both plays flat, so its curve and label draw nothing.
	has_left_channel:  bool,
	has_right_channel: bool,
	// Each on layer's own L and R curves. A/B, solo and the power switch draw none.
	layer_samples_db_left:  [3][PLOT_CURVE_POINT_COUNT]f64,
	layer_samples_db_right: [3][PLOT_CURVE_POINT_COUNT]f64,
	has_layer_curve:        [3]bool,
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

	handle_plot_input(plot, paint)

	if ui.scope(plot) {
		build_plot_labels(plot)
	}

	if plot_state.is_menu_open {
		build_point_menu()
	}
}

handle_plot_input :: proc(plot: ^ui.Box, paint: ^Plot_Paint) {
	signal := ui.signal(plot)
	// The bottom 15 points hold the frequency labels, so the curve's area ends above them.
	rect := to_chart_rect(plot.rect)

	if signal.is_hovered do plot_state.is_graph_hovered_next = true

	pointer := ui.pointer_pos()
	pointer_hz := to_pointer_hz(pointer.x, rect, ZOOM_RANGES_HZ[int(plot_state.zoom)])
	pointer_db := to_pointer_db(pointer.y, rect)
	hit, has_hit := find_point_at(pointer, rect)
	label_channel := engine.Band_Channel.Both
	if signal.is_hovered do label_channel = find_channel_label_at(pointer, plot.rect, paint)
	if label_channel != .Both {
		plot_state.hovered_channel_next = label_channel
	} else if signal.is_hovered && has_hit {
		plot_state.hovered_point_next = hit
		plot_state.has_hovered_point_next = true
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
	played := list_played_bands(&config)
	if state.is_power_on {
		add_band_responses(paint, played, &paint.samples_db)
		for band in played {
			if band.channel != .Both {
				paint.has_channel_split = true
				break
			}
		}
		if paint.has_channel_split {
			add_band_responses(paint, played, &paint.samples_db_left, .Left)
			add_band_responses(paint, played, &paint.samples_db_right, .Right)
			paint.has_left_channel = !channel_curve_is_flat(&paint.samples_db_left)
			paint.has_right_channel = !channel_curve_is_flat(&paint.samples_db_right)
			if !paint.has_left_channel && !paint.has_right_channel do paint.has_channel_split = false
		}
	}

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
		add_band_responses(paint, bands[:], &paint.layer_samples_db_left[int(role)], .Left)
		add_band_responses(paint, bands[:], &paint.layer_samples_db_right[int(role)], .Right)
	}
}

// Each band answers all the frequencies in one call, which works out its filter once.
// With a side, only the bands that play there count: both-channel bands and that side's own.
add_band_responses :: proc(
	paint: ^Plot_Paint,
	bands: []engine.Band,
	samples_db: ^[PLOT_CURVE_POINT_COUNT]f64,
	side := engine.Band_Channel.Both,
) {
	magnitudes := make([]f64, PLOT_CURVE_POINT_COUNT, context.temp_allocator)

	for band in bands {
		if side != .Both && band.channel != .Both && band.channel != side do continue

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
	focus := focus_layer()
	show_points := show_plot_points()
	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer do continue

		for band, index in slot.layer.bands {
			band_number += 1
			if int(role) != focus do continue

			if !show_points do continue
			ref := Band_Ref{role, index}
			is_chosen := state.has_chosen_band && state.chosen_band == ref
			is_hovered := plot_state.has_hovered_point && plot_state.hovered_point == ref
			if !is_chosen && !is_hovered {
				// A hovered or chosen point is the only number on the graph, so none float beside it.
				if state.has_chosen_band || plot_state.has_hovered_point do continue
				x, y := point_label_position(band, size, chart_height, range_hz)
				if !point_number_has_room(role, index, x, y, size, chart_height, range_hz) do continue
			}
			x, y := point_label_position(band, size, chart_height, range_hz)

			is_emphasized := is_chosen || is_hovered
			number_opacity: f32 = 0.65
			pill_alpha: f32 = 0.8
			border_alpha: f32 = 0.45
			if is_emphasized {
				number_opacity = 1.0
				pill_alpha = 0.92
				border_alpha = 0.6
			}
			if !slot.layer.on || !band.on {
				number_opacity *= 0.45
				pill_alpha *= 0.6
				border_alpha *= 0.6
			}

			text := fmt.tprintf("%d", band_number)
			pill_width: f32 = POINT_NUMBER_PILL_WIDTH_PT
			if band_number >= 10 do pill_width += POINT_NUMBER_DIGIT_WIDTH_PT
			if band_number >= 100 do pill_width += POINT_NUMBER_DIGIT_WIDTH_PT
			pill_height: f32 = POINT_NUMBER_PILL_HEIGHT_PT
			pill_left, pill_top := point_pill_position(
				role,
				index,
				x,
				y,
				pill_width,
				pill_height,
				size,
				chart_height,
				range_hz,
			)

			ui.box(
				fmt.tprintf("point_number_%d_%d", int(role), index),
				{
					flags = {.Floating},
					pos = {pill_left, pill_top},
					width = ui.points(pill_width),
					height = ui.points(pill_height),
					bg = kit.with_opacity(POINT_NUMBER_BG, pill_alpha),
					border_color = kit.with_opacity(band_type_color(band.type), border_alpha),
					border_width = 1,
					corner_radius = 4,
					padding = {3, 1, 3, 1},
					align = .Center,
					font_family = .Mono,
					font_size = 9,
					text_color = kit.with_opacity(POINT_NUMBER_TEXT, number_opacity),
					text_align = .Center,
				},
				text,
			)
		}
	}

	if plot_cache.is_valid && plot_cache.paint.has_channel_split && state.is_power_on && !state.is_comparing {
		ys := channel_label_tops(&plot_cache.paint)
		colors := [2][4]f32{PLAYED_L_COLOR, PLAYED_R_COLOR}
		letters := [2]string{"L", "R"}
		for side in 0 ..< 2 {
			channel := engine.Band_Channel.Left if side == 0 else engine.Band_Channel.Right
			if !channel_shown(&plot_cache.paint, channel) do continue
			alpha := played_curve_alpha(channel)
			ui.box(
				"curve_label_left" if side == 0 else "curve_label_right",
				{
					flags = {.Floating},
					pos = {size.x - CHANNEL_LABEL_INSET_PT - CHANNEL_LABEL_WIDTH_PT, ys[side]},
					width = ui.points(CHANNEL_LABEL_WIDTH_PT),
					height = ui.points(CHANNEL_LABEL_HEIGHT_PT),
					bg = {0, 0, 0, 0.6},
					corner_radius = 4,
					font_family = .Mono,
					font_size = 10,
					font_weight = .Semibold,
					text_color = kit.with_opacity(colors[side], alpha),
					text_align = .Center,
					align = .Center,
				},
				letters[side],
			)
		}
	}
}

// The top of each channel's end label, in plot-local points, kept apart when the two ends meet.
channel_label_tops :: proc(paint: ^Plot_Paint) -> [2]f32 {
	size := plot_box_size()
	chart_height := size.y - PLOT_LABEL_GUTTER_PT
	chart_rect := [4]f32{0, 0, size.x, chart_height}
	y_l := to_db_px(paint.samples_db_left[PLOT_CURVE_POINT_COUNT - 1], chart_rect)
	y_r := to_db_px(paint.samples_db_right[PLOT_CURVE_POINT_COUNT - 1], chart_rect)
	show_l := channel_shown(paint, .Left)
	show_r := channel_shown(paint, .Right)
	if show_l && show_r && abs(y_l - y_r) < CHANNEL_LABEL_HEIGHT_PT + 4 {
		middle := (y_l + y_r) / 2
		y_l, y_r = middle - 9, middle + 9
	}

	return {
		clamp(y_l - CHANNEL_LABEL_HEIGHT_PT / 2, 0, chart_height - CHANNEL_LABEL_HEIGHT_PT),
		clamp(y_r - CHANNEL_LABEL_HEIGHT_PT / 2, 0, chart_height - CHANNEL_LABEL_HEIGHT_PT),
	}
}

// Where a point's number sits in plot-local points, matching the point's clamped place on the chart.
point_label_position :: proc(band: Band, size: [2]f32, chart_height: f32, range_hz: [2]f64) -> (x, y: f32) {
	share := f32(math.ln(band.frequency_hz / range_hz[0]) / math.ln(range_hz[1] / range_hz[0]))
	x = clamp(share * size.x, PLOT_POINT_RADIUS_PT, size.x - PLOT_POINT_RADIUS_PT)
	share_db := f32((band.gain_db - PLOT_MIN_DB) / (PLOT_MAX_DB - PLOT_MIN_DB))
	y = clamp((1 - share_db) * chart_height, PLOT_POINT_RADIUS_PT, chart_height - PLOT_POINT_RADIUS_PT)

	return
}

// Put the pill above the dot, or on the first side that stays inside the chart and clear of other dots.
point_pill_position :: proc(
	role: Layer_Role,
	index: int,
	x, y: f32,
	pill_width, pill_height: f32,
	size: [2]f32,
	chart_height: f32,
	range_hz: [2]f64,
) -> (left, top: f32) {
	gap: f32 = POINT_NUMBER_GAP_PT
	candidates := [4][2]f32 {
		{x - pill_width / 2, y - PLOT_POINT_RADIUS_PT - gap - pill_height},
		{x + PLOT_POINT_RADIUS_PT + gap, y - pill_height / 2},
		{x - PLOT_POINT_RADIUS_PT - gap - pill_width, y - pill_height / 2},
		{x - pill_width / 2, y + PLOT_POINT_RADIUS_PT + gap},
	}
	slot := &config.layers[int(role)]
	for candidate in candidates {
		if candidate.x < 1 || candidate.y < 1 do continue
		if candidate.x + pill_width > size.x - 1 || candidate.y + pill_height > chart_height - 1 do continue

		has_collision := false
		for other, other_index in slot.layer.bands {
			if other_index == index do continue
			ox, oy := point_label_position(other, size, chart_height, range_hz)
			reach: f32 = PLOT_POINT_RADIUS_PT + 2
			if candidate.x < ox + reach && candidate.x + pill_width > ox - reach &&
			   candidate.y < oy + reach && candidate.y + pill_height > oy - reach {
				has_collision = true
				break
			}
		}
		if !has_collision && state.has_chosen_band && state.chosen_band.role == role {
			if chosen, ok := find_band(&config, state.chosen_band); ok && chosen.type == .Peak {
				cx, cy := point_label_position(chosen^, size, chart_height, range_hz)
				half: f32 = Q_HANDLE_SIZE_PT / 2 + 4
				sides := [2]f32{-1, 1}
				for side in sides {
					hx := cx + side * Q_HANDLE_HALF_WIDTH_PT
					if candidate.x < hx + half && candidate.x + pill_width > hx - half &&
					   candidate.y < cy + half && candidate.y + pill_height > cy - half {
						has_collision = true
						break
					}
				}
			}
		}
		if !has_collision do return candidate.x, candidate.y
	}

	// Every side is crowded: fall back to the clamped usual place.
	above_top := y - PLOT_POINT_RADIUS_PT - gap - pill_height
	if above_top < 1 do above_top = y + PLOT_POINT_RADIUS_PT + gap
	return clamp(x - pill_width / 2, 1, max(1, size.x - pill_width - 1)),
		clamp(above_top, 1, max(1, chart_height - pill_height - 1))
}

// A number stays hidden while another point sits close enough to collide with it.
point_number_has_room :: proc(
	role: Layer_Role,
	index: int,
	x, y: f32,
	size: [2]f32,
	chart_height: f32,
	range_hz: [2]f64,
) -> bool {
	slot := &config.layers[int(role)]
	for other, other_index in slot.layer.bands {
		if other_index == index do continue
		ox, oy := point_label_position(other, size, chart_height, range_hz)
		if abs(ox - x) < POINT_NUMBER_CLEAR_WIDTH_PT && abs(oy - y) < POINT_NUMBER_CLEAR_HEIGHT_PT do return false
	}

	return true
}

find_channel_label_at :: proc(pointer: [2]f32, plot_rect: [4]f32, paint: ^Plot_Paint) -> engine.Band_Channel {
	if !paint.has_channel_split || !state.is_power_on || state.is_comparing do return .Both

	ys := channel_label_tops(paint)
	size := plot_box_size()
	for side in 0 ..< 2 {
		channel := engine.Band_Channel.Left if side == 0 else engine.Band_Channel.Right
		if !channel_shown(paint, channel) do continue
		left := plot_rect.x + size.x - CHANNEL_LABEL_INSET_PT - CHANNEL_LABEL_WIDTH_PT
		top := plot_rect.y + ys[side]
		if pointer.x >= left && pointer.x <= left + CHANNEL_LABEL_WIDTH_PT && pointer.y >= top && pointer.y <= top + 14 {
			return channel
		}
	}

	return .Both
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
	if !state.has_chosen_band || !show_plot_points() do return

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
	// Q handles sit under the points, so a neighbouring marker covers the handle, not the other way round.
	if state.has_chosen_band && show_plot_points() {
		draw_q_handles(chart_px, plot_clip, opacity, range_hz, state.chosen_band)
	}
	draw_points(chart_px, plot_clip, opacity, range_hz)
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
	focus := focus_layer()
	show_layer_curve := plot_state.is_graph_hovered || plot_state.hovered_layer >= 0 || state.tab == "tune"
	highlight_role := -1
	highlight_channel: engine.Band_Channel = .Both
	if focus >= 0 && paint.has_layer_curve[focus] && show_layer_curve {
		role := Layer_Role(focus)
		if channel, is_highlighted := layer_curve_highlight_channel(role); is_highlighted {
			highlight_role = focus
			highlight_channel = channel
		} else {
			// Faint by default; a hovered layer or band lifts the same per-channel curves to full strength.
			draw_layer_curves(rect_px, clip_px, opacity, paint, role, .Both, false)
		}
	}

	shadow_px := [4]f32{rect_px.x, rect_px.y + 1, rect_px.z, rect_px.w + 1}
	if paint.is_curve_grey {
		grey := kit.with_opacity(kit.colors.base_content, 0.45 * opacity)
		draw_samples(rect_px, clip_px, &paint.samples_db, PLOT_CURVE_THICKNESS_PT, grey, {2, 4})
	} else if paint.has_channel_split {
		// Right draws first so the solid left curve stays crisp where the two overlap.
		if channel_shown(paint, .Right) {
			alpha_r := played_curve_alpha(.Right)
			draw_samples(shadow_px, clip_px, &paint.samples_db_right, PLOT_CURVE_THICKNESS_PT, {0, 0, 0, 0.5 * opacity * alpha_r}, {6, 3})
			draw_samples(rect_px, clip_px, &paint.samples_db_right, PLOT_CURVE_THICKNESS_PT, kit.with_opacity(PLAYED_R_COLOR, opacity * alpha_r), {6, 3})
		}
		if channel_shown(paint, .Left) {
			alpha_l := played_curve_alpha(.Left)
			draw_samples(shadow_px, clip_px, &paint.samples_db_left, PLOT_CURVE_THICKNESS_PT, {0, 0, 0, 0.5 * opacity * alpha_l}, {})
			draw_samples(rect_px, clip_px, &paint.samples_db_left, PLOT_CURVE_THICKNESS_PT, kit.with_opacity(PLAYED_L_COLOR, opacity * alpha_l), {})
		}
	} else {
		// The acid of goui's icon marks the played curve, and nothing else in the panel.
		alpha := played_curve_alpha(.Both)
		draw_samples(
			shadow_px,
			clip_px,
			&paint.samples_db,
			PLOT_CURVE_THICKNESS_PT,
			{0, 0, 0, 0.5 * opacity * alpha},
			{},
		)
		draw_samples(
			rect_px,
			clip_px,
			&paint.samples_db,
			PLOT_CURVE_THICKNESS_PT,
			kit.with_opacity(kit.to_color(0xd4ff3fff), opacity * alpha),
			{},
		)
	}

	// The lifted layer draws last, so its own channel colours stay pure on top of the dimmed played result.
	if highlight_role >= 0 {
		draw_layer_curves(rect_px, clip_px, opacity, paint, Layer_Role(highlight_role), highlight_channel, true)
	}
}

// dash_pt is the length drawn, then the length left out, in points. Zero draws one solid line.
// The hovered layer, a hovered point's layer, or a chosen band's layer in Tune lifts its curve.
// A point or band asks for its own channel only, so the graph matches its dot.
layer_curve_highlight_channel :: proc(role: Layer_Role) -> (channel: engine.Band_Channel, ok: bool) {
	if plot_state.hovered_layer == int(role) do return .Both, true
	if plot_state.has_hovered_point && plot_state.hovered_point.role == role {
		if band, found := find_band(&config, plot_state.hovered_point); found do return band.channel, true
	}
	if state.tab == "tune" && state.has_chosen_band && state.chosen_band.role == role {
		if band, found := find_band(&config, state.chosen_band); found do return band.channel, true
	}
	return .Both, false
}

// The layer's own curves use the same colours as its dots: L solid in its light L colour, R dashed in its deep R colour.
// A flat side draws nothing; a Both dot's two halves match the two curves drawn even when their responses coincide.
draw_layer_curves :: proc(
	rect_px, clip_px: [4]f32,
	opacity: f32,
	paint: ^Plot_Paint,
	role: Layer_Role,
	channel: engine.Band_Channel,
	highlighted: bool,
) {
	left := &paint.layer_samples_db_left[int(role)]
	right := &paint.layer_samples_db_right[int(role)]
	left_on := !channel_curve_is_flat(left)
	right_on := !channel_curve_is_flat(right)

	draw_left := left_on && (channel == .Both || channel == .Left)
	draw_right := right_on && (channel == .Both || channel == .Right)
	if !draw_left && !draw_right {
		draw_left = left_on
		draw_right = right_on
	}

	alpha := opacity if highlighted else opacity * layer_curve_alpha(role)
	thickness: f32 = 2.5 if highlighted else 1.25
	dash: [2]f32 = {5, 7} if highlighted else {2, 5}
	// When both sides draw, the narrower R dash sits inside the solid L stroke, so L shows along its edges too.
	right_thickness := thickness
	if highlighted && draw_left do right_thickness = 1.75

	// The solid left curve sits under the right dashes, so both L and R colours show even when the responses match.
	if draw_left {
		color := kit.with_opacity(LAYER_L_COLORS[int(role)], alpha)
		draw_samples(rect_px, clip_px, left, thickness, color, {})
	}
	if draw_right {
		color := kit.with_opacity(LAYER_R_COLORS[int(role)], alpha)
		draw_samples(rect_px, clip_px, right, right_thickness, color, dash)
	}
}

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
	if !show_plot_points() do return
	focus := focus_layer()
	if focus < 0 do return
	role := Layer_Role(focus)
	slot := &config.layers[focus]
	if !slot.has_layer do return

	point_opacity := opacity
	if !slot.layer.on do point_opacity *= 0.45

	// There is one marker shape in every state. Only distance, dimming and an outer halo change.
	for pass in 0 ..< 3 {
		for band, index in slot.layer.bands {
			ref := Band_Ref{role, index}
			is_chosen := state.has_chosen_band && ref == state.chosen_band
			is_hovered := plot_state.has_hovered_point && plot_state.hovered_point == ref
			priority: int = 2 if is_hovered else (1 if is_chosen else 0)
			if pass != priority do continue

			radius := ui.to_px(PLOT_POINT_RADIUS_PT)
			x := clamp(
				to_frequency_px(band.frequency_hz, rect_px, range_hz),
				rect_px.x + radius,
				rect_px.z - radius,
			)
			y := clamp(to_db_px(band.gain_db, rect_px), rect_px.y + radius, rect_px.w - radius)

			point_alpha: f32 = 0.8
			if is_chosen || is_hovered {
				point_alpha = 1.0
			} else if plot_state.has_hovered_point {
				point_alpha = 0.45
			}
			band_opacity := point_opacity * point_alpha if band.on else point_opacity * point_alpha * 0.45
			if state.is_plot_dragging && !is_chosen do band_opacity *= 0.35

			if is_chosen || is_hovered {
				// A separate outer ring with a 2 pt gap: it never covers the channel fill or type rim.
				halo_radius := radius + ui.to_px(PLOT_POINT_HALO_GAP_PT + PLOT_POINT_HALO_WIDTH_PT)
				halo_alpha: f32 = 0.9 if is_chosen else 0.4
				render.push(
					{
						rect = {x - halo_radius, y - halo_radius, x + halo_radius, y + halo_radius},
						color = {0, 0, 0, 0},
						border_color = kit.with_opacity([4]f32{1, 1, 1, 1}, halo_alpha * point_opacity),
						border_width = ui.to_px(PLOT_POINT_HALO_WIDTH_PT),
						corner_radius = {halo_radius, halo_radius, halo_radius, halo_radius},
						clip = clip_px,
					},
				)
			}

			type_color := band_type_color(band.type)
			rim_alpha: f32 = 1.0 if is_chosen || is_hovered else 0.9
			border_pt: f32 = 1.5
			render.push(
				{
					rect = {x - radius, y - radius, x + radius, y + radius},
					color = kit.with_opacity(PLOT_POINT_FILL, band_opacity),
					border_color = kit.with_opacity(type_color, band_opacity * rim_alpha),
					border_width = ui.to_px(border_pt),
					corner_radius = {radius, radius, radius, radius},
					clip = clip_px,
				},
			)
			inner := radius - ui.to_px(border_pt)
			// Left fills the left half, right fills the right half, and both fills both halves.
			for side in ([2]engine.Band_Channel{.Left, .Right}) {
				if band.channel != .Both && band.channel != side do continue
				half_clip := clip_px
				if side == .Left do half_clip.z = min(clip_px.z, x)
				else do half_clip.x = max(clip_px.x, x)
				render.push(
					{
						rect = {x - inner, y - inner, x + inner, y + inner},
						color = kit.with_opacity(layer_channel_color(role, side), band_opacity),
						corner_radius = {inner, inner, inner, inner},
						clip = half_clip,
					},
				)
			}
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
	edge_color := [4]f32{1, 1, 1, 0.72 * opacity}
	fill_color := [4]f32{0, 0, 0, 0.35 * opacity}

	sides := [2]f32{-1, 1}
	for side in sides {
		center := x + side * offset
		render.push(
			{
				rect = {center - half, y - half, center + half, y + half},
				color = fill_color,
				border_color = edge_color,
				border_width = ui.to_px(1.25),
				corner_radius = {2, 2, 2, 2},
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
	focus := focus_layer()
	if focus < 0 do return
	role := Layer_Role(focus)
	slot := &config.layers[focus]
	if !slot.has_layer do return

	best_distance := ui.to_px(PLOT_POINT_HIT_PT)
	range_hz := ZOOM_RANGES_HZ[int(plot_state.zoom)]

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
	// Partial-alpha segments meet without overlapping: overlapping caps double-blend into a beaded line.
	is_opaque := color[3] >= 0.999
	reach := half_thickness if is_opaque else 0
	corner := half_thickness if is_opaque else 0

	// Each opaque end reaches half the thickness past its point, so joints between segments stay full width.
	render.push(
		{
			rect = {
				center.x - length / 2 - reach,
				center.y - half_thickness,
				center.x + length / 2 + reach,
				center.y + half_thickness,
			},
			color = color,
			corner_radius = {corner, corner, corner, corner},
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

// Call it with a band's row: while the pointer is over it, the graph highlights that band's point.
// The row sits inside the layer group, so this also cancels the group's layer hover.
mark_band_hover :: proc(box: ^ui.Box, ref: Band_Ref) {
	if ui.signal(box).is_hovered {
		plot_state.hovered_point_next = ref
		plot_state.has_hovered_point_next = true
		plot_state.hovered_layer_next = -1
	}
}

PLOT_POINT_FILL := [4]f32{0.09, 0.09, 0.1, 1}
PLAYED_L_COLOR := [4]f32{0x3f / 255.0, 0xff / 255.0, 0xb0 / 255.0, 1}
PLAYED_R_COLOR := [4]f32{0xff / 255.0, 0x7a / 255.0, 0x3d / 255.0, 1}
// Each layer's own L (light) and R (deep) channel colours, so a dot never borrows the global result colours.
LAYER_L_COLORS := [3][4]f32 {
	{0xc6 / 255.0, 0xd0 / 255.0, 0xff / 255.0, 1},
	{0xff / 255.0, 0xe6 / 255.0, 0xa3 / 255.0, 1},
	{0xff / 255.0, 0xc4 / 255.0, 0xd6 / 255.0, 1},
}
LAYER_R_COLORS := [3][4]f32 {
	{0x5f / 255.0, 0x72 / 255.0, 0xe6 / 255.0, 1},
	{0xd1 / 255.0, 0x9a / 255.0, 0x00 / 255.0, 1},
	{0xe0 / 255.0, 0x4a / 255.0, 0x7a / 255.0, 1},
}
PLOT_POINT_HALO_GAP_PT :: 2.0
PLOT_POINT_HALO_WIDTH_PT :: 1.25
POINT_NUMBER_PILL_WIDTH_PT :: 17.0
POINT_NUMBER_DIGIT_WIDTH_PT :: 5.5
POINT_NUMBER_PILL_HEIGHT_PT :: 14.0
POINT_NUMBER_GAP_PT :: 5.0
POINT_NUMBER_BG := [4]f32{0x1c / 255.0, 0x1d / 255.0, 0x22 / 255.0, 1}
POINT_NUMBER_TEXT := [4]f32{0xe8 / 255.0, 0xe8 / 255.0, 0xea / 255.0, 1}
LAYER_CURVE_HIT_PT :: 6.0
CHANNEL_LABEL_INSET_PT :: 10.0
CHANNEL_LABEL_WIDTH_PT :: 14.0
CHANNEL_LABEL_HEIGHT_PT :: 14.0
POINT_NUMBER_CLEAR_WIDTH_PT :: 22.0
POINT_NUMBER_CLEAR_HEIGHT_PT :: 28.0

// A side whose response stays at 0 dB across the range is flat, so its curve and label add nothing.
channel_curve_is_flat :: proc(samples_db: ^[PLOT_CURVE_POINT_COUNT]f64) -> bool {
	for value in samples_db do if abs(value) > 0.01 do return false

	return true
}

// A played side draws its curve and label only when its response is not flat.
channel_shown :: proc(paint: ^Plot_Paint, channel: engine.Band_Channel) -> bool {
	if channel == .Left do return paint.has_left_channel
	if channel == .Right do return paint.has_right_channel
	return true
}

// The layer the graph shows when nothing is hovered: the chosen band's layer, else the first on layer with bands.
active_layer :: proc() -> int {
	if state.has_chosen_band {
		if _, ok := find_band(&config, state.chosen_band); ok do return int(state.chosen_band.role)
	}
	fallback := -1
	for role in LAYER_ROLES {
		slot := &config.layers[int(role)]
		if !slot.has_layer || len(slot.layer.bands) == 0 do continue
		if slot.layer.on do return int(role)
		if fallback < 0 do fallback = int(role)
	}

	return fallback
}

// Only one layer draws its curve and points: a hovered band's layer, the hovered layer, or the active layer.
focus_layer :: proc() -> int {
	if plot_state.has_hovered_point {
		if _, ok := find_band(&config, plot_state.hovered_point); ok do return int(plot_state.hovered_point.role)
	}
	if plot_state.hovered_layer >= 0 do return plot_state.hovered_layer
	return active_layer()
}

// Points stay out of the way until the graph is hovered, a layer or band is hovered, or a band is chosen in Tune.
show_plot_points :: proc() -> bool {
	if plot_state.is_graph_hovered || plot_state.hovered_layer >= 0 || plot_state.has_hovered_point do return true
	return state.tab == "tune" && state.has_chosen_band
}

layer_channel_color :: proc(role: Layer_Role, channel: engine.Band_Channel) -> [4]f32 {
	return LAYER_R_COLORS[int(role)] if channel == .Right else LAYER_L_COLORS[int(role)]
}

// Faint when no layer curve is highlighted.
layer_curve_alpha :: proc(role: Layer_Role) -> f32 {
	_ = role
	return 0.28
}

// The played result is the highlight by default. Inspecting a layer, point or row drops it far back so that layer's curves read; a chosen band alone keeps it as context.
played_curve_alpha :: proc(channel: engine.Band_Channel) -> f32 {
	alpha: f32 = 1.0
	if plot_state.hovered_layer >= 0 || plot_state.has_hovered_point {
		alpha = 0.2
	} else if state.tab == "tune" && state.has_chosen_band {
		alpha = 0.6
	}
	if plot_state.hovered_channel != .Both {
		if channel != .Both && channel != plot_state.hovered_channel do alpha *= 0.3
	}

	return alpha
}

// The shown layer's own curve, when it passes within LAYER_CURVE_HIT_PT of the pointer.
find_layer_curve_at :: proc(
	pointer_y: f32,
	pointer_hz: f64,
	rect: [4]f32,
) -> (
	role: Layer_Role,
	ok: bool,
) {
	if !state.is_power_on || state.is_comparing || state.is_solo_on do return

	focus := focus_layer()
	if focus < 0 do return
	slot := &config.layers[focus]
	if !slot.has_layer || !slot.layer.on do return

	hz := []f64{pointer_hz}
	magnitude := []f64{0}
	curve_db: f64 = 0
	for band in slot.layer.bands {
		render_band, is_valid, _ := engine.to_render_band(to_config_band(band))
		if !band.on || !is_valid do continue

		engine.render_band_response(render_band, 48_000, hz, magnitude)
		curve_db += 20 * math.log10(max(magnitude[0], 1e-9))
	}

	if abs(to_db_px(curve_db, rect) - pointer_y) <= LAYER_CURVE_HIT_PT {
		return Layer_Role(focus), true
	}

	return
}
