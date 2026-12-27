#!/usr/bin/env bash
# Comprehensive T6a verification suite (PIN e5cbbd77).
# Discovers tools strictly via NIMONY_PIN / NIMONY / PATH / repo-local .tools/.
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

if [[ -z ${NIMONY_PIN:-} && -z ${NIMONY:-} && -x "$PWD/.tools/nimony/bin/nimony" ]]; then
  NIMONY="$PWD/.tools/nimony/bin/nimony"
fi
NIMONY="${NIMONY_PIN:-${NIMONY:-$(command -v nimony 2>/dev/null || true)}}"
[[ -n $NIMONY && -x $NIMONY ]] || { echo "PIN nimony not found; set NIMONY_PIN or NIMONY or add nimony to PATH" >&2; exit 1; }
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$NIMONY")")")}"
ZIG_BIN="${ZIG:-$(command -v zig 2>/dev/null || true)}"
QEMU_ARM="${QEMU_ARM:-$(command -v qemu-aarch64 2>/dev/null || true)}"
QEMU_RV="${QEMU_RV:-$(command -v qemu-riscv64 2>/dev/null || true)}"
CACHE_ROOT="${V2_T6_CACHE_ROOT:-$PWD/build/v2-loops}"
mkdir -p "$CACHE_ROOT"

