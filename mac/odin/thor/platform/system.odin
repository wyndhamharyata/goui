package platform

import "base:intrinsics"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "core:time/datetime"
import NS "core:sys/darwin/Foundation"

_PLAIN_TEXT_TYPE :: "public.utf8-plain-text"

Appearance :: enum {
	// Follows the appearance set in System Settings.
	System,
	Dark,
	Light,
}

// From System Settings > Accessibility > Display.
Preferences :: struct {
	is_reducing_motion:       bool,
	is_increasing_contrast:   bool,
	is_reducing_transparency: bool,
}

// Auto, the zero value, inherits the parent box's cursor. The resize cursors are for dividers between panes.
Cursor :: enum {
	Auto,
	Arrow,
	I_Beam,
	Pointing_Hand,
	Resize_Left_Right,
	Resize_Up_Down,
	// A divider at a limit, which moves only one way.
	Resize_Left,
	Resize_Right,
	Resize_Up,
	Resize_Down,
	// A value that follows a drag left and right, such as a slider's.
	Drag_Left_Right,
	// A value that follows a drag up and down, such as a knob's or a fader's.
	Drag_Up_Down,
	// A point picked on an area, such as a color square's.
	Crosshair,
	// An item that moves with the pointer while it is dragged.
	Closed_Hand,
	Not_Allowed,
}

@(objc_class = "NSDateFormatter")
Date_Formatter :: struct {
	using _: NS.Object,
}

@(objc_class = "NSCalendar")
_NS_Calendar :: struct {
	using _: NS.Object,
}

@(objc_class = "NSTimeZone")
Time_Zone :: struct {
	using _: NS.Object,
}

@(objc_class = "NSPasteboard")
Pasteboard :: struct {
	using _: NS.Object,
}

@(objc_class = "NSAppearance")
_NS_Appearance :: struct {
	using _: NS.Object,
}

@(objc_class = "NSColorSpace")
_NS_Color_Space :: struct {
	using _: NS.Object,
}

@(objc_class = "NSWorkspace")
_NS_Workspace :: struct {
	using _: NS.Object,
}

@(objc_class = "NSOpenPanel")
_NS_Open_Panel :: struct {
	using _: NS.Object,
}

@(objc_class = "NSURL")
_NS_Url :: struct {
	using _: NS.Object,
}

@(objc_class = "NSDistributedNotificationCenter")
_NS_Distributed_Center :: struct {
	using _: NS.Object,
}

@(objc_class = "NSCursor")
_NS_Cursor :: struct {
	using _: NS.Object,
}

// Sets the look of menus, the title bar, and input method windows. System follows macOS.
set_appearance :: proc(appearance: Appearance) {
	if _headless.is_on do return

	look: ^NS.Object
	switch appearance {
	case .System:
	case .Dark:
		look = objc_send(^NS.Object, _NS_Appearance, "appearanceNamed:", NS.AT("NSAppearanceNameDarkAqua"))
	case .Light:
		look = objc_send(^NS.Object, _NS_Appearance, "appearanceNamed:", NS.AT("NSAppearanceNameAqua"))
	}
	objc_send(nil, _state.app, "setAppearance:", look)
}

is_dark_appearance :: proc() -> bool {
	if _headless.is_on do return _headless.appearance != .Light

	look := objc_send(^NS.Object, _state.app, "effectiveAppearance")
	name := objc_send(^NS.String, look, "name")->odinString()

	return strings.contains(name, "Dark")
}

// The System Settings accent color, in the app's appearance.
read_accent_color :: proc() -> [4]f32 {
	if _headless.is_on do return HEADLESS_ACCENT

	// The accent has light and dark shades; the current drawing appearance picks one.
	objc_send(nil, _NS_Appearance, "setCurrentAppearance:", objc_send(^NS.Object, _state.app, "effectiveAppearance"))
	accent := objc_send(^NS.Color, NS.Color, "controlAccentColor")
	srgb := objc_send(^NS.Object, _NS_Color_Space, "sRGBColorSpace")
	color := objc_send(^NS.Color, accent, "colorUsingColorSpace:", srgb)

	return {
		f32(objc_send(NS.Float, color, "redComponent")),
		f32(objc_send(NS.Float, color, "greenComponent")),
		f32(objc_send(NS.Float, color, "blueComponent")),
		f32(objc_send(NS.Float, color, "alphaComponent")),
	}
}

