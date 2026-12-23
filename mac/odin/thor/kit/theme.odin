package kit

import "../platform"
import "core:math"
import "core:strconv"

// kit's one size scale for its controls, daisyUI's sm, md and lg.
Size :: enum {
	Medium,
	Small,
	Large,
}

// Each component's font size at each size.
_Font_Sizes :: struct {
	heading, description, button, field, badge: f32,
}

_font_sizes := [Size]_Font_Sizes {
	.Medium = {28, 13, 13, 13, 11},
	.Small  = {15, 12, 12, 12, 10},
	.Large  = {34, 15, 15, 15, 12},
}

// Names from daisyUI. Each x_content colors text and icons on a fill of x.
Colors :: struct {
	// base_100 is the window; base_200 and base_300 step lighter in Dark and darker in Light.
	base_100, base_200, base_300, base_content: [4]f32,
	primary, primary_content:                   [4]f32,
	secondary, secondary_content:               [4]f32,
	accent, accent_content:                     [4]f32,
	neutral, neutral_content:                   [4]f32,
	info, info_content:                         [4]f32,
	success, success_content:                   [4]f32,
	warning, warning_content:                   [4]f32,
	error, error_content:                       [4]f32,
	// Menus, popovers, toasts and the shadow under them. daisyUI has no names for these.
	popover, shadow:                            [4]f32,
	// Borders, dividers, and table lines: base_content at 12%.
	line:                                       [4]f32,
}

// Which palette kit.colors uses. .System follows macOS and changes with it.
appearance: platform.Appearance

// Override in main before app.run. A zero primary takes the System Settings accent color.
dark_colors := Colors {
	base_100          = to_color(0x0e0e10ff),
	base_200          = to_color(0x1b1b1eff),
	base_300          = to_color(0x2a2a2fff),
	base_content      = to_color(0xf2f2f4ff),
	primary_content   = to_color(0xffffffff),
	secondary         = to_color(0x5e5ce6ff),
	secondary_content = to_color(0xffffffff),
	accent            = to_color(0xff375fff),
	accent_content    = to_color(0xffffffff),
	neutral           = to_color(0xaeaeb4ff),
	neutral_content   = to_color(0x1d1d1fff),
	info              = to_color(0x5ac8f5ff),
	info_content      = to_color(0x1d1d1fff),
	success           = to_color(0x32d74bff),
	success_content   = to_color(0x1d1d1fff),
	warning           = to_color(0xffd60aff),
	warning_content   = to_color(0x1d1d1fff),
	error             = to_color(0xff453aff),
	error_content     = to_color(0xffffffff),
	popover           = to_color(0x2c2c31f5),
	shadow            = {0, 0, 0, 0.45},
	line              = {0xf2 / 255.0, 0xf2 / 255.0, 0xf4 / 255.0, 0.12},
}

light_colors := Colors {
	base_100          = to_color(0xffffffff),
	base_200          = to_color(0xf2f2f4ff),
	base_300          = to_color(0xe8e8ecff),
	base_content      = to_color(0x1d1d1fff),
	primary_content   = to_color(0xffffffff),
	secondary         = to_color(0x5856d6ff),
	secondary_content = to_color(0xffffffff),
	accent            = to_color(0xff2d55ff),
	accent_content    = to_color(0xffffffff),
	neutral           = to_color(0x1d1d1fff),
	neutral_content   = to_color(0xffffffff),
	info              = to_color(0x55bef0ff),
	info_content      = to_color(0x1d1d1fff),
	success           = to_color(0x28cd41ff),
	success_content   = to_color(0x1d1d1fff),
	warning           = to_color(0xffcc00ff),
	warning_content   = to_color(0x1d1d1fff),
	error             = to_color(0xff3b30ff),
	error_content     = to_color(0xffffffff),
	popover           = to_color(0xfbfbfcf5),
	shadow            = {0, 0, 0, 0.16},
	line              = {0x1d / 255.0, 0x1d / 255.0, 0x1f / 255.0, 0.12},
}

