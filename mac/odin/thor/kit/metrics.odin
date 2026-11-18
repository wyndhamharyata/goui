package kit

import "../ui"
import "core:time"

// Corner radii and borders, with daisyUI's names. One shape serves both appearances.
Shape :: struct {
	// Corner radius for checkboxes.
	radius_selector: f32,
	// Buttons and text fields; rows, menu items, and icon buttons take _FIELD_INSET_RADIUS less.
	radius_field:    f32,
	// Popovers, menus, and toasts.
	radius_box:      f32,
	border:          f32,
}

_FIELD_INSET_RADIUS :: 2

shape := Shape {
	radius_selector = 4,
	radius_field    = 8,
	radius_box      = 10,
	border          = 1,
}

// fast for hovers and knobs, normal for moves, slow for large panels.
Motions :: struct {
	fast, normal, slow: ui.Motion,
}

motion := Motions {
	fast = {duration = 150 * time.Millisecond},
	normal = {duration = 250 * time.Millisecond},
	slow = {duration = 400 * time.Millisecond, bounce = 0.15},
}

// The shadows under kit's menus and dialogs. Their color follows colors.shadow.
Shadows :: struct {
	menu, dialog: ui.Shadow,
}

shadows := Shadows {
	menu   = {offset = {0, 8}, blur = 12},
	dialog = {offset = {0, 12}, blur = 20},
}

SMALL_TEXT_SIZE :: 12.5

_BUTTON_HEIGHT :: 32

ICON_BUTTON_PADDING :: 4
