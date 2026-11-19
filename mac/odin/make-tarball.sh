#!/bin/sh
# Builds goui.app and packs it as build/goui-mac.tar.gz, the file a release carries for install.sh.
set -eu
cd "$(dirname "$0")"

./bundle.sh
COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs -czf build/goui-mac.tar.gz -C build goui.app
echo "Packed $(pwd)/build/goui-mac.tar.gz, $(du -h build/goui-mac.tar.gz | cut -f1)"
