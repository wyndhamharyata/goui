package kit

import "../ui"
import "core:fmt"

// The combobox with its menu open, by its field's key.
_Search :: struct {
	_key:        u64,
	highlighted: int,
}

// input holds the typed text. Unfocused, the field shows selected^'s label.
combobox :: proc(
	id: string,
	selected: ^string,
	input: ^Text_Input,
	options: []Option,
	placeholder := "",
	width := ui.Length{},
) -> ui.Signal {
	field := input
	field.is_taking_up_down = true
	selected_label := _to_option_label(options, selected^)
	if !field.is_focused && to_input_text(field) != selected_label do set_input_text(field, selected_label)

	signal := _build_combobox_field(id, field, placeholder, width)
	box := signal.box
	state := &_window.search
	_track_combobox_search(state, field, box._key)

	typed := to_input_text(field)
	// While the field shows the selected label, list every option like a menu.
	ranked := _to_ranked_indexes(_to_labels(options), "" if typed == selected_label else typed)
	is_changed := false
	if state._key == box._key && len(ranked) > 0 {
		is_changed = _build_combobox_options(id, box, options, ranked, selected, field, state)
	}

	signal.is_changed = is_changed

	return signal
}

_build_combobox_field :: proc(id: string, field: ^Text_Input, placeholder: string, width: ui.Length) -> ui.Signal {
	field_width := ui.fill()
	if width != {} do field_width = width
	icon := ""
	if width == {} do icon = "chevron.up.chevron.down"

	return text_field(id, field, placeholder, icon, style = {width = field_width})
}

// Opens the list when the person types, and closes it on Escape.
_track_combobox_search :: proc(state: ^_Search, field: ^Text_Input, key: u64) {
	if field.is_focused && (field.is_changed || field.step != 0) && state._key != key {
		state^ = {
			_key = key,
		}
	}
	if field.is_cancelled && state._key == key do state^ = {}
}

// The options popover: clicking one or submitting the typed one picks it.
_build_combobox_options :: proc(id: string, box: ^ui.Box, options: []Option, ranked: []int, selected: ^string, field: ^Text_Input, state: ^_Search) -> bool {
	state.highlighted = clamp(state.highlighted + field.step, 0, len(ranked) - 1)

	is_changed := false
	is_open := true
	if menu(fmt.tprintf("%s_options", id), &is_open, box) {
		// Keeps the keyboard in the field, not the popover.
		_window.popover.is_focusing_first = false
		for index, place in ranked {
			option := options[index]
			item := menu_item(option.id, option.label, is_checked = option.id == selected^, is_highlighted = place == state.highlighted, is_disabled = option.is_disabled)
			if item.is_activated do is_changed = _select_option(field, selected, option)
		}
	}

	highlighted := options[ranked[state.highlighted]]
	if field.is_submitted && !highlighted.is_disabled do is_changed = _select_option(field, selected, highlighted)
	if !is_open || is_changed do state^ = {}

	return is_changed
}

_select_option :: proc(field: ^Text_Input, selected: ^string, option: Option) -> bool {
	set_input_text(field, option.label)
	is_changed := selected^ != option.id
	selected^ = option.id
	ui.request_frame()

	return is_changed
}
