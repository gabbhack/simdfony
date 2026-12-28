#!/usr/bin/env bash
# V2 CI entry point (§3.0, §9.2 T0, §10.2).
# Runs independent groups across PIN and NEXT with strict SHA verification and
# isolated caches under build/v2-ci/.
# Never merges native arm64 with C arm64; never merges PATCH-* with unmodified NEXT.
#
# Usage:
#   tools/ci.sh [--profile PIN|NEXT|both] [--src src] [--strict] [groups...]
#
# Groups:
#   t0            T0 compiler regression suite on PIN, NEXT, PATCH-arm64, PATCH-amd64
#   v2-gates      Audit, imports, API, allocations, examples, bench smoke, T6, T0, v2-check
#   next-gates    v2-gates for NEXT (including --fullCheck and T6b)
#   next-release  NEXT release suite (n, Conroe, GCC, Clang, scalar ref) + v2-x86 (predicates + codegen)
#   v2-check      Frontend checks (`check` on PIN, `check --fullCheck` on NEXT) + reject tests
#   v2-release    Native release, GCC release, Clang release, scalar ref, Conroe QEMU
#   v2-sanitize   Clang ASan+UBSan release
#   v2-x86        T4a ELF filter predicates + x86 codegen/ISA checks
#   v2-cross      C arm64 baseline (Zig + qemu-aarch64) + SVE/RVV scalable checks
#   v2-debug      Native and GCC debug + --opt:none
#   arm64-native  Native arm64 regressions (and per-client sweep when --src src)
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/.."
source tools/env.sh

PROFILE_MODE="both"
STRICT_FLAG=()
CI_GROUPS=()
CLI_SRC="$SIMDFONY_SRC"

while (( $# > 0 )); do
  case "$1" in
    --profile) shift; PROFILE_MODE="$1" ;;
    --profile=*) PROFILE_MODE="${1#*=}" ;;
    --src) shift; CLI_SRC="${1:?--src requires a directory}" ;;
    --src=*) CLI_SRC="${1#*=}" ;;
    --strict) STRICT_FLAG=(--strict) ;;
    -h|--help)
      sed -n '2,22p' "$0"
      exit 0
      ;;
    *)
      CI_GROUPS+=("$1")
      ;;
  esac
  shift
done

v2_set_src "$ORIG_PWD" "$CLI_SRC"

if (( ${#CI_GROUPS[@]} == 0 )); then
  CI_GROUPS=(t0 v2-check v2-release v2-sanitize v2-cross)
fi

case "$PROFILE_MODE" in
  PIN) PROFILES=(PIN) ;;
  NEXT) PROFILES=(NEXT) ;;
  both) PROFILES=(PIN NEXT) ;;
  *) echo "Unknown --profile value: $PROFILE_MODE (expected PIN, NEXT, both)" >&2; exit 2 ;;
esac

v2_discover_tools
v2_prepare_cc_wrappers

FAILED_GROUPS=()

# Helper: load profile and export isolated NIMONY/XDG_CACHE_HOME/ZIG for subscripts.
ci_profile_env() {
  local p=$1
  v2_load_profile "$p" || return $?
  if (( ! V2_PROFILE_AVAILABLE )); then
    echo "ERROR: Profile $p Nimony binary not available" >&2
    return 1
  fi
  CI_NIMONY="$V2_NIMONY"
  CI_XDG="$V2_BUILD_ROOT/xdg/${V2_PROFILE}-${V2_EXPECTED_SHA:0:8}-${V2_PATCH_ID}-${V2_BIN_HASH}-vec"
  mkdir -p "$CI_XDG" "$V2_BUILD_ROOT/zig-cache"
}

