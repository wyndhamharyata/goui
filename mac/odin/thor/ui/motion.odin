package ui

import "core:math"
import "core:slice"
import "core:time"

// A spring that settles on its target in about duration. A zero Motion arrives at once,
// as every Motion does when the person reduces motion.
Motion :: struct {
	duration: time.Duration,
	// 0 settles with no overshoot; 0.3 overshoots a little.
	bounce:   f32,
}

// Not style.motion: a fading overlay must still follow its anchor at once.
_FADE_MOTION :: Motion{duration = 150 * time.Millisecond}

// Steps stiff springs at 240 Hz so they stay stable even on a 1/30 s frame.
_SPRING_STEP_SECONDS :: 1.0 / 240

// How fast hover and press colors chase the pointer, per second.
HOVER_RATE_PER_SECOND :: 20

// Below this share of the target, a spring counts as settled.
_SETTLED_FRACTION :: 0.002

// Nor does a long length settle farther than this many points from its target, so its last step can't jump visibly.
_SETTLED_MAX_DISTANCE :: 0.05

// Springs a value toward target; the id carries the value across frames.
animate :: proc(id: string, target: f32, motion: Motion) -> f32 {
	key := _to_key(id, 0)
	value, ok := _state._values[key]

	if !ok do value.value = target

	value.value, value.velocity = _spring(value.value, value.velocity, target, motion)
	value._last_built_frame = _state._frame_index
	_state._values[key] = value

	return value.value
}

// ω is 2π / duration and the damping ratio is 1 − bounce.
_spring :: proc(value, velocity, target: f32, motion: Motion) -> (f32, f32) {
	if motion.duration <= 0 || _preferences.is_reducing_motion do return target, 0

	omega := 2 * math.PI / f32(time.duration_seconds(motion.duration))
	damping := 1 - motion.bounce
	x, v := value, velocity

	// Step the spring in fixed slices, so a long frame stays stable.
	for left := _state._frame_seconds; left > 0; left -= _SPRING_STEP_SECONDS {
		step := min(left, _SPRING_STEP_SECONDS)
		v += (-omega * omega * (x - target) - 2 * damping * omega * v) * step
		x += v * step
	}

	settled := _to_settled_distance(target)
	if abs(target - x) < settled && abs(v) < settled * omega do return target, 0

	_state._is_animating = true

	return x, v
}

// shortcut: only a points size springs, since fill and fit sizes resolve during layout. Spring
// the resolved size there instead if an app needs it.
_spring_size :: proc(box: ^Box) {
	for axis in 0 ..< 2 {
		size := &box.style.width
		if axis == 1 do size = &box.style.height
		if size.kind != .Points do continue

		spring := &box._motion[2 + axis]
		if !box._was_built_last_frame do spring^ = {value = size.value}
		spring.value, spring.velocity = _spring(spring.value, spring.velocity, size.value, box.style.motion)
		size.value = spring.value
	}
}

// shortcut: only the first _SPRUNG_SHADOWS shadows spring; later ones jump. Raise it if an app springs more.
_SPRUNG_SHADOWS :: 4
_SPRUNG_PAINT_VALUES :: 12 + 8 * _SPRUNG_SHADOWS

// Springs a box's colors and shadows from what they were toward what the app set this frame.
_spring_paint :: proc(box: ^Box) {
	values := box._paint[:]
	next: int

	for &channel in box.style.bg do _spring_paint_value(box, values, &next, &channel)
	for &channel in box.style.border_color do _spring_paint_value(box, values, &next, &channel)
	for &channel in box.style.text_color do _spring_paint_value(box, values, &next, &channel)

	// The app's shadows may be its own memory, so the springs change a copy.
	box.style.shadows = slice.clone(box.style.shadows, context.temp_allocator)
	for &shadow in box.style.shadows[:min(len(box.style.shadows), _SPRUNG_SHADOWS)] {
		_spring_shadow(box, values, &next, &shadow)
	}
}

_spring_shadow :: proc(box: ^Box, values: []_Animated_Value, next: ^int, shadow: ^Shadow) {
	for &channel in shadow.color do _spring_paint_value(box, values, next, &channel)

	_spring_paint_value(box, values, next, &shadow.offset.x)
	_spring_paint_value(box, values, next, &shadow.offset.y)
	_spring_paint_value(box, values, next, &shadow.blur)
	_spring_paint_value(box, values, next, &shadow.spread)
}

// One channel of paint, in the order _spring_paint fills them.
_spring_paint_value :: proc(box: ^Box, values: []_Animated_Value, next: ^int, target: ^f32) {
	value := &values[next^]
	next^ += 1

	if !box._was_built_last_frame do value^ = {value = target^}
	value.value, value.velocity = _spring(value.value, value.velocity, target^, box.style.motion)
	target^ = value.value
}

// Springs every box with a motion from its old place to its new one, carrying its children along.
_spring_places :: proc(box: ^Box) {
	if box._key != 0 && box.style.motion != {} {
		_spring_paint(box)
		_spring_place(box)
	}

	for child := box.first; child != nil; child = child.next do _spring_places(child)
}

_spring_place :: proc(box: ^Box) {
	target := _to_place_in_parent(box)
	x, y := &box._motion[0], &box._motion[1]

	if !box._was_built_last_frame {
		x^ = {value = target.x}
		y^ = {value = target.y}
	}
	x.value, x.velocity = _spring(x.value, x.velocity, target.x, box.style.motion)
	y.value, y.velocity = _spring(y.value, y.velocity, target.y, box.style.motion)

	delta := [2]f32{x.value, y.value} - target
	if delta != {} do _move_subtree(box, delta)
}

// Measured in the parent's content, so scrolling or a moving parent springs nothing.
_to_place_in_parent :: proc(box: ^Box) -> [2]f32 {
	place := [2]f32{box.rect.x, box.rect.y}
	parent := box.parent
	if parent == nil do return place

	place -= {parent.rect.x, parent.rect.y}
	if .Scroll in parent.style.flags do place[_axis_index(parent.style.axis)] += parent._placed_scroll

	return place
}

// Moves the box and everything in it. Clips follow the boxes that clip, as _place sets them.
_move_subtree :: proc(box: ^Box, delta: [2]f32) {
	box.rect += {delta.x, delta.y, delta.x, delta.y}

	child_clip := box.clip
	if .Clip in box.style.flags do child_clip = _intersect(box.clip, box.rect)

	for child := box.first; child != nil; child = child.next {
		child.clip = child_clip
		_move_subtree(child, delta)
	}
}

// Chases target at rate, as hover and press colors do.
_approach :: proc(value, target, rate: f32) -> f32 {
	if _preferences.is_reducing_motion do return target

	next := value + (target - value) * (1 - math.exp(-_state._frame_seconds * rate))
	if abs(target - next) < _to_settled_distance(target) do return target

	_state._is_animating = true

	return next
}

// How near its target a value counts as settled.
_to_settled_distance :: proc(target: f32) -> f32 {
	return min(_SETTLED_FRACTION * max(1, abs(target)), _SETTLED_MAX_DISTANCE)
}
