# goui for macOS in Odin, plan

The Mac app is one Odin binary drawn with thor. It replaced the Swift app. The extension does not
change.

## Why

The Swift app plays the sound well. Its cost is the panel. The panel reuses the extension's web
page in a WKWebView. That page costs 50 to 65 MB in WebKit's processes. The bridge names every
message twice, once in JavaScript and once in Swift. No test drives the panel on the Mac, so the
Mac is checked by hand.

One Odin binary plays the sound and draws the panel.

- The panel is native. VoiceOver, the keyboard and the system's Liquid Glass come from thor.
- The panel gets journeys. thor runs an app with no window, inside `odin test`, so a Mac journey
  runs like an extension journey.
- The web view, the `goui://app` server, `mac/web/` and the bridge are gone.
- The audio thread is Odin now, ported from the C the Swift app played.

The cost is the panel itself, written twice. The extension keeps its page in JavaScript. This app
draws its own in Odin. The fixtures below keep the two in step.

## Rules for this app

- Odin runs everything, the audio callback included. The audio thread allocates nothing and takes
  no lock, as the C did.
- The C render and the Swift app are gone. Nothing links C.
- thor is a folder copied in, as its README says, from `../../thor` at the repo's side.
- One thing has one name across the extension and this app. The storage files keep their names
  and their keys, so a sound from the Swift app carries across.
- The panel is a redesign, not a port of the web layout. It follows the design section below.
- This app is the shipped Mac app. It owns the bundle, the LaunchAgent, the installer and
  `goui set`.

## One process

| | Engine | Panel |
| --- | --- | --- |
| Owns | The tap, the aggregate device, the C biquads, the stored sound | The menu bar item, the panel window, the graph, the Library, the Sets |
| Odin | The tap, the device listeners, the stall watch, the biquads, the config files | The redesign below, drawn by thor |
| C | None. The Swift app and its render are gone | None |

At launch the app reads `config.json` and plays the stored sound before any window opens. The
audio callback runs on Core Audio's own thread. The engine reads its callback count every 2 s and
builds the path again when it has not moved.

### Between the panel and the engine

There is no bridge. Both halves share one process and one state.

- The panel reads the engine's status and level on each frame it draws. The engine asks for a
  frame with `ui.request_frame` when its status changes.
- The level and the spectrum read the last 8192 frames the C code keeps, 20 times a second while
  the panel is open.
- An edit hands the engine the played sound in one call, the same enabled, preamp and bands that
  `toPlayedSound` works out. The panel holds A/B and Solo and applies them to what it sends.

## The render code

The Web Audio filters and the audio callback are Odin. `engine/render.odin` holds the eight band
kinds, the 20 ms crossfade between two filter chains, the meters and the 8192-frame scope. The
audio thread runs it with no allocation and no lock.

The C render and the Swift app are deleted. Before they went, the parity tests played both renders
with the same buffers: 121 frequencies for all eight band kinds, and sample for sample through a
sound change and its fade.

## Storage

The app keeps its settings in `~/Library/Application Support/goui`, with the names and the keys
the Swift app wrote. The person's sound carried across without a copy.

| File | What it holds |
| --- | --- |
| `config.json` | The power switch and the stored sound |
| `storage.json` | The panel state, the layers, the presets and the Sets |
| `autoeq-index.json` | The AutoEQ search index. The app reads an existing file, or fetches INDEX.md once when it is missing |

Both files are read at launch and written 250 ms after a change. A key this app does not know is
kept as it was, so `autoEqIndexAt` and `hasCaptured` stay. A file that cannot be read is renamed
to `.bad` before the first save, so a broken file is not lost.

The panel's state is the layers, the presets, the Sets, the tab, the Library page, Wide and Level
match. The sound file is the power switch and the sound the engine plays.

`GOUI_SUPPORT_FOLDER` runs the app on another settings folder. The journeys use it. They never
write the person's sound.

`goui set` writes `set-requests/set-request` with a request id and a Set name. The app reads it on
its next frame, takes the file away, applies the Set and writes `set-result-<id>` with the answer.
The command waits for that file.

## Keeping the two panels in step

The extension and this app work out the same sound twice, in two languages. Shared fixtures hold
them together. Both suites read the same files in `tests/fixtures/`.

- A config in, the played sound out, with A/B, Solo and every layer on.
- AutoEQ text in, bands and targets out. The AutoEQ files are the same copies the extension's
  tests use.
- The C filters against their known responses.

