package kit

import "../ui"

// What a control means; Base is a plain gray control.
Tone :: enum {
	Base,
	Primary,
	Secondary,
	Accent,
	Neutral,
	Info,
	Success,
	Warning,
	Error,
}

// Solid is a filled control, Soft a light fill, Outline a border that fills on hover, Ghost neither.
Variant :: enum {
	Solid,
	Soft,
	Outline,
	Ghost,
}

// The tone's color, and the color of text and icons on it.
tone_colors :: proc(tone: Tone) -> (fill, content: [4]f32) {
	switch tone {
	case .Base:
		fill, content = colors.base_content, colors.base_100
	case .Primary:
		fill, content = colors.primary, colors.primary_content
	case .Secondary:
		fill, content = colors.secondary, colors.secondary_content
	case .Accent:
		fill, content = colors.accent, colors.accent_content
	case .Neutral:
		fill, content = colors.neutral, colors.neutral_content
	case .Info:
		fill, content = colors.info, colors.info_content
	case .Success:
		fill, content = colors.success, colors.success_content
	case .Warning:
		fill, content = colors.warning, colors.warning_content
	case .Error:
		fill, content = colors.error, colors.error_content
	}

	return
}

// hover_text colors the label on hover, when an Outline control fills with its tone.
_tone_style :: proc(tone: Tone, variant: Variant) -> (style: ui.Style, hover_text: [4]f32) {
	fill, content := tone_colors(tone)
	solid := _to_solid_style(tone, fill, content)

	switch variant {
	case .Solid:
		style = solid
	case .Soft:
		style = _to_soft_style(fill)
	case .Outline:
		return _to_outline_style(tone, fill, solid)
	case .Ghost:
		style = _to_ghost_style(fill)
	}

	return style, style.text_color
}

_BASE_OUTLINE_OPACITY :: 0.25

_to_solid_style :: proc(tone: Tone, color, content: [4]f32) -> ui.Style {
	// A solid Base control is the plain gray one, not a base_content fill.
	if tone == .Base {
		return {
			bg         = with_opacity(color, HOVER_OPACITY),
			hover_bg   = with_opacity(color, _BUTTON_HOVER_ALPHA),
			press_bg   = with_opacity(color, _BUTTON_PRESS_ALPHA),
			text_color = color,
		}
	}

	return {
		bg         = color,
		hover_bg   = _to_darker(color, _FILL_HOVER_DARKEN),
		press_bg   = _to_darker(color, _FILL_PRESS_DARKEN),
		text_color = content,
	}
}

_to_soft_style :: proc(color: [4]f32) -> ui.Style {
	return {
		bg         = with_opacity(color, SOFT_OPACITY),
		hover_bg   = with_opacity(color, _SOFT_HOVER_OPACITY),
		press_bg   = with_opacity(color, _SOFT_PRESS_OPACITY),
		text_color = color,
	}
}

_to_outline_style :: proc(tone: Tone, color: [4]f32, solid: ui.Style) -> (style: ui.Style, hover_text: [4]f32) {
	style = solid
	style.bg = {}
	style.border_width = shape.border
	style.text_color = color
	style.border_color = color
	if tone == .Base do style.border_color = with_opacity(color, _BASE_OUTLINE_OPACITY)

	return style, solid.text_color
}

_to_ghost_style :: proc(color: [4]f32) -> ui.Style {
	return {
		hover_bg   = with_opacity(colors.base_content, HOVER_OPACITY),
		press_bg   = with_opacity(colors.base_content, SELECTED_OPACITY),
		text_color = color,
	}
}

// The tone's color, a step darker while held or hovered.
_to_state_fill :: proc(color: [4]f32, signal: ui.Signal) -> [4]f32 {
	if signal.is_held do return _to_darker(color, _FILL_PRESS_DARKEN)
	if signal.is_hovered do return _to_darker(color, _FILL_HOVER_DARKEN)

	return color
}

// Half opaque at rest, more on hover, solid while held.
_to_state_border :: proc(signal: ui.Signal) -> [4]f32 {
	if signal.is_held do return colors.base_content
	if signal.is_hovered do return with_opacity(colors.base_content, 0.7)

	return with_opacity(colors.base_content, 0.5)
}

// Least WCAG contrast for text and icons against the color under them. 3 is AA for large text;
// Increase Contrast raises it to at least 4.5, AA for body text.
min_contrast: f32 = 3
