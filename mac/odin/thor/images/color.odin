package images

_HUE_BUCKET_COUNT :: 36

// The color the image reads as: the hue its most prominent colors share, and how vivid it is.
_to_color :: proc(pixels: []u8) -> Color {
	sums, weights, weight_sum, opaque_count := _to_hue_buckets(pixels)
	if weight_sum <= 0 do return {}

	best_bucket, best_weight := _to_best_bucket(weights)

	sum: [3]f32
	for offset in -1 ..= 1 {
		sum += sums[(best_bucket + offset + _HUE_BUCKET_COUNT) % _HUE_BUCKET_COUNT]
	}

	return {sum / best_weight, weight_sum / f32(opaque_count)}
}

// Adds each saturated pixel to its hue's bucket, weighted by how much the pixel stands out.
_to_hue_buckets :: proc(
	pixels: []u8,
) -> (
	sums: [_HUE_BUCKET_COUNT][3]f32,
	weights: [_HUE_BUCKET_COUNT]f32,
	weight_sum: f32,
	opaque_count: int,
) {
	for index := 0; index + 3 < len(pixels); index += _BYTES_PER_PIXEL {
		alpha := f32(pixels[index + 3]) / 255
		if alpha < 0.5 do continue

		rgb :=
			[3]f32{f32(pixels[index + 2]), f32(pixels[index + 1]), f32(pixels[index])} /
			(255 * alpha)
		brightest := max(rgb.r, rgb.g, rgb.b)
		spread := brightest - min(rgb.r, rgb.g, rgb.b)
		opaque_count += 1
		if spread <= 0 do continue

		saturation := spread / brightest
		weight := saturation * saturation * brightest
		bucket := min(
			int(_to_hue(rgb, brightest, spread) * _HUE_BUCKET_COUNT),
			_HUE_BUCKET_COUNT - 1,
		)

		sums[bucket] += rgb * weight
		weights[bucket] += weight
		weight_sum += weight
	}

	return
}

// The bucket with the most weight around it, as colors of close hues look alike.
_to_best_bucket :: proc(weights: [_HUE_BUCKET_COUNT]f32) -> (best_bucket: int, best_weight: f32) {
	for bucket in 0 ..< _HUE_BUCKET_COUNT {
		weight: f32

		for offset in -1 ..= 1 {
			weight += weights[(bucket + offset + _HUE_BUCKET_COUNT) % _HUE_BUCKET_COUNT]
		}

		if weight > best_weight do best_bucket, best_weight = bucket, weight
	}

	return
}

_to_hue :: proc(rgb: [3]f32, brightest, spread: f32) -> f32 {
	hue: f32

	switch brightest {
	case rgb.r:
		hue = (rgb.g - rgb.b) / spread
	case rgb.g:
		hue = (rgb.b - rgb.r) / spread + 2
	case:
		hue = (rgb.r - rgb.g) / spread + 4
	}

	hue /= 6
	if hue < 0 do hue += 1

	return hue
}
