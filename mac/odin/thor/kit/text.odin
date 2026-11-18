package kit

import "../font"
import "../ui"

// A font size and its line height, in points. Other sizes keep the font's own line height.
Line_Height :: struct {
	font_size:   f32,
	line_height: f32,
}

line_heights := []Line_Height{{12, 16}, {13, 18}, {15, 20}, {28, 36}}

// One line that truncates, or with fit = .Wrap lines that wrap at its width. A zero color takes the theme's text color.
// A zero line_height takes the line height paired with font_size.
text :: proc(
	text: string,
	color: [4]f32 = {},
	font_size: f32 = 13,
	weight := font.Weight.Regular,
	width := ui.Length{.Fill, 1},
	align := ui.Align.Start,
	line_height: f32 = 0,
	fit := ui.Text_Fit.Truncate,
) -> ui.Signal {
	style := _to_text_style(color, font_size, weight, width, align, line_height, fit)

	return ui.signal(ui.box("", style, text))
}

// A page title at Medium, or a section title at Small. A zero color takes the theme's text color.
heading :: proc(text: string, size := Size.Medium, color: [4]f32 = {}, fit := ui.Text_Fit.Truncate) -> ui.Signal {
	weight := font.Weight.Bold
	if size == .Small do weight = .Semibold
	style := _to_text_style(color, _font_sizes[size].heading, weight, fit = fit)

	return ui.signal(ui.box("", style, text))
}

// A description or caption: base_content at 70 percent, wrapped at its width, or one line with fit = .Truncate.
description :: proc(text: string, size := Size.Medium, width := ui.Length{.Fill, 1}, fit := ui.Text_Fit.Wrap) -> ui.Signal {
	// A width that fits the text never wraps, so asking for a wrap there only warns.
	shown_fit := fit
	if width.kind == .Fit && fit == .Wrap do shown_fit = .Truncate
	color := with_opacity(colors.base_content, 0.7)
	style := _to_text_style(color, _font_sizes[size].description, .Regular, width = width, fit = shown_fit)

	return ui.signal(ui.box("", style, text))
}

_to_text_style :: proc(
	color: [4]f32,
	font_size: f32,
	weight: font.Weight,
	width := ui.Length{.Fill, 1},
	align := ui.Align.Start,
	line_height: f32 = 0,
	fit := ui.Text_Fit.Truncate,
) -> ui.Style {
	line := line_height
	if line <= 0 do line = to_line_height(font_size)

	return {
		width       = width,
		text_color  = color,
		text_align  = align,
		font_size   = font_size,
		font_weight = weight,
		line_height = line,
		text_fit    = fit,
	}
}

// The width in points of one line of text in the system font.
measure_text :: proc(text: string, font_size: f32, weight := font.Weight.Regular) -> f32 {
	if text == "" do return 0

	return(
		font.shape_text(text, font.system_font(weight, ui.to_px(font_size))).size_px.x /
		ui.to_px(1) \
	)
}

// The line height for a font size in line_heights, or 0 for the font's own.
to_line_height :: proc(font_size: f32) -> f32 {
	for pair in line_heights {
		if pair.font_size == font_size do return pair.line_height
	}

	return 0
}
