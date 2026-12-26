#!/usr/bin/env bash
# V2 mutation testing suite (§10.2):
# Tests all 14 required mutants on disposable copies under build/v2-mutations/
# so live $SRC_DIR is NEVER modified in place.
# Fails immediately if ANY mutant is a no-op edit or survives its test suite.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
ulimit -c 0

NIMONY=${NIMONY:-nimony}
SRC_DIR=${SRC_DIR:-src}
ROOT=$PWD
OUT_ROOT="$ROOT/build/v2-mutations"
mkdir -p "$OUT_ROOT"
tmp=$(mktemp -d "$OUT_ROOT/run.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

copy_tree() {
  local dir="$tmp/$1"
  mkdir -p "$dir/build"
  cp -R "$SRC_DIR" tests tools "$dir/"
}

run_nim() {
  local backend=$1 test_path=$2
  shift 2
  local tag
  tag=$(basename "$test_path" .nim)
  "$NIMONY" "$backend" -d:release --path:"$SRC_DIR" --silentMake \
    --nimcache:"$PWD/build/${tag}-${backend}.cache" \
    -o:"$PWD/build/${tag}-${backend}" "$@" "$test_path" &&
    timeout 60 "$PWD/build/${tag}-${backend}"
}

run_filter_model() {
  cat > "$PWD/build/model-cc" <<SH
#!/bin/sh
exec gcc -include "$PWD/tests/filter_elf/model.h" "\$@"
SH
  chmod +x "$PWD/build/model-cc"
  "$NIMONY" c -d:release -d:simdfonyFilterModel --path:"$SRC_DIR" --silentMake \
    --cc:"$PWD/build/model-cc" --nimcache:"$PWD/build/t4a-model.cache" \
    -o:"$PWD/build/t4a-model" tests/t4a_filter.nim &&
    timeout 60 "$PWD/build/t4a-model"
}

run_false_tail_vec_check() {
  # Compile a tiny dotFast client via C and check that the AVX2 hot loop (not only
  # an unreachable/remainder epilogue) performs ymm multiply-accumulate inside its loop.
  cat > "$PWD/build/dot_check.nim" <<'NIM'
import std/[assertions, syncio]
import simdfony
proc runDot(x, y: openArray[float32]): float32 {.noinline.} =
  dotFastWith(max256, x, y)
var a, b = default(array[65, float32])
for i in 0 ..< 65:
  a[i] = float32((i mod 5) + 1)
  b[i] = 2.0'f32
let r = runDot(a, b)
if r <= 0'f32: failedAssertImpl("bad dot")
echo r
NIM
  "$NIMONY" c -d:release --path:"$SRC_DIR" --silentMake \
    --nimcache:"$PWD/build/dot_check.cache" -o:"$PWD/build/dot_check" \
    "$PWD/build/dot_check.nim"
  timeout 30 "$PWD/build/dot_check"
  objdump -d -Mintel --no-show-raw-insn "$PWD/build/dot_check" > "$PWD/build/dot_check.s"
  awk '
    /^[0-9a-f]+ <sf_dot_avx2(\.[^>]*)?>:/ { in_fn = 1; found = 1; next }
    /^[0-9a-f]+ <[^>]+>:/ { in_fn = 0 }
    in_fn && $1 ~ /^[0-9a-f]+:$/ { line[$1] = NR }
    in_fn && $2 == "vmulps" && $3 ~ /ymm/ { mul = NR }
    in_fn && $2 == "vaddps" && $3 ~ /ymm/ { add = NR }
    in_fn && $2 ~ /^vfmadd[0-9]+ps$/ && $3 ~ /ymm/ { fused = NR }
    in_fn && $2 ~ /^j/ && ($3 ":") in line {
      start = line[$3 ":"]
      if (fused >= start || (mul >= start && add >= start)) ok = 1
    }
    END {
      if (!found) { print "Missing sf_dot_avx2 symbol"; exit 1 }
      if (!ok) { print "False vectorization: missing ymm multiply-add inside sf_dot_avx2 loop"; exit 1 }
      print "AVX2 dot hot-loop vectorization ok"
    }
  ' "$PWD/build/dot_check.s"
}

echo "=== 0. Control run (unmutated disposable copy) ==="
copy_tree control
(
  cd "$tmp/control"
  run_nim c tests/byteScans.nim
  run_nim n tests/byteScans.nim
  run_nim n tests/byteMasks.nim
  run_nim n tests/t5_blocks.nim
  run_nim n tests/t4a_filter.nim
  run_nim c tests/t4a_filter.nim
  run_nim n tests/t2_plans.nim
  run_nim c tests/t2_plans.nim
  run_nim n tests/t4b_f32.nim
  run_nim n tests/t6/loops_bindings.nim
  run_filter_model
  run_false_tail_vec_check
) >"$tmp/control.log" 2>&1 || {
  echo "FAIL: unmutated control failed!" >&2
  tail -40 "$tmp/control.log" >&2
  exit 1
}
echo "Control passed (all target suites green on unmutated copy)"

total=0
killed=0
noop=0

mutate() {
  local id=$1 name=$2 file=$3 sed_script=$4 expect_regex=$5
  shift 5
  local log="$tmp/m_${id}_${name}.log"
  total=$((total + 1))
  copy_tree "m_${id}_${name}"
  (
    cd "$tmp/m_${id}_${name}"
    if [[ ! -f "$file" ]]; then
      echo "ERROR: mutant #$id ($name): target file not found: $file" >&2
      exit 2
    fi
    cp "$file" "$file.orig"
    sed -i "$sed_script" "$file"
    if cmp -s "$file.orig" "$file"; then
      echo "NO-OP MUTANT #$id ($name): sed script did not modify $file!" >&2
      exit 3
    fi
    rm -f "$file.orig"
    if "$@" >"$log" 2>&1; then
      echo "SURVIVED MUTANT #$id ($name): command unexpectedly passed!" >&2
      tail -25 "$log" >&2
      exit 4
    fi
    if ! grep -Eq "$expect_regex" "$log"; then
      echo "WRONG FAILURE for mutant #$id ($name): expected /$expect_regex/" >&2
      tail -25 "$log" >&2
      exit 5
    fi
    printf "KILLED [%2d/14] %-24s -> %s\n" "$id" "$name" \
      "$(grep -Em1 "$expect_regex" "$log" | cut -c1-120)"
  )
  killed=$((killed + 1))
}

p="$SRC_DIR/simdfony/private"

# 1. nonAscii counting high bit after delimiter (scanUntil2OrBelow)
mutate 1 nonAsciiAfterDelim "$p/trusted/bytescan.h" \
  's/uint32_t cur_hi = (uint32_t)_mm_movemask_epi8(v) & ((1u << j) - 1u);/uint32_t cur_hi = (uint32_t)_mm_movemask_epi8(v);/' \
  'Assertion Failure|mismatch' \
  run_nim c tests/byteScans.nim

# 2. Losing nonAscii flag on prefix->block transition (scanUntil2OrBelow)
mutate 2 lostNonAsciiTransition "$p/scanImpl.nim" \
  's/scanUntilDispatch(path, x, i, a, b, below, seen)/scanUntilDispatch(path, x, i, a, b, below, false)/' \
  'Assertion Failure|mismatch' \
  run_nim c tests/byteScans.nim

# 3. Resetting oddRunFollowers carry after a backslash block (must compile and fail at runtime!)
mutate 3 resetOddRunCarry "$p/byteMasks.nim" \
  's/(bits: allFollowers and domain, carryOut: carryOut)/(bits: allFollowers and domain, carryOut: carryOut and false)/' \
  'Assertion Failure|mismatch|carryOut|failed' \
  run_nim n tests/byteMasks.nim

# 4. Erroneously including 0x0B in whitespace test set
mutate 4 wsInclude0x0B "tests/byteScans.nim" \
  "s/let k4 = \[0x20'u8, 0x09, 0x0A, 0x0D\]/let k4 = [0x20'u8, 0x09, 0x0A, 0x0D, 0x0B]/" \
  'skipIn ws' \
  run_nim n tests/byteScans.nim

# 5. Dropping active mask restriction (`not` / inactive lane leakage)
mutate 5 dropActiveMask "$SRC_DIR/simdfony/blocks.nim" \
  's/maskFromMask(m.active xor m.hits, m)/ActiveMask[N](hits: not m.hits, active: m.active)/' \
  'Assertion Failure|mismatch|failed' \
  run_nim n tests/t5_blocks.nim

# 6. Losing the last partial block
mutate 6 loseLastBlock "$SRC_DIR/simdfony/blocks.nim" \
  's/if system\.`<`(i, system\.len(span)):/if false:/' \
  'Assertion Failure|mismatch|failed' \
  run_nim n tests/t5_blocks.nim

# 7. Erroneous w += 2 in filter loop
mutate 7 filterStridePlus2 "$p/filterloops.nim" \
  's/^      inc result$/      inc result, 2/' \
  'cannot prove loop invariant|Assertion Failure|mismatch' \
  run_nim n tests/t4a_filter.nim

# 8. Replacing >= with > (byteGe)
mutate 8 filterGeToGt "$p/trusted/filter.h" \
  's/SF_DEFINE_KEEP(sf_keep_ge, 5, >=)/SF_DEFINE_KEEP(sf_keep_ge, 6, >)/' \
  'Assertion Failure|mismatch' \
  run_nim c tests/t4a_filter.nim

# 9. Allowing VBMI2 based on AVX-512BW alone (without VBMI2 bit)
mutate 9 vbmi2OnBwAlone "$p/trusted/probe.h" \
  's/if (c7 & (1u << 6))/if (b7 \& (1u << 30))/' \
  'Assertion Failure|wide' \
  run_nim c tests/t2_plans.nim

# 10. Bypassing Execution limit (max512 allowing scalable SVE/RVV)
mutate 10 bypassExecLimit "$p/plan.nim" \
  's/exec == autoSelect$/exec == autoSelect or exec == max512/' \
  'Assertion Failure|max512 MUST NOT select SVE|diverged' \
  run_nim n tests/t2_plans.nim

# 11. Re-probing CPU inside filter dispatch
mutate 11 reprobeInDispatch "$p/trusted/filter.nim" \
  's/let cpu = probeCpu()/discard probeCpu(); let cpu = probeCpu()/' \
  'wrong filter probe count' \
  run_filter_model

# 12. Checking span overlap AFTER writing (valid calls unchanged; overlap mutates y before returning false!)
mutate 12 overlapAfterWrite "$SRC_DIR/simdfony/f32.nim" \
  '/if not isOk(checkDisjointOrIdentical(y, x)):/c\  if not isOk(checkDisjointOrIdentical(y, x)):\n    if system.`==`(system.len(y), system.len(x)) and system.`<`(0, system.len(y)): axpyImpl(autoSelect, y, x, a)\n    return false' \
  'Assertion Failure.*(tryAxpy|untouched|overlap|zero write|modified)' \
  run_nim n tests/t4b_f32.nim

# 13. Hostile user operator capture in simdLoop (`..<` instead of `laneIndices`)
mutate 13 hostileOperatorCapture "$p/plugin/codegen.nim" \
  's/t\.bindSym "laneIndices"/t.bindSym "..<"/' \
  'Error:|Assertion Failure|skipped|failed' \
  run_nim n tests/t6/loops_bindings.nim

# 14. False "vectorization" only in remainder / tail (scalarize sf_dot_avx2 main loop, keep dummy ymm after loop)
mutate 14 falseTailVectorization "$p/trusted/f32ops.h" \
  '/static __attribute__((target(SF_TARGET_MID), noinline, unused))/{N;/sf_dot_avx2/{N;N;N;N;N;N;N;N;N;s/while (n - i >= 8u) {[^}]*}/volatile float sf_mut_sum = 0.0f; while (n - i >= 8u) { sf_mut_sum += x[i]*y[i]; ++i; } acc = _mm256_add_ps(acc, _mm256_mul_ps(_mm256_set1_ps(sf_mut_sum), _mm256_set1_ps(1.0f)));/}}' \
  'False vectorization: missing ymm multiply-add inside sf_dot_avx2 loop' \
  run_false_tail_vec_check

echo "=== V2 mutations.sh ALL KILLED: $killed/$total killed, $noop no-op edits ==="
