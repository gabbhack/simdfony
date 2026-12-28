#!/usr/bin/env bash
# T0 compiler regression & profile verification runner (§3, §9.2 T0, §10.2, §11.2).
#
# Reports separately without masking failures:
#   - Profile capabilities (strict SHA check, V3 flag syntax, --fullCheck, no simdfonyArkhamSse2 on NEXT)
#   - Native ARM64 (arm32literal, arm32openarray, arm32splat, diagnostic control, optional per-client sweep)
#   - C ARM64 (completely separate from native ARM64)
#   - Native amd64 mul3 (mul3_plain, mul3_simdloop: baseline, V3, verified-nextpol, scalar, C control)
#   - 8 combinations of bench/tails.nim (--with-tails)
#   - PATCH-arm64 and PATCH-amd64 separately from unmodified NEXT
#
# Usage:
#   tools/regressions.sh [--profile PIN|NEXT|PATCH-arm64|PATCH-amd64|all]
#                        [--src src] [--with-arm-clients] [--with-tails]
#                        [--strict]
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/.."
source tools/env.sh
source tools/cases.sh

PROFILES=()
CLI_SRC="$SIMDFONY_SRC"
WITH_ARM_CLIENTS=0
WITH_TAILS=0
STRICT=0

while (( $# > 0 )); do
  case "$1" in
    --profile)
      shift
      [[ $# -gt 0 ]] || { echo "Expected value after --profile" >&2; exit 2; }
      if [[ $1 == all ]]; then
        PROFILES=(PIN NEXT PATCH-arm64 PATCH-amd64)
      else
        PROFILES+=("$1")
      fi
      ;;
    --profile=*)
      val="${1#*=}"
      if [[ $val == all ]]; then
        PROFILES=(PIN NEXT PATCH-arm64 PATCH-amd64)
      else
        PROFILES+=("$val")
      fi
      ;;
    --src)
      shift
      [[ $# -gt 0 ]] || { echo "Expected value after --src" >&2; exit 2; }
      CLI_SRC="$1"
      ;;
    --src=*)
      CLI_SRC="${1#*=}"
      ;;
    --with-arm-clients) WITH_ARM_CLIENTS=1 ;;
    --with-tails) WITH_TAILS=1 ;;
    --strict) STRICT=1 ;;
    -h|--help)
      sed -n '2,18p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

v2_set_src "$ORIG_PWD" "$CLI_SRC"

if (( ${#PROFILES[@]} == 0 )); then
  PROFILES=(PIN NEXT PATCH-arm64 PATCH-amd64)
fi

v2_discover_tools
v2_prepare_cc_wrappers

TOTAL_PASS=0
TOTAL_KNOWN_FAIL=0
TOTAL_UNEXPECTED_PASS=0
TOTAL_UNEXPECTED_FAIL=0
TOTAL_SKIP=0
SUMMARY_ROWS=()

record() {
  local profile=$1 section=$2 name=$3 status=$4 detail=$5
  SUMMARY_ROWS+=("$(printf '%-11s | %-15s | %-28s | %-15s | %s' "$profile" "$section" "$name" "$status" "$detail")")
  printf '[%s] %-15s %-28s %-15s %s\n' "$profile" "$section" "$name" "$status" "$detail"
  case "$status" in
    PASS) TOTAL_PASS=$((TOTAL_PASS + 1)) ;;
    KNOWN-FAIL) TOTAL_KNOWN_FAIL=$((TOTAL_KNOWN_FAIL + 1)) ;;
    UNEXPECTED-PASS) TOTAL_UNEXPECTED_PASS=$((TOTAL_UNEXPECTED_PASS + 1)) ;;
    UNEXPECTED-FAIL) TOTAL_UNEXPECTED_FAIL=$((TOTAL_UNEXPECTED_FAIL + 1)) ;;
    SKIP) TOTAL_SKIP=$((TOTAL_SKIP + 1)) ;;
  esac
}