// With no screen, every setting is off, so tests draw the same on every Mac.
read_preferences :: proc() -> Preferences {
	if _headless.is_on do return {}

	workspace := objc_send(^NS.Object, _NS_Workspace, "sharedWorkspace")

	return {
		is_reducing_motion = bool(objc_send(NS.BOOL, workspace, "accessibilityDisplayShouldReduceMotion")),
		is_increasing_contrast = bool(objc_send(NS.BOOL, workspace, "accessibilityDisplayShouldIncreaseContrast")),
		is_reducing_transparency = bool(objc_send(NS.BOOL, workspace, "accessibilityDisplayShouldReduceTransparency")),
	}
}

set_cursor :: proc(cursor: Cursor) {
	if _headless.is_on do return

	shape: ^NS.Object
	switch cursor {
	case .Auto, .Arrow:
		shape = objc_send(^NS.Object, _NS_Cursor, "arrowCursor")
	case .I_Beam:
		shape = objc_send(^NS.Object, _NS_Cursor, "IBeamCursor")
	case .Pointing_Hand:
		shape = objc_send(^NS.Object, _NS_Cursor, "pointingHandCursor")
	case .Resize_Left_Right:
		shape = objc_send(^NS.Object, _NS_Cursor, "columnResizeCursor")
	case .Resize_Up_Down:
		shape = objc_send(^NS.Object, _NS_Cursor, "rowResizeCursor")
	// NSHorizontalDirectionsLeft and NSVerticalDirectionsUp are 1, Right and Down are 2.
	case .Resize_Left:
		shape = objc_send(^NS.Object, _NS_Cursor, "columnResizeCursorInDirections:", NS.UInteger(1))
	case .Resize_Right:
		shape = objc_send(^NS.Object, _NS_Cursor, "columnResizeCursorInDirections:", NS.UInteger(2))
	case .Resize_Up:
		shape = objc_send(^NS.Object, _NS_Cursor, "rowResizeCursorInDirections:", NS.UInteger(1))
	case .Resize_Down:
		shape = objc_send(^NS.Object, _NS_Cursor, "rowResizeCursorInDirections:", NS.UInteger(2))
	// NSCursorFrameResizePositionTop is 1 and Left is 2, and NSCursorFrameResizeDirectionsAll is 3.
	case .Drag_Left_Right:
		shape = objc_send(^NS.Object, _NS_Cursor, "frameResizeCursorFromPosition:inDirections:", NS.UInteger(2), NS.UInteger(3))
	case .Drag_Up_Down:
		shape = objc_send(^NS.Object, _NS_Cursor, "frameResizeCursorFromPosition:inDirections:", NS.UInteger(1), NS.UInteger(3))
	case .Crosshair:
		shape = objc_send(^NS.Object, _NS_Cursor, "crosshairCursor")
	case .Closed_Hand:
		shape = objc_send(^NS.Object, _NS_Cursor, "closedHandCursor")
	case .Not_Allowed:
		shape = objc_send(^NS.Object, _NS_Cursor, "operationNotAllowedCursor")
	}
	objc_send(nil, shape, "set")
}

// The .app's Resources folder, or resources/ beside the executable when running from a build.
resource_folder :: proc() -> string {
	@(static) folder: string
	if folder != "" do return folder

	bundle := NS.Bundle.mainBundle()
	if strings.has_suffix(bundle->bundlePath()->odinString(), ".app") {
		folder = strings.clone(bundle->resourcePath()->odinString(), _state.allocator)
		return folder
	}

	// macOS treats a folder named like the executable, such as gallery/gallery from odin test,
	// as an old-style bundle with its own Resources folder, so use the executable's path.
	executable := objc_send(^NS.String, bundle, "executablePath")->odinString()
	folder = strings.concatenate({filepath.dir(executable), "/resources"}, _state.allocator)

	return folder
}

