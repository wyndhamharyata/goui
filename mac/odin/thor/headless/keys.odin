package headless

import "../platform"
import "core:log"

// Presses a key in the key window. A text field gets text or a command such as deleteBackward:.
press :: proc(key: platform.Key, modifiers: platform.Modifiers = {}) {
	settle()
	window := _to_key_window()
	text := platform.to_key_text(key, .Shift in modifiers)
	is_typing := window._platform.is_text_input && .Command not_in modifiers && .Control not_in modifiers
	if is_typing {
		platform.step_headless(window._platform, _to_text_field_event(key, modifiers, text))
	} else {
		platform.step_headless(window._platform, platform.Key_Press{key, text, modifiers})
	}
	platform.step_headless(window._platform, platform.Key_Release{key})
	settle()
}

// Presses a key in the key window, outside a text field, and keeps it down until release.
hold_key :: proc(key: platform.Key, modifiers: platform.Modifiers = {}) {
	settle()
	window := _to_key_window()
	platform.step_headless(window._platform, platform.Key_Press{key, platform.to_key_text(key, .Shift in modifiers), modifiers})
	if int(key) < 128 do _session.held_keys += {int(key)}
	settle()
}

// Lets go of the button and the keys that hold and hold_key pressed.
release_pointer :: proc() {
	window := _to_key_window()
	if _session.is_holding do platform.step_headless(window._platform, platform.Mouse_Release{.Left})
	for key in _session.held_keys do platform.step_headless(window._platform, platform.Key_Release{platform.Key(key)})
	_session.is_holding, _session.held_keys = false, {}
	settle()
}

// Types text into the text field that has the keyboard.
type_text :: proc(text: string, loc := #caller_location) {
	settle()
	window := _to_key_window()
	if !window._platform.is_text_input {
		log.errorf("headless: no text field has the keyboard for %q. Click a text field first.", text, location = loc)
		return
	}
	platform.step_headless(window._platform, platform.Text_Insert{text})
	settle()
}

// The event a text field gets for this key: a command, or the text the key types.
_to_text_field_event :: proc(key: platform.Key, modifiers: platform.Modifiers, text: string) -> platform.Event {
	is_shifted := .Shift in modifiers
	#partial switch key {
	case .Return, .Enter:
		return platform.Text_Command{"insertNewline:"}
	case .Tab:
		return platform.Text_Command{"insertBacktab:" if is_shifted else "insertTab:"}
	case .Escape:
		return platform.Text_Command{"cancelOperation:"}
	case .Delete:
		return platform.Text_Command{"deleteWordBackward:" if .Option in modifiers else "deleteBackward:"}
	case .Forward_Delete:
		return platform.Text_Command{"deleteForward:"}
	case .Left:
		return platform.Text_Command{"moveLeftAndModifySelection:" if is_shifted else "moveLeft:"}
	case .Right:
		return platform.Text_Command{"moveRightAndModifySelection:" if is_shifted else "moveRight:"}
	case .Up:
		return platform.Text_Command{"moveUpAndModifySelection:" if is_shifted else "moveUp:"}
	case .Down:
		return platform.Text_Command{"moveDownAndModifySelection:" if is_shifted else "moveDown:"}
	case .Home:
		return platform.Text_Command{"moveToBeginningOfDocument:"}
	case .End:
		return platform.Text_Command{"moveToEndOfDocument:"}
	}
	if text == "" do return nil

	return platform.Text_Insert{text}
}
