#!/bin/sh
# Builds the app.
set -e
cd "$(dirname "$0")"

odin build . -out:goui -strict-style -vet-unused -vet-shadowing "$@"
