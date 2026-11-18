package kit

import "../platform"
import "../ui"
import "core:strings"
import "core:time"

_TOAST_DURATION :: 2500 * time.Millisecond

_TOAST_FADE_DURATION :: 300 * time.Millisecond

_TOAST_PADDING :: 14

_TOAST_MARGIN :: 12

_TOAST_ICON_SIZE :: 14

_Toast :: struct {
	text:     string,
	tone:     Tone,
	shown_at: time.Tick,
}

// A non-Base tone colors the edge; Info, Success, Warning, and Error also add their icon.
show_toast :: proc(text: string, tone := Tone.Base) {
	_keep_state(_window)
	delete(_window.toast.text, _heap)
	_window.toast.text = strings.clone(text, _heap)
	_window.toast.tone = tone
	_window.toast.shown_at = platform.now()
}

_TOAST_ICONS := [Tone]string {
	.Base      = "",
	.Primary   = "",
	.Secondary = "",
	.Accent    = "",
	.Neutral   = "",
	.Info      = "info.circle.fill",
	.Success   = "checkmark.circle.fill",
	.Warning   = "exclamationmark.triangle.fill",
	.Error     = "xmark.octagon.fill",
}

// Shows the toast from show_toast; call it last in each window's frame.
toast :: proc(bottom_margin: f32 = 0) {
	if _window.toast.text == "" do return

	elapsed := time.tick_diff(_window.toast.shown_at, platform.now())
	if elapsed > _TOAST_DURATION {
		delete(_window.toast.text, _heap)
		_window.toast.text = ""
		return
	}

	_build_toast_box(bottom_margin, elapsed)
	_schedule_toast_frame(elapsed)
}

_build_toast_box :: proc(bottom_margin: f32, elapsed: time.Duration) {
	opacity := min(1, f32(_TOAST_DURATION - elapsed) / f32(_TOAST_FADE_DURATION))
	root := ui.current_parent()
	window_size := [2]f32{root.style.width.value, root.style.height.value}
	icon := _TOAST_ICONS[_window.toast.tone]
	gap: f32 = 8
	width := measure_text(_window.toast.text, SMALL_TEXT_SIZE) + 2 * _TOAST_PADDING
	if icon != "" do width += _TOAST_ICON_SIZE + gap
	top := window_size.y - bottom_margin - _TOAST_MARGIN - _BUTTON_HEIGHT
	tone_color, _ := tone_colors(_window.toast.tone)
	edge := tone_color if _window.toast.tone != .Base else colors.line

	toast := ui.box(
		"toast",
		{
			width = ui.points(width),
			height = ui.points(_BUTTON_HEIGHT),
			axis = .X,
			align = .Center,
			gap = gap,
			padding = {_TOAST_PADDING, 0, _TOAST_PADDING, 0},
			corner_radius = shape.radius_box,
			bg = colors.popover,
			border_width = shape.border,
			border_color = edge,
			fade = 1 - opacity,
			pos = {(window_size.x - width) / 2, top},
			flags = {.Floating},
		},
	)
	toast.role, toast.label = .Toast, _window.toast.text
	if ui.scope(toast) {
		if icon != "" do icon_box(icon, _TOAST_ICON_SIZE, tone_color)
		ui.box("", {text_color = colors.base_content, font_size = SMALL_TEXT_SIZE}, _window.toast.text)
	}
}

// Request one frame when the fade starts, then every frame of the fade.
_schedule_toast_frame :: proc(elapsed: time.Duration) {
	fade_start := _TOAST_DURATION - _TOAST_FADE_DURATION
	if elapsed < fade_start {
		ui.request_frame_after(fade_start - elapsed)
	} else {
		platform._request_frame()
	}
}