// Opens the system's file picker and returns the path it chose, or "" when it was cancelled.
open_file_panel :: proc() -> string {
	if _headless.is_on do return ""

	if _state.app != nil do objc_send(nil, _state.app, "activateIgnoringOtherApps:", NS.BOOL(true))

	panel := objc_send(^_NS_Open_Panel, _NS_Open_Panel, "openPanel")
	objc_send(nil, panel, "setAllowsMultipleSelection:", NS.BOOL(false))
	objc_send(nil, panel, "setCanChooseDirectories:", NS.BOOL(false))
	objc_send(nil, panel, "setCanChooseFiles:", NS.BOOL(true))
	objc_send(nil, panel, "setMessage:", NS.String.alloc()->initWithOdinString("Choose an AutoEQ ParametricEQ file"))

	// NSModalResponseOK is 1.
	if objc_send(NS.Integer, panel, "runModal") != 1 do return ""

	url := objc_send(^_NS_Url, panel, "URL")
	if url == nil do return ""
	path := objc_send(^NS.String, url, "path")
	if path == nil do return ""

	return strings.clone(path->odinString())
}

// The version in the app bundle, such as 0.2.6, or "" outside a bundle.
app_version :: proc() -> string {
	bundle := NS.Bundle.mainBundle()
	if bundle == nil do return ""

	dictionary := objc_send(^NS.Dictionary, bundle, "infoDictionary")
	if dictionary == nil do return ""

	key := NS.String.alloc()->initWithOdinString("CFBundleShortVersionString")
	version := objc_send(^NS.String, dictionary, "objectForKey:", key)
	if version == nil do return ""

	return strings.clone(version->odinString())
}

// Shows the standard About panel, which reads the bundle's name, version and icon.
show_about_panel :: proc() {
	if _headless.is_on || _state.app == nil do return

	objc_send(nil, _state.app, "orderFrontStandardAboutPanel:", rawptr(nil))
	objc_send(nil, _state.app, "activateIgnoringOtherApps:", NS.BOOL(true))
}

// Opens a web address in the person's browser.
open_url :: proc(address: string) {
	if _headless.is_on do return

	workspace := objc_send(^NS.Object, _NS_Workspace, "sharedWorkspace")
	ns_address := NS.String.alloc()->initWithOdinString(address)
	url := objc_send(^_NS_Url, _NS_Url, "URLWithString:", ns_address)
	objc_send(nil, workspace, "openURL:", url)
}

// A number kept in the app's defaults across launches.
read_setting :: proc(key: string) -> (value: f64, ok: bool) {
	if _headless.is_on do return 0, false

	defaults := NS.UserDefaults.standardUserDefaults()
	name := NS.String.alloc()->initWithOdinString(key)
	defer name->release()

	if objc_send(NS.id, defaults, "objectForKey:", name) == nil do return 0, false

	return f64(objc_send(NS.Float, defaults, "doubleForKey:", name)), true
}

save_setting :: proc(key: string, value: f64) {
	if _headless.is_on do return

	defaults := NS.UserDefaults.standardUserDefaults()
	name := NS.String.alloc()->initWithOdinString(key)
	defer name->release()

	objc_send(nil, defaults, "setDouble:forKey:", NS.Float(value), name)
}

read_clipboard :: proc(allocator := context.temp_allocator) -> string {
	if _headless.is_on do return strings.clone(_headless.clipboard, allocator)

	board := objc_send(^Pasteboard, Pasteboard, "generalPasteboard")
	text := objc_send(^NS.String, board, "stringForType:", NS.AT(_PLAIN_TEXT_TYPE))

	if text == nil do return ""

	return strings.clone(text->odinString(), allocator)
}

set_clipboard :: proc(text: string) {
	if _headless.is_on {
		delete(_headless.clipboard)
		_headless.clipboard = strings.clone(text)
		return
	}

	board := objc_send(^Pasteboard, Pasteboard, "generalPasteboard")
	objc_send(NS.Integer, board, "clearContents")

	ns_text := NS.String.alloc()->initWithOdinString(text)
	defer ns_text->release()
	objc_send(NS.BOOL, board, "setString:forType:", ns_text, NS.AT(_PLAIN_TEXT_TYPE))
}