A change to the math in one repo changes a fixture. The other suite fails until its math matches.

## thor additions

The thin slice needs four things thor does not have. Each is written in thor's own rules, when
the step that needs it comes. A piece moves into the `thor/` repo only when a second app needs it.

1. A menu bar item, `NSStatusItem` through `objc_send`. `thor/platform/system.odin` already talks
   to AppKit this way, so the pattern is proven. Its right-click menu and the panel under it are
   this app's.
2. Run with no normal window. thor quits when its last normal window closes, and a menu bar app
   opens with none. The run config gains a way to say so.
3. Place a `.Panel` window at a screen point, under the menu bar item. `open_window` gains a
   position.
4. An open-file panel for Import. `NSOpenPanel` through `objc_send`, the same pattern.
5. A submenu in the menu bar item. `Menu_Item` gains children, and the status menu builds an
   `NSMenu` for a parent row. A pick's tag indexes one flat list of ids, so a nested row maps
   back to its own id.

The clipboard and the monospaced font already exist in thor. `platform.read_clipboard` and
`font_family = .Mono` cover the layer menu and the readouts.

## One app

This app is the only goui now. Its LaunchAgent owns the tap and the menu bar item.
`mac/odin/install.sh` builds the bundle, installs it to `~/Applications` and starts it. The Swift
app, its web files and its C render are deleted. A second tap would play the EQ twice, so the
workbench binary is stopped while the installed app runs.

## The panel design

One panel, and it is the whole app. A two-window design was tried first and the owner rolled it
back. One window is less to deal with, and a sidebar that held preset picks broke the Mac pattern
for sidebars. The design doc `design/mac-proposals.html` holds the whole design live, and the
record of every decision. This section holds the parts the build follows.

The panel floats under the menu bar icon. Three tabs hold everything, Listen, Tune and Library.
One graph stays on screen above the tabs on every tab, and it always takes a drag. The footer
holds A/B, Level match and Wide on every tab.

Two facts from thor bound the design.

- Glass shows what is behind the window, never what the app drew under the box. Glass never covers
  the plot.
- A `.Panel` window takes no keys until a text field in it is clicked. The panel is built to
  that rule, so the music app keeps the keyboard while the panel is open.

`kit.colors.primary` stays unset, so controls follow the system accent. The acid `#d4ff3f` marks
the played curve only, and `kit.appearance` holds `.Dark`.

### The three tabs

- Listen holds the Set row, the three layer rows and the four dB sliders, Bass, Vocals, Treble and
  Preamp with Auto. Dragging the preamp turns Auto off.
- Tune holds the band table and the chosen band box. The box shows under the table. A box above
  would push every row down at the press that chooses one. The table scrolls the chosen row into
  view. The box shows only the fields its type uses, with step buttons, Solo and Delete. The table
  has one row per layer with its bands under it, so it replaces the chips and the number table.
  With no band chosen, the box draws nothing.
- Library holds four pages, Sets, Headphone, My ear and Taste. The headphone search lives on the
  Headphone page. A press applies an item and the playing one has a tick.
- The tabs are one `kit.segmented` at Medium size, 32 px, in the same type size as everything
  else. The Library pages and the zoom are the Small size.

### Wide mode

Two fixed widths, 360 px and 1000 px, with no free resize. The Wide button in the footer and
**Wide panel** in the menu switch them. At 1000 px the three tabs show as three columns under a
taller graph.

### The graph

- The drag rules stay as the extension has them. A press chooses a band. The point moves after
  5 px, from where it was grabbed. Shift gives quarter speed, read at the press. Scroll on a point
  changes Q. A chosen peak shows its two square Q handles. A double click on empty space makes a
  band.
- Option-drag plays the band Solo while the drag lasts. A right click on a point opens a menu with
  Solo, On, the Type submenu and Delete.
- A readout follows the point with Hz, dB and Q in monospaced digits. The other points fade while
  dragging. The chosen band fills its own area in its type colour.
- The panel takes no keys, so there are no key rules. Step buttons, the Delete button, a second
  press on the chosen row, the A/B button in the footer and the search field do the work the keys
  would have done.
- No motion on the curve. The picture must match the sound at every frame.
- Zoom stays, as a segmented control above the graph. AutoEQ files crowd narrow peaks between 5
  and 10 kHz.
- The graph draws with the C biquads, the same math the engine plays.

### Material

