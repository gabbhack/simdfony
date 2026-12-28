#!/usr/bin/env bash
# Comprehensive T6a verification suite (PIN e5cbbd77).
# Discovers tools strictly via NIMONY_PIN / NIMONY / PATH / repo-local .tools/.
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/../.."
source tests/t6/common.sh
init_t6 PIN "${V2_T6_CACHE_ROOT:-$V2_BUILD_ROOT/t6}" "$@"
NIMONY="$V2_NIMONY"
ZIG_BIN="$ZIG"

echo "=== 1. Positive, Binding, Differential, and No-Plugin Tests (n & c) ==="
for backend in n c; do
  for client in "${loop_cases[@]}"; do
    test="${client##*/}"
    exe="$CACHE_ROOT/$backend-$test"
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
  "$NIMONY" "$backend" -d:release -d:simdfonyProfilePin --path:"$SRC_DIR" --silentMake --nimcache:"$plain_exe.cache" \
    -o:"$plain_exe" "$CACHE_ROOT/plain_import.nim"
  if find "$plain_exe.cache" -maxdepth 1 -type f -executable | grep -q 'expl'; then
    echo "FAIL: ordinary import built plugin executable!" >&2
    exit 1
  fi
  echo "PASS [$backend] ordinary import did NOT build plugin executable"
done

echo "=== 2. Negative Compile-Time Rejection Tests ==="
tools/test.sh --profile "$V2_PROFILE" --reject

echo "=== 3. Incompatible Flag, PIN Policy Safety, & Native Budget Rejection Tests ==="
check_flag_reject() {
  local mode=$1 name=$2 file=$3 expect=$4
  shift 4
  local log="$CACHE_ROOT/flag-reject-$name.log"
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

echo "=== 5. Plan and tail matrix by backend and target ==="
targets=(n c n-arm64)
host=$(uname -m)
if [[ $host == aarch64 || $host == arm64 ]]; then
  targets=(n-arm64 c-arm64)
elif [[ ! -x $QEMU_ARM ]]; then
  echo "SKIP [arm64 runtime] qemu-aarch64 unavailable, checking compiled plans only"
fi
for target in "${targets[@]}"; do
  backend=${target%%-*}
  for shape in Auto-Scalar Auto-Padded Scalar-Scalar Array-Scalar Fixed-Scalar Fixed-Padded Fixed-Default Fixed-Pin; do
    plan=${shape%-*}
    tail=${shape#*-}
    flags=()
    if [[ $plan != Auto ]]; then flags+=(-d:"simdfonyLoop$plan"); fi
    case "$tail" in
      Default) tail=Scalar ;;
      Pin) flags+=(-d:simdfonyProfilePin); tail=Scalar ;;
      *) flags+=(-d:"simdfony${tail}Tail") ;;
    esac
    if [[ $target == n-arm64 ]]; then flags+=(--cpu:arm64); fi
    exe="$CACHE_ROOT/matrix-$target-$shape"
    "$NIMONY" "$backend" -d:release --path:"$SRC_DIR" --silentMake \
      --nimcache:"$exe.cache" "${flags[@]}" -o:"$exe" tests/t6/loops_plans.nim
    if [[ $target == n-arm64 && $host != aarch64 && $host != arm64 ]]; then
      if [[ -x $QEMU_ARM ]]; then "$QEMU_ARM" "$exe" >/dev/null; fi
    else
      "$exe" >/dev/null
    fi
    tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6/loops_plans.nim' "$exe.cache"/*.s.nif)
    "$CHECKT6" matrix "$tree" "$target" "$plan" "$tail"
    echo "PASS [matrix] $target $shape"
  done
done

echo "=== 5b. PIN Plan Classification Check (PIN e5cbbd77) ==="
for target in "${targets[@]}"; do
  new_tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6/loops_plans.nim' "$CACHE_ROOT/matrix-$target-Auto-Scalar.cache"/*.s.nif)
  "$CHECKT6" pin-parity "$new_tree" "$target"
  echo "PASS [pin-plans] $target (7/7 expressions match PIN baseline)"
done

# Check portable C even when the RVV cross-compiler or emulator is unavailable.
portable="$CACHE_ROOT/c-riscv64.cache"
"$NIMONY" check --cpu:riscv64 -d:release --path:"$SRC_DIR" --silentMake \
  --nimcache:"$portable" tests/t6/loops_plans.nim
tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6/loops_plans.nim' "$portable"/*.s.nif)
"$CHECKT6" pin-parity "$tree" c-riscv64
echo "PASS [pin-plans] c-riscv64 (7/7 indexed without RVV)"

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

echo "=== 7. Trusted boundary audit ==="
NIMONY="$NIMONY" tools/audit.sh
echo "PASS [audit] trusted boundary"

echo "=== ALL T6a CHECKS PASSED ==="
