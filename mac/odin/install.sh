#!/bin/sh
# Installs goui for this Mac without an admin password: the app to ~/Applications, the
# LaunchAgent, and the goui command in ~/.local/bin. Run it again to update in place.
set -eu
cd "$(dirname "$0")"

label=com.goui.app
apps="$HOME/Applications"
app="$apps/goui.app"
previous="$apps/goui.app.previous"
plist="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/goui.log"
bin="$HOME/.local/bin"
domain="gui/$(id -u)"

./bundle.sh

# The old worker must stop before its bundle can be replaced.
launchctl bootout "$domain/$label" 2>/dev/null || true
while launchctl print "$domain/$label" >/dev/null 2>&1; do sleep 0.2; done
pkill -f "Applications/goui.app/Contents/MacOS/goui" 2>/dev/null || true

mkdir -p "$apps" "$bin" "$HOME/Library/LaunchAgents"
rm -rf "$previous"
if [ -d "$app" ]; then mv "$app" "$previous"; fi
cp -R build/goui.app "$app"

cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$app/Contents/MacOS/goui</string>
  </array>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key>
    <false/>
  </dict>
  <key>StandardOutPath</key>
  <string>$log</string>
  <key>StandardErrorPath</key>
  <string>$log</string>
</dict>
</plist>
PLIST

ln -sf "$app/Contents/Resources/goui" "$bin/goui"
launchctl bootstrap "$domain" "$plist"

echo "Installed $app."
echo "goui is running from the menu bar. Logs: $log"
echo "Make sure $bin is on your PATH to run the goui command."