| Where | Material |
| --- | --- |
| Panel | One `.Regular` glass sheet, with the wallpaper showing through and a bright top edge |
| Plot | On the sheet, over a 16 percent black veil, with the curve on a thin dark halo |
| Band table, layer chain, chosen band box | Plain rows on the glass, with hairlines, a 7 percent tint on hover and 10 percent on the chosen row |
| Tabs, switches, sliders, buttons, fields | kit's own controls, at the system accent. Capsules sit at white 7, 14 and 20 percent |
| A/B | A flat glass capsule that keeps a pressed tint while held. No keycap anywhere |
| Menus, the name popover, the toast | `kit.colors.popover` at 96 percent. Never glass over the graph |
| Band points | 16 px discs in a deep shade of the type colour, a thin layer-colour ring, a white numeral, on a 28 px press target |
| Scroller | The macOS overlay scroller, shown only while content moves |
| Accent | The system accent for controls. The acid marks the played curve only. Type and layer colours show only on the graph, a band mark and a layer bar |

With Reduce transparency the panel paints flat and still reads as one sheet, not a stack of
cards.

### Removed, each with its reason

| Removed | Reason |
| --- | --- |
| Tall view | The wide form gives pitch the room. A turned gain axis matches no other EQ. |
| The EQ main switch | Power silences everything. A/B covers the short compare. The engine still takes enabled. |
| The legend | A fill above 0 dB is louder and a fill below is quieter. The spectrum moves with the music. |
| Band chips, the folded number table | The band table is both. |
| The Paste and Export drawers | The clipboard and a toast do the work in one press. |
| Get started | The status line gives the one instruction, to press Allow. The empty Headphone page offers Find headphone. Help opens the site. |
| Reload panel | A native panel has no page to reload. |

Wide panel is back. Its removal held only while a second window was the wide form.

### What the extension's design keeps

The layer chain in fixed order, one colour and one switch each. Auto preamp with its clip light. dB
sliders that fill from 0. Hold-only A/B with Level match. The drag rules. A chosen band box that
shows only the fields its type uses. Monospaced digits for every number. One colour per meaning. A
Set names presets. Plain rows, with no cards, no eyebrows and no counts.

## Steps

Each step starts only when it is asked for, and ends with a commit.

1. Design. Done, see The panel design.
2. Thin slice. The menu bar item, one panel window, power, the status line, the three Listen
   sliders and the level, over the real engine. This step proved the thor additions the shell
   needs and ended the riskiest unknowns.
3. Engine parity. Done. The tap, the aggregate device, the listeners, the permission wait and the
   stall watch are in Odin against the same Core Audio API the Swift app called. The render is
   Odin. Before the C was deleted, the parity tests held it to the C. The sample rate change by
   hand exercised the listeners.
4. Full panel. Done: the graph with draggable points and Q handles, the three tabs, the band
   table with the chosen band's box, A/B with Level match, the Library with a page per layer, the
   presets, the starter sounds and the Sets, the AutoEQ search over 8850 measurements, the targets
   and the fitted bands that move from one to another, the wide form, the Sets submenu in the menu
   bar, and the stored sound with the stored panel. The journeys hold eleven cases. One reads the
   written `storage.json` back, one holds the index and its search rows, and one holds the AutoEQ
   file parse.

   The target picker lives on the Library's Headphone page, under the page tabs, in place of the
   headphone pop-up the design names. The page already holds the search, and a select inside the
   Listen picker would need a second level in a control thor does not nest.

   The output change was checked by hand with the sample rate: 48000 to 44100 and back. The
   listener fired each time, the engine rebuilt, and it played at the new rate. A change of the
   default output itself could not be tried: this Mac has one real output, and macOS refused to
   make either virtual device the default.

   Left: the About and Update rows of the menu. They belong to the switch step, which needs the
   bundle and its version.
5. The switch. Done. `mac/odin/bundle.sh` builds `goui.app`, `mac/odin/install.sh` installs it to
   `~/Applications` with the LaunchAgent and the `goui` command, and the app answers `goui set`.
   The Swift app, `mac/web/` and the C render are deleted. The About row shows the standard panel
   with the bundle's version. Update opens the install page until a release of this app exists.

## Settled

- A menu bar app runs in thor with `is_menu_bar_app` in the run config. The app starts with no
  window, shows no Dock icon, and runs until Quit in its item's menu.
- The menu bar item is an `NSStatusItem` built through `objc_send`. A left click opens and hides
  the panel under the item, a right click opens the native menu, and the item dims while the power
  is off. The menu's Open panel item shows the panel.
