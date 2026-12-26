#!/usr/bin/env bash
# V2 CI entry point (§3.0, §9.2 T0, §10.2).
# Runs independent groups across PIN and NEXT with isolated caches under build/v2-ci/.
# Never merges native arm64 with C arm64; never merges PATCH-* with unmodified NEXT.
#
# Usage:
#   tools/ci.sh [--profile PIN|NEXT|both] [--src src] [--strict]
#                  [groups...]
#
# Groups:
#   t0            T0 compiler regression suite on PIN, NEXT, PATCH-arm64, PATCH-amd64
#   v2-gates      Audit, imports, API parity, allocations, examples, T6a plugin, t0, v2-check
#   v2-check      Frontend checks (`check` on PIN, `check --fullCheck` on NEXT) + reject tests
#   v2-release    Native release, GCC release, Clang release, scalar ref, Conroe QEMU
#   v2-sanitize   Clang ASan+UBSan release
#   v2-x86        T4a ELF filter predicates + x86 codegen/ISA checks
#   v2-cross      C arm64 baseline (Zig + qemu-aarch64) + SVE/RVV scalable checks
#   v2-debug      Native debug and GCC debug
#   arm64-native  Native arm64 regressions (and 30 clients when --src src)
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh

PROFILE_MODE="both"
STRICT_FLAG=()
CI_GROUPS=()

while (( $# > 0 )); do
  case "$1" in
    --profile) shift; PROFILE_MODE="$1" ;;
    --profile=*) PROFILE_MODE="${1#*=}" ;;
    --src) shift; SIMDFONY_SRC="$1" ;;
    --src=*) SIMDFONY_SRC="${1#*=}" ;;
    --strict) STRICT_FLAG=(--strict) ;;
    -h|--help)
      sed -n '2,18p' "$0"
      exit 0
      ;;
    *)
      CI_GROUPS+=("$1")
      ;;
  esac
  shift
done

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
    v2-gates)
      SRC_DIR="$SIMDFONY_SRC" tools/audit.sh || rc=$?
      SRC_DIR="$SIMDFONY_SRC" tools/imports.sh || rc=$?
      local p
      for p in "${PROFILES[@]}"; do
        PROFILE="$p" SRC_DIR="$SIMDFONY_SRC" tools/api.sh || rc=$?
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --reject || rc=$?
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --check-only || rc=$?
      done
      SRC_DIR="$SIMDFONY_SRC" tools/allocations.sh || rc=$?
      for ex in examples/textScan.nim examples/textMasks.nim; do
        for b in n c; do
          local ex_tag
          ex_tag=$(basename "$ex" .nim)
          local ex_out="$V2_BUILD_ROOT/examples/${ex_tag}-${b}"
          mkdir -p "$V2_BUILD_ROOT/examples"
          "${NIMONY:-$NIMONY_PIN}" "$b" -d:release "--path:$SIMDFONY_SRC" --silentMake \
            --nimcache:"$ex_out.cache" -o:"$ex_out" -r "$ex" || rc=$?
        done
      done
      V2_T6_CACHE_ROOT="$V2_BUILD_ROOT/t6" bash tests/t6/run_t6_checks.sh || rc=$?
      local -a reg_args=(--src "$SIMDFONY_SRC" "${STRICT_FLAG[@]}")
      if [[ $PROFILE_MODE == both ]]; then
        reg_args+=(--profile all)
      else
        reg_args+=(--profile "$PROFILE_MODE")
      fi
      tools/regressions.sh "${reg_args[@]}" || rc=$?
      ;;
    v2-x86)
      SIMDFONY_PATH="$SIMDFONY_SRC" tools/predicates.sh || rc=$?
      tools/codegen.sh --profile "$PROFILE_MODE" --src "$SIMDFONY_SRC" || rc=$?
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
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite native-release n -d:release || rc=$?
        if [[ -n $QEMU_X86 && -x $QEMU_X86 ]]; then
          RUNNER="$QEMU_X86 -cpu Conroe" tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" \
            --suite native-conroe n -d:release || rc=$?
        fi
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite gcc-release c -d:release "--cc:$GCC" || rc=$?
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite clang-release c -d:release "--cc:$CLANG" || rc=$?
        tools/test.sh --profile "$p" --src "$SIMDFONY_SRC" --suite ref c -d:release -d:simdfonyScalar "--cc:$GCC" || rc=$?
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
        echo "Skipping v2-cross: zig or qemu-aarch64 unavailable" >&2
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
      done
      ;;
    arm64-native)
      local -a extra=(--src "$SIMDFONY_SRC" "${STRICT_FLAG[@]}")
      if [[ $SIMDFONY_SRC == src ]]; then extra+=(--with-arm-clients); fi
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
