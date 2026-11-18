package ui

import "../font"
import "../platform"
import "../render"
import "core:math"
import "core:slice"

// Auto, the zero value, lays out the children as a row.
Axis :: enum {
	Auto,
	X,
	Y,
}

_axis_index :: proc "contextless" (axis: Axis) -> int {
	return 1 if axis == .Y else 0
}

// Fit, the zero value, takes the length of the box's text, or of its children if it has no text.
Length_Kind :: enum {
	Fit,
	Points,
	Fill,
}

// The length of a box along one axis.
Length :: struct {
	kind:  Length_Kind,
	value: f32,
}

// A fixed length in points.
points :: proc "contextless" (value: f32) -> Length {return {.Points, value}}

// Along the parent's axis, a share of the leftover space by weight. Across it, the whole parent.
fill :: proc "contextless" (weight: f32 = 1) -> Length {return {.Fill, weight}}

// The side of a box a safe area pads.
Edge :: enum {
	Left,
	Top,
	Right,
	Bottom,
}

Edges :: bit_set[Edge]

// Auto, the zero value, is the start.
Align :: enum {
	Auto,
	Start,
	Center,
	End,
}

// What a box does with the pointer.
Pointer :: enum {
	// It sets the cursor and counts as hovered with the boxes around it, but takes no clicks. A plain box.
	Passive,
	// It also takes hover on its own, as a menu or popover does.
	Hover,
	// It also takes clicks, keyboard focus and shows the pointing hand.
	Click,
	// The pointer passes through it and its children to what is under them.
	Through,
}

Flag :: enum {
	Scroll,
	Clip,
	Floating,
	Wrap_Children,
	// Children that take clicks count as one Tab stop; the arrow keys move between them.
	Arrow_Keys,
	// The box draws keyboard focus itself, as a text field does.
	No_Focus_Ring,
	// While focused, the box takes Tab and Shift-Tab as text. Ctrl-Tab still moves focus.
	Keeps_Tab,
	// On a one-line text field: Tab and Shift-Tab move its list's choice, as Down and Up do, and focus stays in the field.
	Tab_As_Arrows,
	// On an overlay: boxes under it get no pointer input, and focus stays in it and later overlays.
	Modal,
	// Fades in over _FADE_MOTION on the first frame the box exists, and when the app stops building it, its last frame stays and fades out.
	Fade_In_Out,
	// The box and its children draw into a texture, which later frames reuse while they draw the same.
	Rasterize,
}

Flags :: bit_set[Flag]

// A gradient over what is under it.
Gradient :: struct {
	from, to: [4]f32,
	// Where it starts and ends, from 0 to 1 along angle; zero is {0, 1}.
	stops:    [2]f32,
	// Degrees, the side from starts at: 0 top, 90 right, 180 bottom, 270 left, as a light's.
	angle:    f32,
}

Blend :: enum {
	Normal,
	Multiply,
	Screen,
	Overlay,
	Soft_Light,
}

// An image blended into what is under it.
Texture :: struct {
	// A full file path, such as from app.resource_path, or a URL that images.fetch loads.
	image:  string,
	blend:  Blend,
	// 0 shows it fully, 1 hides it.
	fade:   f32,
	// The points one copy covers; zero crops one copy to fill the box.
	tile:   [2]f32,
	// Points the image moves right and down inside the box.
	offset: [2]f32,
}

// A grayscale height map, lighter for higher, that lights what is under it so it looks tactile.
Relief :: struct {
	height_map:  string,
	// Points from the lowest to the highest part.
	depth:       f32,
	// Degrees, where the light comes from: 0 top, 90 right.
	light:       f32,
	// The highlights' color; zero is white.
	light_color: [4]f32,
	// The color where the surface faces away from the light; zero is black. Its alpha caps the shade.
	shade_color: [4]f32,
	tile:        [2]f32,
	// Points the height map moves right and down inside the box.
	offset:      [2]f32,
}