# Classify outcome against whether a documented blocker is expected for this exact case.
# expected_outcome: "pass" or "known-fail:<required-diagnostic-substring>"
classify_and_record() {
  local profile=$1 section=$2 name=$3 rc=$4 expected=$5 log_file=$6 note=$7
  local matched_diag=0 diag_line=""
  if [[ -f $log_file ]]; then
    diag_line="$(grep -m1 -E 'Error|Assertion Failure|mismatch|unknown CPU|Operation' "$log_file" 2>/dev/null || tail -n 1 "$log_file" 2>/dev/null || true)"
  fi

  if [[ $expected == pass ]]; then
    if (( rc == 0 )); then
      record "$profile" "$section" "$name" "PASS" "$note"
    else
      record "$profile" "$section" "$name" "UNEXPECTED-FAIL" "rc=$rc ${diag_line:+(diag: $diag_line)}"
    fi
  else
    local want_diag="${expected#known-fail:}"
    if (( rc == 0 )); then
      record "$profile" "$section" "$name" "UNEXPECTED-PASS" "known blocker passed! re-verify upstream ($note)"
    else
      if [[ -n $want_diag && -f $log_file ]] && grep -Fq "$want_diag" "$log_file"; then
        matched_diag=1
      fi
      if (( matched_diag )); then
        record "$profile" "$section" "$name" "KNOWN-FAIL" "documented blocker: ${diag_line:-rc=$rc}"
      else
        record "$profile" "$section" "$name" "UNEXPECTED-FAIL" "failed with unexpected diagnostic (want '$want_diag'): ${diag_line:-rc=$rc}"
      fi
    fi
  fi
}

# Build and run a single client under isolated cache.
# Usage: run_case <section> <name> <backend> <target> <cc> <flags_tag> <src_file> <runner> <expected> [extra nimony args...]
run_case() {
  local section=$1 name=$2 backend=$3 target=$4 cc=$5 flags_tag=$6 src_file=$7 runner=$8 expected=$9
  shift 9
  v2_artifact_paths "$backend" "$target" "$cc" "$flags_tag" "$name"
  rm -rf "$V2_CACHE" "$V2_EXE" "$V2_LOG"

  local -a cmd=("$V2_NIMONY" "$backend" "${V2_PROFILE_DEFINES[@]}" --silentMake "--path:$SIMDFONY_SRC" "--nimcache:$V2_CACHE" "-o:$V2_EXE")
  if [[ $backend == c && $cc != native ]]; then
    cmd+=("--cc:$cc")
  fi
  cmd+=("$@" "$src_file")

  local rc=0
  "${cmd[@]}" >"$V2_LOG" 2>&1 || rc=$?
  if (( rc != 0 )); then
    classify_and_record "$V2_PROFILE" "$section" "$name" "$rc" "$expected" "$V2_LOG" "compile"
    return 0
  fi

  if [[ $runner == build-only ]]; then
    classify_and_record "$V2_PROFILE" "$section" "$name" 0 "$expected" "$V2_LOG" "compiled (host lacks execution support)"
    return 0
  fi

  if [[ -n $runner ]]; then
    $runner "$V2_EXE" >>"$V2_LOG" 2>&1 || rc=$?
  else
    "$V2_EXE" >>"$V2_LOG" 2>&1 || rc=$?
  fi
  local out_tail
  out_tail="$(tail -n 1 "$V2_LOG" 2>/dev/null || true)"
  classify_and_record "$V2_PROFILE" "$section" "$name" "$rc" "$expected" "$V2_LOG" "${out_tail:-ok}"
}

