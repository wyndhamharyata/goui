package icon

import "../mac"
import "../render"
import "base:intrinsics"
import "base:runtime"
import "core:hash"
import "core:math"
import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"

_objc_send :: intrinsics.objc_send

@(objc_class = "NSImageSymbolConfiguration")
_Symbol_Configuration :: struct {
	using _: NS.Object,
}

@(objc_class = "NSGraphicsContext")
_Graphics_Context :: struct {
	using _: NS.Object,
}

@(objc_class = "NSAppearance")
_Appearance :: struct {
	using _: NS.Object,
}

_ATLAS_SIZE_PX :: 1024
_SIZE_STEPS_PER_PIXEL :: 4
_PADDING_PX :: 1
_BYTES_PER_PIXEL :: 4
_BITS_PER_CHANNEL :: 8
// kCGImageAlphaPremultipliedLast from CoreGraphics' CGImageAlphaInfo.
_ALPHA_PREMULTIPLIED_LAST :: 1
// NSFontWeightMedium.
_SYMBOL_WEIGHT :: 0.23
_SOURCE_OVER :: 2

_state: struct {
	atlas:      ^MTL.Texture,
	regions:    map[[2]u64][4]int,
	pen:        [2]int,
	row_height: int,
	is_full:    bool,
	is_fresh:   bool,
	// The regions live past the frame that filled them, so they use this allocator.
	allocator: runtime.Allocator,
}

_is_redraw_needed :: proc() -> bool {
	return _state.is_full && !_state.is_fresh
}

begin_frame :: proc() {
	_state.is_fresh = _state.is_full
	if !_state.is_full do return

	clear(&_state.regions)
	_state.pen = {}
	_state.row_height = 0
	_state.is_full = false
}

start :: proc() {
	if _state.atlas != nil do return

	_state.allocator = runtime.heap_allocator()
	_state.regions = make(map[[2]u64][4]int, 256, _state.allocator)
	_state.atlas = render.make_texture({_ATLAS_SIZE_PX, _ATLAS_SIZE_PX}, .R8Unorm)
}

draw :: proc(name: string, size_px: f32, rect_px, clip_px: [4]f32, color: [4]f32, under: [4]f32 = {}) {
	key := [2]u64{hash.fnv64a(transmute([]u8)name), u64(size_px * _SIZE_STEPS_PER_PIXEL)}
	region, ok := _state.regions[key]

	if !ok {
		region = _rasterize(name, size_px)
		if !_state.is_full do _state.regions[key] = region
	}

	if region.z == 0 do return

	width := f32(region.z)
	height := f32(region.w)
	left := math.round((rect_px.x + rect_px.z - width) / 2)
	top := math.round((rect_px.y + rect_px.w - height) / 2)

	render.push(
		{
			rect = {left, top, left + width, top + height},
			uv = _to_uv(region),
			color = color,
			clip = clip_px,
			kind = .Glyph,
			under_color = under,
		},
		_state.atlas,
	)
}

// The atlas texture's coordinates of a region, from 0 to 1.
_to_uv :: proc(region: [4]int) -> [4]f32 {
	return [4]f32{f32(region.x), f32(region.y), f32(region.x + region.z), f32(region.y + region.w)} / _ATLAS_SIZE_PX
}

// Draws the symbol into the atlas and returns its region, or a zero region when there is no room.
_rasterize :: proc(name: string, size_px: f32) -> [4]int {
	image := _to_symbol_image(name, size_px)
	if image == nil do return {}

	size := _objc_send(NS.Size, image, "size")
	width := int(math.ceil(f64(size.width))) + 2 * _PADDING_PX
	height := int(math.ceil(f64(size.height))) + 2 * _PADDING_PX

	region, ok := _allocate(width, height)
	if !ok {
		_state.is_full = true
		return {}
	}

	pixels := _draw_image(image, size, width, height)
	mask := _to_mask(pixels, width * height)
	render.upload_texture(_state.atlas, region, raw_data(mask), width)

	return region
}

