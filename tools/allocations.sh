#!/usr/bin/env bash
# V2 zero-allocation gate (§10.1, §10.4):
# 1. C builds (GCC & Clang, -d:useMimalloc, both Scalar and Padded loop tails):
#    runs tests/contracts/noAlloc.nim with malloc/mi_* wrapping + mandatory newSeq positive control.
# 2. Native build (nimony n -d:release):
#    runs tests/contracts/noAlloc.nim AND disassembles checkNoAllocRegion to verify zero calls
#    to allocator symbols (malloc/calloc/realloc/alloc/newSeq/setLen).
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
SRC_DIR=${SRC_DIR:-src}
OUT_DIR="$PWD/build/v2-gates/allocations"
mkdir -p "$OUT_DIR"

echo "=== 1. C allocation wrapping (GCC & Clang, mimalloc, Scalar & Padded tails) ==="
for cc in gcc clang; do
  if ! command -v "$cc" >/dev/null 2>&1; then
    echo "SKIP: $cc not found"
    continue
  fi
  for tail in Scalar Padded; do
    exe="$OUT_DIR/noalloc-$cc-$tail"
    rm -rf "$exe.cache" "$exe"
    "$NIMONY" c -d:"simdfony${tail}Tail" --cc:"$cc" -d:release -d:useMimalloc \
      --silentMake --path:"$SRC_DIR" --nimcache:"$exe.cache" -o:"$exe" \
      tests/contracts/noAlloc.nim
    "$exe"
  done
done

echo "=== 2. Native build execution + disassembly allocator-call inspection ==="
exe="$OUT_DIR/noalloc-n"
rm -rf "$exe.cache" "$exe"
"$NIMONY" n -d:release --silentMake --path:"$SRC_DIR" \
  --nimcache:"$exe.cache" -o:"$exe" -r tests/contracts/noAlloc.nim

objdump -d -Mintel --no-show-raw-insn "$exe" > "$exe.s"
awk '
  /^[0-9a-f]+ <.*checkNoAllocRegion.*>:/ { in_fn = 1; found = 1; fn = $2; next }
  /^[0-9a-f]+ <[^>]+>:/ { in_fn = 0 }
  in_fn && $2 == "call" {
    if ($0 ~ /(malloc|calloc|realloc|alloc|newSeq|setLen)/) {
      print "FAIL: unexpected allocator call in native checkNoAllocRegion:", $0 > "/dev/stderr"
      bad = 1
    }
  }
  END {
    if (!found) { print "FAIL: checkNoAllocRegion symbol not found in native ELF" > "/dev/stderr"; exit 1 }
    if (bad) exit 1
    print "Native disassembly ok: 0 allocator calls inside", fn
  }
' "$exe.s"

echo "V2 allocations gate ALL PASSED"
