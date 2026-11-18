package platform

import "base:runtime"
import NS "core:sys/darwin/Foundation"

@(objc_class = "NSAccessibilityElement")
_NS_Accessibility_Element :: struct {
	using _: NS.Object,
}

// thor's elements. They pass VoiceOver's actions to ui as Accessibility_Action events.
@(objc_class = "ThorAccessibilityElement", objc_superclass = _NS_Accessibility_Element, objc_implement)
_Thor_Element :: struct {
	using _: _NS_Accessibility_Element,
}

_PRESSED :: bit_set[Role]{.Button, .Checkbox, .Toggle, .Menu_Item, .Row, .Radio, .Tab, .Pop_Up}
_STEPPED :: bit_set[Role]{.Slider, .Splitter}

// Each role offers only these actions, so VoiceOver never announces a press on text.
_ACTION_NAMES := [?]struct {
	name:  string,
	kind:  Accessibility_Action_Kind,
	roles: bit_set[Role],
} {
	{"AXPress", .Press, _PRESSED},
	{"AXIncrement", .Increment, _STEPPED},
	{"AXDecrement", .Decrement, _STEPPED},
	{"AXShowMenu", .Show_Menu, _PRESSED + _STEPPED + {.Text_Field, .Image}},
	{"AXScrollUpByPage", .Scroll_Page_Back, {.Scroll_Area}},
	{"AXScrollDownByPage", .Scroll_Page_Forward, {.Scroll_Area}},
	{"AXScrollLeftByPage", .Scroll_Page_Back, {.Scroll_Area}},
	{"AXScrollRightByPage", .Scroll_Page_Forward, {.Scroll_Area}},
}

// AppKit's protocol has no page scrolls, so every action goes through the older names-and-perform pair.
@(objc_type = _Thor_Element, objc_implement, objc_name = "accessibilityActionNames")
_Thor_Element_accessibilityActionNames :: proc "c" (self: ^_Thor_Element) -> ^NS.Array {
	context = runtime.default_context()
	_, info := _find_element(self)
	names := make([dynamic]^NS.Object, context.temp_allocator)
	for action in _ACTION_NAMES {
		if info.role in action.roles do append(&names, _to_ns_string(action.name))
	}

	return _to_ns_array(names[:])
}

@(objc_type = _Thor_Element, objc_implement, objc_name = "accessibilityPerformAction", objc_selector = "accessibilityPerformAction:")
_Thor_Element_accessibilityPerformAction :: proc "c" (self: ^_Thor_Element, name: ^NS.String) {
	context = runtime.default_context()
	_, info := _find_element(self)
	for action in _ACTION_NAMES {
		if info.role in action.roles && action.name == name->odinString() do _queue_action(self, action.kind)
	}
}

// ui's focus is the truth, so the getter reads it and the setter only asks ui to move it.
@(objc_type = _Thor_Element, objc_implement, objc_name = "isAccessibilityFocused")
_Thor_Element_isAccessibilityFocused :: proc "c" (self: ^_Thor_Element) -> NS.BOOL {
	window, _ := _find_element(self)

	return window != nil && window.a11y.focused == self
}

@(objc_type = _Thor_Element, objc_implement, objc_name = "setAccessibilityFocused", objc_selector = "setAccessibilityFocused:")
_Thor_Element_setAccessibilityFocused :: proc "c" (self: ^_Thor_Element, is_focused: NS.BOOL) {
	if is_focused do _queue_action(self, .Focus)
}

_find_element :: proc "contextless" (element: ^_Thor_Element) -> (^Native_Window, _Element_Info) {
	for window in _state.windows {
		if window.is_closed do continue
		if info, ok := window.a11y.info[element]; ok do return window, info
	}

	return nil, {}
}

_queue_action :: proc "contextless" (element: ^_Thor_Element, kind: Accessibility_Action_Kind) -> NS.BOOL {
	context = runtime.default_context()
	window, info := _find_element(element)
	if window == nil do return false

	append(&window.events, Accessibility_Action{info.key, kind})
	_request_frame_of(window)

	return true
}

// The view the window draws in; AppKit asks it for the elements VoiceOver reads.
@(objc_class = "ThorMetalView", objc_superclass = NS.View, objc_implement)
_Metal_View :: struct {
	using _: NS.View,
}

_find_by_view :: proc "contextless" (view: rawptr) -> ^Native_Window {
	for window in _state.windows {
		if (rawptr(window._view) == view || rawptr(window._input_view) == view) && !window.is_closed do return window
	}

	return nil
}

@(objc_type = _Metal_View, objc_implement, objc_name = "isAccessibilityElement")
_Metal_View_isAccessibilityElement :: proc "c" (self: ^_Metal_View) -> NS.BOOL {
	return false
}

@(objc_type = _Metal_View, objc_implement, objc_name = "accessibilityChildren")
_Metal_View_accessibilityChildren :: proc "c" (self: ^_Metal_View) -> ^NS.Array {
	window := _find_by_view(self)
	if window == nil do return nil

	// The first question starts the updates; the elements arrive with the next frame.
	if !window.a11y.is_wanted {
		window.a11y.is_wanted = true
		_request_frame_of(window)
	}

	return window.a11y.top
}

@(objc_type = _Metal_View, objc_implement, objc_name = "accessibilityHitTest", objc_selector = "accessibilityHitTest:")
_Metal_View_accessibilityHitTest :: proc "c" (self: ^_Metal_View, point: NS.Point) -> ^NS.Object {
	window := _find_by_view(self)
	if window == nil do return self

	// Later elements are deeper or on top, so the last one under the point wins.
	found: ^NS.Object = self
	for placed in window.a11y.placed {
		r := placed.rect
		if point.x >= r.origin.x && point.x < r.origin.x + r.size.width && point.y >= r.origin.y && point.y < r.origin.y + r.size.height {
			found = placed.element
		}
	}

	return found
}

@(objc_type = _Metal_View, objc_implement, objc_name = "accessibilityFocusedUIElement")
_Metal_View_accessibilityFocusedUIElement :: proc "c" (self: ^_Metal_View) -> ^NS.Object {
	return _to_focused_element(self)
}

_to_focused_element :: proc "contextless" (view: ^NS.View) -> ^NS.Object {
	window := _find_by_view(view)
	if window == nil || window.a11y.focused == nil do return view

	return window.a11y.focused
}
