package app

import "../platform"
import "../ui"

// An icon in the menu bar while the frame builds it. icon names a PNG in resources/. A name that ends in Template,
// such as iconTemplate.png, follows the menu bar's light or dark look. label is what VoiceOver reads. is_activated is true after a left click. A right click opens menu.
status_item :: proc(
	id, icon, label: string,
	menu: []platform.Menu_Item = nil,
	is_dimmed := false,
) -> ui.Signal {
	is_clicked := platform.set_status_item(
		native_window,
		id,
		resource_path(icon),
		label,
		menu,
		is_dimmed,
	)

	return {is_activated = is_clicked}
}