v2_t6_src_fingerprint() {
  local root
  root="$(realpath "$1")"
  {
    printf 'src-root:%s\n' "$root"
    printf 'nimony-bin:%s\n' "$(realpath "$NIMONY")"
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

SRC_FINGERPRINT="$(v2_t6_src_fingerprint "$SRC_DIR")"
FINGERPRINT_FILE="$CACHE_ROOT/.src-fingerprint"
if [[ ! -f $FINGERPRINT_FILE || "$(cat "$FINGERPRINT_FILE" 2>/dev/null || true)" != "$SRC_FINGERPRINT" ]]; then
  find "$CACHE_ROOT" -mindepth 1 -maxdepth 1 -name '*.cache' -exec rm -rf -- {} +
  find "$CACHE_ROOT" -mindepth 1 -maxdepth 1 -type f -exec rm -f -- {} +
  printf '%s\n' "$SRC_FINGERPRINT" > "$FINGERPRINT_FILE"
fi

CHECKT6="$CACHE_ROOT/checkt6"
"$NIMONY" n --silentMake -d:release --nimcache:"$CHECKT6.cache" -o:"$CHECKT6" tools/audit/checkt6.nim

echo "=== 1. Positive, Binding, Differential, and No-Plugin Tests (n & c) ==="
for backend in n c; do
  for test in loops_positive loops_bindings loops_differential loops_plans loops_noplugin loops_ignorestyle; do
    exe="$CACHE_ROOT/$backend-$test"
    rm -rf "$exe.cache" "$exe"
    "$NIMONY" "$backend" -d:release -d:simdfonyProfilePin --path:"$SRC_DIR" --silentMake --nimcache:"$exe.cache" \
      -o:"$exe" "tests/t6/$test.nim"
    out=$("$exe")
    echo "PASS [$backend] $test: $out"
    if [[ $test == loops_noplugin ]]; then
      tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6/loops_noplugin.nim' "$exe.cache"/*.s.nif)
      if grep -q 'requireSameSpanLen\|dispatchMap\|simdfonyPack' "$tree"; then
        echo "FAIL: unannotated func was transformed by simdLoop plugin!" >&2
        exit 1
      fi
      echo "PASS [$backend] unannotated func untouched by plugin"
    fi
  done
  # Verify ordinary import (without simdfony/loops) NEVER builds any plugin executable
  cat > "$CACHE_ROOT/plain_import.nim" <<'NIM'
import simdfony/execution, simdfony/packs, std/syncio
let p = F32x4.splat(1'f32)
echo p[0], " ", autoSelect
NIM
  plain_exe="$CACHE_ROOT/$backend-plain_import"
  rm -rf "$plain_exe.cache" "$plain_exe"
  "$NIMONY" "$backend" -d:release -d:simdfonyProfilePin --path:"$SRC_DIR" --silentMake --nimcache:"$plain_exe.cache" \
    -o:"$plain_exe" "$CACHE_ROOT/plain_import.nim"
  if find "$plain_exe.cache" -maxdepth 1 -type f -executable | grep -q 'expl'; then
    echo "FAIL: ordinary import built plugin executable!" >&2
    exit 1
  fi
  echo "PASS [$backend] ordinary import did NOT build plugin executable"
done

echo "=== 2. Negative Compile-Time Rejection Tests (41 cases) ==="
rm -rf "$CACHE_ROOT/reject.cache"
check_reject() {
  local file=$1 expect=$2 base
  base=$(basename "$file" .nim)
  local log="$CACHE_ROOT/reject-$base.log"
  if "$NIMONY" check --path:"$SRC_DIR" --silentMake --nimcache:"$CACHE_ROOT/reject.cache" \
      "$file" >"$log" 2>&1; then
    echo "FAIL: expected compile rejection for $file" >&2
    exit 1
  fi
  if ! grep -Fq "$expect" "$log"; then
    echo "FAIL: $file diagnostic mismatch. Expected: '$expect'" >&2
    cat "$log" >&2
    exit 1
  fi
}

check_reject tests/t6/reject/bareInput.nim           "simdLoop: span parameter 'src' must be indexed"
check_reject tests/t6/reject/callInExpr.nim          "simdLoop: function calls are not supported"
check_reject tests/t6/reject/discardIndex.nim        "simdLoop: expected a named loop index"
check_reject tests/t6/reject/discardRead.nim         "simdLoop: discard '_' cannot be read"
check_reject tests/t6/reject/discardDstSpan.nim      "simdLoop: expected a named span"
check_reject tests/t6/reject/discardInputSpan.nim    "simdLoop: expected a named input span"
check_reject tests/t6/reject/float64Lit.nim          "simdLoop: untyped float literal requires explicit 'f32 suffix"
check_reject tests/t6/reject/suffixF64Lit.nim        "simdLoop: only float32 literals with 'f32 suffix"
check_reject tests/t6/reject/globalRead.nim          "simdLoop: unknown identifier 'x'"
check_reject tests/t6/reject/indexValue.nim          "simdLoop: loop index cannot be used as an expression value"
check_reject tests/t6/reject/manyAssigns.nim         "simdLoop: expected only one assignment"
check_reject tests/t6/reject/secondMutable.nim       "simdLoop: only the first parameter may be var openArray[float32]"
check_reject tests/t6/reject/neighbourPlus.nim       "simdLoop: only current index access [i] is supported"
check_reject tests/t6/reject/neighbourMinus.nim      "simdLoop: only current index access [i] is supported"
check_reject tests/t6/reject/nonVarDst.nim           "simdLoop: first argument must be var openArray[float32]"
check_reject tests/t6/reject/offsetStart.nim         "simdLoop: expected range 0 ..< xs.len"
check_reject tests/t6/reject/wrongWriteIdx.nim       "simdLoop: write only to xs[i]"
check_reject tests/t6/reject/extraPragma.nim         "simdLoop: additional routine pragmas are not supported"
check_reject tests/t6/reject/shadowFloat.nim         "simdLoop: expected built-in float32"
check_reject tests/t6/reject/shadowOpenArraySeq.nim  "simdLoop: expected built-in openArray[float32]"
check_reject tests/t6/reject/shadowOpenArrayArr.nim  "simdLoop: expected built-in openArray[float32]"
check_reject tests/t6/reject/indexShadowsParam.nim   "simdLoop: loop index cannot shadow a parameter"
check_reject tests/t6/reject/wrongParamType.nim      "simdLoop: expected float32 or openArray[float32] input"
check_reject tests/t6/reject/returnType.nim          "simdLoop: expected a void routine"
check_reject tests/t6/reject/genericRoutine.nim      "simdLoop: generic routines are not supported"
check_reject tests/t6/reject/defaultParam.nim        "simdLoop: expected plain parameters without defaults"
check_reject tests/t6/reject/varargsParam.nim        "simdLoop: varargs parameters are not supported"
check_reject tests/t6/reject/badOp.nim               "simdLoop: only +, -, *, / operators are supported"
check_reject tests/t6/reject/unaryPlus.nim           "simdLoop: only unary '-' operator is supported"
check_reject tests/t6/reject/withSameName.nim        "simdLoop: simdLoopWith name must differ from routine name"
check_reject tests/t6/reject/withExecParam.nim       "simdLoop: parameter name 'exec' conflicts with simdLoopWith 'exec' parameter"
check_reject tests/t6/reject/ignoreStyleIndexShadow.nim  "simdLoop: loop index cannot shadow a parameter"
check_reject tests/t6/reject/ignoreStyleDupParam.nim     "simdLoop: duplicate parameter name 'gain_val'"
check_reject tests/t6/reject/ignoreStyleWithSameName.nim "simdLoop: simdLoopWith name must differ from routine name"
check_reject tests/t6/reject/strictModeStyleMismatch.nim "simdLoop: unknown identifier 'gain_val'"
check_reject tests/t6/reject/strictModeStyleProbeSpoof.nim "simdLoop: unknown identifier 'gain_val'"
check_reject tests/t6/reject/strictModeOpenArrayStyle.nim "simdLoop: first argument must be var openArray[float32]"
check_reject tests/t6/reject/strictModeFloat32Style.nim "simdLoop: expected float32 or openArray[float32] input"
check_reject tests/t6/reject/ignoreStyleFirstCharCase.nim "simdLoop: unknown identifier 'GainVal'"
check_reject tests/t6/reject/noReexportExecution.nim "undeclared identifier: autoSelect"
check_reject tests/t6/reject/noReexportPack.nim      "undeclared identifier: Pack"
echo "PASS: all 41 compile-time rejection tests matched expected diagnostics"

echo "=== 3. Incompatible Flag, PIN Policy Safety, & Native Budget Rejection Tests ==="
check_flag_reject() {
  local mode=$1 name=$2 file=$3 expect=$4
  shift 4
  local log="$CACHE_ROOT/flag-reject-$name.log"
  rm -rf "$CACHE_ROOT/flag-reject-$name.cache" "$CACHE_ROOT/flag-reject-$name"
  if "$NIMONY" "$mode" -d:release --path:"$SRC_DIR" --silentMake \
      --nimcache:"$CACHE_ROOT/flag-reject-$name.cache" \
      -o:"$CACHE_ROOT/flag-reject-$name" "$@" "$file" >"$log" 2>&1; then
    echo "FAIL: expected flag rejection for $name" >&2
    exit 1
  fi
  if ! grep -Fq "$expect" "$log"; then
    echo "FAIL: flag rejection '$name' diagnostic mismatch. Expected: '$expect'" >&2
    cat "$log" >&2
    exit 1
  fi
  echo "PASS [flag-reject] $name"
}
check_flag_reject c tails tests/t6/loops_plans.nim "select at most one tail flag" -d:simdfonyScalarTail -d:simdfonyPaddedTail
check_flag_reject c plans tests/t6/loops_plans.nim "select at most one loop plan flag" -d:simdfonyLoopFixed -d:simdfonyLoopScalar
check_flag_reject c scalable tests/t6/loops_plans.nim "simdfonyLoopScalable requires simdfonyScalable" -d:simdfonyLoopScalable
check_flag_reject n native-budget tests/t6/deps/userloops.nim "simdLoop: expression outside native array budget" -d:simdfonyLoopArray
# Mandatory PIN safety checks: bare -d:simdfonyNextAmd64Policy and any NEXT flag under PIN MUST be rejected!
check_flag_reject n nextpol-unverified tests/t6/reject_next_policy_pin.nim \
  "simdLoop: simdfonyNextAmd64Policy requires a verified NEXT compiler profile" \
  -d:simdfonyNextAmd64Policy
check_flag_reject n nextpol-under-pin tests/t6/reject_next_policy_pin.nim \
  "simdLoop: simdfonyNextAmd64Policy / simdfonyVerifiedNextProfile cannot be enabled under the PIN compiler profile" \
  -d:simdfonyProfilePin -d:simdfonyNextAmd64Policy
check_flag_reject n nextpol-both-profiles tests/t6/reject_next_policy_pin.nim \
  "simdLoop: simdfonyNextAmd64Policy / simdfonyVerifiedNextProfile cannot be enabled under the PIN compiler profile" \
  -d:simdfonyProfilePin -d:simdfonyVerifiedNextProfile -d:simdfonyNextAmd64Policy
check_flag_reject n verified-under-pin tests/t6/reject_next_policy_pin.nim \
  "simdLoop: simdfonyNextAmd64Policy / simdfonyVerifiedNextProfile cannot be enabled under the PIN compiler profile" \
  -d:simdfonyProfilePin -d:simdfonyVerifiedNextProfile
# Positive control: constant 3.25'f32 under PIN compiles and produces exact 3.25 (never 0.0)
pin_ctrl="$CACHE_ROOT/pin-constant-control"
rm -rf "$pin_ctrl.cache" "$pin_ctrl"
"$NIMONY" n -d:release -d:simdfonyProfilePin --path:"$SRC_DIR" --silentMake \
  --nimcache:"$pin_ctrl.cache" -o:"$pin_ctrl" tests/t6/reject_next_policy_pin.nim
ctrl_out=$("$pin_ctrl")
[[ $ctrl_out == "constant 3.25 ok" ]] || { echo "FAIL: PIN constant control got: $ctrl_out" >&2; exit 1; }
echo "PASS [pin-control] constant 3.25 ok"

echo "=== 4. Dynamic -d:noAssertions Span Validation Failure Tests (n & c) ==="
for backend in n c; do
  exe="$CACHE_ROOT/$backend-spans-noassert"
  "$NIMONY" "$backend" -d:release -d:noAssertions --path:"$SRC_DIR" --silentMake \
    --nimcache:"$exe.cache" -o:"$exe" tests/t6/loops_spans_child.nim
  # Positive control must succeed
  out=$("$exe" ok)
  [[ $out == "finished" ]] || { echo "FAIL: positive span control failed"; exit 1; }
  for pair in \
      "short:Simdfony: length-mismatch" \
      "long:Simdfony: length-mismatch" \
      "empty-mismatch:Simdfony: length-mismatch" \
      "unused-len:Simdfony: length-mismatch" \
      "priority-len-before-overlap:Simdfony: length-mismatch" \
      "overlap-before:Simdfony: span-overlap" \
      "overlap-after:Simdfony: span-overlap" \
      "unused-overlap:Simdfony: span-overlap"; do
    action=${pair%%:*}
    expect=${pair#*:}
    set +e
    out=$("$exe" "$action" 2>&1)
    rc=$?
    set -e
    if [[ $rc -ne 1 ]]; then
      echo "FAIL [$backend] $action: expected exit 1, got $rc (output: $out)" >&2
      exit 1
    fi
    if ! grep -Fq "[Assertion Failure] $expect" <<<"$out"; then
      echo "FAIL [$backend] $action: expected '[Assertion Failure] $expect', got: $out" >&2
      exit 1
    fi
  done
  echo "PASS [$backend] all 8 dynamic -d:noAssertions failure cases (exit 1 + exact codes)"
done

echo "=== 5. Plan & Tail Matrix + NIF Plan Parity vs Original src/ ==="
for backend in n c; do
  for shape in Auto-Scalar Auto-Padded Scalar-Scalar Array-Scalar Fixed-Scalar Fixed-Padded; do
    plan=${shape%-*}
    tail=${shape#*-}
    flags=()
    if [[ $plan != Auto ]]; then flags+=(-d:"simdfonyLoop$plan"); fi
    flags+=(-d:"simdfony${tail}Tail")
    exe="$CACHE_ROOT/matrix-$backend-$shape"
    "$NIMONY" "$backend" -d:release --path:"$SRC_DIR" --silentMake \
      --nimcache:"$exe.cache" "${flags[@]}" -o:"$exe" tests/t6/loops_plans.nim
    "$exe" >/dev/null
    tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6/loops_plans.nim' "$exe.cache"/*.s.nif)
    "$CHECKT6" matrix "$tree" "$backend" "$plan" "$tail"
    echo "PASS [matrix] $backend $shape"
  done
done

echo "=== 5b. PIN Plan Classification Check (PIN e5cbbd77) ==="
for backend in n c; do
  new_tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6/loops_plans.nim' "$CACHE_ROOT/matrix-$backend-Auto-Scalar.cache"/*.s.nif)
  "$CHECKT6" pin-parity "$new_tree" "$backend"
  echo "PASS [pin-plans] $backend (7/7 expressions match PIN baseline)"
done

echo "=== 6. Scalable Cross-Builds (Arm64 SVE & RISC-V RVV) under QEMU ==="
if [[ -n $ZIG_BIN && -x $ZIG_BIN && -n $QEMU_ARM && -x $QEMU_ARM && -n $QEMU_RV && -x $QEMU_RV ]]; then
  cat > "$CACHE_ROOT/sve-cc" <<SH
#!/bin/sh
exec "$ZIG_BIN" cc -target aarch64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "\$@"
SH
  cat > "$CACHE_ROOT/rvv-cc" <<SH
#!/bin/sh
exec "$ZIG_BIN" cc -target riscv64-linux-musl -mcpu=baseline+v -Wno-unknown-warning-option "\$@"
SH
  chmod +x "$CACHE_ROOT/sve-cc" "$CACHE_ROOT/rvv-cc"

  # Arm64 SVE build (verifies exact callback signature compiles on -d:simdfonyScalable!)
  sve_exe="$CACHE_ROOT/sve-positive"
  "$NIMONY" c --cpu:arm64 --cc:"$CACHE_ROOT/sve-cc" -d:simdfonyScalable -d:release \
    --path:"$SRC_DIR" --silentMake --nimcache:"$sve_exe.cache" -o:"$sve_exe" \
    tests/t6/loops_positive.nim
  # Run on SVE-enabled CPU (VL=16, 32, 48 bytes) AND SVE-disabled CPU (max,sve=off)!
  "$QEMU_ARM" -cpu max,sve=off "$sve_exe" >/dev/null
  echo "PASS [qemu-aarch64] SVE=off fallback ok"
  "$QEMU_ARM" -cpu max,sve128=on,sve256=off "$sve_exe" >/dev/null
  echo "PASS [qemu-aarch64] SVE 128-bit ok"
  "$QEMU_ARM" -cpu max,sve256=on,sve384=off "$sve_exe" >/dev/null
  echo "PASS [qemu-aarch64] SVE 256-bit ok"
  "$QEMU_ARM" -cpu max,sve384=on,sve512=off "$sve_exe" >/dev/null
  echo "PASS [qemu-aarch64] SVE 384-bit (48B) ok"

  # RISC-V RVV build
  rvv_exe="$CACHE_ROOT/rvv-positive"
  "$NIMONY" c --cpu:riscv64 --cc:"$CACHE_ROOT/rvv-cc" -d:simdfonyScalable -d:release \
    --path:"$SRC_DIR" --silentMake --nimcache:"$rvv_exe.cache" -o:"$rvv_exe" \
    tests/t6/loops_positive.nim
  "$QEMU_RV" -cpu rv64,v=true,vlen=128,vext_spec=v1.0 "$rvv_exe" >/dev/null
  echo "PASS [qemu-riscv64] RVV 128-bit ok"
  "$QEMU_RV" -cpu rv64,v=true,vlen=256,vext_spec=v1.0 "$rvv_exe" >/dev/null
  echo "PASS [qemu-riscv64] RVV 256-bit ok"
else
  echo "SKIP [scalable] zig/qemu-aarch64/qemu-riscv64 not all available in PATH/env"
fi

echo "=== 7. Audit Check (Zero Watched Words Outside private/trusted/) ==="
"$NIMONY" n --silentMake --path:"$NIMONY_ROOT/src/lib" -d:release \
  --nimcache:"$CACHE_ROOT/audit.cache" -o:"$CACHE_ROOT/audit" tools/audit/audit.nim
bad=0
for f in "$SRC_DIR"/simdfony/loops.nim "$SRC_DIR"/simdfony/private/plugin/*.nim; do
  rm -f "$CACHE_ROOT/audit-in.nif"
  "$NIMONY_ROOT/bin/nifler" p "$f" "$CACHE_ROOT/audit-in.nif"
  out=$("$CACHE_ROOT/audit" "$CACHE_ROOT/audit-in.nif" "$f")
  if [[ -n $out ]]; then
    echo "FAIL [audit]: watched token outside trusted: $out" >&2
    bad=1
  fi
done
[[ $bad -eq 0 ]]
echo "PASS [audit] zero watched words outside private/trusted/"

echo "=== ALL T6a CHECKS PASSED ==="
