#!/bin/sh
# Builds goui.app with the binary, its resources and the goui command, and signs it ad hoc.
set -eu
cd "$(dirname "$0")"

./build.sh -o:speed -use-separate-modules

app=build/goui.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp resources/Info.plist "$app/Contents/Info.plist"
# The app and the extension share one version, as releases carry both.
version=$(plutil -extract version raw -o - ../../manifest.json)
plutil -insert CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -insert CFBundleVersion -string "$version" "$app/Contents/Info.plist"

cp goui "$app/Contents/MacOS/goui"
cp resources/icon16.png resources/targets.json "$app/Contents/Resources/"
iconutil -c icns ../../mac/icons/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
# install.sh links the goui command from here, so an update brings its own copy.
cp ../../mac/goui "$app/Contents/Resources/goui"
cp ../../LICENSE ../../THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"

codesign --force --sign - "$app"
echo "Built $(pwd)/$app, version $version"
