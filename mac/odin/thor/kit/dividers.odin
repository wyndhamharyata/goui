package kit

import "../ui"

// A 1-point horizontal line across the parent.
divider :: proc(style: ui.Style = {}) -> ui.Signal {
	look := ui.Style {
		width  = ui.fill(),
		height = ui.points(1),
		bg     = colors.line,
	}

	return ui.signal(ui.box("", ui.merge(look, style)))
}

// A line between menu items.
menu_separator :: proc() {
	ui.box("", {width = ui.fill(), height = ui.points(1), bg = colors.line})
}
