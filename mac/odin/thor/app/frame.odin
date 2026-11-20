package app

import "../dev"
import "../font"
import "../icon"
import "../images"
import "../kit"
import "../platform"
import "../render"
import "../ui"
import "base:runtime"
import "core:log"
import "core:time"

// Builds twice when the size, zoom or input changed and draws the second, so the screen shows the state.
_run_settled :: proc() -> bool {
	window := _find_by_platform(platform.current_window())
	if window == nil do return false

	_use_window(window)
	_remove_closed()
	context.temp_allocator = runtime.arena_allocator(&window._temp)
	_apply_zoom_events(platform.list_events())

	window._frame_start = platform.now()
	layout_size := native_window.size / zoom
	if layout_size == window._layout_size && len(native_window.events) == 0 do return window._on_frame()

	// The first build lays out and uses the events; the second draws what the app built.
	window._layout_size = layout_size
	window._is_unseen = true
	window._on_frame()
	window._is_unseen = false
	clear(&native_window.events)

	return window._on_frame()
}

_run_frame :: proc() -> bool {
	begin_frame()
	_current._frame()
	dev.build_frame_time(FRAME_TIME_COLOR)

	return end_frame()
}

// Starts a frame for an app with its own frame proc. Returns the time since the last frame.
begin_frame :: proc() -> (since_last: time.Duration) {
	window := _current
	free_all(context.temp_allocator)
	if window.id == MAIN_WINDOW do dev._apply_test_typing()

	start := platform.now()
	since_last = time.tick_diff(window._last_frame, start)
	window._last_frame = start
	if !window._is_unseen do dev.begin_frame(start)

	render.begin_frame(native_window.size * native_window.scale)
	font.begin_frame()
	images.begin_frame()
	icon.begin_frame()

	events := platform.list_events()
	_apply_theme(events)
	_set_window_bg(window)
	ui._begin_frame(native_window.size, native_window.scale, zoom, f32(time.duration_seconds(since_last)), events)
	window.size = ui.window_size()
	if window.id == MAIN_WINDOW && !window._is_unseen do dev._bench_scroll()
	_apply_frame_look(events)
	dev._apply_inspector_keys(events)

	// The capture reads boxes only, so an opaque window also paints its color in the root box.
	if !window._is_blurred do ui.current_parent().style.bg = kit.colors.base_100

	return since_last
}

// Returns true while the window needs another frame.
end_frame :: proc() -> bool {
	window := _current
	_hide_status_panel_on_escape(window)
	dev.build_inspector()
	ui._end_frame()
	dev._read_inspector_tree()
	if window._is_unseen do return true

	platform.remove_unbuilt_status_items(native_window)
	if window.kind == .Status_Panel do platform.set_mouse_through(native_window, ui._state._is_pointer_through)
	_update_native_window()

	is_bench_done := dev.end_frame(window._frame_start)

	render.end_frame(native_window.drawable)
	dev._mark_startup(!ui._is_frame_requested())
	if is_bench_done do dev.end_bench()

	return dev.is_bench || ui._is_frame_wanted() || font._is_redraw_needed() || icon._is_redraw_needed() || images.is_animating()
}

// What the boxes of this frame draw with, before the app builds them.
_apply_frame_look :: proc(events: []platform.Event) {
	ui._default_text_color = kit.colors.base_content
	ui._is_glass_shown = !platform.is_headless() && !ui.preferences().is_reducing_transparency
	ui._glass_fallback = kit.colors.base_100
	// Windows with a screen render in Display P3; snapshots stay in sRGB.
	mode: render.Color_Mode
	if kit.is_blending_linear do mode += {.Linear}
	if !platform.is_headless() do mode += {.P3}
	render.set_color_mode(mode)

	if ui.preferences().is_increasing_contrast {
		ui._min_contrast = max(kit.min_contrast, 4.5)
	} else {
		ui._min_contrast = kit.min_contrast
	}
	ui._focus_ring_color = kit.with_opacity(kit.colors.primary, kit._FOCUS_BORDER_ALPHA)

	kit._apply_text_events(events)
}

// AppKit paints the window in this color until the boxes cover it.
_set_window_bg :: proc(window: ^Window) {
	if window._bg == kit.colors.base_100 do return

	platform.set_bg(kit.colors.base_100)
	window._bg = kit.colors.base_100
}

// What AppKit and the GPU need from the frame before it is presented.
_update_native_window :: proc() {
	if native_window.a11y.is_wanted do _update_a11y()
	platform.set_glass(native_window, ui._state._glass_areas[:])
	kit._finish_text_fields()
	// AppKit resets to the arrow at the window's edges, so set the shape each frame.
	if ui.pointer_pos().x >= 0 do platform.set_cursor(ui._cursor())
	frame_count += 1
}

// thor's warnings go to context.logger; an app that set none still sees them in the console.
_to_logger :: proc() -> runtime.Logger {
	if context.logger.procedure != runtime.default_logger_proc do return context.logger

	return log.create_console_logger(.Warning)
}

// A status panel closes on Escape as a menu does, once no popover or field took the key.
_hide_status_panel_on_escape :: proc(window: ^Window) {
	is_escape_free := ui.is_key_pressed(.Escape) && kit._window.escape_frame != ui._state._frame_index
	if window.kind == .Status_Panel && is_escape_free do platform.hide_window(native_window)
}