check_profile_flags() {
  local section="profile-flags"

  # 1. Verify V3 flag syntax for this profile on a standalone client.
  local v3_runner=""
  if ! v2_host_supports_v3; then v3_runner="build-only"; fi
  run_case "$section" "v3-flag-syntax" c amd64-v3 "$GCC" "release-v3" \
    tests/t0/arm32literal.nim "$v3_runner" pass -d:release "${V2_V3_FLAGS[@]}"

  # 2. On NEXT/PATCH-*, confirm legacy `--cpu:x86v3` is rejected (proving NEXT driver semantics).
  if [[ $V2_PROFILE != PIN ]]; then
    v2_artifact_paths c amd64-legacyv3 "$GCC" "reject-old-v3" "old-v3-flag"
    rm -rf "$V2_CACHE" "$V2_EXE" "$V2_LOG"
    if "$V2_NIMONY" c --silentMake --cpu:x86v3 "--nimcache:$V2_CACHE" "-o:$V2_EXE" \
        tests/t0/arm32literal.nim >"$V2_LOG" 2>&1; then
      record "$V2_PROFILE" "$section" "reject-old-cpu-x86v3" "UNEXPECTED-FAIL" "legacy --cpu:x86v3 unexpectedly accepted"
    elif grep -Fq "unknown CPU: x86v3" "$V2_LOG"; then
      record "$V2_PROFILE" "$section" "reject-old-cpu-x86v3" "PASS" "rejected with 'unknown CPU: x86v3'"
    else
      record "$V2_PROFILE" "$section" "reject-old-cpu-x86v3" "UNEXPECTED-FAIL" "unexpected error: $(tail -n 1 "$V2_LOG")"
    fi
  fi

  # 3. Verify `check` (PIN) vs `check --fullCheck` (NEXT/PATCH).
  v2_artifact_paths check host native "frontend-check" "arm32literal"
  rm -rf "$V2_CACHE" "$V2_LOG"
  local rc=0
  v2_run_check "$V2_CACHE" tests/t0/arm32literal.nim >"$V2_LOG" 2>&1 || rc=$?
  if (( V2_HAS_FULLCHECK )); then
    classify_and_record "$V2_PROFILE" "$section" "check-fullCheck" "$rc" pass "$V2_LOG" "check --fullCheck ok"
  else
    classify_and_record "$V2_PROFILE" "$section" "check-plain" "$rc" pass "$V2_LOG" "check (no --fullCheck on PIN) ok"
  fi

  # 4. Verify negative diagnostic checks:
  #    - On NEXT/PATCH-*, confirm --fullCheck rejects ambiguous_empty AND late-pass move_only_copy (=dup).
  #    - On ALL profiles (PIN and NEXT), confirm real n and c builds reject move_only_copy (=dup).
  if (( V2_HAS_FULLCHECK )) && [[ -f tests/reject/ambiguous_empty.nim ]]; then
    v2_artifact_paths check host native "fullcheck-neg" "ambiguous_empty"
    rm -rf "$V2_CACHE" "$V2_LOG"
    if v2_run_check "$V2_CACHE" tests/reject/ambiguous_empty.nim >"$V2_LOG" 2>&1 ||
        grep -Eq 'Usage:|unknown option' "$V2_LOG"; then
      record "$V2_PROFILE" "$section" "fullCheck-reject" "UNEXPECTED-FAIL" "--fullCheck failed to reject ambiguous_empty"
    elif grep -Fq "ambiguous call" "$V2_LOG"; then
      record "$V2_PROFILE" "$section" "fullCheck-reject" "PASS" "--fullCheck rejected ambiguous call"
    else
      record "$V2_PROFILE" "$section" "fullCheck-reject" "UNEXPECTED-FAIL" "unexpected diagnostic: $(tail -n 1 "$V2_LOG")"
    fi
  fi

  if [[ -f tests/reject/move_only_copy.nim ]]; then
    if (( V2_HAS_FULLCHECK )); then
      v2_artifact_paths check host native "fullcheck-neg-dup" "move_only_copy"
      rm -rf "$V2_CACHE" "$V2_LOG"
      if v2_run_check "$V2_CACHE" tests/reject/move_only_copy.nim >"$V2_LOG" 2>&1 ||
          grep -Eq 'Usage:|unknown option' "$V2_LOG"; then
        record "$V2_PROFILE" "$section" "fullCheck-reject-dup" "UNEXPECTED-FAIL" "--fullCheck failed to reject =dup"
      elif grep -Fq "'=dup' is not available" "$V2_LOG"; then
        record "$V2_PROFILE" "$section" "fullCheck-reject-dup" "PASS" "--fullCheck rejected '=dup' is not available"
      else
        record "$V2_PROFILE" "$section" "fullCheck-reject-dup" "UNEXPECTED-FAIL" "unexpected diagnostic: $(tail -n 1 "$V2_LOG")"
      fi
    fi

    local b
    for b in n c; do
      local cc_label="native"
      local -a extra=()
      if [[ $b == c ]]; then
        cc_label="$(basename "$GCC")"
        extra+=("--cc:$GCC")
      fi
      v2_artifact_paths "$b" amd64 "$cc_label" "build-neg-dup" "move_only_copy"
      rm -rf "$V2_CACHE" "$V2_EXE" "$V2_LOG"
      if "$V2_NIMONY" "$b" "${V2_PROFILE_DEFINES[@]}" "${extra[@]}" --silentMake \
          "--path:$SIMDFONY_SRC" "--nimcache:$V2_CACHE" "-o:$V2_EXE" \
          tests/reject/move_only_copy.nim >"$V2_LOG" 2>&1; then
        record "$V2_PROFILE" "$section" "build-reject-dup-$b" "UNEXPECTED-FAIL" "$b build failed to reject =dup"
      elif grep -Fq "'=dup' is not available" "$V2_LOG"; then
        record "$V2_PROFILE" "$section" "build-reject-dup-$b" "PASS" "$b build rejected '=dup' is not available"
      else
        record "$V2_PROFILE" "$section" "build-reject-dup-$b" "UNEXPECTED-FAIL" "unexpected diagnostic: $(tail -n 1 "$V2_LOG")"
      fi
    done
  fi

  # 5. Confirm NEXT never requires simdfonyArkhamSse2.
  if [[ $V2_PROFILE != PIN ]]; then
    if [[ " ${NIMONY_EXTRA_FLAGS:-} " == *"simdfonyArkhamSse2"* ]]; then
      record "$V2_PROFILE" "$section" "no-arkham-sse2" "UNEXPECTED-FAIL" "simdfonyArkhamSse2 must not be set on NEXT"
    else
      record "$V2_PROFILE" "$section" "no-arkham-sse2" "PASS" "not required or passed on $V2_PROFILE"
    fi
  fi
}