// A gradient in rings from a middle out to radius, or to the box's farthest corner, stretched to the box's shape.
Radial :: struct {
	from, to: [4]f32,
	// Where it starts and ends, from 0 at the middle to 1 at radius; zero is {0, 1}.
	stops:    [2]f32,
	// The middle, from the box's center as a share of its size: {0, -0.5} is the middle of the top edge.
	at:       [2]f32,
	// Points from the middle to stop 1, in round rings; zero stretches the rings to the box's farthest corner.
	radius:   f32,
}

// Lights the box's edge as a slope from its outline up to its middle, such as a keycap's sides, a frame's chamfer or a dished top.
Bevel :: struct {
	// Points the slope covers at the left, top, right and bottom, as padding. It follows the box's corner_radius.
	width:         [4]f32,
	// Points the middle stands above the outline. Below zero it sits below, as a well or a dish.
	depth:         f32,
	// 0 is a flat slope. 1 starts steep at the outline and levels off at the middle, as rounded plastic does.
	curve:         f32,
	// Points that round the middle's corners, up to the box's corner_radius, so the slope turns smoothly round them. Zero follows the outline: its corner_radius less the widths. With is_mitered it softens the creases.
	middle_radius: f32,
	// Degrees, where the light comes from: 0 top, 90 right.
	light:         f32,
	// The highlights' color; zero is white. Its alpha caps the highlight.
	light_color:   [4]f32,
	// The color where the slope faces away from the light; zero is black. Its alpha caps the shade.
	shade_color:   [4]f32,
	// From 0 to 1, how far the part of the slope that faces the light most squarely turns to light_color. On a mitered bevel it lights the creases that face the light.
	shine:         f32,
	// Two sides meet at a straight crease from the outline's corner to the middle's, as a keycap's do. Else the slope turns round the corner.
	is_mitered:    bool,
}

Layer :: union {
	Gradient,
	Radial,
	Texture,
	Relief,
	Bevel,
}

MAX_LAYERS :: render.MAX_LAYERS

Shadow :: struct {
	color:    [4]f32,
	offset:   [2]f32,
	// In points. A Gaussian blur, as wide as CSS's blur, for any size of box.
	blur:     f32,
	// Grows the shadow past the box before the blur; negative shrinks it.
	spread:   f32,
	// Inside the box, as CSS's inset: its edges cast the shadow inward, over the background and layers.
	is_inset: bool,
}

// Layers to set on a box after ui.box, which copies them into the frame's memory so they outlive the caller.
layers :: proc(layers: ..Layer) -> []Layer {
	return slice.clone(layers, context.temp_allocator)
}

// Shadows to set on a box after ui.box, which copies them into the frame's memory so they outlive the caller.
shadows :: proc(shadows: ..Shadow) -> []Shadow {
	return slice.clone(shadows, context.temp_allocator)
}

// Where a shadow falls: distance points away from a light at light degrees, 0 top, 90 right.
to_shadow_offset :: proc(light, distance: f32) -> [2]f32 {
	turn := math.to_radians(light)

	return {-math.sin(turn), math.cos(turn)} * distance
}

