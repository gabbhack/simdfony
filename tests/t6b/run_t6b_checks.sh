#!/usr/bin/env bash
# Comprehensive T6b verification & §11.3 paired benchmark on NEXT (c50870a1).
# Also verifies PIN (e5cbbd77) T6a defaults remain 100% unchanged and arm64 is isolated.
# Uses tools/env.sh as the single source of truth for NEXT/PIN profile verification.
set -euo pipefail
ORIG_PWD="$PWD"
CLI_SRC=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --src)
      [[ $# -ge 2 ]] || { echo "ERROR: --src requires a directory argument" >&2; exit 2; }
      CLI_SRC="$2"
      shift 2
      ;;
    --src=*)
      CLI_SRC="${1#--src=}"
      shift
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

cd "$(dirname "$0")/../.."

SRC_DIR="${CLI_SRC:-${SRC_DIR:-${SIMDFONY_SRC:-src}}}"
if [[ ! -d $SRC_DIR && -d "$ORIG_PWD/$SRC_DIR" ]]; then
  SRC_DIR="$ORIG_PWD/$SRC_DIR"
fi
[[ -d $SRC_DIR ]] || { echo "ERROR: source directory not found: $SRC_DIR" >&2; exit 1; }
SIMDFONY_SRC="$SRC_DIR"
export SRC_DIR SIMDFONY_SRC

# shellcheck source=tools/env.sh
source "$PWD/tools/env.sh"

v2_load_profile NEXT
if [[ ${V2_PROFILE_AVAILABLE:-0} != 1 || -z ${V2_NIMONY:-} || ! -x $V2_NIMONY ]]; then
  echo "ERROR: NEXT nimony not found; set NIMONY_NEXT=/path/to/nimony or bootstrap with tools/bootstrap.sh --profile NEXT" >&2
  exit 1
fi
if [[ ${V2_NEXT_VERIFIED:-0} != 1 ]]; then
  echo "ERROR: T6b requires a SHA-verified NEXT compiler profile (V2_NEXT_VERIFIED=1); refusing unverified compiler: $V2_NIMONY" >&2
  exit 1
fi

NEXT_NIMONY="$V2_NIMONY"
NEXT_POL_FLAGS=("${V2_PROFILE_DEFINES[@]}" -d:simdfonyNextAmd64Policy)
HOST_V3=0
if [[ ${V2_FORCE_NO_V3:-0} != 1 ]] && v2_host_supports_v3; then
  HOST_V3=1
fi
CACHE_ROOT="${V2_T6B_CACHE_ROOT:-$PWD/build/v2-loops-t6b}"
mkdir -p "$CACHE_ROOT/xdg-next" "$CACHE_ROOT/xdg-pin"

v2_t6b_src_fingerprint() {
  local root
  root="$(realpath "$1")"
  {
    printf 'src-root:%s\n' "$root"
    printf 'nimony-bin:%s\n' "$(realpath "$NEXT_NIMONY")"
    (
      cd "$root"
      find . -type f \( -name '*.nim' -o -name '*.h' \) | LC_ALL=C sort | \
        while IFS= read -r rel; do
          [[ -n $rel ]] || continue
          sha256sum -- "$rel"
        done
    )
  } | sha256sum | cut -d' ' -f1
}

SRC_FINGERPRINT="$(v2_t6b_src_fingerprint "$SRC_DIR")"
FINGERPRINT_FILE="$CACHE_ROOT/.src-fingerprint"
if [[ ! -f $FINGERPRINT_FILE || "$(cat "$FINGERPRINT_FILE" 2>/dev/null || true)" != "$SRC_FINGERPRINT" ]]; then
  find "$CACHE_ROOT" -mindepth 1 -maxdepth 1 -name '*.cache' -exec rm -rf -- {} +
  find "$CACHE_ROOT" -mindepth 1 -maxdepth 1 -type f -exec rm -f -- {} +
  rm -rf -- "$CACHE_ROOT/pin-t6"
  printf '%s\n' "$SRC_FINGERPRINT" > "$FINGERPRINT_FILE"
fi

run_next() {
  XDG_CACHE_HOME="$CACHE_ROOT/xdg-next" "$NEXT_NIMONY" "$@"
}

CHECKT6="$CACHE_ROOT/checkt6"
run_next n --silentMake -d:release --nimcache:"$CHECKT6.cache" -o:"$CHECKT6" tools/audit/checkt6.nim

run_client() {
  local label=$1 exe=$2 out
  if ! out=$("$exe"); then
    [[ -n $out ]] && printf '%s\n' "$out" >&2
    return 1
  fi
  echo "PASS [$label] $out"
}

echo "=== 0. Verify Bare -d:simdfonyNextAmd64Policy Rejected Without Verified Profile ==="
if run_next check --fullCheck --path:"$SRC_DIR" --silentMake \
    --nimcache:"$CACHE_ROOT/reject-bare-nextpol.cache" \
    -d:simdfonyNextAmd64Policy tests/t6b/t6b_next_policy.nim >"$CACHE_ROOT/reject-bare-nextpol.log" 2>&1 || \
   ! grep -Fq "simdLoop: simdfonyNextAmd64Policy requires a verified NEXT compiler profile" "$CACHE_ROOT/reject-bare-nextpol.log"; then
  cat "$CACHE_ROOT/reject-bare-nextpol.log" >&2
  echo "FAIL: bare -d:simdfonyNextAmd64Policy must be rejected without -d:simdfonyVerifiedNextProfile" >&2
  exit 1
fi
echo "PASS [NEXT gate] bare -d:simdfonyNextAmd64Policy rejected without -d:simdfonyVerifiedNextProfile"

echo "=== 1. NEXT check --fullCheck (baseline & T6b policy) ==="
for mode in default nextpol; do
  flags=()
  if [[ $mode == nextpol ]]; then flags=("${NEXT_POL_FLAGS[@]}"); fi
  for f in tests/t6b/t6b_next_policy.nim tests/t6/loops_positive.nim tests/t6/loops_bindings.nim tests/t6/loops_differential.nim tests/t6/loops_ignorestyle.nim; do
    run_next check --fullCheck --path:"$SRC_DIR" --silentMake \
      --nimcache:"$CACHE_ROOT/fullcheck-$mode.cache" "${flags[@]}" "$f"
  done
  echo "PASS [NEXT check --fullCheck] $mode (5/5 files)"
done

echo "=== 2. NEXT T6b Policy Execution (amd64 baseline & V3, both tails, plus C) ==="
for target in base v3; do
  tflags=()
  if [[ $target == v3 ]]; then tflags=(--cpu:amd64 --cpuExtension:x86v3); fi
  for tail in Scalar Padded; do
    exe="$CACHE_ROOT/next-n-$target-$tail"
    run_next n -d:release "${NEXT_POL_FLAGS[@]}" -d:"simdfony${tail}Tail" \
      --path:"$SRC_DIR" --silentMake --nimcache:"$exe.cache" "${tflags[@]}" \
      -o:"$exe" tests/t6b/t6b_next_policy.nim
    if [[ $target == v3 && $HOST_V3 -eq 0 ]]; then
      echo "SKIP [NEXT n v3 $tail] compiled ok; host CPU lacks x86-64-v3"
    else
      run_client "NEXT n $target $tail" "$exe"
    fi
  done
done

# Also verify C backend with T6b flags is unaffected
exe="$CACHE_ROOT/next-c-base"
run_next c -d:release "${NEXT_POL_FLAGS[@]}" --path:"$SRC_DIR" --silentMake \
  --nimcache:"$exe.cache" -o:"$exe" tests/t6b/t6b_next_policy.nim
run_client "NEXT c base" "$exe"

# Also verify -d:simdfonyLoopArray under T6b rejects 3-read-slice form cleanly
cat > "$CACHE_ROOT/reject_t6b_3slice.nim" <<'NIM'
import simdfony/loops
func mul3(dst: var openArray[float32]; a, b, c: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] * b[i] + c[i]
NIM
if run_next n -d:release "${NEXT_POL_FLAGS[@]}" -d:simdfonyLoopArray --path:"$SRC_DIR" \
    --silentMake --nimcache:"$CACHE_ROOT/reject-3slice.cache" -o:"$CACHE_ROOT/reject-3slice" \
    "$CACHE_ROOT/reject_t6b_3slice.nim" >"$CACHE_ROOT/reject-3slice.log" 2>&1 || \
   ! grep -Fq "simdLoop: expression form not supported by native array policy" "$CACHE_ROOT/reject-3slice.log"; then
  cat "$CACHE_ROOT/reject-3slice.log" >&2
  echo "FAIL: expected T6b native array policy rejection for 3-slice form" >&2
  exit 1
fi
echo "PASS [NEXT T6b reject] 3-slice form rejected under -d:simdfonyLoopArray"

echo "=== 3. NIF Plan Verification on NEXT amd64 (T6b) AND Arm64 Isolation Check ==="
amd64_tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6b/t6b_next_policy.nim' "$CACHE_ROOT/next-n-base-Scalar.cache"/*.s.nif)
"$CHECKT6" t6b-amd64 "$amd64_tree"

# Arm64 isolation check: even WITH verified NEXT policy flags, arm64 MUST keep PIN budget!
run_next check --fullCheck --cpu:arm64 --define:nimNativeBackend "${NEXT_POL_FLAGS[@]}" \
  --path:"$SRC_DIR" --silentMake --nimcache:"$CACHE_ROOT/arm64-iso.cache" tests/t6b/t6b_next_policy.nim
arm_tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6b/t6b_next_policy.nim' "$CACHE_ROOT/arm64-iso.cache"/*.s.nif)
"$CHECKT6" t6b-arm64 "$arm_tree"

echo "=== 4. Seeded Differential Tests on NEXT T6b (seeds 20261224, 42, 17 × baseline & V3) ==="
gen_exe="$CACHE_ROOT/loopexprs"
run_next n -d:release --silentMake --nimcache:"$gen_exe.cache" -o:"$gen_exe" tools/audit/loopexprs.nim

for seed in 20261224 42 17; do
  client="$CACHE_ROOT/diff-$seed.nim"
  cat > "$client" <<'NIM'
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

template check(expr, expected, actual: untyped) {.untyped.} =
  block:
    var x, y, z, before, after = default(array[259, float32])
    for i in 0 ..< x.len:
      x[i] = float32(i mod 9 - 4)
      y[i] = float32(1 shl (i mod 3))
      z[i] = float32(3 - i mod 7)
      before[i] = float32(1 shl ((i + 1) mod 3))
    for n in 0 .. 257:
      if n > 65 and n notin 127 .. 129 and n < 255: continue
      for same in [false, true]:
        after = before
        var d = after.toOpenArray(1, n)
        if same: actual(d, d, d, d, 2'f32)
        else: actual(d, x.toOpenArray(1, n), y.toOpenArray(1, n), z.toOpenArray(1, n), 2'f32)
        if after[0] != before[0] or after[n + 1] != before[n + 1]:
          failedAssertImpl("generated loop overrun: " & expr)
        for i in 1 .. n:
          let value = if same: expected(before, before, before, before, 2'f32, i)
                      else: expected(before, x, y, z, 2'f32, i)
          if after[i] != value:
            echo "n=", n, " i=", i, " aliased=", same, " got=", after[i], " want=", value
            failedAssertImpl("generated loop mismatch: " & expr)
NIM
  "$gen_exe" "$seed" all >> "$client"
  for target in base v3; do
    tflags=()
    if [[ $target == v3 ]]; then tflags=(--cpu:amd64 --cpuExtension:x86v3); fi
    exe="$CACHE_ROOT/diff-$seed-$target"
    run_next n -d:release "${NEXT_POL_FLAGS[@]}" --path:"$SRC_DIR" --silentMake \
      --nimcache:"$exe.cache" "${tflags[@]}" -o:"$exe" "$client"
    if [[ $target == v3 && $HOST_V3 -eq 0 ]]; then
      echo "SKIP [NEXT diff seed=$seed v3] compiled ok; host CPU lacks x86-64-v3"
    else
      run_client "NEXT diff seed=$seed $target" "$exe"
    fi
  done
done

echo "=== 5. §11.3 Paired Benchmark + Disassembly Check (NEXT baseline & V3) ==="
for policy in pinpol nextpol; do
  pflags=()
  if [[ $policy == nextpol ]]; then pflags=("${NEXT_POL_FLAGS[@]}"); fi
  for target in base v3; do
    tflags=()
    if [[ $target == v3 ]]; then tflags=(--cpu:amd64 --cpuExtension:x86v3); fi
    exe="$CACHE_ROOT/probe-$policy-$target"
    run_next n -d:release --path:"$SRC_DIR" --silentMake --nimcache:"$exe.cache" \
      "${pflags[@]}" "${tflags[@]}" -o:"$exe" bench/t6b_probe.nim
    objdump -d -Mintel --no-show-raw-insn "$exe" > "$exe.s"
  done
done

"$CHECKT6" t6b-disasm "$CACHE_ROOT/probe-nextpol-base.s" "$CACHE_ROOT/probe-nextpol-v3.s"

if [[ ${V2_T6B_SKIP_BENCH:-0} != 1 ]]; then
  for run in {1..10}; do
    if (( HOST_V3 )); then
      order='pinpol-base nextpol-base pinpol-v3 nextpol-v3'
      if (( run % 2 == 0 )); then order='nextpol-v3 pinpol-v3 nextpol-base pinpol-base'; fi
    else
      order='pinpol-base nextpol-base'
      if (( run % 2 == 0 )); then order='nextpol-base pinpol-base'; fi
    fi
    for cfg in $order; do
      taskset -c "${CPU:-0}" "$CACHE_ROOT/probe-$cfg" > "$CACHE_ROOT/run-$run-$cfg.csv"
    done
  done

  "$CHECKT6" t6b-bench "$CACHE_ROOT" "$HOST_V3"
  if (( ! HOST_V3 )); then
    echo "SKIP [bench NEXT v3] compiled + disasm verified; host CPU lacks x86-64-v3"
  fi
fi

echo "=== 6. Confirm PIN (e5cbbd77) T6a Plans & Tests Remain 100% Unchanged ==="
has_pin_cand=0
if [[ -n ${NIMONY_PIN:-} && -x $NIMONY_PIN ]] || [[ -x "$PWD/.tools/pin/nimony/bin/nimony" ]]; then
  has_pin_cand=1
elif [[ -x "$PWD/.tools/nimony/bin/nimony" && "$(v2_nimony_rev "$PWD/.tools/nimony/bin/nimony")" == "$V2_PIN_SHA" ]]; then
  has_pin_cand=1
fi
if (( has_pin_cand )); then
  v2_load_profile PIN
  if [[ ${V2_PROFILE_AVAILABLE:-0} == 1 && -n ${V2_NIMONY:-} && -x $V2_NIMONY ]]; then
    NIMONY_PIN="$V2_NIMONY" SRC_DIR="$SRC_DIR" SIMDFONY_SRC="$SRC_DIR" V2_T6_CACHE_ROOT="$CACHE_ROOT/pin-t6" \
      bash tests/t6/run_t6_checks.sh --src "$SRC_DIR" | grep -E '^(===|PASS \[flag-reject\]|PASS \[pin-control\]|PASS \[pin-plans\]|PASS \[audit\]|=== ALL)'
  else
    echo "SKIP [PIN regression] PIN profile unavailable in NEXT-only environment"
  fi
else
  echo "SKIP [PIN regression] NIMONY_PIN not set in NEXT-only environment"
fi

echo "=== ALL T6b CHECKS PASSED ==="
