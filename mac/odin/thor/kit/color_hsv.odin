package kit

import "core:fmt"
import "core:math"

// The color as #rrggbb.
to_hex :: proc(color: [4]f32, allocator := context.temp_allocator) -> string {
	to_byte :: proc(channel: f32) -> int {return int(math.round(clamp(channel, 0, 1) * 255))}

	return fmt.aprintf("#%02x%02x%02x", to_byte(color.r), to_byte(color.g), to_byte(color.b), allocator = allocator)
}

// Hue in degrees, with saturation and brightness from 0 to 1.
to_hsv :: proc(rgb: [3]f32) -> [3]f32 {
	high := max(rgb.r, rgb.g, rgb.b)
	low := min(rgb.r, rgb.g, rgb.b)
	spread := high - low

	hue: f32
	switch {
	case spread == 0:
	case high == rgb.r:
		hue = 60 * math.mod((rgb.g - rgb.b) / spread + 6, 6)
	case high == rgb.g:
		hue = 60 * ((rgb.b - rgb.r) / spread + 2)
	case:
		hue = 60 * ((rgb.r - rgb.g) / spread + 4)
	}

	saturation: f32
	if high > 0 do saturation = spread / high

	return {hue, saturation, high}
}

// A color from a hue in degrees and a saturation and brightness from 0 to 1.
to_color_from_hsv :: proc(hue, saturation, brightness: f32) -> [4]f32 {
	chroma := brightness * saturation
	sector := math.mod(hue, 360) / 60
	second := chroma * (1 - abs(math.mod(sector, 2) - 1))

	rgb: [3]f32
	switch int(sector) {
	case 0:
		rgb = {chroma, second, 0}
	case 1:
		rgb = {second, chroma, 0}
	case 2:
		rgb = {0, chroma, second}
	case 3:
		rgb = {0, second, chroma}
	case 4:
		rgb = {second, 0, chroma}
	case:
		rgb = {chroma, 0, second}
	}
	base := brightness - chroma

	return {rgb.r + base, rgb.g + base, rgb.b + base, 1}
}

// A gray has no hue and black has no saturation, so they keep those from kept.
_to_kept_hsv :: proc(rgb: [3]f32, kept: [3]f32) -> [3]f32 {
	hsv := to_hsv(rgb)
	if hsv[1] == 0 || hsv[2] == 0 do hsv[0] = kept[0]
	if hsv[2] == 0 do hsv[1] = kept[1]

	return hsv
}