# Expected outcome on native ARM64 (`n --cpu:arm64 -d:release`) for canonical V2
# test cases in tools/cases.sh.
# ALL canonical V2 test cases are expected to PASS on native ARM64 across every
# profile (PIN, NEXT, PATCH-arm64, PATCH-amd64). Never add generic `[Assertion Failure]`
# catch-alls here: known compiler bugs are tracked strictly via the minimal T0 repro
# clients (arm32literal, arm32openarray, arm32splat, mul3_plain, mul3_simdloop, tails)
# with exact compiler-bug diagnostics.
expected_arm64_client_outcome() {
  local _profile=$1 _client=$2
  printf 'pass\n'
}

check_native_arm64() {
  local section="native-arm64"
  if [[ -z $QEMU_ARM || ! -x $QEMU_ARM ]]; then
    local status=SKIP
    if (( WITH_ARM_CLIENTS || STRICT )); then status=UNEXPECTED-FAIL; fi
    record "$V2_PROFILE" "$section" "qemu-aarch64" "$status" "qemu-aarch64 not found"
    return 0
  fi

  local lit_expect="pass" open_expect="pass" splat_expect="pass"
  case "$V2_PROFILE" in
    PIN)
      lit_expect="pass"
      open_expect="known-fail:arm32openarray mismatch case=fill325 lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      splat_expect="pass"
      ;;
    NEXT)
      lit_expect="known-fail:arm32literal mismatch lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      open_expect="known-fail:arm32openarray mismatch case=fill325 lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      splat_expect="known-fail:arm32splat mismatch lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      ;;
    PATCH-arm64)
      lit_expect="pass"
      open_expect="pass"
      splat_expect="pass"
      ;;
    PATCH-amd64)
      # PATCH-amd64 only patches x64 cmp; arm64 vdup remains blocked (§3.0).
      lit_expect="known-fail:arm32literal mismatch lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      open_expect="known-fail:arm32openarray mismatch case=fill325 lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      splat_expect="known-fail:arm32splat mismatch lane=0 got=0.0 gotBits=0 wantBits=1078984704"
      ;;
  esac

  unset SHOGGOTH_NO_VECTORIZE || true
  run_case "$section" "arm32literal" n arm64 native "release" \
    tests/t0/arm32literal.nim "$QEMU_ARM" "$lit_expect" -d:release --cpu:arm64

  run_case "$section" "arm32openarray" n arm64 native "release" \
    tests/t0/arm32openarray.nim "$QEMU_ARM" "$open_expect" -d:release --cpu:arm64

  # Library splat regression client (works with src/simdfony/packs.nim).
  local splat_ready=0
  local -a splat_defs=()
  if v2_src_uses_v2_layout "$SIMDFONY_SRC"; then
    if [[ -f "$SIMDFONY_SRC/simdfony/packs.nim" ]]; then
      splat_ready=1
      splat_defs=(-d:simdfonyV2)
    fi
  elif [[ -f "$SIMDFONY_SRC/simdfony.nim" ]]; then
    splat_ready=1
  fi
  if (( splat_ready )); then
    run_case "$section" "arm32splat" n arm64 native "release" \
      tests/t0/arm32splat.nim "$QEMU_ARM" "$splat_expect" -d:release --cpu:arm64 "${splat_defs[@]}"
  else
    record "$V2_PROFILE" "$section" "arm32splat" "SKIP" "$SIMDFONY_SRC/simdfony/packs.nim not present yet"
  fi

  # Diagnostic control: SHOGGOTH_NO_VECTORIZE=1 in an isolated cache.
  # Reported separately; never masks primary native-arm64 failures (§3.1, §11.2).
  SHOGGOTH_NO_VECTORIZE=1 run_case "arm64-diag" "arm32literal-novec" n arm64 native "release-novec" \
    tests/t0/arm32literal.nim "$QEMU_ARM" pass -d:release --cpu:arm64
  SHOGGOTH_NO_VECTORIZE=1 run_case "arm64-diag" "arm32openarray-novec" n arm64 native "release-novec" \
    tests/t0/arm32openarray.nim "$QEMU_ARM" pass -d:release --cpu:arm64
  unset SHOGGOTH_NO_VECTORIZE || true

  # Optional per-client native ARM64 sweep (§3.1, §11.2) without stopping on first failure.
  # Every client is classified individually by exact client name AND expected diagnostic.
  if (( WITH_ARM_CLIENTS )); then
    if ! v2_src_uses_v2_layout "$SIMDFONY_SRC"; then
      record "$V2_PROFILE" "$section" "arm64-clients" "SKIP" "clients sweep requires V2 layout (current: $SIMDFONY_SRC)"
    else
      local t expect
      for t in "${test_cases[@]}"; do
        expect="$(expected_arm64_client_outcome "$V2_PROFILE" "$t")"
        run_case "arm64-clients" "client-$t" n arm64 native "release-clients" \
          "tests/$t.nim" "env SIMDFONY_TEST_RUNNER=$QEMU_ARM $QEMU_ARM" "$expect" -d:release --cpu:arm64
      done
    fi
  fi
}