Style :: struct {
	width, height: Length,
	axis:          Axis,
	padding:       [4]f32,
	gap:           f32,
	// On the cross axis. justify places the children on the main axis.
	align:         Align,
	justify:       Align,
	text_align:    Align,
	text_fit:      Text_Fit,
	text_offset:   f32,
	bg:            [4]f32,
	softness:      f32,
	// Outer shadows draw under the box and inset ones over its layers, first to last.
	shadows:       []Shadow,
	// Drawn over bg, first to last, up to MAX_LAYERS of them.
	layers:        []Layer,
	hover_bg:      [4]f32,
	press_bg:      [4]f32,
	border_color:  [4]f32,
	border_width:  f32,
	// Top left, top right, bottom right, bottom left. One number sets all four.
	corner_radius: [4]f32,
	text_color:    [4]f32,
	font_weight:   font.Weight,
	font_size:     f32,
	font_family:   font.Family,
	// Line height in points; 0 keeps the font's own.
	line_height:   f32,
	fade:          f32,
	// Where a floating box sits in its parent, or how far any other box moves from its place without moving the boxes around it.
	pos:           [2]f32,
	// A non-zero motion springs the box's place, size in points, pos, colors and shadows when they change.
	motion:        Motion,
	// The system's glass behind the box, tinted by its background.
	glass:         Glass,
	// 0 means no limit.
	min_size:      [2]f32,
	max_size:      [2]f32,
	pointer:       Pointer,
	// Pointer shape over the box, inherited by children that set none. A box with pointer = .Click that sets none shows the pointing hand.
	cursor:        platform.Cursor,
	flags:         Flags,
}

Draw_Proc :: proc(box: ^Box, rect_px, clip_px: [4]f32, opacity: f32)

Box :: struct {
	// For warnings only. It can be a temporary string, so it is valid for this frame only.
	id:                    string,
	// Outlives the frame so last frame's boxes stay searchable by id.
	_id_hash:              u64,
	_key:                  u64,
	// The box's key, or that of its nearest parent with an id. Child keys hash from it.
	_seed:                 u64,
	parent:                ^Box,
	first, last:           ^Box,
	next:                  ^Box,
	style:                 Style,
	text:                  string,
	draw:                  Draw_Proc,
	color_of:              font.Color_Proc,
	data:                  rawptr,
	_last_built_frame:     int,
	size:                  [2]f32,
	rect:                  [4]f32,
	clip:                  [4]f32,
	content_size:          [2]f32,
	shaped:                ^font.Shaped_Text,
	forced:                Forced_State,
	_hot_fraction:         f32,
	_active_fraction:      f32,
	scroll:                f32,
	_scroll_target:        f32,
	// A scroll set_scroll asked for, kept until the content is long enough to reach it.
	_scroll_wanted:        Maybe(f32),
	// The frame the person last scrolled it. set_scroll does not set it.
	_scrolled_frame:       int,
	// The scroll from the last layout. Events and set_scroll change scroll before the next one.
	_placed_scroll:        f32,
	// Set by the kit component that builds the box.
	role:                  Role,
	// A button's label, a field's placeholder, or an icon button's name.
	label:                 string,
	// x and y of its place in the parent, then width and height, as style.motion springs them.
	_motion:               [4]_Animated_Value,
	// bg, border_color and text_color, then each shadow's color, offset, blur and spread, as style.motion springs them.
	_paint:                [_SPRUNG_PAINT_VALUES]_Animated_Value,
	_appear:               _Animated_Value,
	_was_built_last_frame: bool,
	// The value in words: a field's text, or a slider's percent.
	value:                 string,
	// value as a number in range, which VoiceOver needs to read a slider or splitter right.
	number:                f32,
	range:                 [2]f32,
	// Checked, on, selected, or current.
	is_on:                 bool,
	// The keys that step the value down and up for VoiceOver; zero means Down and Up.
	step_keys:             [2]platform.Key,
	// Where VoiceOver draws its outline when not the box itself, as it never redraws one that moves.
	a11y_rect:             [4]f32,
}

Role :: platform.Role

Text_Fit :: font.Text_Fit

// A box, an element id anywhere in the window, or a point in points.
Target :: union {
	^Box,
	string,
	[2]f32,
}

_Animated_Value :: struct {
	value:             f32,
	velocity:          f32,
	_last_built_frame: int,
}

Forced_State :: enum {
	None,
	Rest,
	Hover,
	Press,
	Focus,
}

// While set, new boxes show this state at once and ignore the mouse, as in a gallery.
forced_state: Forced_State

Preferences :: platform.Preferences

Glass :: platform.Glass
Glass_Area :: platform.Glass_Area
