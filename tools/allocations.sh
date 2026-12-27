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
SRC_DIR=${SRC_DIR:-src}
OUT_DIR="${V2_ALLOCATIONS_OUT:-$PWD/build/v2-gates/allocations}"
mkdir -p "$OUT_DIR"

check_native_transitive() {
  local asm_file=$1
  python3 - "$asm_file" <<'PY'
import re
import sys
from collections import deque

asm_path = sys.argv[1]
with open(asm_path, "r", encoding="utf-8", errors="replace") as f:
    lines = f.readlines()

graph = {}
cur = None
fn_re = re.compile(r"^[0-9a-f]+\s+<([^>]+)>:")
call_re = re.compile(r"\b(?:call|jmp|j[a-z]+)\s+[0-9a-f]+\s+<([^>+]+)")

for line in lines:
    m = fn_re.match(line)
    if m:
        cur = m.group(1)
        graph.setdefault(cur, set())
        continue
    if cur is not None:
        cm = call_re.search(line)
        if cm:
            target = cm.group(1)
            if target != cur:
                graph[cur].add(target)

roots = sorted(k for k in graph if "checkNoAllocRegion" in k)
if not roots:
    print("FAIL: checkNoAllocRegion symbol not found in native ELF", file=sys.stderr)
    sys.exit(1)

# Do not descend inside fatal noreturn panic/abort leaves or heap deallocators
# (e.g. Nimony emits a dead-tag `if tag == 0xff: destroyHeapStr(s)` check on static
# strings, and `dealloc`'s internal free-list bookkeeping links to `llAlloc`).
stop_re = re.compile(
    r"^(?:failedAssertImpl|failNoAlloc|"
    r"fail(?:LengthMismatch|InvalidRange|ScratchShort|SpanOverlap|InvalidIndex)|"
    r"raise[A-Z][A-Za-z0-9]*|sysFatal|panic|quit|"
    r"destroyHeapStr|dealloc(?:Impl|Shared|BigChunk|OwnedCell)?)(?:\.|$)"
)

alloc_re = re.compile(
    r"^(?:malloc|calloc|realloc|mi_malloc|mi_calloc|mi_realloc|"
    r"rawAlloc|alloc|alloc0|allocImpl|allocShared|allocShared0|"
    r"allocPages|llAlloc|getBigChunk|getHugeChunk|"
    r"newSeq|newSeqUninitialized|prepareSeqAdd|setLen|growObj|newObj|nimNewObj)"
    r"(?:@|\.|_|$)",
    re.IGNORECASE,
)

visited = {}
q = deque()
for r in roots:
    visited[r] = [r]
    q.append((r, [r]))

hits = []
while q:
    u, path = q.popleft()
    for v in sorted(graph.get(u, ())):
        if v in visited:
            continue
        new_path = path + [v]
        visited[v] = new_path
        if alloc_re.match(v):
            hits.append((v, new_path))
            continue
        if not stop_re.match(v):
            q.append((v, new_path))

if hits:
    for sym, chain in hits:
        print(f"FAIL: reachable allocator call in native checkNoAllocRegion: {sym}", file=sys.stderr)
        print(f"  call chain: {' -> '.join(chain)}", file=sys.stderr)
    sys.exit(1)

print(f"Native transitive call-graph ok: {len(visited)} reachable functions from {roots[0]}, 0 allocator calls")
PY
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
