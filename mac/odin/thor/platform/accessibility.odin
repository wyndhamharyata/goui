package platform

import "core:hash"
import NS "core:sys/darwin/Foundation"

foreign import appkit "system:AppKit.framework"

@(default_calling_convention = "c")
foreign appkit {
	@(link_name = "NSAccessibilityPostNotification")
	_post_a11y :: proc(element: rawptr, notification: ^NS.String) ---
	@(link_name = "NSAccessibilityPostNotificationWithUserInfo")
	_post_a11y_with_info :: proc(element: rawptr, notification: ^NS.String, user_info: ^NS.Object) ---
}

// What a box is to a person, set by the kit component that built it. A box with text and no role
// counts as Text.
Role :: enum {
	None,
	Button,
	Checkbox,
	Toggle,
	Text_Field,
	Menu_Item,
	Row,
	Text,
	Image,
	Popover,
	Toast,
	Slider,
	Radio,
	Tab,
	Pop_Up,
	Progress,
	Tooltip,
	Dialog,
	Splitter,
	Scroll_Area,
}

// One element VoiceOver reads, in build order. parent is its parent's index, or -1.
Accessibility_Node :: struct {
	key:         u64,
	parent:      int,
	role:        Role,
	label:       string,
	value:       string,
	is_on:       bool,
	is_disabled: bool,
	// A number between the ends of range, for a slider, splitter or progress bar.
	number:      f32,
	range:       [2]f32,
	// In the window's points, measured from its top left.
	rect:        [4]f32,
	// Where VoiceOver draws its outline; zero means rect. The pointer finds the element at rect.
	outline:     [4]f32,
}

_Accessibility :: struct {
	// An assistive app asked for the elements, so each frame updates them from then on.
	is_wanted: bool,
	elements:  map[u64]^NS.Object,
	// A hash of what each element last showed, so a change posts a notification.
	shown:     map[u64]u64,
	// Where each element last sat, so a frame that moves nothing sends nothing to AppKit.
	placed_at: map[u64]_Element_Place,
	// Every element in build order with its screen rect, for hit testing.
	placed:    [dynamic]_Placed_Element,
	top:       ^NS.Array,
	focused:   ^NS.Object,
	layout:    u64,
	// The box behind each element, so an action reaches it.
	info:      map[^NS.Object]_Element_Info,
}

_Element_Info :: struct {
	key:  u64,
	role: Role,
}

_Element_Place :: struct {
	frame:  NS.Rect,
	parent: rawptr,
}

_Placed_Element :: struct {
	element: ^NS.Object,
	rect:    NS.Rect,
}

// app calls it after each frame once an assistive app has asked. focused_key is ui's focused box.
update_a11y :: proc(window: ^Native_Window, nodes: []Accessibility_Node, focused_key: u64) {
	if _headless.is_on || window.ns_window == nil do return

	pool := NS.AutoreleasePool.alloc()->init()
	defer pool->drain()

	state := &window.a11y
	clear(&state.placed)

	elements, children, top, layout, focused := _build_elements(window, state, nodes, focused_key)

	// The layout hash covers each key and its parent in order, so the same hash means the same children.
	if layout != state.layout {
		_set_element_children(elements, children)
		_set_top_elements(state, top)
	}
	_set_focused_element(window, state, focused)
	_release_gone_elements(state, nodes)

	// A box that moved, appeared or went away changes the layout VoiceOver reads.
	if layout != state.layout {
		state.layout = layout
		_post_a11y(window._view, NS.AT("AXLayoutChanged"))
	}
}

// Every element, the children of each, the top-level ones, the layout hash and the focused one.
_build_elements :: proc(
	window: ^Native_Window,
	state: ^_Accessibility,
	nodes: []Accessibility_Node,
	focused_key: u64,
) -> (
	elements: []^NS.Object,
	children: [][dynamic]^NS.Object,
	top: [dynamic]^NS.Object,
	layout: u64,
	focused: ^NS.Object,
) {
	elements = make([]^NS.Object, len(nodes), context.temp_allocator)
	children = make([][dynamic]^NS.Object, len(nodes), context.temp_allocator)
	top = make([dynamic]^NS.Object, context.temp_allocator)
	layout = 14695981039346656037

	for node, index in nodes {
		element := _element_for_node(state, node)
		state.info[element] = {node.key, node.role}
		elements[index] = element

		_describe_if_changed(state, element, node)

		rect := _to_screen_rect(window, node.rect)
		outline := rect
		if node.outline != {} do outline = _to_screen_rect(window, node.outline)
		append(&state.placed, _Placed_Element{element, rect})

		parent := rawptr(window._view)
		if node.parent >= 0 {
			parent = elements[node.parent]
			append(&children[node.parent], element)
		} else {
			append(&top, element)
		}

		place := _Element_Place{outline, parent}
		if was, has_was := state.placed_at[node.key]; !has_was || was != place {
			objc_send(nil, element, "setAccessibilityFrame:", outline)
			objc_send(nil, element, "setAccessibilityParent:", parent)
			state.placed_at[node.key] = place
		}
		if node.key == focused_key && focused_key != 0 do focused = element

		layout = (layout ~ node.key ~ u64(node.parent + 1)) * 1099511628211
	}

	return
}

