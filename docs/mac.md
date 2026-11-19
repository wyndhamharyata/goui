# goui for the Mac

The macOS application processes all system audio through a menu bar interface matching the browser
extension. Requires Apple silicon and macOS 26 or later.

```bash
curl -fsSL https://raw.githubusercontent.com/wyndhamharyata/goui/main/mac/install.sh | sh
```

The user-space installer deploys `goui.app` to `~/Applications`, registers a login item, and
launches the application without requiring administrative privileges. On initial execution, grant
the macOS system audio recording permission. The audio is processed live in memory and never
recorded. Only the sound settings are stored.

## Operation & Menu Bar Controls

- **Interface:** Left-click the menu bar icon to toggle the main panel. Right-click for Turn goui
  off, Open panel, Sets, Wide panel, Find headphone, Copy whole sound, Restart engine, Help, About
  and Update.
- **Sets Menu:** Select any saved Set directly from the context menu to swap active profiles
  without opening the main UI.
- **Device Routing:** Automatically tracks changes to the default macOS system output device. To
  avoid signal degradation, disable competing audio routing software (e.g., eqMac, SoundSource).
- **CoreAudio Constraints:** Spatial Audio and hardware head-tracking on AirPods and Beats devices
  are bypassed while goui processes active system audio.

## Updates & CLI

- **Updates:** Run the install command again to update in place. The menu's Update row opens the
  install page. The app makes no network call for updates and sends no telemetry.
- **Command-Line Tool:** Execute operations directly via the `goui` executable:

```bash
goui [start | stop | restart | set "name" | logs | rollback | uninstall]
```

## Storage & Resources

- Configuration state and preset files persist in `~/Library/Application Support/goui`.
- **Documentation:** [goui.mwyndham.dev/mac](https://goui.mwyndham.dev/mac)
- **Engine Architecture:** [`mac/odin/PLAN.md`](../mac/odin/PLAN.md)
