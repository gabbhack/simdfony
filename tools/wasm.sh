#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
"${ZIG:-zig}" cc -target wasm32-freestanding -O3 -msimd128 -nostdlib -Wl,--no-entry \
  -Wl,--export=input -Wl,--export=compare -Wl,--export-memory -o build/simd128.wasm tests/simd128.c
node tests/simd128.mjs build/simd128.wasm
