package platform

import "base:intrinsics"
import "base:runtime"
import NS "core:sys/darwin/Foundation"

Modifier :: enum {
	Shift,
	Control,
	Option,
	Command,
}

Modifiers :: bit_set[Modifier]

Mouse_Button :: enum {
	Left,
	Right,
	Middle,
}

Mouse_Move :: struct {
	pos: [2]f32,
}

Mouse_Press :: struct {
	pos:         [2]f32,
	button:      Mouse_Button,
	modifiers:   Modifiers,
	// 1 for the first press, 2 for the second press of a double click, and so on.
	count:         int,
}

Mouse_Release :: struct {
	button: Mouse_Button,
}

Mouse_Exit :: struct {
}

Scroll :: struct {
	// Points for a trackpad, lines for a mouse wheel.
	delta:      [2]f32,
	is_precise: bool,
	is_start:   bool,
}

Key_Press :: struct {
	key:        Key,
	characters: string,
	modifiers:  Modifiers,
}

// A key went up. The window gets one for each key held down as it loses the keyboard.
Key_Release :: struct {
	key: Key,
}

Text_Insert :: struct {
	text: string,
}

Text_Marked :: struct {
	text: string,
}

Text_Command :: struct {
	name: string,
}

Event :: union {
	Text_Insert,
	Text_Marked,
	Text_Command,
	Mouse_Move,
	Mouse_Press,
	Mouse_Release,
	Mouse_Exit,
	Scroll,
	Key_Press,
	Key_Release,
	Screen_Change,
	Appearance_Change,
	Accessibility_Action,
	Menu_Pick,
}

// The person picked the app menu item with this id, one the app put there.
Menu_Pick :: struct {
	id: string,
}

// VoiceOver, Voice Control or Switch Control asked the element with this key to act.
Accessibility_Action :: struct {
	key:  u64,
	kind: Accessibility_Action_Kind,
}

Accessibility_Action_Kind :: enum {
	// Activate it, as a click or Return does.
	Press,
	// Step its value up or down, as its arrow keys do.
	Increment,
	Decrement,
	// Its secondary action, as a right click.
	Show_Menu,
	// Give it keyboard focus, as the VoiceOver cursor moves onto it.
	Focus,
	// Scroll a scroll area by its own size, toward its start or its end.
	Scroll_Page_Back,
	Scroll_Page_Forward,
}

// The appearance or accent color changed in System Settings.
Appearance_Change :: struct {}

// The window moved to another screen, which may be a different size.
Screen_Change :: struct {}

// Returns events for the window whose frame is running.
list_events :: proc() -> []Event {
	window := current_window()
	if window == nil do return nil

	return window.events[:]
}

// Turns one AppKit event into thor events, and reports whether AppKit may drop it.
_apply_event :: proc(event: ^NS.Event) -> bool {
	if event->type() == .ApplicationDefined {
		_request_every_frame()
		return true
	}

	window := _find_event_window(event)
	if window == nil do return false

	// Only a key press thor acts on is spent; AppKit still gets the rest.
	is_key_press_taken := false

	#partial switch event->type() {
	case .MouseMoved, .LeftMouseDragged, .RightMouseDragged, .OtherMouseDragged:
		_take_mouse_move(window, event)
	case .LeftMouseDown, .RightMouseDown, .OtherMouseDown:
		_take_mouse_press(window, event)
	case .LeftMouseUp, .RightMouseUp, .OtherMouseUp:
		append(&window.events, Mouse_Release{_to_button(event)})
	case .AppKitDefined:
		// AppKit warns "Window move completed without beginning" on subtype 21 in this event loop,
		// even after sendEvent got subtype 20, the begin. Subtype 4 gives AppKit the new place.
		return event->subtype() == 21
	case .MouseExited:
		append(&window.events, Mouse_Exit{})
	case .ScrollWheel:
		append(&window.events, _to_scroll(event))
	case .KeyDown:
		switch _apply_key_down(event, window, _to_modifiers(event)) {
		case .To_App:
			return false
		case .To_Menu:
			return true
		case .Taken:
			is_key_press_taken = true
		}
	case .KeyUp:
		_apply_key_up(window, event)
	case .FlagsChanged:
		if !_apply_flags_changed(window, event) do return false
	case:
		return false
	}

	_request_frame_of(window)

	return is_key_press_taken
}

_take_mouse_move :: proc(window: ^Native_Window, event: ^NS.Event) {
	append(&window.events, Mouse_Move{_read_pos(event, window)})
}

_take_mouse_press :: proc(window: ^Native_Window, event: ^NS.Event) {
	button := _to_button(event)
	click_count := int(objc_send(NS.Integer, event, "clickCount"))
	append(&window.events, Mouse_Press{_read_pos(event, window), button, _to_modifiers(event), click_count})
}

// The window the event belongs to: its own, or else the one with the keyboard.
_find_event_window :: proc(event: ^NS.Event) -> ^Native_Window {
	ns_window := event->window()
	if ns_window == nil do return _find_key_window()

	return _find_by_ns_window(ns_window)
}

// A pointer position in the window's points, measured from its top left.
_read_pos :: proc(event: ^NS.Event, window: ^Native_Window) -> [2]f32 {
	location := event->locationInWindow()

	if event->window() == nil {
		location = objc_send(NS.Point, window.ns_window, "convertPointFromScreen:", location)
	}

	return {f32(location.x), window.size.y - f32(location.y)}
}

_to_modifiers :: proc(event: ^NS.Event) -> Modifiers {
	flags := transmute(NS.UInteger)event->modifierFlags()
	modifiers: Modifiers

	if flags & (1 << 17) != 0 do modifiers += {.Shift}
	if flags & (1 << 18) != 0 do modifiers += {.Control}
	if flags & (1 << 19) != 0 do modifiers += {.Option}
	if flags & (1 << 20) != 0 do modifiers += {.Command}

	return modifiers
}

_to_scroll :: proc(event: ^NS.Event) -> Scroll {
	// Phases 1 and 32 are NSEventPhaseBegan and NSEventPhaseMayBegin.
	phase := objc_send(NS.UInteger, event, "phase")

	return {
		is_start = phase == 1 || phase == 32,
		delta = {f32(event->scrollingDeltaX()), f32(event->scrollingDeltaY())},
		is_precise = bool(event->hasPreciseScrollingDeltas()),
	}
}

_to_button :: proc(event: ^NS.Event) -> Mouse_Button {
	switch event->buttonNumber() {
	case 0:
		return .Left
	case 1:
		return .Right
	}

	return .Middle
}

_event_allocator :: proc(window: ^Native_Window) -> runtime.Allocator {
	return runtime.arena_allocator(&window._event_arena[window._event_arena_index])
}
