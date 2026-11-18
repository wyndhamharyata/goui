package platform

import "base:intrinsics"
import "core:strings"
import NS "core:sys/darwin/Foundation"

// macOS key code plus one on a US layout, so 0 is None. Unnamed keys still arrive; see to_key(105).
Key :: enum u16 {
	None          = 0,
	A             = 1,
	S             = 2,
	D             = 3,
	F             = 4,
	H             = 5,
	G             = 6,
	Z             = 7,
	X             = 8,
	C             = 9,
	V             = 10,
	B             = 12,
	Q             = 13,
	W             = 14,
	E             = 15,
	R             = 16,
	Y             = 17,
	T             = 18,
	Digit_1       = 19,
	Digit_2       = 20,
	Digit_3       = 21,
	Digit_4       = 22,
	Digit_6       = 23,
	Digit_5       = 24,
	Equal         = 25,
	Digit_9       = 26,
	Digit_7       = 27,
	Minus         = 28,
	Digit_8       = 29,
	Digit_0       = 30,
	Right_Bracket = 31,
	O             = 32,
	U             = 33,
	Left_Bracket  = 34,
	I             = 35,
	P             = 36,
	Return        = 37,
	L             = 38,
	J             = 39,
	Quote         = 40,
	K             = 41,
	Semicolon     = 42,
	Backslash     = 43,
	Comma         = 44,
	Slash         = 45,
	N             = 46,
	M             = 47,
	Period        = 48,
	Tab           = 49,
	Space         = 50,
	Grave         = 51,
	Delete        = 52,
	Escape        = 54,
	// The modifier keys, which arrive as presses and releases of their own.
	Right_Command  = 55,
	Command        = 56,
	Shift          = 57,
	Option         = 59,
	Control        = 60,
	Right_Shift    = 61,
	Right_Option   = 62,
	Right_Control  = 63,
	Enter          = 77,
	Home           = 116,
	Page_Up        = 117,
	Forward_Delete = 118,
	End            = 120,
	Page_Down      = 122,
	Left           = 124,
	Right          = 125,
	Down           = 126,
	Up             = 127,
}

to_key :: proc "contextless" (code: u16) -> Key {
	return Key(code + 1)
}

// The text a key types with no modifier or with Shift; empty for a key that types no text.
to_key_text :: proc(key: Key, is_shifted: bool) -> string {
	#partial switch key {
	case .Return, .Enter:
		return "\r"
	case .Tab:
		return "\t"
	case .Space:
		return " "
	case .Escape:
		return "\x1b"
	case .Delete:
		return "\x7f"
	}

	@(static, rodata) LETTERS := [?]struct {
		key:           Key,
		plain, shifted: string,
	} {
		{.A, "a", "A"}, {.B, "b", "B"}, {.C, "c", "C"}, {.D, "d", "D"}, {.E, "e", "E"},
		{.F, "f", "F"}, {.G, "g", "G"}, {.H, "h", "H"}, {.I, "i", "I"}, {.J, "j", "J"},
		{.K, "k", "K"}, {.L, "l", "L"}, {.M, "m", "M"}, {.N, "n", "N"}, {.O, "o", "O"},
		{.P, "p", "P"}, {.Q, "q", "Q"}, {.R, "r", "R"}, {.S, "s", "S"}, {.T, "t", "T"},
		{.U, "u", "U"}, {.V, "v", "V"}, {.W, "w", "W"}, {.X, "x", "X"}, {.Y, "y", "Y"},
		{.Z, "z", "Z"}, {.Digit_0, "0", ")"}, {.Digit_1, "1", "!"}, {.Digit_2, "2", "@"},
		{.Digit_3, "3", "#"}, {.Digit_4, "4", "$"}, {.Digit_5, "5", "%"}, {.Digit_6, "6", "^"},
		{.Digit_7, "7", "&"}, {.Digit_8, "8", "*"}, {.Digit_9, "9", "("}, {.Equal, "=", "+"},
		{.Minus, "-", "_"}, {.Comma, ",", "<"}, {.Period, ".", ">"}, {.Slash, "/", "?"},
		{.Semicolon, ";", ":"}, {.Quote, "'", "\""}, {.Left_Bracket, "[", "{"},
		{.Right_Bracket, "]", "}"}, {.Backslash, "\\", "|"}, {.Grave, "`", "~"},
	}
	for letter in LETTERS {
		if letter.key == key do return letter.shifted if is_shifted else letter.plain
	}

	return ""
}

_Key_Down_Result :: enum {
	// The key press was appended as an event.
	Taken,
	// The window has a text field, which reads the key as text.
	To_App,
	// The menu bar used the key as a shortcut.
	To_Menu,
}

_apply_key_down :: proc(event: ^NS.Event, window: ^Native_Window, modifiers: Modifiers) -> _Key_Down_Result {
	key := to_key(event->keyCode())
	if int(key) < 128 do window.down_keys += {int(key)}

	// The menu bar gets its shortcuts first. Edit and View items send them back as key presses.
	if .Command in modifiers {
		bar := objc_send(^NS.Menu, _state.app, "mainMenu")
		if bar != nil && bool(objc_send(NS.BOOL, bar, "performKeyEquivalent:", event)) do return .To_Menu
	}

	is_typing := window.is_text_input && .Command not_in modifiers && .Control not_in modifiers
	if is_typing {
		_request_frame_of(window)
		return .To_App
	}

	append(
		&window.events,
		Key_Press {
			key = key,
			characters = strings.clone(event->charactersIgnoringModifiers()->odinString(), _event_allocator(window)),
			modifiers = modifiers,
		},
	)

	return .Taken
}

_apply_key_up :: proc(window: ^Native_Window, event: ^NS.Event) {
	key := to_key(event->keyCode())
	if int(key) < 128 do window.down_keys -= {int(key)}

	append(&window.events, Key_Release{key})
}

// A modifier key went down or up. False for a key that is no modifier.
_apply_flags_changed :: proc(window: ^Native_Window, event: ^NS.Event) -> bool {
	key := to_key(event->keyCode())
	bit := _to_device_bit(key)
	if bit == 0 do return false

	if transmute(NS.UInteger)event->modifierFlags() & bit != 0 {
		window.down_keys += {int(key)}
		append(&window.events, Key_Press{key = key, modifiers = _to_modifiers(event)})
	} else {
		window.down_keys -= {int(key)}
		append(&window.events, Key_Release{key})
	}

	return true
}

// The bit of modifierFlags set while this one modifier key is down, as IOKit's NX_DEVICE masks name it, or 0.
_to_device_bit :: proc(key: Key) -> NS.UInteger {
	#partial switch key {
	case .Control:
		return 0x1
	case .Shift:
		return 0x2
	case .Right_Shift:
		return 0x4
	case .Command:
		return 0x8
	case .Right_Command:
		return 0x10
	case .Option:
		return 0x20
	case .Right_Option:
		return 0x40
	case .Right_Control:
		return 0x2000
	}

	return 0
}