// The named symbol at size_px, or nil when no symbol has that name.
_to_symbol_image :: proc(name: string, size_px: f32) -> ^NS.Image {
	ns_name := NS.String.alloc()->initWithOdinString(name)
	defer ns_name->release()

	symbol := _objc_send(
		^NS.Image,
		NS.Image,
		"imageWithSystemSymbolName:accessibilityDescription:",
		ns_name,
		rawptr(nil),
	)
	if symbol == nil do return nil

	configuration := _objc_send(
		^_Symbol_Configuration,
		_Symbol_Configuration,
		"configurationWithPointSize:weight:",
		NS.Float(size_px),
		NS.Float(_SYMBOL_WEIGHT),
	)

	return _objc_send(^NS.Image, symbol, "imageWithSymbolConfiguration:", configuration)
}

// Draws the image into a bitmap the size of its atlas region, and returns its pixels.
_draw_image :: proc(image: ^NS.Image, size: NS.Size, width, height: int) -> []u8 {
	pixels := make([]u8, width * height * _BYTES_PER_PIXEL, context.temp_allocator)

	space := mac.CGColorSpaceCreateDeviceRGB()
	defer mac.CGColorSpaceRelease(space)

	bitmap_context := _make_bitmap_context(pixels, width, height, space)
	defer mac.CGContextRelease(bitmap_context)

	graphics := _objc_send(
		^_Graphics_Context,
		_Graphics_Context,
		"graphicsContextWithCGContext:flipped:",
		rawptr(bitmap_context),
		NS.BOOL(false),
	)

	// Some symbols, such as circle.lefthalf.filled, draw a different shape in Dark, so one look keeps every icon the same.
	was_appearance := _objc_send(^NS.Object, _Appearance, "currentAppearance")
	aqua := _objc_send(^NS.Object, _Appearance, "appearanceNamed:", NS.AT("NSAppearanceNameAqua"))
	_objc_send(nil, _Appearance, "setCurrentAppearance:", aqua)
	defer _objc_send(nil, _Appearance, "setCurrentAppearance:", was_appearance)

	_objc_send(nil, _Graphics_Context, "saveGraphicsState")
	_objc_send(nil, _Graphics_Context, "setCurrentContext:", graphics)

	target := NS.Rect{{_PADDING_PX, _PADDING_PX}, size}
	_objc_send(
		nil,
		image,
		"drawInRect:fromRect:operation:fraction:",
		target,
		NS.Rect{},
		NS.UInteger(_SOURCE_OVER),
		NS.Float(1),
	)

	_objc_send(nil, _Graphics_Context, "restoreGraphicsState")

	return pixels
}

_make_bitmap_context :: proc(
	pixels: []u8,
	width, height: int,
	space: mac.Color_Space_Ref,
) -> mac.Context_Ref {
	return mac.CGBitmapContextCreate(
		raw_data(pixels),
		uint(width),
		uint(height),
		_BITS_PER_CHANNEL,
		uint(width * _BYTES_PER_PIXEL),
		space,
		_ALPHA_PREMULTIPLIED_LAST,
	)
}

// The atlas holds a mask, so it takes each pixel's alpha.
_to_mask :: proc(pixels: []u8, pixel_count: int) -> []u8 {
	mask := make([]u8, pixel_count, context.temp_allocator)
	for index in 0 ..< pixel_count do mask[index] = pixels[index * _BYTES_PER_PIXEL + 3]

	return mask
}

_allocate :: proc(width, height: int) -> ([4]int, bool) {
	if _state.pen.x + width > _ATLAS_SIZE_PX {
		_state.pen = {0, _state.pen.y + _state.row_height}
		_state.row_height = 0
	}

	if _state.pen.y + height > _ATLAS_SIZE_PX do return {}, false

	region := [4]int{_state.pen.x, _state.pen.y, width, height}
	_state.pen.x += width
	_state.row_height = max(_state.row_height, height)

	return region, true
}