_date_formatters: map[string]^Date_Formatter

// The date as macOS writes it in the person's language, from a template such as "yMMMd".
// shortcut: formats noon UTC, the wrong day beyond ±12 hours; format in UTC if an app needs it.
format_date :: proc(date: datetime.Date, template: string, allocator := context.temp_allocator) -> string {
	moment, _ := datetime.components_to_datetime(date.year, date.month, date.day, 12, 0, 0)

	return format_date_time(moment, template, allocator)
}

// The moment as macOS writes it in the person's language, from a template such as "HH:mm".
format_date_time :: proc(moment: datetime.DateTime, template: string, allocator := context.temp_allocator) -> string {
	formatter := _date_formatters[template]
	if formatter == nil do formatter = _make_date_formatter(template)

	date := objc_send(^NS.Object, NS.Date, "dateWithTimeIntervalSince1970:", NS.TimeInterval(_to_unix_seconds(moment)))
	text := objc_send(^NS.String, formatter, "stringFromDate:", date)

	return strings.clone(text->odinString(), allocator)
}

// The moment's parts, read as UTC as CoreFoundation's dates are.
_to_unix_seconds :: proc(moment: datetime.DateTime) -> f64 {
	unix := time.datetime_to_time(moment) or_else {}

	return f64(time.to_unix_nanoseconds(unix)) / 1e9
}

// A formatter per template, kept for the formatter's next use.
_make_date_formatter :: proc(template: string) -> ^Date_Formatter {
	if _date_formatters == nil do _date_formatters = make(map[string]^Date_Formatter, 8, _state.allocator)

	formatter := objc_send(
		^Date_Formatter,
		objc_send(^Date_Formatter, Date_Formatter, "alloc"),
		"init",
	)

	ns_template := NS.String.alloc()->initWithOdinString(template)
	defer ns_template->release()
	objc_send(nil, formatter, "setLocalizedDateFormatFromTemplate:", ns_template)

	_date_formatters[strings.clone(template, _state.allocator)] = formatter

	return formatter
}

// The time zone's offset from UTC, as a duration.
read_utc_offset :: proc() -> time.Duration {
	zone := objc_send(^Time_Zone, Time_Zone, "localTimeZone")

	return time.Duration(objc_send(NS.Integer, zone, "secondsFromGMT")) * time.Second
}

// The date used with no screen, so a calendar draws the same every run.
HEADLESS_TODAY :: datetime.Date{2026, 11, 10}

// Today in the person's time zone.
read_today :: proc() -> datetime.Date {
	if _headless.is_on do return HEADLESS_TODAY

	local := time.time_add(time.now(), read_utc_offset())
	year, month, day := time.date(local)

	return {i64(year), i8(month), i8(day)}
}

// The region's first weekday: 1 for Sunday, 2 for Monday; Sunday with no screen.
read_first_weekday :: proc() -> int {
	if _headless.is_on do return 1

	calendar := objc_send(^NS.Object, _NS_Calendar, "currentCalendar")

	return int(objc_send(NS.UInteger, calendar, "firstWeekday"))
}

// macOS posts these when the appearance, accent, or a display setting changes.
_watch_appearance :: proc() {
	selector := intrinsics.objc_find_selector("appearanceChanged:")
	distributed := objc_send(^NS.Object, _NS_Distributed_Center, "defaultCenter")
	_observe(distributed, selector, NS.AT("AppleInterfaceThemeChangedNotification"))

	local := objc_send(^NS.Object, NS.NotificationCenter, "defaultCenter")
	_observe(local, selector, NS.AT("NSSystemColorsDidChangeNotification"))

	workspace := objc_send(^NS.Object, objc_send(^NS.Object, _NS_Workspace, "sharedWorkspace"), "notificationCenter")
	_observe(workspace, selector, NS.AT("NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification"))
}

_observe :: proc(center: ^NS.Object, selector: NS.SEL, name: ^NS.String) {
	objc_send(nil, center, "addObserver:selector:name:object:", _state.target, selector, name, rawptr(nil))
}
