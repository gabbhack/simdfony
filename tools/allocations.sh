#!/usr/bin/env bash
# V2 zero-allocation gate (§10.1, §10.4):
# 1. C builds (GCC & Clang, -d:useMimalloc, both Scalar and Padded loop tails):
#    runs tests/contracts/noAlloc.nim with malloc/mi_* wrapping + mandatory newSeq positive control.
# 2. Native build (nimony n -d:release):
#    runs tests/contracts/noAlloc.nim AND walks the full transitive call graph from
#    checkNoAllocRegion in disassembled native code to verify zero reachable calls
#    to allocator symbols (rawAlloc/alloc/malloc/calloc/realloc/mi_*/newSeq/prepareSeqAdd/setLen).
# 3. Native nested-allocation positive control (-d:simdfonyTestNativeNestedAlloc):
#    proves the transitive native call-graph scanner catches a nested `newSeq` inside a
#    `{.noinline.}` callee invoked from checkNoAllocRegion.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
SRC_DIR="${SRC_DIR:-${SIMDFONY_SRC:-src}}"
OUT_DIR="${V2_ALLOCATIONS_OUT:-$PWD/build/v2-gates/allocations}"
mkdir -p "$OUT_DIR"

CHECKALLOCS="$OUT_DIR/checkallocs"
rm -rf "$CHECKALLOCS.cache" "$CHECKALLOCS"
"$NIMONY" n --silentMake -d:release --nimcache:"$CHECKALLOCS.cache" \
  -o:"$CHECKALLOCS" tools/audit/checkallocs.nim

check_native_transitive() {
  "$CHECKALLOCS" "$1"
}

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

echo "=== 2. Native build execution + transitive disassembly allocator-call inspection ==="
exe="$OUT_DIR/noalloc-n"
rm -rf "$exe.cache" "$exe"
"$NIMONY" n -d:release --silentMake --path:"$SRC_DIR" \
  --nimcache:"$exe.cache" -o:"$exe" -r tests/contracts/noAlloc.nim

objdump -d -Mintel --no-show-raw-insn "$exe" > "$exe.s"
check_native_transitive "$exe.s"

echo "=== 3. Native nested-allocation positive control (must catch nested newSeq) ==="
pos="$OUT_DIR/noalloc-n-posctrl"
rm -rf "$pos.cache" "$pos" "$pos.s" "$pos.log"
"$NIMONY" n -d:release -d:simdfonyTestNativeNestedAlloc --silentMake --path:"$SRC_DIR" \
  --nimcache:"$pos.cache" -o:"$pos" -r tests/contracts/noAlloc.nim
objdump -d -Mintel --no-show-raw-insn "$pos" > "$pos.s"
if check_native_transitive "$pos.s" >"$pos.log" 2>&1; then
  echo "FAIL: native transitive scanner MISSED nested allocation positive control!" >&2
  cat "$pos.log" >&2
  exit 1
fi
echo "Native nested-allocation positive control caught cleanly:"
head -n 4 "$pos.log"

echo "V2 allocations gate ALL PASSED"
