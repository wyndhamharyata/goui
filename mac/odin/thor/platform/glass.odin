package platform

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

Glass :: enum {
	None,
	Regular,
	// More transparent than Regular.
	Clear,
}

// A glass box's rect in window points from the top left; tint is its background.
Glass_Area :: struct {
	rect:          [4]f32,
	corner_radius: f32,
	glass:         Glass,
	tint:          [4]f32,
}

@(objc_class = "NSGlassEffectView")
_NS_Glass_View :: struct {
	using _: NS.View,
}

@(objc_class = "NSGlassEffectContainerView")
_NS_Glass_Container :: struct {
	using _: NS.View,
}

@(objc_class = "NSVisualEffectView")
Visual_Effect_View :: struct {
	using _: NS.View,
}

// A view's layer, as an app reads it to draw behind the view, such as a backdrop.
@(objc_class = "CALayer")
CA_Layer :: struct {
	using _: NS.Object,
}

@(objc_class = "ThorBlurView", objc_superclass = Visual_Effect_View, objc_implement)
Blur_View :: struct {
	using _: Visual_Effect_View,
}

_Window_Glass :: struct {
	areas:     [dynamic]Glass_Area,
	// It merges glass views that touch, as the system's do.
	container: ^NS.View,
	views:     [dynamic]^NS.View,
	// The last set_background color, which the layer shows while no glass is open.
	bg: [4]f32,
}

// app calls it after each frame with the frame's glass areas. Views change only on a change.
set_glass :: proc(window: ^Native_Window, areas: []Glass_Area) {
	if _headless.is_on || window.ns_window == nil do return

	state := &window._glass
	is_changed := !_has_same_areas(state.areas[:], areas)
	// A glass view is a native view, so it moves in the same Core Animation commit as the frame.
	objc_send(nil, window.layer, "setPresentsWithTransaction:", NS.BOOL(is_changed))
	if !is_changed do return

	has_glass := len(areas) > 0
	had_glass := len(state.areas) > 0
	clear(&state.areas)
	append(&state.areas, ..areas)

	if state.container == nil && has_glass do _make_glass_container(window)
	_fit_glass_views(state, len(areas))

	height := f64(window.size.y)
	for area, index in areas do _place_glass_view(state.views[index], area, height)

	// Glass shows the desktop only through a window and a layer with nothing painted behind.
	if has_glass != had_glass do _set_see_through(window, has_glass || window.blur_view != nil)
}

// The color behind the current window's drawing; glass covers it while open.
set_bg :: proc(color: [4]f32) {
	if _headless.is_on do return

	window := current_window()
	if window == nil do return

	window._glass.bg = color
	_show_bg(window)
}

_has_same_areas :: proc(shown: []Glass_Area, areas: []Glass_Area) -> bool {
	if len(shown) != len(areas) do return false

	for area, index in areas {
		if area != shown[index] do return false
	}

	return true
}

_make_glass_container :: proc(window: ^Native_Window) {
	state := &window._glass
	content := objc_send(^NS.View, window.ns_window, "contentView")
	bounds := objc_send(NS.Rect, content, "bounds")
	state.container = objc_send(^NS.View, objc_send(^NS.View, _NS_Glass_Container, "alloc"), "initWithFrame:", bounds)
	objc_send(nil, state.container, "setAutoresizingMask:", NS.UInteger(SIZE_WITH_SUPERVIEW))
	inside := objc_send(^NS.View, objc_send(^NS.View, NS.View, "alloc"), "initWithFrame:", bounds)
	objc_send(nil, inside, "setAutoresizingMask:", NS.UInteger(SIZE_WITH_SUPERVIEW))
	objc_send(nil, state.container, "setContentView:", inside)
	inside->release()
	WINDOW_BELOW :: -1
	objc_send(nil, content, "addSubview:positioned:relativeTo:", state.container, NS.Integer(WINDOW_BELOW), window._view)
}

// One view per area: extra views go, and missing ones arrive inside the container.
_fit_glass_views :: proc(state: ^_Window_Glass, count: int) {
	for len(state.views) > count {
		view := pop(&state.views)
		objc_send(nil, view, "removeFromSuperview")
		view->release()
	}

	for len(state.views) < count {
		view := objc_send(^NS.View, objc_send(^NS.View, _NS_Glass_View, "alloc"), "initWithFrame:", NS.Rect{})
		objc_send(nil, objc_send(^NS.View, state.container, "contentView"), "addSubview:", view)
		append(&state.views, view)
	}
}

