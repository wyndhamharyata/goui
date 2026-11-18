package kit

import "../ui"

// Press darkens one step past hover; a gray fill moves toward the text color instead.
_FILL_HOVER_DARKEN :: 0.15
_FILL_PRESS_DARKEN :: 0.3

_BUTTON_HOVER_ALPHA :: 0.14
_BUTTON_PRESS_ALPHA :: 0.2

_DISABLED_OPACITY :: 0.5

// The symbol an icon-only button draws at each size.
_ICON_SIZES := [Size]f32 {
	.Medium = 16,
	.Small  = 14,
	.Large  = 18,
}

_Button_Metrics :: struct {
	height, icon_size, padding: f32,
}

_button_metrics := [Size]_Button_Metrics {
	.Medium = {_BUTTON_HEIGHT, 12, 16},
	.Small  = {26, 11, 12},
	.Large  = {40, 14, 20},
}

// icon is an SF Symbol name. A zero icon_color uses the label color, and a zero icon_size follows size
// (14, 16 or 18 points). A button with no visible label is square. Disabled buttons fade and ignore clicks.
button :: proc(
	id: string,
	label := "",
	icon := "",
	tone := Tone.Base,
	variant := Variant.Solid,
	size := Size.Medium,
	// Only for an icon with no label; 0 follows size: 14, 16 or 18 points.
	icon_size: f32 = 0,
	icon_color: [4]f32 = {},
	is_disabled := false,
	style: ui.Style = {},
	// VoiceOver reads the label, and the tooltip shows it on hover.
	is_label_hidden := false,
) -> ui.Signal {
	metrics := _button_metrics[size]
	font_size := _font_sizes[size].button
	is_icon_only := label == "" || is_label_hidden
	look, hover_text, symbol_size := _to_button_look(metrics, size, tone, variant, icon, icon_size, is_disabled, is_icon_only)
	box := ui.box(id, ui.merge(look, style))

	signal := as_button(box, label, is_disabled)

	color := hover_text if !is_disabled && box._hot_fraction > 0.5 else look.text_color

	if ui.scope(box) {
		if icon != "" do icon_box(icon, symbol_size, icon_color if icon_color.a > 0 && !is_disabled else color)
		if !is_icon_only {
			ui.box("", {text_color = color, font_size = font_size, font_weight = .Semibold}, label)
		}
	}
	if is_label_hidden && label != "" do tooltip(box, label)

	return signal
}

// The button's look, its label color on hover, and the size of its icon.
_to_button_look :: proc(
	metrics: _Button_Metrics,
	size: Size,
	tone: Tone,
	variant: Variant,
	icon: string,
	icon_size: f32,
	is_disabled, is_icon_only: bool,
) -> (
	look: ui.Style,
	hover_text: [4]f32,
	symbol_size: f32,
) {
	look, hover_text = _tone_style(tone, variant)
	if is_disabled do look = _to_disabled_style(look)

	look.axis = .X
	look.align = .Center
	look.justify = .Center
	symbol_size = _set_button_size(&look, metrics, size, icon, icon_size, is_icon_only)

	return
}

// Disabled buttons fade, and hold their fill while hovered or pressed.
_to_disabled_style :: proc(look: ui.Style) -> ui.Style {
	look := look
	look.bg = with_opacity(look.bg, _DISABLED_OPACITY)
	look.border_color = with_opacity(look.border_color, _DISABLED_OPACITY)
	look.hover_bg, look.press_bg = look.bg, look.bg
	look.text_color = with_opacity(colors.base_content, 0.5)

	return look
}

// Sizes the look, and returns the icon's size.
_set_button_size :: proc(look: ^ui.Style, metrics: _Button_Metrics, size: Size, icon: string, icon_size: f32, is_icon_only: bool) -> f32 {
	if !is_icon_only {
		// An icon needs less left padding to look even with the label's right edge.
		left_padding := metrics.padding
		if icon != "" do left_padding -= 2
		look.height = ui.points(metrics.height)
		look.gap = 6
		look.padding = {left_padding, 0, metrics.padding, 0}
		look.corner_radius = shape.radius_field * metrics.height / _BUTTON_HEIGHT

		return metrics.icon_size
	}

	symbol_size := icon_size
	if symbol_size <= 0 do symbol_size = _ICON_SIZES[size]
	side := symbol_size + 2 * ICON_BUTTON_PADDING
	look.width = ui.points(side)
	look.height = ui.points(side)
	look.corner_radius = shape.radius_field - _FIELD_INSET_RADIUS

	return symbol_size
}