- A menu bar app's `.Panel` is borderless. It shows no title bar, no traffic lights and no square
  window shadow, so the sheet's rounded corners show what is behind them.
- The Wide switch resizes the panel in place. The first try closed and reopened it, and the closed
  window stayed a frame, so the panel sometimes vanished or kept its old size.- A visible accessory window draws through its display link. thor used the timer path for every
  accessory app, and that path presents nothing, so a menu bar app's panel stayed empty. The fix
  lives in the copied thor and belongs in thor's repo.
- The panel draws as one glass sheet over the windows behind it, with the system accent on the
  controls. The accent follows the Mac, orange on this one.
- Twelve journeys pass in `odin test`, and THOR_CAPTURE draws the panel with no window. The real
  panel draws the same after the display link fix.
- The engine is Odin: the tap, the aggregate device, the permission wait and the stall watch,
  against the same C API the Swift engine calls. It plays the Mac's sound. A -10.5 dBFS tone
  showed -10.5 dB in the panel with flat bands, so the path carries the samples unchanged.
- The render is Odin. Before the C went, the parity tests matched at 121 frequencies for all
  eight band kinds and played the same samples through a sound change and its fade.
- The aggregate ran a 512-frame buffer at 48 kHz, about 94 callbacks a second, as the Swift
  engine did.
- Auto preamp drives the preamp, and the Preamp row shows the value the engine plays.
- The stall watch fired once while the permission grant settled, rebuilt the path, and played.
  The audio came back without a restart of the app.
- The panel has the curve, the zoom row and the Listen and Tune tabs. The curve sums the played
  bands on a log frequency axis from 20 Hz to 20 kHz over a plus or minus 15 dB scale, with points,
  axis labels, a double click to add and a point menu. The Tune tab lists every layer and its
  bands, and the chosen band's box shows only with a band.
- The curve line does not draw yet. The points, the axis labels and the point numbers draw in the
  same frame, so the frame runs and the data is right. A floating-box curve was placed at y 4195.
  The plot's size reads as its unbounded measure during the build. A draw-hook curve drew nothing
  while the points in the same hook drew. The next step is thor's draw hook for a box with a
  background, with the plotted samples printed beside the curve.
- The listened sound is the layers plus the three sliders, with Auto and A/B applied. Solo plays
  the one band.
- The wide form is two columns until the Library tab exists.

## Open questions

- Does a device change rebuild the path in Odin? The default output and sample rate listeners are
  in, and only the permission case has been seen. The next check switches output by hand.
- Does a press on a `.Panel` that takes no keys still report Shift and Option? If not, quarter
  speed and Option-drag Solo need another answer. The graph slice answers it.
- Does the text on the glass stay readable over a bright wallpaper? The checks so far ran over
  dark windows. The graph slice answers it.

## Options set aside

| Option | Why not |
| --- | --- |
| A Listen panel and a Tune window | The owner rolled it back. One window is less to deal with, and a sidebar of preset picks broke the Mac pattern for sidebars. `design/mac-proposals.html` holds the full record. |
| Keeping the render in C | The owner asked why. Odin is at the same level as C, so the callback is Odin. The C stayed as the test oracle until the Swift app went, then it went too. |
| A WKWebView inside the Odin app | It keeps one panel, but it keeps the 50 to 65 MB, the bridge and a panel no test can drive. Odin buys nothing over Swift then. |
| The Swift engine, with an Odin UI in front | Two processes and a protocol between them. `../PLAN.md` set that design aside, and the reason stands. |
| Rewriting the render code in Odin | The C is verified against Web Audio to 0.0001 dB. The rewrite buys nothing and risks the audio thread. |

## Fixes after the switch

- The watchdog tore down a healthy path whenever the Mac went audio-idle, then waited up to 60 s,
  so goui sat deaf while music played. Silence now restarts the callback in place. Only sound with
  no callbacks rebuilds the path.
- The chosen band's zero ref equalled band 1's ref, so the editor never hid and the first press on
  band 1 unchose it. The empty ref now holds index -1, which matches no band.
- The Tune rows are pressable rows for VoiceOver, and the row press scrolls the editor into view.
- The Tune table carries the Band / Hz / dB / Q header the web panel draws, full type names and one
  aligned column set. Each wide pane and the narrow tab content draws a scroll thumb. The wide
  columns take dividers between them and under the graph.
- The curve is one 2 pt stroked line sampled 1536 times, so a Q 18 notch draws smooth. Each band's
  response is computed in one call per band, which also made room for the higher count.
