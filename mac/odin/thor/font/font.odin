package font

import "../mac"
import "../render"
import "base:intrinsics"
import "base:runtime"
import "core:math"
import NS "core:sys/darwin/Foundation"

@(objc_class = "NSFont")
NS_Font :: struct {
	using _: NS.Object,
}

// Auto, the zero value, is Regular.
Weight :: enum {
	Auto,
	Regular,
	Medium,
	Semibold,
	Bold,
}

// NSFontWeight values from NSFontDescriptor.h.
_weight_values := [Weight]f64 {
	.Auto     = 0,
	.Regular  = 0,
	.Medium   = 0.23,
	.Semibold = 0.3,
	.Bold     = 0.4,
}

// SF Pro, or SF Mono, whose letters all have the same width. The zero value is Auto, meaning System.
Family :: enum {
	Auto,
	System,
	Mono,
}

Font :: struct {
	ct_font:        mac.Font_Ref,
	size_px:        f32,
	ascent_px:      f32,
	descent_px:     f32,
	line_height_px: f32,
}

_UNUSED_FRAME_COUNT :: 120

_state: struct {
	fonts:        [dynamic]mac.Font_Ref,
	font_indices: map[uint]u16,
	system_fonts: map[[3]u32]Font,
	shaped:       map[u64]^Shaped_Text,
	// Whether each font in fonts draws in color; those glyphs go to the color atlas.
	is_color_font:  [dynamic]bool,
	atlas:          _Atlas,
	color_atlas:    _Atlas,
	frame_index:    int,
	is_atlas_reset: bool,
	// The caches live past the frame that filled them, so they use this allocator.
	allocator: runtime.Allocator,
}

// Gives the caches their own allocator, the first time one is used.
_keep_state :: proc() {
	if _state.allocator.procedure != nil do return

	_state.allocator = runtime.heap_allocator()
	_state.font_indices = make(map[uint]u16, 32, _state.allocator)
	_state.system_fonts = make(map[[3]u32]Font, 16, _state.allocator)
	_state.shaped = make(map[u64]^Shaped_Text, 256, _state.allocator)
	_state.fonts = make([dynamic]mac.Font_Ref, 0, 16, _state.allocator)
	_state.is_color_font = make([dynamic]bool, 0, 16, _state.allocator)
}

// Starts the atlas once, so glyphs already in it stay valid when a headless run starts again.
start :: proc() {
	_keep_state()
	if _state.atlas.texture != nil do return

	_state.atlas = {
		texture = render.make_texture({_ATLAS_SIZE, _ATLAS_SIZE}, .R8Unorm),
		size    = _ATLAS_SIZE,
	}
	_state.atlas.glyphs = make(map[[3]u64]_Atlas_Entry, 256, _state.allocator)
}

system_font :: proc(weight: Weight, size_px: f32, family := Family.System) -> Font {
	_keep_state()
	weight := .Regular if weight == .Auto else weight
	family := .System if family == .Auto else family

	size_quarter_px := u32(size_px * 4)
	key := [3]u32{u32(weight), size_quarter_px, u32(family)}
	if font, ok := _state.system_fonts[key]; ok do return font

	// NSFont and CTFont are the same object.
	ct_font := mac.Font_Ref(mac.CFRetain(mac.Type_Ref(_to_ns_font(weight, size_px, family))))
	ascent := f32(mac.CTFontGetAscent(ct_font))
	descent := f32(mac.CTFontGetDescent(ct_font))
	leading := f32(mac.CTFontGetLeading(ct_font))

	font := Font {
		ct_font        = ct_font,
		size_px        = size_px,
		ascent_px      = ascent,
		descent_px     = descent,
		line_height_px = math.ceil(ascent + descent + leading),
	}
	_state.system_fonts[key] = font

	return font
}

_to_ns_font :: proc(weight: Weight, size_px: f32, family: Family) -> ^NS_Font {
	switch family {
	case .Auto, .System:
		return intrinsics.objc_send(^NS_Font, NS_Font, "systemFontOfSize:weight:", NS.Float(size_px), NS.Float(_weight_values[weight]))
	case .Mono:
		return intrinsics.objc_send(^NS_Font, NS_Font, "monospacedSystemFontOfSize:weight:", NS.Float(size_px), NS.Float(_weight_values[weight]))
	}

	return nil
}

// The font's index in _state.fonts, adding it when it is new.
_intern_font :: proc(ct_font: mac.Font_Ref) -> u16 {
	key := mac.CFHash(mac.Type_Ref(ct_font))
	if index, ok := _state.font_indices[key]; ok do return index

	mac.CFRetain(mac.Type_Ref(ct_font))
	index := u16(len(_state.fonts))
	is_color := mac.CTFontGetSymbolicTraits(ct_font) & mac.FONT_TRAIT_COLOR_GLYPHS != 0

	append(&_state.fonts, ct_font)
	append(&_state.is_color_font, is_color)
	_state.font_indices[key] = index

	return index
}

begin_frame :: proc() {
	_state.frame_index += 1
	_state.is_atlas_reset = false

	if _state.frame_index % _UNUSED_FRAME_COUNT != 0 do return

	for key, shaped in _state.shaped {
		if _state.frame_index - shaped.last_used_frame < _UNUSED_FRAME_COUNT do continue

		_free_shaped(shaped)
		delete_key(&_state.shaped, key)
	}
}

_is_redraw_needed :: proc() -> bool {
	return _state.is_atlas_reset
}

_free_shaped :: proc(shaped: ^Shaped_Text) {
	for line in shaped.lines do delete(line.glyphs, _state.allocator)
	delete(shaped.lines, _state.allocator)
	free(shaped, _state.allocator)
}
