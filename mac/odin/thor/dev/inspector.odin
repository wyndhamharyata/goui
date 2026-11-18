package dev

import "../kit"
import "../platform"
import "../ui"
import "core:fmt"
import "core:mem"
import "core:reflect"
import "core:strings"

INSPECTOR_WIDTH :: 340
INSPECTOR_ROW_HEIGHT :: 20

_INSPECTOR_ID :: "thor_inspector"

_Inspected :: struct {
	path:  string,
	label: string,
	depth: int,
	rect:  [4]f32,
	clip:  [4]f32,
	style: ui.Style,
	text:  string,
}

is_inspecting: bool
is_outlining: bool

_inspector: struct {
	// read_inspector_tree copies each box's strings and frees them when it reads the next tree.
	boxes:    [dynamic]_Inspected,
	// The selected box's path in the list; it outlives the frame.
	selected: string,
	hovered:  int,
	// The inspector panel's rect last frame. The pointer in it points at the panel, not the app.
	panel:    [4]f32,
}

// Call it with each frame's events, before the app builds its boxes.
_apply_inspector_keys :: proc(events: []platform.Event) {
	for event in events {
		press := event.(platform.Key_Press) or_continue
		if press.modifiers != {.Command, .Option} do continue

		#partial switch press.key {
		case .I:
			is_inspecting = !is_inspecting
		case .O:
			if is_inspecting do is_outlining = !is_outlining
		}
		ui.request_frame()
	}
}

// Call it at the root, after the app builds its boxes.
build_inspector :: proc() {
	if !is_inspecting do return

	boxes := _inspector.boxes[:]
	_update_hovered(boxes)
	shown_index := _to_shown_index(boxes)

	layer := ui.Style {
		width  = ui.fill(),
		height = ui.fill(),
		axis   = .X,
		flags  = {.Floating},
	}
	if ui.overlay(_INSPECTOR_ID, layer) {
		if is_outlining {
			outline := kit.with_opacity(kit.colors.primary, 0.35)
			for box in boxes do _mark_box(box, {}, outline)
		}
		if shown_index >= 0 do _mark_box(boxes[shown_index], kit.with_opacity(kit.colors.primary, 0.18), kit.colors.primary)

		_build_panel(boxes, shown_index)
	}
}

// Points hovered at the topmost box under the pointer, unless the pointer is on the panel.
_update_hovered :: proc(boxes: []_Inspected) {
	mouse := ui.pointer_pos()
	_inspector.hovered = -1
	if _is_inside(_inspector.panel, mouse) do return

	for item, index in boxes {
		if _is_inside(item.rect, mouse) && _is_inside(item.clip, mouse) do _inspector.hovered = index
	}
}

// The hovered box, else the selected one.
_to_shown_index :: proc(boxes: []_Inspected) -> int {
	if _inspector.hovered >= 0 do return _inspector.hovered

	shown_index := -1
	for item, index in boxes {
		if item.path == _inspector.selected do shown_index = index
	}

	return shown_index
}

_build_panel :: proc(boxes: []_Inspected, shown_index: int) {
	ui.box("", {width = ui.fill(), height = ui.fill()})
	panel := ui.Style {
		width        = ui.points(INSPECTOR_WIDTH),
		height       = ui.fill(),
		axis         = .Y,
		padding      = {12, 12, 12, 12},
		gap          = 8,
		bg           = kit.colors.base_200,
		border_width = 1,
		border_color = kit.colors.line,
		pointer      = .Click,
	}
	if ui.col("panel", panel) {
		window := ui.window_size()
		zoom_text := fmt.tprintf("zoom %.0f%%  window %.0f × %.0f", ui._state._zoom * 100, window.x, window.y)
		kit.text(zoom_text, kit.with_opacity(kit.colors.base_content, 0.7), 12)
		if shown_index >= 0 do _build_details(boxes[shown_index])
		kit.divider()
		_build_tree(boxes)
	}
}

// Call it after ui._end_frame, so the next frame's inspector has each box's place and style.
_read_inspector_tree :: proc() {
	if !is_inspecting do return

	for box in _inspector.boxes {
		delete(box.path, _heap)
		delete(box.label, _heap)
		delete(box.text, _heap)
	}
	clear(&_inspector.boxes)
	_inspector.boxes.allocator = _heap
	_inspector.panel = {}

	for root in ([]^ui.Box{ui._state._root, ui._state._overlay_root}) {
		for child := root.first; child != nil; child = child.next do _read_box(child, 0)
	}
}

_read_box :: proc(box: ^ui.Box, depth: int) {
	if box.id == _INSPECTOR_ID {
		if panel := ui.find_box("panel", box); panel != nil do _inspector.panel = panel.rect
		return
	}

	label := box.id
	if label == "" {
		label = "_"
		if box.text != "" do label = fmt.tprintf("\"%s\"", ui._to_short(box.text))
	}
	inspected := _Inspected {
		path  = strings.clone(ui._to_box_path(box), _heap),
		label = strings.clone(label, _heap),
		depth = depth,
		rect  = box.rect,
		clip  = box.clip,
		style = box.style,
		text  = strings.clone(box.text, _heap),
	}
	append(&_inspector.boxes, inspected)

	for child := box.first; child != nil; child = child.next do _read_box(child, depth + 1)
}