check_c_arm64() {
  local section="c-arm64"
  if [[ -z $ZIG || ! -x $ZIG || -z $QEMU_ARM || ! -x $QEMU_ARM ]]; then
    record "$V2_PROFILE" "$section" "toolchain" "SKIP" "zig or qemu-aarch64 not found"
    return 0
  fi

  run_case "$section" "arm32literal" c arm64 "$V2_ARM64_CC" "release" \
    tests/t0/arm32literal.nim "$QEMU_ARM" pass -d:release --cpu:arm64

  run_case "$section" "arm32openarray" c arm64 "$V2_ARM64_CC" "release" \
    tests/t0/arm32openarray.nim "$QEMU_ARM" pass -d:release --cpu:arm64

  run_case "$section" "mul3_plain" c arm64 "$V2_ARM64_CC" "release" \
    tests/t0/mul3_plain.nim "$QEMU_ARM" pass -d:release --cpu:arm64

  local splat_ready=0
  local -a splat_defs=()
  if v2_src_uses_v2_layout "$SIMDFONY_SRC"; then
    if [[ -f "$SIMDFONY_SRC/simdfony/packs.nim" ]]; then
      splat_ready=1; splat_defs=(-d:simdfonyV2)
    fi
  elif [[ -f "$SIMDFONY_SRC/simdfony.nim" ]]; then
    splat_ready=1
  fi
  if (( splat_ready )); then
    run_case "$section" "arm32splat" c arm64 "$V2_ARM64_CC" "release" \
      tests/t0/arm32splat.nim "$QEMU_ARM" pass -d:release --cpu:arm64 "${splat_defs[@]}"
  else
    record "$V2_PROFILE" "$section" "arm32splat" "SKIP" "$SIMDFONY_SRC/simdfony/packs.nim not present yet"
  fi
}

