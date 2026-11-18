package kit

import "../platform"
import "../ui"
import "core:math"
import "core:time"

_TOOLTIP_DELAY :: 800 * time.Millisecond
_TOOLTIP_GAP :: 6

_Tooltip :: struct {
	// The element the pointer rests on, and when it started resting.
	_key:         u64,
	rested_at:    time.Tick,
	// A press or a key hides the tooltip until the pointer leaves.
	is_dismissed: bool,
	shown_frame:  int,
}

// The anchor must take the pointer: a control, or a box with pointer = .Hover.
tooltip :: proc(anchor: ui.Target, text: string) {
	anchor_box, anchor_rect, ok := _to_anchor(anchor)
	// A point anchor has nothing for the pointer to rest on.
	if !ok || anchor_box == nil do return

	if !ui.signal(anchor_box).is_hovered {
		if _window.tooltip._key == anchor_box._key do _window.tooltip._key = 0
		return
	}

	if _is_tooltip_due(anchor_box) do _build_tooltip(anchor_rect, text)
}

// Tracks the pointer resting on the anchor; true once it has rested long enough to show.
_is_tooltip_due :: proc(anchor_box: ^ui.Box) -> bool {
	now := platform.now()
	frame := ui._state._frame_index
	if _window.tooltip._key != anchor_box._key {
		is_switching := _window.tooltip.shown_frame > 0 && _window.tooltip.shown_frame >= frame - 1
		_window.tooltip = {
			_key        = anchor_box._key,
			rested_at   = now,
			shown_frame = _window.tooltip.shown_frame,
		}
		if is_switching do _window.tooltip.rested_at = time.tick_add(now, -_TOOLTIP_DELAY)
	}
	if ui._state._is_pressed || ui._state._pressed_keys != {} do _window.tooltip.is_dismissed = true
	if _window.tooltip.is_dismissed do return false

	waited := time.tick_diff(_window.tooltip.rested_at, now)
	if waited < _TOOLTIP_DELAY {
		ui.request_frame_after(_TOOLTIP_DELAY - waited)
		return false
	}
	_window.tooltip.shown_frame = frame

	return true
}

_build_tooltip :: proc(anchor_rect: [4]f32, text: string) {
	last := ui.find_box("tooltip", ui._state._overlay_root)
	size := last.size if last != nil else {}
	window := ui.window_size()
	pos := [2]f32{math.round((anchor_rect.x + anchor_rect.z - size.x) / 2), anchor_rect.w + _TOOLTIP_GAP}
	if pos.y + size.y > window.y - MENU_MARGIN do pos.y = anchor_rect.y - _TOOLTIP_GAP - size.y
	pos.x = clamp(pos.x, MENU_MARGIN, max(MENU_MARGIN, window.x - size.x - MENU_MARGIN))

	look := ui.Style {
		padding       = {8, 4, 8, 4},
		corner_radius = shape.radius_field - _FIELD_INSET_RADIUS,
		bg            = colors.popover,
		border_width  = shape.border,
		border_color  = colors.line,
		text_color    = colors.base_content,
		font_size     = 12,
		pos           = pos,
		// Hidden until the first layout, so it never flashes in the wrong place.
		fade  = 0 if size.y > 0 else 1,
		flags = {.Floating, .Fade_In_Out},
	}
	ui.push_parent(ui._state._overlay_root)
	box := ui.box("tooltip", look, text)
	box.role, box.label = .Tooltip, text
	ui.pop_parent()
	if size.y == 0 do ui.request_frame()
}