_place_glass_view :: proc(view: ^NS.View, area: Glass_Area, height: f64) {
	objc_send(nil, view, "setFrame:", _to_appkit_rect(area.rect, height))
	objc_send(nil, view, "setCornerRadius:", NS.Float(area.corner_radius))
	// The glass shadow spills past the view, and a window edge cuts it square, so the view clips to its own corners.
	objc_send(nil, view, "setWantsLayer:", NS.BOOL(true))
	objc_send(nil, view, "setClipsToBounds:", NS.BOOL(true))
	layer := objc_send(^CA_Layer, view, "layer")
	objc_send(nil, layer, "setCornerRadius:", NS.Float(area.corner_radius))
	objc_send(nil, layer, "setMasksToBounds:", NS.BOOL(true))

	style: NS.Integer
	if area.glass == .Clear do style = 1
	objc_send(nil, view, "setStyle:", style)

	tint: ^NS.Color
	if area.tint.a > 0 do tint = _to_ns_color(area.tint)
	objc_send(nil, view, "setTintColor:", tint)
}

// A window with glass or a blur is see-through, so the desktop shows behind it.
_set_see_through :: proc(window: ^Native_Window, is_see_through: bool) {
	window.ns_window->setOpaque(!is_see_through)
	bg := objc_send(^NS.Color, NS.Color, "blackColor")
	if is_see_through do bg = objc_send(^NS.Color, NS.Color, "clearColor")
	window.ns_window->setBackgroundColor(bg)
	_show_bg(window)
}

_show_bg :: proc(window: ^Native_Window) {
	color: rawptr
	if len(window._glass.areas) == 0 do color = objc_send(rawptr, _to_ns_color(window._glass.bg), "CGColor")
	objc_send(nil, window.layer, "setBackgroundColor:", color)
}

_to_ns_color :: proc(color: [4]f32) -> ^NS.Color {
	return objc_send(
		^NS.Color,
		NS.Color,
		"colorWithSRGBRed:green:blue:alpha:",
		NS.Float(color.r),
		NS.Float(color.g),
		NS.Float(color.b),
		NS.Float(color.a),
	)
}

// AppKit puts its tint and saturation layers back each time it updates the blur.
@(objc_type = Blur_View, objc_implement, objc_name = "updateLayer")
_Blur_View_updateLayer :: proc "c" (self: ^Blur_View) {
	super := _Objc_Super{self, NS.Class(intrinsics.objc_find_class("NSVisualEffectView"))}
	_objc_msgSendSuper(&super, NS.SEL(intrinsics.objc_find_selector("updateLayer")))
	_remove_layer_bg(objc_send(^CA_Layer, self, "layer"))
}

_remove_layer_bg :: proc "c" (layer: ^CA_Layer) {
	if layer == nil do return
	for window in _state.windows {
		if rawptr(layer) == rawptr(window.layer) do return
	}

	objc_send(nil, layer, "setBackgroundColor:", rawptr(nil))

	class_name := objc_send(^NS.String, layer, "className")

	// CAChameleonLayer tints the blur with the desktop color.
	if objc_send(NS.BOOL, class_name, "isEqualToString:", NS.AT("CAChameleonLayer")) {
		objc_send(nil, layer, "setHidden:", NS.BOOL(true))
		return
	}

	_remove_boost_filters(layer)

	sublayers := objc_send(^NS.Array, layer, "sublayers")
	if sublayers == nil do return

	for index in 0 ..< sublayers->count() {
		_remove_layer_bg(cast(^CA_Layer)sublayers->object(index))
	}
}

// The blur boosts saturation through a filter named "colorSaturate".
_remove_boost_filters :: proc "c" (layer: ^CA_Layer) {
	filters := objc_send(^NS.Array, layer, "filters")
	if filters == nil do return

	kept := NS.MutableArray.alloc()->init()

	for index in 0 ..< filters->count() {
		filter := filters->object(index)
		description := objc_send(^NS.String, filter, "description")

		if objc_send(NS.BOOL, description, "containsString:", NS.AT("colorSaturate")) do continue

		objc_send(nil, kept, "addObject:", filter)
	}

	objc_send(nil, layer, "setFilters:", kept)
	kept->release()
}

_release_glass :: proc(window: ^Native_Window) {
	state := &window._glass
	for view in state.views do view->release()
	if state.container != nil do state.container->release()
	delete(state.views)
	delete(state.areas)
	state^ = {}
}