// The element for a box, made the first time the box is seen.
_element_for_node :: proc(state: ^_Accessibility, node: Accessibility_Node) -> ^NS.Object {
	if element, has_element := state.elements[node.key]; has_element do return element

	element := objc_send(^NS.Object, objc_send(^NS.Object, _Thor_Element, "alloc"), "init")
	state.elements[node.key] = element

	return element
}

// An element lists its own children, as VoiceOver walks the tree from the view down.
_set_element_children :: proc(elements: []^NS.Object, children: [][dynamic]^NS.Object) {
	for list, index in children {
		objc_send(nil, elements[index], "setAccessibilityChildren:", _to_ns_array(list[:]))
	}
}

// The view's children are the elements with no parent.
_set_top_elements :: proc(state: ^_Accessibility, top: [dynamic]^NS.Object) {
	if state.top != nil do state.top->release()

	state.top = _to_ns_array(top[:])
	objc_send(nil, state.top, "retain")
}

// ui's focus is the truth, so the view takes it whenever it moves.
_set_focused_element :: proc(window: ^Native_Window, state: ^_Accessibility, focused: ^NS.Object) {
	if focused == state.focused do return

	state.focused = focused
	if !window.is_text_input do objc_send(NS.BOOL, window.ns_window, "makeFirstResponder:", window._input_view)
	if focused != nil do _post_a11y(focused, NS.AT("AXFocusedUIElementChanged"))
}

// A changed element gets its new description, and VoiceOver hears about the change.
_describe_if_changed :: proc(state: ^_Accessibility, element: ^NS.Object, node: Accessibility_Node) {
	look := _hash_node(node)
	was, was_shown := state.shown[node.key]
	if was_shown && was == look do return

	_describe_element(element, node)
	if was_shown do _post_a11y(element, NS.AT("AXValueChanged"))
	if !was_shown && node.role == .Toast do _announce(node.label)
	state.shown[node.key] = look
}

// The elements of boxes that are gone are destroyed and freed, so VoiceOver drops them.
_release_gone_elements :: proc(state: ^_Accessibility, nodes: []Accessibility_Node) {
	seen := make(map[u64]bool, len(nodes), context.temp_allocator)
	for node in nodes do seen[node.key] = true

	gone := make([dynamic]u64, context.temp_allocator)
	for key in state.elements {
		if !seen[key] do append(&gone, key)
	}

	for key in gone {
		element := state.elements[key]
		_post_a11y(element, NS.AT("AXUIElementDestroyed"))
		delete_key(&state.info, element)
		element->release()
		delete_key(&state.elements, key)
		delete_key(&state.shown, key)
		delete_key(&state.placed_at, key)
	}
}

_hash_node :: proc(node: Accessibility_Node) -> u64 {
	look := hash.fnv64a(transmute([]u8)node.label) ~ (hash.fnv64a(transmute([]u8)node.value) * 31)
	look ~= u64(transmute(u32)node.number) * 0x9e3779b97f4a7c15
	return look ~ u64(node.role) << 40 ~ u64(node.is_on) << 48 ~ u64(node.is_disabled) << 49
}

_describe_element :: proc(element: ^NS.Object, node: Accessibility_Node) {
	role, subrole := _to_appkit_role(node.role)
	objc_send(nil, element, "setAccessibilityRole:", role)
	objc_send(nil, element, "setAccessibilitySubrole:", subrole)
	objc_send(nil, element, "setAccessibilityEnabled:", NS.BOOL(!node.is_disabled))

	#partial switch node.role {
	case .Text, .Toast, .Tooltip:
		// VoiceOver reads a static text's value, not its label.
		objc_send(nil, element, "setAccessibilityLabel:", rawptr(nil))
		objc_send(nil, element, "setAccessibilityValue:", _to_ns_string(node.label))
	case .Checkbox, .Toggle, .Radio, .Tab:
		objc_send(nil, element, "setAccessibilityLabel:", _to_ns_string(node.label))
		objc_send(nil, element, "setAccessibilityValue:", objc_send(^NS.Object, NS.Number, "numberWithBool:", NS.BOOL(node.is_on)))
	case:
		objc_send(nil, element, "setAccessibilityLabel:", _to_ns_string(node.label))

		value: rawptr
		if node.value != "" do value = _to_ns_string(node.value)

		if node.range[0] != node.range[1] {
			// VoiceOver reads a value with no range as 0%, so it gets the number, its range and the words.
			objc_send(nil, element, "setAccessibilityValue:", _to_ns_number(node.number))
			objc_send(nil, element, "setAccessibilityMinValue:", _to_ns_number(node.range[0]))
			objc_send(nil, element, "setAccessibilityMaxValue:", _to_ns_number(node.range[1]))
			objc_send(nil, element, "setAccessibilityValueDescription:", value)
		} else {
			objc_send(nil, element, "setAccessibilityValue:", value)
		}
		objc_send(nil, element, "setAccessibilitySelected:", NS.BOOL(node.is_on))
	}
}

