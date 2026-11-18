package font

import "../mac"
import "core:hash"
import "core:math"

Placed_Glyph :: struct {
	font_index:  u16,
	glyph:       mac.Glyph,
	x_px:        f32,
	// A UTF-16 index, as CoreText counts.
	utf16_index: int,
}

Shaped_Line :: struct {
	glyphs:        []Placed_Glyph,
	width_px:      f32,
	baseline_y_px: f32,
	utf16_range:   [2]int,
}

Shaped_Text :: struct {
	lines:           []Shaped_Line,
	size_px:         [2]f32,
	last_used_frame: int,
}

Text_Fit :: enum {
	None,
	Wrap,
	Truncate,
}

// kCTLineTruncationEnd
_TRUNCATE_END :: 1

shape_text :: proc(
	text: string,
	font: Font,
	max_width_px: f32 = 0,
	text_fit := Text_Fit.Wrap,
	// 0 uses the font's own line height.
	line_height_px: f32 = 0,
) -> ^Shaped_Text {
	_keep_state()
	line_height := line_height_px
	if !(line_height_px > 0) do line_height = font.line_height_px

	key :=
		hash.fnv64a(transmute([]u8)text) ~
		(u64(mac.CFHash(mac.Type_Ref(font.ct_font))) * 31) ~
		(u64(max_width_px) << 40) ~
		(u64(text_fit) << 62) ~
		(u64(line_height_px) * 0x9e3779b97f4a7c15)

	if shaped, ok := _state.shaped[key]; ok {
		shaped.last_used_frame = _state.frame_index
		return shaped
	}

	_keep_state()
	shaped := new(Shaped_Text, _state.allocator)
	shaped.last_used_frame = _state.frame_index
	_state.shaped[key] = shaped

	cf_text: mac.String_Ref
	if len(text) > 0 do cf_text = mac.to_cf_string(text)

	if cf_text == nil {
		shaped.size_px = {0, line_height}
		return shaped
	}
	defer mac.CFRelease(cf_text)

	attributes := _to_attributes(font)
	defer mac.CFRelease(attributes)
	attributed := mac.CFAttributedStringCreate(nil, cf_text, attributes)
	defer mac.CFRelease(attributed)

	lines := make([dynamic]Shaped_Line, 0, 4, _state.allocator)
	if max_width_px > 0 && text_fit == .Wrap {
		_append_wrapped_lines(&lines, attributed, cf_text, font, max_width_px, line_height)
	} else if line, ok := _to_unwrapped_line(attributed, attributes, font, max_width_px, line_height); ok {
		append(&lines, line)
	}

	width: f32
	for line in lines do width = max(width, line.width_px)

	shaped.lines = lines[:]
	shaped.size_px = {width, f32(len(lines)) * line_height}

	return shaped
}

// The attributes of the text: every character is drawn with font.
_to_attributes :: proc(font: Font) -> mac.Dictionary_Ref {
	keys := []mac.Type_Ref{mac.Type_Ref(mac.kCTFontAttributeName)}
	values := []mac.Type_Ref{mac.Type_Ref(font.ct_font)}

	return mac.make_dictionary(keys, values)
}

// Appends the text broken at max_width_px, one line for each row.
_append_wrapped_lines :: proc(
	lines: ^[dynamic]Shaped_Line,
	attributed: mac.Attributed_String_Ref,
	cf_text: mac.String_Ref,
	font: Font,
	max_width_px, line_height: f32,
) {
	typesetter := mac.CTTypesetterCreateWithAttributedString(attributed)
	defer mac.CFRelease(typesetter)

	utf16_count := mac.CFStringGetLength(cf_text)
	for start := 0; start < utf16_count; {
		count := mac.CTTypesetterSuggestLineBreak(typesetter, start, f64(max_width_px))
		if count <= 0 do break

		ct_line := mac.CTTypesetterCreateLine(typesetter, {start, count})
		top_y := f32(len(lines^)) * line_height
		append(lines, _to_shaped_line(ct_line, font, top_y, line_height))
		mac.CFRelease(ct_line)
		start += count
	}
}

// The whole text on one line, cut to max_width_px when it is too wide.
_to_unwrapped_line :: proc(
	attributed: mac.Attributed_String_Ref,
	attributes: mac.Dictionary_Ref,
	font: Font,
	max_width_px, line_height: f32,
) -> (line: Shaped_Line, ok: bool) {
	ct_line := mac.CTLineCreateWithAttributedString(attributed)
	defer mac.CFRelease(ct_line)

	// macOS won't truncate below its ellipsis width; it returns no line at all.
	is_fitting := f32(mac.CTLineGetTypographicBounds(ct_line, nil, nil, nil)) <= max_width_px
	if max_width_px <= 0 || is_fitting {
		return _to_shaped_line(ct_line, font, 0, line_height), true
	}

	truncated := _make_truncated_line(ct_line, attributes, max_width_px)
	if truncated == nil do return {}, false
	defer mac.CFRelease(truncated)

	return _to_shaped_line(truncated, font, 0, line_height), true
}

