package headless

import "../app"
import "../ui"
import "core:fmt"
import "core:strings"

// One line per element, with its role, label, value and state, indented under its parent.
// Layout boxes and the insides of a control are left out.
tree :: proc(with_rects := false, window := app.MAIN_WINDOW, allocator := context.temp_allocator) -> string {
	settle()
	builder := strings.builder_make(allocator)
	opened := _find_window(window)
	if opened == nil {
		fmt.sbprintf(&builder, "no window %q is open\n", window)
		return strings.to_string(builder)
	}

	_write_window_header(&builder, opened, window)
	found := make([dynamic]ui.Accessible, context.temp_allocator)
	roots := _to_roots(opened)
	ui._list_a11y(roots[:], &found)
	for item in found {
		for _ in 0 ..= item.depth do strings.write_string(&builder, "  ")
		strings.write_string(&builder, _to_tree_line(item.box, with_rects))
		strings.write_byte(&builder, '\n')
	}

	return strings.to_string(builder)
}

// The first line of the tree: which window, its size, its look and its zoom.
_write_window_header :: proc(builder: ^strings.Builder, opened: ^app.Window, window: string) {
	size := opened._platform.size
	look := "dark" if app._theme.is_dark else "light"
	name := "window"
	if window != app.MAIN_WINDOW do name = fmt.tprintf("window %q", window)
	fmt.sbprintf(builder, "%s %.0f×%.0f %s %.0f%%\n", name, size.x, size.y, look, opened._zoom.shown * 100)
}

// One element as the tree shows it: `button "Save" focused`.
_to_tree_line :: proc(box: ^ui.Box, with_rects: bool) -> string {
	role, label := ui._to_role(box)
	builder := strings.builder_make(context.temp_allocator)
	strings.write_string(&builder, strings.to_lower(fmt.tprint(role), context.temp_allocator))
	fmt.sbprintf(&builder, " %q", label)
	if box.value != "" do fmt.sbprintf(&builder, " value %q", box.value)
	if box.is_on do strings.write_string(&builder, " on")
	window := _window_of(box)
	if window != nil && box._key != 0 && box._key == window._ui._focused_key do strings.write_string(&builder, " focused")
	if role == .Button && box.style.pointer != .Click do strings.write_string(&builder, " disabled")
	if with_rects {
		origin, size := box.rect.xy, box.rect.zw - box.rect.xy
		fmt.sbprintf(&builder, " %.0f,%.0f %.0f×%.0f", origin.x, origin.y, size.x, size.y)
	}

	return strings.to_string(builder)
}
