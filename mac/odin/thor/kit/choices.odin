package kit

import "../ui"

_SEGMENT_INSET :: 2

// How much base_content tints a Dark selected segment over its track.
_RAISED_SEGMENT_OPACITY :: 0.12

// The control keeps id and shows label and icon: a select, segmented, combobox, menu, or palette row.
Option :: struct {
	id:          string,
	label:       string,
	icon:        string,
	// A shortcut or note shown faintly at the right of a menu or palette row.
	hint:        string,
	is_disabled: bool,
}

// Also for tabs. selected^ keeps option ids, so they must outlive the frame.
// A zero width fits the options. size matches kit.button's heights. Sets is_changed when selected^ changes.
segmented :: proc(
	id: string,
	selected: ^string,
	options: []Option,
	tone := Tone.Base,
	size := Size.Medium,
	width := ui.Length{},
) -> ui.Signal {
	track_width := ui.Length{}
	if width != {} do track_width = width
	track_look := ui.Style {
		width         = track_width,
		height        = ui.points(_button_metrics[size].height),
		axis          = .X,
		padding       = _SEGMENT_INSET,
		corner_radius = shape.radius_field,
		bg            = with_opacity(colors.base_content, HOVER_OPACITY),
		flags         = {.Arrow_Keys},
	}
	track := ui.box(id, track_look)
	is_changed := false

	if ui.scope(track) {
		// The selection is a pill that springs to the picked segment's place from the last frame.
		// Until that place exists, the segment fills itself instead.
		picked := ui._find_box_with_key(ui._to_key(selected^, track._seed))
		has_pill := picked != nil && picked.rect.z > picked.rect.x
		if has_pill do _build_selection_pill(track, picked, tone)

		for option in options {
			// The first change this frame wins; the segments after it only draw.
			changed := _build_segment(option, selected, tone, size, width, has_pill, is_taking_input = !is_changed)
			is_changed = is_changed || changed
		}
	}

	signal := ui.signal(track)
	signal.is_changed = is_changed

	return signal
}

_build_selection_pill :: proc(track, picked: ^ui.Box, tone: Tone) {
	color, _ := tone_colors(tone)
	pill := ui.Style {
		width         = ui.points(picked.rect.z - picked.rect.x),
		height        = ui.points(picked.rect.w - picked.rect.y),
		pos           = {picked.rect.x - track.rect.x, picked.rect.y - track.rect.y},
		corner_radius = shape.radius_field - _SEGMENT_INSET,
		bg            = _to_raised_fill() if tone == .Base else color,
		border_width  = shape.border if tone == .Base else 0,
		border_color  = colors.line,
		motion        = motion.normal,
		flags         = {.Floating},
	}
	ui.box("selection_pill", pill)
}

_build_segment :: proc(option: Option, selected: ^string, tone: Tone, size: Size, width: ui.Length, has_pill: bool, is_taking_input: bool) -> bool {
	font_size := _font_sizes[size].button
	// A segment's sides are 4 points narrower than a button's, as the track already insets it.
	side := _button_metrics[size].padding - 4
	segment_width := ui.Length{}
	if width != {} do segment_width = ui.fill()
	look := ui.Style {
		width         = segment_width,
		height        = ui.fill(),
		axis          = .X,
		align         = .Center,
		justify       = .Center,
		gap           = 6,
		padding       = {side, 0, side, 0},
		corner_radius = shape.radius_field - _SEGMENT_INSET,
		hover_bg      = with_opacity(colors.base_content, HOVER_OPACITY),
		press_bg      = with_opacity(colors.base_content, SELECTED_OPACITY),
	}
	segment := ui.box(option.id, look)

	is_changed := false
	if is_taking_input do is_changed = as_choice(segment, selected, option.id, option.label, .Tab, option.is_disabled).is_changed

	text_color := _style_segment(segment, option, selected^ == option.id, tone, has_pill)
	if ui.scope(segment) {
		if option.icon != "" do icon_box(option.icon, font_size, text_color)
		ui.box("", {text_color = text_color, font_size = font_size, font_weight = .Medium}, option.label)
	}

	return is_changed
}

// Colors the segment's label, and fills the segment itself until the pill exists.
_style_segment :: proc(segment: ^ui.Box, option: Option, is_on: bool, tone: Tone, has_pill: bool) -> [4]f32 {
	color, content := tone_colors(tone)
	text_color := with_opacity(colors.base_content, 0.7)
	if segment._hot_fraction > 0.5 do text_color = colors.base_content
	if option.is_disabled do text_color = with_opacity(colors.base_content, 0.35)
	if !is_on do return text_color

	text_color = colors.base_content if tone == .Base else content
	// Base raises the selected segment like a card; a tone fills it instead.
	if !has_pill && tone == .Base {
		segment.style.bg = _to_raised_fill()
		segment.style.border_width = shape.border
		segment.style.border_color = colors.line
	} else if !has_pill {
		segment.style.bg = color
	}
	segment.style.hover_bg = segment.style.bg
	segment.style.press_bg = segment.style.bg

	return text_color
}

_to_option_label :: proc(options: []Option, id: string) -> string {
	for option in options {
		if option.id == id do return option.label
	}

	return ""
}

// The selected Base segment's fill, raised above its track on any surface. In Dark it tints the track
// lighter; the popover color alone is darker than a track that sits in a popover.
_to_raised_fill :: proc() -> [4]f32 {
	is_dark := ui._to_luminance(colors.base_content) > ui._to_luminance(colors.base_100)
	if is_dark do return with_opacity(colors.base_content, _RAISED_SEGMENT_OPACITY)

	return colors.popover
}
