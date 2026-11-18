package app

import "../platform"
import "../ui"

_update_a11y :: proc() {
	platform.update_a11y(native_window, _to_a11y_nodes(), ui._state._focused_key)
}

// The elements VoiceOver reads for this window, in the temp allocator.
_to_a11y_nodes :: proc() -> []platform.Accessibility_Node {
	found := make([dynamic]ui.Accessible, context.temp_allocator)
	ui._list_a11y({ui._state._root, ui._state._overlay_root}, &found)
	nodes := make([]platform.Accessibility_Node, len(found), context.temp_allocator)
	// The node index at each ancestor depth, and each node's child count so far.
	path := make([dynamic]int, context.temp_allocator)
	child_counts := make([]u64, len(found) + 1, context.temp_allocator)

	for item, index in found {
		resize(&path, item.depth)
		parent := path[item.depth - 1] if item.depth > 0 else -1
		box := item.box
		key := box._key
		// A box with no id gets a key from its parent and its place among the parent's children.
		if key == 0 {
			parent_key := nodes[parent].key if parent >= 0 else 0
			child_counts[parent + 1] += 1
			key = (parent_key ~ 0x9e3779b97f4a7c15) * 1099511628211 + child_counts[parent + 1]
		}

		outline: [4]f32
		if box.a11y_rect != {} do outline = ui._to_window_space(ui._intersect(box.a11y_rect, box.clip))
		nodes[index] = {
			key         = key,
			parent      = parent,
			role        = item.role,
			label       = item.label,
			value       = box.value,
			is_on       = box.is_on,
			number      = box.number,
			range       = box.range,
			is_disabled = item.role == .Button && box.style.pointer != .Click,
			rect        = ui._to_window_space(ui._to_shown_rect(box)),
			outline     = outline,
		}
		append(&path, index)
	}

	return nodes
}