_to_appkit_role :: proc(role: Role) -> (^NS.String, ^NS.String) {
	switch role {
	case .None:
		return NS.AT("AXGroup"), nil
	case .Button:
		return NS.AT("AXButton"), nil
	case .Checkbox:
		return NS.AT("AXCheckBox"), nil
	case .Toggle:
		return NS.AT("AXCheckBox"), NS.AT("AXSwitch")
	case .Text_Field:
		return NS.AT("AXTextField"), nil
	case .Menu_Item:
		return NS.AT("AXMenuItem"), nil
	case .Row:
		return NS.AT("AXRow"), nil
	case .Text, .Toast:
		return NS.AT("AXStaticText"), nil
	case .Image:
		return NS.AT("AXImage"), nil
	case .Popover:
		return NS.AT("AXPopover"), nil
	case .Slider:
		return NS.AT("AXSlider"), nil
	case .Radio:
		return NS.AT("AXRadioButton"), nil
	case .Tab:
		return NS.AT("AXRadioButton"), NS.AT("AXTabButton")
	case .Pop_Up:
		return NS.AT("AXPopUpButton"), nil
	case .Progress:
		return NS.AT("AXProgressIndicator"), nil
	case .Tooltip:
		return NS.AT("AXHelpTag"), nil
	case .Dialog:
		return NS.AT("AXGroup"), NS.AT("AXDialog")
	case .Splitter:
		return NS.AT("AXSplitter"), nil
	case .Scroll_Area:
		return NS.AT("AXScrollArea"), nil
	}

	return NS.AT("AXGroup"), nil
}

// A toast announces its text once, the way macOS announces a notification.
_announce :: proc(text: string) {
	HIGH_PRIORITY :: 90
	values := [2]^NS.Object{_to_ns_string(text), objc_send(^NS.Object, NS.Number, "numberWithInt:", i32(HIGH_PRIORITY))}
	keys := [2]^NS.Object{NS.AT("AXAnnouncementKey"), NS.AT("AXPriorityKey")}
	info := objc_send(^NS.Object, NS.Dictionary, "dictionaryWithObjects:forKeys:count:", &values[0], &keys[0], NS.UInteger(2))
	_post_a11y_with_info(_state.app, NS.AT("AXAnnouncementRequested"), info)
}

_to_ns_string :: proc(text: string) -> ^NS.Object {
	return objc_send(^NS.Object, NS.String.alloc()->initWithOdinString(text), "autorelease")
}

_to_ns_number :: proc(value: f32) -> ^NS.Object {
	return objc_send(^NS.Object, NS.Number, "numberWithDouble:", f64(value))
}

_to_ns_array :: proc(objects: []^NS.Object) -> ^NS.Array {
	if len(objects) == 0 do return objc_send(^NS.Array, NS.Array, "array")

	return objc_send(^NS.Array, NS.Array.alloc()->initWithObjects(raw_data(objects), NS.UInteger(len(objects))), "autorelease")
}

// A box's rect in window points from the top left, as AppKit measures from the bottom left.
_to_appkit_rect :: proc "contextless" (rect: [4]f32, height: f64) -> NS.Rect {
	return {
		{NS.Float(rect.x), NS.Float(height - f64(rect.w))},
		{NS.Float(rect.z - rect.x), NS.Float(rect.w - rect.y)},
	}
}

_to_screen_rect :: proc(window: ^Native_Window, rect: [4]f32) -> NS.Rect {
	in_window := _to_appkit_rect(rect, f64(window.size.y))

	return objc_send(NS.Rect, window.ns_window, "convertRectToScreen:", in_window)
}

_release_a11y :: proc(window: ^Native_Window) {
	state := &window.a11y
	for _, element in state.elements do element->release()
	if state.top != nil do state.top->release()
	delete(state.elements)
	delete(state.shown)
	delete(state.placed_at)
	delete(state.placed)
	delete(state.info)
	state^ = {}
}
