#!/usr/bin/env bash
# Test the tests on independent, disposable source copies. Never edit the
# working tree or share generated objects between the control and a mutant.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
ulimit -c 0
root=$PWD
mkdir -p build
tmp=$(mktemp -d "$root/build/mutants.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
n=${NIMONY:-nimony}
client() {
  "$n" n -d:release --path:src --silentMake --nimcache:"build/$1.cache" -o:"$PWD/build/$1" "tests/$1.nim" &&
    timeout 30 "build/$1"
}
copy_sources() {
  mkdir -p "$tmp/$1/build"
  cp -R src tests tools bench "$tmp/$1/"
}
control() (
  cd "$tmp/control"
  for test in activePacks iteration runtime moveOnlyBackend laneImports indexBindings bytePredicates; do client "$test"; done
  tools/audit.sh
  tools/api.sh
  tools/allocations.sh
  tools/compaction.sh
  tools/predicates.sh
  tools/codegen.sh
  tools/loopplans.sh
  tools/profile.sh --smoke
  tools/profile.sh --smoke --tails=scalar
)
mutate() {
  local name=$1 file=$2 script=$3 diagnostic=$4 log="$tmp/$1.log"
  shift 4
  copy_sources "$name"
  (
    cd "$tmp/$name"
    sed -i "$script" "$file"
    if cmp -s "$root/$file" "$file"; then echo "Stale mutation: $name" >&2; exit 1; fi
    if "$@" >"$log" 2>&1 || ! grep -Eq "$diagnostic" "$log"; then
      tail -25 "$log" >&2
      echo "Survived or failed for another reason: $name (expected $diagnostic)" >&2
      exit 1
    fi
    echo "Detected $name: $(grep -Em1 "$diagnostic" "$log" | cut -c1-160)"
  )
}
copy_sources control
trap 'tail -30 "$tmp/control.log"' ERR
control >"$tmp/control.log" 2>&1
trap - ERR
echo 'Control passed'
p=src/simdfony/private
mutate padding "$p/activepacks.nim" 's/op(a.value, b) and a.active/op(a.value, b)/' \
  'active prefix mismatch' client activePacks
mutate boundary src/simdfony/blocks.nim 's/while i <= xs.len - N:/while i < xs.len - N:/' \
  'missing full pack' client iteration
mutate stride "$p/trusted/native.nim" '0,/i += 4/s//i += 5/' \
  'cannot prove loop invariant' client runtime
mutate ceiling "$p/trusted/selection.nim" 's/if ceiling < host/if host < ceiling/' \
  'postcondition violated|cannot prove postcondition' client runtime
mutate extraCopy "$p/byteloops.nim" \
  's/let j = firstTrue(equals(load(t, xs, i), needle))/let copy = needle\n    let j = firstTrue(equals(load(t, xs, i), copy))/' \
  "'findByte' is not available for type <typedesc\[Bytes\]>" client moveOnlyBackend
mutate loopRange "$p/loopgen.nim" 's/t.bindSym "laneIndices"/t.bindSym "..<"/' \
  'simdLoop skipped lanes' client indexBindings
# Correct results, but the fixed C entry never selects either wide kernel.
mutate narrowLoop "$p/loopplan.nim" \
  '/when requestedPlan == scalarLoop: one/a\  elif requestedPlan == fixedLoop and multiX86:\n    if level == scalar: one\n    else: base' \
  'simdLoop c Fixed: missing blend avx2 -> Pack\[8\]' tools/loopplans.sh
mutate lostSuffix "$p/loopplan.nim" 's/^const scalarTail\* = .*/const scalarTail* = false/' \
  'simdLoop n Fixed: wrong blend tail for' tools/loopplans.sh
# Simulate a single span silently using padded simdMap. All values still agree.
mutate lostSingleSpanSuffix "$p/loopgen.nim" \
  '/var indexed = x/,/result.emitArrayLoop x, pack, true/c\            if x.multi:\n              result.emitMap x, pack\n              result.emitArrayLoop x, pack, true\n            else:\n              result.emitMap x, pack' \
  'simdLoop n Fixed: wrong affine tail for' tools/loopplans.sh
mutate wrongRatio bench/tails.nim 's/call(refRatio)/call(refAdd)/' \
  'tail preflight mismatch: ratio variant 2' tools/profile.sh --smoke --tails=scalar
mutate owner src/simdfony/vectors.nim \
  's|import simdfony/private/lanes as laneTypes|import simdfony/private/lanes\nexport Lane|; /Lane\* = laneTypes.Lane/d' \
  'ambiguous identifier' client laneImports
mutate unsafe src/simdfony/kernels.nim '$a when false:\n  let raw = cast[uint32](1.0\x27f32)' \
  'out of boundary:.*kernels.nim cast' tools/audit.sh
mutate effect src/simdfony/kernels.nim 's/^func dotOrdered\*/proc dotOrdered*/' \
  'Unexpected proc for func API: kernels.dotOrdered' tools/api.sh
mutate allocation tests/contracts/noAlloc.nim '/^  assertNoAlloc:/a\    let extra = newSeq[byte](data.len)\n    assert extra[0] == 0' \
  'unexpected kernel allocation' tools/allocations.sh
# Simulate losing the SSSE3 bit in the register probe, not the decoder:
# the independent raw CPUID fixture must not mask this QEMU check.
mutate feature "$p/trusted/targets.h" '/if (!__get_cpuid(1,/a\    if (!(c1 & bit_AVX)) c1 &= ~bit_SSSE3;' \
  'Wrong compaction profile: Nehalem expected ssse3' tools/compaction.sh
# Decoder stays correct; the 64-byte SSSE3 path silently falls back.
mutate skippedShuffle "$p/trusted/compact.nim" '/if ssse3 notin features: return false/a\      if fma notin features: return false' \
  'Wrong executed compaction path: Nehalem expected pshufb' tools/compaction.sh
# The fallback gives correct bytes for a single full block, but it should
# still enter the whole-span kernel when the feature reader permits it.
mutate skippedFilter "$p/policy.nim" 's/length >= filterBlock/length > filterBlock/' \
  'wrong number of whole-span filter calls' tools/compaction.sh
# BW does not authorize byte/word compression. The register checks run
# before any compaction kernel, even on a host without AVX-512.
mutate vbmi2 "$p/trusted/targets.h" 's/if (c7 \& (1u << 6))/if (b7 \& bit_AVX512BW)/' \
  'sf_decode_features\(c1, b7, 0, zmm\) == wide' tools/compaction.sh
# The checked scalar loop must prove that the output cursor never overtakes input.
mutate filterStride "$p/filterloops.nim" 's/^      inc result$/      inc result, 2/' \
  'cannot prove loop invariant' client bytePredicates
# Silent scalar fallback still gives the right prefix. Count generated blocks
# independently of the real CPU, and verify an unsigned comparison immediate.
mutate skippedPredicate "$p/filterloops.nim" 's/if useFilterTarget(xs):/if useFilterTarget(xs) and xs.len > 64:/' \
  'wrong predicate block count' tools/predicates.sh
mutate wrongComparison "$p/trusted/predicates.nim" 's/testGe: 5.cint/testGe: 6.cint/' \
  'wrong predicate (prefix|length)' tools/predicates.sh
mutate scalarLoop bench/search.nim \
  '/^func iterMask(/,/^  -1$/c\
func iterMask(xs: openArray[byte]; key: byte): int {.noinline.} =\
  var i = 0\
  while i <= xs.len - U8s.lanes:\
    for j in 0 ..< U8s.lanes:\
      if xs[i+j] == key: return i+j\
    inc i, U8s.lanes\
  if i < xs.len:\
    let (tail, n) = U8s.loadPart(xs, i)\
    let j = (tail.eq(U8s.splat(key)) and U8s.firstN(n)).firstTrue\
    if j >= 0: return i+j\
  -1' \
  'Missing pcmpeqb/pmovmskb in full-pack loop of .*iterMask' tools/codegen.sh
# A chain checksum can still agree with the reference after losing a tail.
mutate singleTail bench/profile.nim \
  's/simdCountIf(U8x16, xs, x)/simdCountIf(U8x16, xs.toOpenArray(0, xs.len - xs.len mod 16 - 1), x)/' \
  'profile single count mismatch' tools/profile.sh --smoke
mutate fourTail bench/profile.nim '/^  while i < xs.len:/,+2d' \
  'profile four count mismatch' tools/profile.sh --smoke
# 504 rows of odd length in the smoke run: +1 and -1 cancel exactly.
mutate filterRows bench/profile.nim '/of 1: view.removeByte/s/$/ + (if (base and 1) == 0: 1 else: -1)/' \
  'profile filter row count mismatch' tools/profile.sh --smoke
echo 'All mutations detected'
