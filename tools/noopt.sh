#!/usr/bin/env bash
# Release does not imply inlining. Exercise the register kernels with calls
# preserved, on both stock Nimony and the optional patched backend.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
exe="$PWD/build/noopt${1:+-arkham}"
"${NIMONY:-nimony}" n --silentMake --path:src --nimcache:"$exe.cache" -o:"$exe" \
  -d:release --opt:none "$@" tests/kernels.nim
"$exe"
