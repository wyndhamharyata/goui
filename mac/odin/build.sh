#!/bin/sh
# Builds the C render code into a static library, then the app. Odin 2026-10 links a library,
# never a C file.
set -e
cd "$(dirname "$0")"

mkdir -p engine/c/build
clang -O2 -c engine/c/Biquad.c -o engine/c/build/Biquad.o
clang -O2 -c engine/c/Render.c -o engine/c/build/Render.o
ar rcs engine/c/libgouirender.a engine/c/build/Biquad.o engine/c/build/Render.o

odin build . -out:goui -strict-style -vet-unused -vet-shadowing "$@"