check_mul3_amd64() {
  local section="mul3-amd64"
  local mul3_expect="pass"
  case "$V2_PROFILE" in
    PIN|PATCH-amd64) mul3_expect="pass" ;;
    NEXT|PATCH-arm64) mul3_expect="known-fail:Operation 'cmp' requires compatible types" ;;
  esac

  local v3_runner=""
  if ! v2_host_supports_v3; then v3_runner="build-only"; fi

  # 1. Standalone mul3_plain: native baseline, native V3, and C baseline control.
  unset SHOGGOTH_NO_VECTORIZE || true
  run_case "$section" "mul3_plain-n-base" n amd64 native "release" \
    tests/t0/mul3_plain.nim "" "$mul3_expect" -d:release

  run_case "$section" "mul3_plain-n-v3" n amd64-v3 native "release-v3" \
    tests/t0/mul3_plain.nim "$v3_runner" "$mul3_expect" -d:release "${V2_V3_FLAGS[@]}"

  run_case "$section" "mul3_plain-c-base" c amd64 "$GCC" "release" \
    tests/t0/mul3_plain.nim "" pass -d:release

  # Diagnostic control for mul3_plain on native amd64.
  SHOGGOTH_NO_VECTORIZE=1 run_case "mul3-diag" "mul3_plain-n-novec" n amd64 native "release-novec" \
    tests/t0/mul3_plain.nim "" pass -d:release
  unset SHOGGOTH_NO_VECTORIZE || true

  # 2. Library mul3_simdloop: auto baseline, auto V3, verified-nextpol, scalar, C control.
  local loop_ready=0
  local -a loop_defs=()
  if v2_src_uses_v2_layout "$SIMDFONY_SRC"; then
    if [[ -f "$SIMDFONY_SRC/simdfony/loops.nim" ]]; then
      loop_ready=1; loop_defs=(-d:simdfonyV2)
    fi
  elif [[ -f "$SIMDFONY_SRC/simdfony/multiversion.nim" ]]; then
    loop_ready=1
  fi

  if (( loop_ready )); then
    run_case "$section" "mul3_simdloop-n-auto" n amd64 native "release-auto" \
      tests/t0/mul3_simdloop.nim "" "$mul3_expect" -d:release "${loop_defs[@]}"

    run_case "$section" "mul3_simdloop-n-v3" n amd64-v3 native "release-v3-auto" \
      tests/t0/mul3_simdloop.nim "$v3_runner" "$mul3_expect" -d:release "${V2_V3_FLAGS[@]}" "${loop_defs[@]}"

    if v2_src_uses_v2_layout "$SIMDFONY_SRC"; then
      # Keep the stock policy exercised even when the NEXT release suite opts into T6b.
      if [[ $V2_PROFILE == NEXT ]]; then
        local client expected
        for client in "${loop_cases[@]}"; do
          expected=pass
          case "$client" in
            t6/loops_positive|t6/loops_differential)
              expected="known-fail:Operation 'cmp' requires compatible types, got (i 64) and (ptr (f 32))" ;;
          esac
          run_case "$section" "${client##*/}-stock" n amd64 native release \
            "tests/$client.nim" "" "$expected" -d:release
        done
      fi
      # On V2, -d:simdfonyNextAmd64Policy is strictly forbidden on PIN and requires
      # SHA-verified NEXT (-d:simdfonyVerifiedNextProfile, supplied by V2_PROFILE_DEFINES).
      if [[ $V2_PROFILE != PIN ]]; then
        if (( V2_NEXT_VERIFIED )); then
          run_case "$section" "mul3_simdloop-n-nextpol" n amd64 native "release-nextpol" \
            tests/t0/mul3_simdloop.nim "" pass -d:release -d:simdfonyNextAmd64Policy "${loop_defs[@]}"
        else
          record "$V2_PROFILE" "$section" "mul3_simdloop-n-nextpol" "SKIP" "requires SHA-verified NEXT profile"
        fi
      fi
      # Explicit -d:simdfonyLoopFixed and -d:simdfonyLoopScalar MUST pass on BOTH PIN and NEXT (§3.3).
      run_case "$section" "mul3_simdloop-n-fixed" n amd64 native "release-fixed" \
        tests/t0/mul3_simdloop.nim "" pass -d:release -d:simdfonyLoopFixed "${loop_defs[@]}"
      run_case "$section" "mul3_simdloop-n-scalar" n amd64 native "release-scalar" \
        tests/t0/mul3_simdloop.nim "" pass -d:release -d:simdfonyLoopScalar "${loop_defs[@]}"
    elif [[ $SIMDFONY_SRC == src ]]; then
      run_case "$section" "mul3_simdloop-n-fixed" n amd64 native "release-fixed" \
        tests/t0/mul3_simdloop.nim "" pass -d:release -d:simdfonyLoopFixed "${loop_defs[@]}"
      run_case "$section" "mul3_simdloop-n-scalar" n amd64 native "release-scalar" \
        tests/t0/mul3_simdloop.nim "" pass -d:release -d:simdfonyLoopScalar "${loop_defs[@]}"
    fi

    run_case "$section" "mul3_simdloop-c-base" c amd64 "$GCC" "release-auto" \
      tests/t0/mul3_simdloop.nim "" pass -d:release "${loop_defs[@]}"
  else
    record "$V2_PROFILE" "$section" "mul3_simdloop" "SKIP" "$SIMDFONY_SRC/simdfony/loops.nim not present yet"
  fi
}