run_v2_release_for() {
  local p=$1 rc=0
  local -a native_flags=()
  if [[ $p == NEXT ]]; then native_flags=(-d:simdfonyNextAmd64Policy); fi
  tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite native-release n -d:release "${native_flags[@]}" || rc=$?
  tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite native-noassert n -d:release "${native_flags[@]}" -d:noAssertions || rc=$?
  if [[ -n $QEMU_X86 && -x $QEMU_X86 ]]; then
    RUNNER="$QEMU_X86 -cpu Conroe" tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" \
      --suite native-conroe n -d:release "${native_flags[@]}" || rc=$?
  fi
  tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite gcc-release c -d:release "--cc:$GCC" || rc=$?
  tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite gcc-noassert c -d:release -d:noAssertions "--cc:$GCC" || rc=$?
  tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite clang-release c -d:release "--cc:$CLANG" || rc=$?
  tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite ref c -d:release -d:simdfonyScalar "--cc:$GCC" || rc=$?
  return "$rc"
}

run_v2_x86_for() {
  local p=$1 rc=0
  ci_profile_env "$p" || return $?
  PROFILE="$p" NIMONY="$CI_NIMONY" ZIG="${ZIG:-zig}" QEMU="${QEMU_X86:-qemu-x86_64}" \
    XDG_CACHE_HOME="$CI_XDG" ZIG_GLOBAL_CACHE_DIR="$V2_BUILD_ROOT/zig-cache" \
    tools/predicates.sh || rc=$?
  tools/codegen.sh --profile "$p" --src "$SIMDFONY_SRC" || rc=$?
  return "$rc"
}

run_v2_gates_for() (
  local p=$1 rc=0 ex b tag
  ci_profile_env "$p" || return $?
  export PROFILE="$p" NIMONY="$CI_NIMONY" XDG_CACHE_HOME="$CI_XDG"
  export ZIG QEMU_ARM QEMU_RV ZIG_GLOBAL_CACHE_DIR="$V2_BUILD_ROOT/zig-cache"
  bash tests/t6/check_paths.sh "$p" || rc=$?
  tools/audit.sh || rc=$?
  tools/imports.sh || rc=$?
  tools/api.sh || rc=$?
  # Both T6 runners invoke the shared --reject suite.
  tools/test.sh --profile "$p" --check-only || rc=$?
  tools/allocations.sh || rc=$?
  for ex in examples/text_scan.nim examples/text_masks.nim; do
    for b in n c; do
      v2_artifact_paths "$b" amd64 native example-release "$(basename "$ex" .nim)"
      rm -rf "$V2_CACHE" "$V2_EXE"
      "$V2_NIMONY" "$b" "${V2_PROFILE_DEFINES[@]}" -d:release "--path:$SIMDFONY_SRC" --silentMake \
        --nimcache:"$V2_CACHE" -o:"$V2_EXE" -r "$ex" || rc=$?
    done
  done
  for tag in byte_scans byte_masks compress_half f32; do
    v2_artifact_paths c amd64 "$GCC" bench-smoke "$tag"
    rm -rf "$V2_CACHE" "$V2_EXE"
    if "$V2_NIMONY" c "${V2_PROFILE_DEFINES[@]}" -d:release "--cc:$GCC" "--path:$SIMDFONY_SRC" \
      --silentMake --nimcache:"$V2_CACHE" -o:"$V2_EXE" "bench/$tag.nim" &&
       "$V2_EXE" --smoke >"$V2_LOG"; then
      echo "[$p] bench/$tag --smoke passed"
    else
      echo "[$p] bench/$tag --smoke failed" >&2
      rc=1
    fi
  done
  if [[ $p == PIN ]]; then
    NIMONY_PIN="$CI_NIMONY" bash tests/t6/run_t6_checks.sh || rc=$?
  else
    NIMONY_NEXT="$CI_NIMONY" bash tests/t6b/run_t6b_checks.sh || rc=$?
  fi
  tools/regressions.sh --profile "$p" --with-tails --with-arm-clients "${STRICT_FLAG[@]}" || rc=$?
  return "$rc"
)