// The palette in use, with its primary set. Components read this copy.
colors := Colors{}

@(init)
_start_colors :: proc "contextless" () {
	colors = dark_colors
	colors.primary = DEFAULT_PRIMARY
}

DEFAULT_PRIMARY :: [4]f32{0x0a / 255.0, 0x84 / 255.0, 1, 1}

// base_content opacities for gray surfaces and lines, like daisyUI's base-content/10.
HOVER_OPACITY :: 0.07
SELECTED_OPACITY :: 0.1
TRACK_OPACITY :: 0.18

// Tone opacities behind a Soft control: resting, hovered, and pressed.
SOFT_OPACITY :: 0x2e / 255.0
_SOFT_HOVER_OPACITY :: 0x48 / 255.0
_SOFT_PRESS_OPACITY :: 0x60 / 255.0

// A color from 0xRRGGBBAA.
to_color :: proc "contextless" (hex: u32) -> [4]f32 {
	// Six hex digits are RGB with a full alpha, as in 0x8f7bff; eight add the alpha, as in 0x8f7bffff.
	rgb := hex
	alpha: u32 = 0xff
	if hex > 0xffffff {
		rgb = hex >> 8
		alpha = hex & 0xff
	}

	return {
		f32((rgb >> 16) & 0xff) / 255,
		f32((rgb >> 8) & 0xff) / 255,
		f32(rgb & 0xff) / 255,
		f32(alpha) / 255,
	}
}

// Parses #3b82f6 or 3b82f6, and returns false for any other text.
to_color_from_hex :: proc(hex: string) -> (color: [4]f32, ok: bool) {
	digits := hex
	if len(hex) > 0 && hex[0] == '#' do digits = hex[1:]
	if len(digits) != 6 do return {}, false

	value := strconv.parse_u64_of_base(digits, 16) or_return

	return to_color(u32(value << 8) | 0xff), true
}

// A color from Display P3 values, as a designer picks on a Mac. On a P3 screen it can be more
// vivid than any sRGB color, so channels may fall below 0 or above 1.
to_color_from_p3 :: proc(red, green, blue: f32, alpha: f32 = 1) -> [4]f32 {
	r, g, b := _to_linear(red), _to_linear(green), _to_linear(blue)

	// Converts linear Display P3 to linear sRGB, both D65.
	return {
		_to_gamma(1.2249401 * r - 0.2249404 * g),
		_to_gamma(-0.0420569 * r + 1.0420571 * g),
		_to_gamma(-0.0196376 * r - 0.0786361 * g + 1.0982735 * b),
		alpha,
	}
}

_to_linear :: proc(channel: f32) -> f32 {
	magnitude := abs(channel)

	value: f32
	if magnitude <= 0.04045 {
		value = magnitude / 12.92
	} else {
		value = math.pow((magnitude + 0.055) / 1.055, 2.4)
	}

	return value if channel >= 0 else -value
}

_to_gamma :: proc(channel: f32) -> f32 {
	magnitude := abs(channel)

	value: f32
	if magnitude <= 0.0031308 {
		value = magnitude * 12.92
	} else {
		value = 1.055 * math.pow(magnitude, 1 / 2.4) - 0.055
	}

	return value if channel >= 0 else -value
}

// Blends in linear light with Ghostty's correction so text keeps its weight. Off by default: kit's
// tints came from daisyUI, which browsers blend in gamma, so they look fainter in Light and
// stronger in Dark.
is_blending_linear: bool

// The color with its alpha scaled by opacity.
with_opacity :: proc(color: [4]f32, opacity: f32) -> [4]f32 {
	return {color.r, color.g, color.b, color.a * opacity}
}

// Moves amount of the way to black; alpha stays the same.
_to_darker :: proc(color: [4]f32, amount: f32) -> [4]f32 {
	return {color.r * (1 - amount), color.g * (1 - amount), color.b * (1 - amount), color.a}
}
