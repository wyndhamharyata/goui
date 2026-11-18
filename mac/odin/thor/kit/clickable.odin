package kit

import "core:math/linalg"
import "../ui"

_CARD_HOVER_LIGHTEN :: 0.06
_CARD_PRESS_LIGHTEN :: 0.1

// For a card or row that opens something; use list_row for selecting. label is its VoiceOver name.
// Inside the if, ui.here() is its Signal.
@(deferred_none = ui.pop_parent)
clickable :: proc(id: string, label: string, style: ui.Style = {}) -> bool {
	base := ui.Style {
		hover_bg = with_opacity(colors.base_content, HOVER_OPACITY),
		press_bg = with_opacity(colors.base_content, SELECTED_OPACITY),
		pointer  = .Click,
	}
	merged := ui.merge(base, style)
	// Row hover would show through a filled card, so hover mixes in the text color instead.
	if style.bg.a > 0 && style.hover_bg == {} {
		merged.hover_bg = linalg.lerp(style.bg, colors.base_content, _CARD_HOVER_LIGHTEN)
	}
	if style.bg.a > 0 && style.press_bg == {} {
		merged.press_bg = linalg.lerp(style.bg, colors.base_content, _CARD_PRESS_LIGHTEN)
	}
	box := ui.box(id, merged)
	box.role, box.label = .Row, label
	ui.push_parent(box)

	return true
}