run_group() {
  local group=$1 rc=0
  echo ""
  echo ">>> [CI V2] Running group: $group (src=$SIMDFONY_SRC profiles=${PROFILES[*]})"
  case "$group" in
    t0)
      local -a reg_args=(--src "$SIMDFONY_SRC" "${STRICT_FLAG[@]}")
      if [[ $PROFILE_MODE == both ]]; then
        reg_args+=(--profile all)
      else
        reg_args+=(--profile "$PROFILE_MODE")
      fi
      tools/regressions.sh "${reg_args[@]}" || rc=$?
      ;;
    v2-gates|next-gates)
      local p
      local -a gate_profiles=("${PROFILES[@]}")
      if [[ $group == next-gates ]]; then gate_profiles=(NEXT); fi
      for p in "${gate_profiles[@]}"; do
        run_v2_gates_for "$p" || rc=$?
      done
      ;;
    next-release)
      run_v2_release_for NEXT || rc=$?
      run_v2_x86_for NEXT || rc=$?
      ;;
    v2-x86)
      local p
      for p in "${PROFILES[@]}"; do
        run_v2_x86_for "$p" || rc=$?
      done
      ;;
    v2-check)
      local p
      for p in "${PROFILES[@]}"; do
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --reject || rc=$?
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --check-only || rc=$?
      done
      ;;
    v2-release)
      local p
      for p in "${PROFILES[@]}"; do
        run_v2_release_for "$p" || rc=$?
      done
      ;;
    v2-sanitize)
      local p
      for p in "${PROFILES[@]}"; do
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite sanitize c -d:release "--cc:$V2_ASAN_CC" || rc=$?
      done
      ;;
    v2-cross)
      if [[ -z $ZIG || ! -x $ZIG || -z $QEMU_ARM || ! -x $QEMU_ARM ]]; then
        echo "ERROR: v2-cross requires zig and qemu-aarch64" >&2
        rc=1
      else
        local p
        for p in "${PROFILES[@]}"; do
          RUNNER="$QEMU_ARM" tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" \
            --suite arm64-c-release c -d:release --cpu:arm64 "--cc:$V2_ARM64_CC" || rc=$?
          tools/scalable.sh --profile "$p" --src "$SIMDFONY_SRC" || rc=$?
        done
      fi
      ;;
    v2-debug)
      local p
      for p in "${PROFILES[@]}"; do
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite native-debug n || rc=$?
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite gcc-debug c "--cc:$GCC" || rc=$?
        tools/test.sh --profile "$p" --suite native-opt-none n --opt:none || rc=$?
        tools/test.sh --profile "$p" --suite gcc-opt-none c --opt:none "--cc:$GCC" || rc=$?
      done
      ;;
    arm64-native)
      if [[ ! -x $QEMU_ARM ]]; then
        echo "ERROR: arm64-native requires qemu-aarch64" >&2
        FAILED_GROUPS+=("$group(rc=1)")
        return
      fi
      local -a extra=(--src "$SIMDFONY_SRC" "${STRICT_FLAG[@]}")
      if v2_src_uses_v2_layout "$SIMDFONY_SRC"; then extra+=(--with-arm-clients); fi
      if [[ $PROFILE_MODE == both ]]; then
        extra+=(--profile all)
      else
        extra+=(--profile "$PROFILE_MODE")
      fi
      tools/regressions.sh "${extra[@]}" || rc=$?
      ;;
    *)
      echo "Unknown V2 CI group: $group" >&2
      exit 2
      ;;
  esac

  if (( rc != 0 )); then
    FAILED_GROUPS+=("$group(rc=$rc)")
  fi
}

for g in "${CI_GROUPS[@]}"; do
  run_group "$g"
done

echo ""
if (( ${#FAILED_GROUPS[@]} > 0 )); then
  echo "CI V2 FAILED groups: ${FAILED_GROUPS[*]}" >&2
  exit 1
fi
echo "CI V2 PASSED all requested groups: ${CI_GROUPS[*]}"
