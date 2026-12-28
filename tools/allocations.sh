#!/usr/bin/env bash
# V2 zero-allocation gate (§10.1, §10.4):
# 1. C builds (GCC & Clang, -d:useMimalloc, both Scalar and Padded loop tails):
#    runs tests/contracts/no_alloc.nim with malloc/mi_* wrapping + mandatory newSeq positive control.
# 2. Native build (nimony n -d:release):
#    runs tests/contracts/no_alloc.nim AND walks the full transitive call graph from
#    checkNoAllocRegion in disassembled native code to verify zero reachable calls
#    to allocator symbols (rawAlloc/alloc/malloc/calloc/realloc/mi_*/newSeq/prepareSeqAdd/setLen).
# 3. Native nested-allocation positive control (-d:simdfonyTestNativeNestedAlloc):
#    proves the transitive native call-graph scanner catches a nested `newSeq` inside a
#    `{.noinline.}` callee invoked from checkNoAllocRegion.
# 4. Check an operator containing '+' and '>' and an unresolved callback independently.
set -euo pipefail
ORIG_PWD=$PWD
cd "$(dirname "$0")/.."
source tools/paths.sh
v2_set_src "$ORIG_PWD"
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
v2_temp_dir "${V2_ALLOCATIONS_OUT:-$V2_BUILD_ROOT/gates}" allocations

CHECKALLOCS="$tmp/checkallocs"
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
    exe="$tmp/noalloc-$cc-$tail"
    "$NIMONY" c -d:"simdfony${tail}Tail" --cc:"$cc" -d:release -d:useMimalloc \
      --silentMake --path:"$SRC_DIR" --nimcache:"$exe.cache" -o:"$exe" \
      tests/contracts/no_alloc.nim
    "$exe"
  done
done

echo "=== 2. Native build execution + transitive disassembly allocator-call inspection ==="
exe="$tmp/noalloc-n"
"$NIMONY" n -d:release --silentMake --path:"$SRC_DIR" \
  --nimcache:"$exe.cache" -o:"$exe" -r tests/contracts/no_alloc.nim

objdump -d -Mintel --no-show-raw-insn "$exe" > "$exe.s"
check_native_transitive "$exe.s"

echo "=== 3. Native nested-allocation positive control (must catch nested newSeq) ==="
pos="$tmp/noalloc-n-posctrl"
"$NIMONY" n -d:release -d:simdfonyTestNativeNestedAlloc --silentMake --path:"$SRC_DIR" \
  --nimcache:"$pos.cache" -o:"$pos" -r tests/contracts/no_alloc.nim
objdump -d -Mintel --no-show-raw-insn "$pos" > "$pos.s"
if check_native_transitive "$pos.s" >"$pos.log" 2>&1 ||
   ! grep -Eq 'call chain: .*nestedAllocHelper.* -> (newSeq|rawAlloc)' "$pos.log"; then
  echo "FAIL: native transitive scanner MISSED nested allocation positive control!" >&2
  cat "$pos.log" >&2
  exit 1
fi
echo "Native nested-allocation positive control caught cleanly:"
head -n 4 "$pos.log"

echo "=== 4. Native operator and indirect-call controls ==="
op_pos="$tmp/noalloc-n-op-posctrl"
cat > "$op_pos.nim" <<'NIM'
import std/syncio
proc `&+>`(a, b: int): int {.noinline.} =
  let tmp = newSeq[byte](a + b)
  tmp.len
proc secretAlloc(n: int): int {.noinline.} =
  let tmp = newSeq[byte](n)
  tmp.len
proc raiseVolume(fn: proc(n: int): int {.nimcall.}; n: int): int {.noinline.} =
  fn(n)
proc checkNoAllocRegion*(n: int): int {.noinline.} =
  raiseVolume(secretAlloc, n) &+> 16
echo checkNoAllocRegion(32)
NIM
"$NIMONY" n -d:release --silentMake --nimcache:"$op_pos.cache" \
  -o:"$op_pos" -r "$op_pos.nim" >/dev/null
objdump -d -Mintel --no-show-raw-insn "$op_pos" > "$op_pos.s"
if check_native_transitive "$op_pos.s" >"$op_pos.log" 2>&1 ||
   ! grep -Eq 'call chain: .*&\+>.* -> (newSeq|rawAlloc)' "$op_pos.log" ||
   ! grep -Eq 'call chain: .*raiseVolume.* -> unresolved indirect branch:' "$op_pos.log"; then
  echo "FAIL: expected both the '&+>' allocator and an unresolved callback:" >&2
  cat "$op_pos.log" >&2
  exit 1
fi
echo "Native '&+>' operator and callback both caught:"
cat "$op_pos.log"

# Both prefixed direct and indirect branches must be followed.
prefix="$tmp/noalloc-prefix"
cat >"$prefix.s" <<'ASM'
100 <checkNoAllocRegion.0.sample>:
 100: bnd call 200 <callback>
200 <callback>:
 200: notrack jmp rax
 203: bnd rex.W call QWORD PTR [rip+0x40]
ASM
if check_native_transitive "$prefix.s" >"$prefix.log" 2>&1 ||
   ! grep -Fq 'unresolved indirect branch: 200: notrack jmp rax' "$prefix.log" ||
   ! grep -Fq 'unresolved indirect branch: 203: bnd rex.W call' "$prefix.log"; then
  echo "FAIL: missed a prefixed x86 branch" >&2
  cat "$prefix.log" >&2
  exit 1
fi

echo "V2 allocations gate ALL PASSED"
