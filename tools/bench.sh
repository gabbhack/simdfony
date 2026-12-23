#!/usr/bin/env bash
# Time the host's default native and C builds, not an emulated ISA.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
for backend in n c; do
  for src in numeric search; do
    exe="$PWD/build/bench-$backend-$src"
    echo "=== $backend: $src ==="
    "${NIMONY:-nimony}" "$backend" --silentMake --path:src -d:release \
      --nimcache:"$exe.cache" -o:"$exe" "bench/$src.nim"
    "$exe"
  done
done