check_tails_matrix() {
  local section="tails-8x"
  if (( ! WITH_TAILS )); then
    return 0
  fi
  if ! v2_src_uses_v2_layout "$SIMDFONY_SRC" || [[ ! -f bench/tails.nim ]]; then
    record "$V2_PROFILE" "$section" "bench-tails" "SKIP" "bench/tails.nim requires V2 layout (current: $SIMDFONY_SRC)"
    return 0
  fi

  local tails_expect="pass"
  case "$V2_PROFILE" in
    PIN|PATCH-amd64) tails_expect="pass" ;;
    NEXT|PATCH-arm64) tails_expect="known-fail:Operation 'cmp' requires compatible types" ;;
  esac

  unset SHOGGOTH_NO_VECTORIZE || true
  local plan tail
  for plan in auto array fixed scalar; do
    for tail in padded scalar; do
      local -a extra=(-d:release -d:profileSmoke "-d:simdfony${tail^}Tail")
      if [[ $plan != auto ]]; then
        extra+=("-d:simdfonyLoop${plan^}")
      fi
      run_case "$section" "tails-n-$plan-$tail" n amd64 native "release-$plan-$tail" \
        bench/tails.nim "" "$tails_expect" "${extra[@]}"
    done
  done
}

for profile in "${PROFILES[@]}"; do
  load_rc=0
  v2_load_profile "$profile" || load_rc=$?
  if (( load_rc != 0 )); then
    record "$profile" "toolchain" "sha-verify" "UNEXPECTED-FAIL" "strict SHA verification failed (rc=$load_rc)"
    continue
  fi
  v2_print_profile_header

  if (( ! V2_PROFILE_AVAILABLE )); then
    case "$profile" in
      PATCH-arm64)
        record "$profile" "toolchain" "patched-binary" "SKIP" "unset; build c50870a1 + tests/t0/nimony-arm64-vdup.patch and set NIMONY_PATCH_ARM64"
        ;;
      PATCH-amd64)
        record "$profile" "toolchain" "patched-binary" "SKIP" "unset; build c50870a1 + tests/t0/nimony-x64-cmp.patch and set NIMONY_PATCH_AMD64"
        ;;
      NEXT)
        record "$profile" "toolchain" "next-binary" "UNEXPECTED-FAIL" "NEXT nimony ($V2_NEXT_SHA) not found; run tools/bootstrap.sh --profile NEXT or set NIMONY_NEXT"
        ;;
      PIN)
        record "$profile" "toolchain" "pin-binary" "UNEXPECTED-FAIL" "PIN nimony ($V2_PIN_SHA) not found; run tools/bootstrap.sh --profile PIN or set NIMONY_PIN"
        ;;
    esac
    continue
  fi

  check_profile_flags
  check_native_arm64
  check_c_arm64
  check_mul3_amd64
  check_tails_matrix