// The line cut to max_width_px, with an ellipsis where the rest of the text was.
_make_truncated_line :: proc(
	ct_line: mac.Line_Ref,
	attributes: mac.Dictionary_Ref,
	max_width_px: f32,
) -> mac.Line_Ref {
	ellipsis := mac.to_cf_string("…")
	defer mac.CFRelease(ellipsis)
	ellipsis_attributed := mac.CFAttributedStringCreate(nil, ellipsis, attributes)
	defer mac.CFRelease(ellipsis_attributed)
	ellipsis_line := mac.CTLineCreateWithAttributedString(ellipsis_attributed)
	defer mac.CFRelease(ellipsis_line)

	return mac.CTLineCreateTruncatedLine(ct_line, f64(max_width_px), _TRUNCATE_END, ellipsis_line)
}

_to_shaped_line :: proc(
	ct_line: mac.Line_Ref,
	font: Font,
	top_y, line_height: f32,
) -> Shaped_Line {
	ascent, descent, leading: f64
	width := f32(mac.CTLineGetTypographicBounds(ct_line, &ascent, &descent, &leading))
	string_range := mac.CTLineGetStringRange(ct_line)
	runs := mac.CTLineGetGlyphRuns(ct_line)
	glyphs := make([dynamic]Placed_Glyph, 0, 8, _state.allocator)

	for run_index in 0 ..< mac.CFArrayGetCount(runs) {
		run := mac.Run_Ref(mac.CFArrayGetValueAtIndex(runs, run_index))
		_append_run_glyphs(&glyphs, run)
	}

	leading_px := line_height - font.ascent_px - font.descent_px
	baseline_y := top_y + math.round(leading_px / 2 + font.ascent_px)

	return Shaped_Line {
		glyphs = glyphs[:],
		width_px = width,
		baseline_y_px = baseline_y,
		utf16_range = {string_range.location, string_range.location + string_range.length},
	}
}

// Appends the glyphs of one run, each with the font it is drawn with.
_append_run_glyphs :: proc(glyphs: ^[dynamic]Placed_Glyph, run: mac.Run_Ref) {
	count := mac.CTRunGetGlyphCount(run)
	run_font := mac.Font_Ref(
		mac.CFDictionaryGetValue(mac.CTRunGetAttributes(run), mac.Type_Ref(mac.kCTFontAttributeName)),
	)
	font_index := _intern_font(run_font)

	ids := make([]mac.Glyph, count, context.temp_allocator)
	pos := make([]mac.Point, count, context.temp_allocator)
	indices := make([]mac.Index, count, context.temp_allocator)

	mac.CTRunGetGlyphs(run, {0, 0}, raw_data(ids))
	mac.CTRunGetPositions(run, {0, 0}, raw_data(pos))
	mac.CTRunGetStringIndices(run, {0, 0}, raw_data(indices))

	for id, index in ids {
		append(
			glyphs,
			Placed_Glyph {
				font_index = font_index,
				glyph = id,
				x_px = f32(pos[index].x),
				utf16_index = indices[index],
			},
		)
	}
}

// In pixels from the line start. An index past the last character gives the line end.
caret_x :: proc(line: Shaped_Line, utf16_index: int) -> f32 {
	for glyph in line.glyphs {
		if glyph.utf16_index >= utf16_index do return glyph.x_px
	}

	return line.width_px
}

// The UTF-16 index of the caret spot on the line nearest x_px.
// shortcut: reads glyphs left to right only; right-to-left text needs CoreText hit testing.
index_at_x :: proc(line: Shaped_Line, x_px: f32) -> int {
	for glyph, index in line.glyphs {
		next := line.width_px
		if index + 1 < len(line.glyphs) do next = line.glyphs[index + 1].x_px
		if x_px < (glyph.x_px + next) / 2 do return glyph.utf16_index
	}

	return line.utf16_range[1]
}

// The UTF-16 index, as CoreText counts, of a byte offset into text.
to_utf16_index :: proc(text: string, byte_index: int) -> int {
	count := 0
	for letter, at in text {
		if at >= byte_index do break
		count += 2 if letter > 0xffff else 1
	}

	return count
}

// The byte offset into text of a UTF-16 index, as CoreText counts.
to_byte_index :: proc(text: string, utf16_index: int) -> int {
	count := 0
	for letter, at in text {
		if count >= utf16_index do return at
		count += 2 if letter > 0xffff else 1
	}

	return len(text)
}
