package platform

import "core:strings"
import NS "core:sys/darwin/Foundation"

// NSModalResponseOK.
_MODAL_OK :: 1

@(objc_class = "NSOpenPanel")
_NS_Open_Panel :: struct {
	using _: NS.Object,
}

@(objc_class = "UTType")
_UT_Type :: struct {
	using _: NS.Object,
}

open_url :: proc(url: string) {
	if _headless.is_on do return

	workspace := objc_send(^NS.Object, _NS_Workspace, "sharedWorkspace")
	ns_url := NS.URL.alloc()->initWithString(NS.String.alloc()->initWithOdinString(url))
	objc_send(nil, workspace, "openURL:", ns_url)
}

bundle_version :: proc(allocator := context.temp_allocator) -> (version: string, ok: bool) {
	info := objc_send(^NS.Dictionary, NS.Bundle.mainBundle(), "infoDictionary")
	if info == nil do return "", false

	key := NS.String.alloc()->initWithOdinString("CFBundleShortVersionString")
	value := objc_send(^NS.String, info, "objectForKey:", key)
	if value == nil do return "", false

	return strings.clone(value->odinString(), allocator), true
}

show_about :: proc() {
	if _headless.is_on || _state.app == nil do return

	objc_send(nil, _state.app, "activateIgnoringOtherApps:", NS.BOOL(true))
	objc_send(nil, _state.app, "orderFrontStandardAboutPanel:", rawptr(nil))
}

// runModal runs its own event loop, so no frame runs until the person picks a file or cancels.
choose_file :: proc(
	message: string,
	extensions: []string,
	allocator := context.temp_allocator,
) -> (
	path: string,
	ok: bool,
) {
	if _headless.is_on do return "", false

	panel := objc_send(^_NS_Open_Panel, _NS_Open_Panel, "openPanel")
	objc_send(nil, panel, "setCanChooseDirectories:", NS.BOOL(false))
	objc_send(nil, panel, "setAllowsMultipleSelection:", NS.BOOL(false))
	objc_send(nil, panel, "setMessage:", NS.String.alloc()->initWithOdinString(message))

	if len(extensions) > 0 {
		types := objc_send(^NS.MutableArray, NS.MutableArray, "array")
		for extension in extensions {
			ns_extension := NS.String.alloc()->initWithOdinString(extension)
			type := objc_send(^_UT_Type, _UT_Type, "typeWithFilenameExtension:", ns_extension)
			if type != nil do objc_send(nil, types, "addObject:", type)
		}
		objc_send(nil, panel, "setAllowedContentTypes:", types)
	}

	if _state.app != nil do objc_send(nil, _state.app, "activateIgnoringOtherApps:", NS.BOOL(true))
	if objc_send(NS.Integer, panel, "runModal") != _MODAL_OK do return "", false

	url := objc_send(^NS.URL, panel, "URL")
	if url == nil do return "", false

	return strings.clone(objc_send(^NS.String, url, "path")->odinString(), allocator), true
}
