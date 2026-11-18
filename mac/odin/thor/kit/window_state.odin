package kit

import "base:runtime"
import "core:time"
import "core:time/datetime"

// Each window has its own state; _window points at the one in use.
_Window_State :: struct {
	popover:        _Popover,
	// The popover whose items had focus last frame, so closing it returns focus to its anchor.
	popover_focus:  u64,
	// The popovers kit is building now, innermost last, so one inside another keeps its parent.
	_popovers:      [dynamic]_Popover,
	// The popovers that frame built, by depth, so the next frame can close a child with its parent.
	_open_popovers: [dynamic]_Popover,
	// The popovers open last frame, outermost first. shortcut: their is_open pointers point at app
	// state, so upgrade if an app can close a popover whose bool is gone.
	_last_popovers: [dynamic]_Popover,
	_popover_frame: int,
	// Each submenu's state by its item's key, so the app keeps no bool for one.
	_submenus:      map[u64]^_Submenu,
	// The frame a popover closed on Escape, so its dialog stays open.
	escape_frame:   int,
	// The box key of the open select, date picker or color well, so the app stores only the value.
	open_pop_up:    u64,
	tooltip:        _Tooltip,
	dialog:         _Dialog,
	toast:          _Toast,
	// Every text field and editor input in the window, the app's and kit's own.
	inputs:         [dynamic]^Text_Input,
	caret_rect:     [4]f32,
	// Inputs share ui's keyboard focus; this one takes it the next time kit builds it.
	focus_request:  ^Text_Input,
	lists:          map[u64]^_List,
	// A held handle's value when the press began.
	drag:           struct {
		_key:  u64,
		start: f32,
	},
	// The columns of the table kit is building now, for its cells.
	columns:        []_Placed_Column,
	palette:        _Palette,
	search:         _Search,
	calendars:      _Calendars,
	color_pickers:  map[u64]_Color_Picker,
	loadings:       map[u64]^_Loading,
}

_default_window: _Window_State
_window: ^_Window_State
// Kit's own state lives past the frame that made it, so it uses this allocator, never the caller's.
_heap: runtime.Allocator

@(init)
_start_window :: proc "contextless" () {
	_heap = {
		procedure = runtime.heap_allocator_proc,
	}
	_window = &_default_window
}

// Gives a window's containers their own allocator, the first time it is used.
_keep_state :: proc(state: ^_Window_State) {
	if state.lists != nil do return

	state.inputs.allocator = _heap
	state._popovers.allocator = _heap
	state._open_popovers.allocator = _heap
	state._last_popovers.allocator = _heap
	state._submenus = make(map[u64]^_Submenu, 8, _heap)
	state.lists = make(map[u64]^_List, 16, _heap)
	state.color_pickers = make(map[u64]_Color_Picker, 4, _heap)
	state.calendars.months = make(map[u64]datetime.Date, 8, _heap)
	state.loadings = make(map[u64]^_Loading, 4, _heap)
	_keep_input(&state.palette.input)
	if _slide_starts == nil do _slide_starts = make(map[string]time.Tick, 16, _heap)
}

// Makes components read this window's state until the next call.
_use_window_state :: proc(state: ^_Window_State) {
	_keep_state(state)
	_window = state
}

// If state is in use, _window falls back to _default_window.
_destroy_window_state :: proc(state: ^_Window_State) {
	delete(state.toast.text, _heap)
	delete(state.inputs)
	delete(state._popovers)
	delete(state._open_popovers)
	delete(state._last_popovers)
	for _, submenu in state._submenus do free(submenu, _heap)
	delete(state._submenus)
	destroy_input(&state.palette.input)
	delete(state.calendars.months)
	for _, picker in state.color_pickers {
		destroy_input(picker.input)
		free(picker.input, _heap)
	}
	delete(state.color_pickers)
	for _, list in state.lists {
		delete(list.heights)
		delete(list.keys)
		free(list, _heap)
	}
	delete(state.lists)
	for _, loading in state.loadings do free(loading, _heap)
	delete(state.loadings)
	state^ = {}
	if _window == state do _window = &_default_window
	if state == &_default_window do _keep_state(state)
}