done

echo ""
echo "======================== T0 REGRESSION SUMMARY ========================="
printf '%-11s | %-15s | %-28s | %-15s | %s\n' "PROFILE" "SECTION" "CASE" "STATUS" "DETAIL"
printf '%s\n' "------------------------------------------------------------------------------------------------------------"
for row in "${SUMMARY_ROWS[@]}"; do
  printf '%s\n' "$row"
done
echo "------------------------------------------------------------------------------------------------------------"
echo "Totals: PASS=$TOTAL_PASS KNOWN-FAIL=$TOTAL_KNOWN_FAIL UNEXPECTED-PASS=$TOTAL_UNEXPECTED_PASS UNEXPECTED-FAIL=$TOTAL_UNEXPECTED_FAIL SKIP=$TOTAL_SKIP"

if (( TOTAL_UNEXPECTED_FAIL > 0 )); then
  echo "RESULT: FAILED ($TOTAL_UNEXPECTED_FAIL unexpected failures)" >&2
  exit 1
fi
if (( STRICT && TOTAL_KNOWN_FAIL > 0 )); then
  echo "RESULT: STRICT FAILED ($TOTAL_KNOWN_FAIL documented compiler blockers still active)" >&2
  exit 1
fi
if (( TOTAL_UNEXPECTED_PASS > 0 )); then
  echo "NOTICE: $TOTAL_UNEXPECTED_PASS known blocker(s) passed — verify upstream fix before changing nimony.rev (§3.0)"
fi
echo "RESULT: OK (0 unexpected failures; strict=$STRICT)"
