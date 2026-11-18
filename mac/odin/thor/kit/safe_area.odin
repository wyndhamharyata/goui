package kit

import "../ui"

// A box that lays its children out top to bottom, as ui.col does, and pads them by the part of the
// window the title bar covers, on the edges that need it. Its own padding adds to that,
// as React Native's SafeAreaView does.
@(deferred_none = ui.pop_parent)
safe_area :: proc(
	id: string,
	style: ui.Style = {},
	edges := ui.Edges{.Left, .Top, .Right, .Bottom},
) -> bool {
	padded := style
	padded.axis = .Y
	insets := ui.safe_insets()
	for edge in edges do padded.padding[int(edge)] += insets[int(edge)]

	ui.push_parent(ui.box(id, padded))

	return true
}