// Marks the part of the box that its parents do not clip.
_mark_box :: proc(item: _Inspected, bg, border: [4]f32) {
	rect := [4]f32 {
		max(item.rect.x, item.clip.x),
		max(item.rect.y, item.clip.y),
		min(item.rect.z, item.clip.z),
		min(item.rect.w, item.clip.w),
	}
	if rect.z <= rect.x || rect.w <= rect.y do return

	style := ui.Style {
		width        = ui.points(rect.z - rect.x),
		height       = ui.points(rect.w - rect.y),
		pos          = {rect.x, rect.y},
		bg           = bg,
		border_width = 1,
		border_color = border,
		flags        = {.Floating},
	}
	ui.box("", style)
}

// The box's path, place and size, then each style field it sets away from zero.
_build_details :: proc(item: _Inspected) {
	kit.text(item.path, fit = .Wrap)

	rect := item.rect
	_small_text(fmt.tprintf("x %.0f  y %.0f  w %.0f  h %.0f", rect.x, rect.y, rect.z - rect.x, rect.w - rect.y))
	_small_text(fmt.tprintf("width %s  height %s", _to_size_text(item.style.width), _to_size_text(item.style.height)))

	style := item.style
	for field in reflect.struct_fields_zipped(ui.Style) {
		if field.name == "width" || field.name == "height" do continue
		if !_is_style_field_set(&style, field) do continue

		_small_text(_to_field_text(&style, field))
	}
}

_small_text :: proc(text: string) {
	kit.text(text, kit.with_opacity(kit.colors.base_content, 0.7), 12)
}

// Whether the box sets this style field to something other than zero.
_is_style_field_set :: proc(style: ^ui.Style, field: reflect.Struct_Field) -> bool {
	zero: ui.Style
	value := mem.byte_slice(rawptr(uintptr(style) + field.offset), field.type.size)
	empty := mem.byte_slice(rawptr(uintptr(&zero) + field.offset), field.type.size)

	return mem.compare(value, empty) != 0
}

// A color as hex, and every other field as the text of its value.
_to_field_text :: proc(style: ^ui.Style, field: reflect.Struct_Field) -> string {
	data := rawptr(uintptr(style) + field.offset)
	is_color :=
		field.type.id == typeid_of([4]f32) &&
		(strings.contains(field.name, "color") || strings.contains(field.name, "bg"))
	if is_color {
		c := (cast(^[4]f32)data)^
		return fmt.tprintf("%s #%02x%02x%02x%02x", field.name, u8(c.r * 255), u8(c.g * 255), u8(c.b * 255), u8(c.a * 255))
	}

	value_text := fmt.tprintf("%v", any{data, field.type.id})

	return fmt.tprintf("%s %s", field.name, strings.trim_prefix(value_text, "bit_set[Flag]"))
}

_to_size_text :: proc(size: ui.Length) -> string {
	switch size.kind {
	case .Points:
		return fmt.tprintf("points(%v)", size.value)
	case .Fill:
		return fmt.tprintf("fill(%v)", size.value)
	case .Fit:
		return "fit"
	}
	return "?"
}

_build_tree :: proc(boxes: []_Inspected) {
	first, last, ok := kit.list("tree", len(boxes), INSPECTOR_ROW_HEIGHT, {width = ui.fill(), height = ui.fill(), flags = {.Scroll, .Clip}})
	if !ok do return

	for item, offset in boxes[first:last] do _build_tree_row(item, first + offset)
}

_build_tree_row :: proc(item: _Inspected, index: int) {
	is_marked := index == _inspector.hovered || item.path == _inspector.selected

	bg: [4]f32
	text_color := kit.with_opacity(kit.colors.base_content, 0.7)
	if is_marked {
		bg         = kit.with_opacity(kit.colors.primary, kit.SOFT_OPACITY)
		text_color = kit.colors.base_content
	}

	row := ui.Style {
		width         = ui.fill(),
		height        = ui.points(INSPECTOR_ROW_HEIGHT),
		axis          = .X,
		align         = .Center,
		padding       = {4 + f32(item.depth) * 12, 0, 4, 0},
		corner_radius = 4,
		bg            = bg,
		hover_bg      = kit.with_opacity(kit.colors.base_content, kit.HOVER_OPACITY),
		pointer       = .Click,
	}
	box_row := ui.box(fmt.tprint(index), row)
	if ui.signal(box_row).is_activated {
		delete(_inspector.selected, _heap)
		_inspector.selected = strings.clone(item.path, _heap)
	}
	if ui.scope(box_row) do kit.text(item.label, text_color, 12)
}

_is_inside :: proc(rect: [4]f32, point: [2]f32) -> bool {
	return point.x >= rect.x && point.x < rect.z && point.y >= rect.y && point.y < rect.w
}
