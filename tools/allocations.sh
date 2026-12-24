#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
for cc in gcc clang; do
  exe="$PWD/build/noalloc-$cc"
  "${NIMONY:-nimony}" c --cc:"$cc" -d:release -d:useMimalloc --silentMake \
    --path:src --nimcache:"$exe.cache" -o:"$exe" tests/contracts/noAlloc.nim
  "$exe"
done
