#!/usr/bin/env bash
# V2 test runner with profile separation, strict SHA verification, and isolated
# caches under build/v2-ci/.
#
# Usage:
#   tools/test.sh [--profile PIN|NEXT|PATCH-arm64|PATCH-amd64] [--src src]
#                 [--reject] [--check-only] [--suite <name> <backend> [nimony args...]]
#                 [--cases file1.nim,file2.nim]
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/.."
source tools/env.sh

PROFILE="${V2_PROFILE:-PIN}"
SIMDFONY_SRC="$(v2_normalize_src_arg "${SRC_DIR:-$SIMDFONY_SRC}" "$ORIG_PWD")"
REJECT_ONLY=0
CHECK_ONLY=0
SUITE_NAME=""
CASES_CSV=""
NIMONY_ARGS=()

while (( $# > 0 )); do
  case "$1" in
    --profile) shift; PROFILE="$1" ;;
    --profile=*) PROFILE="${1#*=}" ;;
    --src) shift; SIMDFONY_SRC="$(v2_normalize_src_arg "$1" "$ORIG_PWD")" ;;
    --src=*) SIMDFONY_SRC="$(v2_normalize_src_arg "${1#*=}" "$ORIG_PWD")" ;;
    --reject) REJECT_ONLY=1 ;;
    --check-only) CHECK_ONLY=1 ;;
    --cases) shift; CASES_CSV="$1" ;;
    --cases=*) CASES_CSV="${1#*=}" ;;
    --suite)
      shift
      [[ $# -ge 2 ]] || { echo "Expected --suite <name> <backend> [args...]" >&2; exit 2; }
      SUITE_NAME="$1"; shift
      NIMONY_ARGS=("$@")
      break
      ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

export SRC_DIR="$SIMDFONY_SRC"
export SIMDFONY_SRC="$SIMDFONY_SRC"

v2_load_profile "$PROFILE"
if (( ! V2_PROFILE_AVAILABLE )); then
  echo "Profile $PROFILE binary not available (NIMONY=${V2_NIMONY:-<unset>})" >&2
  exit 1
fi
v2_prepare_cc_wrappers

# Discover V2 test files under tests/ (excluding tests/t0/ and tests/reject/).
discover_v2_cases() {
  V2_CASES=()
  if [[ -n $CASES_CSV ]]; then
    local IFS=,
    read -r -a V2_CASES <<<"$CASES_CSV"
    return 0
  fi
  if [[ -d tests ]]; then
    local f
    while IFS= read -r f; do
      V2_CASES+=("$f")
    done < <(find tests -maxdepth 1 -name '*.nim' ! -name 'reject_*.nim' -type f | LC_ALL=C sort)
  fi
}

# Negative diagnostic checks under tests/reject/*.nim.
# Each reject file declares `# EXPECT: <substring>` in its first 10 lines.
# Optional headers:
#   `# MODE: build`       also requires real compilation failure (default backends: n c)
#                         in addition to `check --fullCheck` on NEXT/PATCH; on PIN,
#                         late-pass rejects are verified via real `n` and `c` builds.
#   `# BACKENDS: n c`     backends to compile under `# MODE: build` (default: `n c`).
run_reject() {
  if [[ ! -d tests/reject ]]; then
    echo "[$V2_PROFILE] reject: no tests/reject directory yet (skipped)"
    return 0
  fi
  local -a files=()
  mapfile -t files < <(find tests/reject -name '*.nim' -type f | LC_ALL=C sort)
  if (( ${#files[@]} == 0 )); then
    echo "[$V2_PROFILE] reject: no tests/reject/*.nim files yet (skipped)"
    return 0
  fi

  local f expect mode backends_raw base failed=0
  for f in "${files[@]}"; do
    expect="$(head -n 10 "$f" | sed -n 's/^#[[:space:]]*EXPECT:[[:space:]]*//p' | head -n 1 || true)"
    mode="$(head -n 10 "$f" | sed -n 's/^#[[:space:]]*MODE:[[:space:]]*//p' | head -n 1 | tr -d '[:space:]' || true)"
    backends_raw="$(head -n 10 "$f" | sed -n 's/^#[[:space:]]*BACKENDS:[[:space:]]*//p' | head -n 1 || true)"
    if [[ -z $expect ]]; then
      echo "Reject test missing '# EXPECT: <diagnostic>' header: $f" >&2
      failed=$((failed + 1))
      continue
    fi
    base="$(basename "$f" .nim)"

    if [[ $mode == build ]]; then
      local case_ok=1
      if (( V2_HAS_FULLCHECK )); then
        v2_artifact_paths check host native "reject-fullcheck" "reject-$base"
        rm -rf "$V2_CACHE" "$V2_LOG"
        if v2_run_check "$V2_CACHE" "$f" >"$V2_LOG" 2>&1 ||
            grep -Eq 'Usage:|unknown option' "$V2_LOG" ||
            ! grep -Fq "$expect" "$V2_LOG"; then
          echo "[$V2_PROFILE] REJECT FAIL (check --fullCheck): $f (expected '$expect')" >&2
          cat "$V2_LOG" >&2
          case_ok=0
        fi
      fi

      local -a backends=(n c)
      if [[ -n $backends_raw ]]; then
        read -r -a backends <<<"$backends_raw"
      fi
      local b cc_arg
      for b in "${backends[@]}"; do
        local cc_label="native"
        local -a extra=()
        if [[ $b == c ]]; then
          cc_label="$(basename "$GCC")"
          extra+=("--cc:$GCC")
        fi
        v2_artifact_paths "$b" amd64 "$cc_label" "reject-build" "reject-$base"
        rm -rf "$V2_CACHE" "$V2_EXE" "$V2_LOG"
        if "$V2_NIMONY" "$b" "${V2_PROFILE_DEFINES[@]}" "${extra[@]}" --silentMake \
            "--path:$SIMDFONY_SRC" "--nimcache:$V2_CACHE" "-o:$V2_EXE" "$f" >"$V2_LOG" 2>&1 ||
            grep -Eq 'Usage:|unknown option' "$V2_LOG" ||
            ! grep -Fq "$expect" "$V2_LOG"; then
          echo "[$V2_PROFILE] REJECT FAIL ($b build): $f (expected '$expect')" >&2
          cat "$V2_LOG" >&2
          case_ok=0
        fi
      done
      if (( case_ok )); then
        echo "[$V2_PROFILE] REJECT OK (build:${backends[*]}): $f"
      else
        failed=$((failed + 1))
      fi
    else
      v2_artifact_paths check host native "reject" "reject-$base"
      rm -rf "$V2_CACHE" "$V2_LOG"
      if v2_run_check "$V2_CACHE" "$f" >"$V2_LOG" 2>&1 ||
          grep -Eq 'Usage:|unknown option' "$V2_LOG" ||
          ! grep -Fq "$expect" "$V2_LOG"; then
        echo "[$V2_PROFILE] REJECT FAIL: $f (expected '$expect')" >&2
        cat "$V2_LOG" >&2
        failed=$((failed + 1))
      else
        echo "[$V2_PROFILE] REJECT OK: $f"
      fi
    fi
  done
  (( failed == 0 ))
}

run_check_only() {
  discover_v2_cases
  if (( ${#V2_CASES[@]} == 0 )); then
    echo "[$V2_PROFILE] check: no tests/*.nim files yet (skipped)"
    return 0
  fi
  local f base failed=0
  for f in "${V2_CASES[@]}"; do
    base="$(basename "$f" .nim)"
    v2_artifact_paths check host native "check-suite" "$base"
    rm -rf "$V2_CACHE" "$V2_LOG"
    if v2_run_check "$V2_CACHE" "$f" >"$V2_LOG" 2>&1 && ! grep -Eq 'Usage:|unknown option' "$V2_LOG"; then
      echo "[$V2_PROFILE] CHECK OK: $f"
    else
      echo "[$V2_PROFILE] CHECK FAIL: $f" >&2
      cat "$V2_LOG" >&2
      failed=$((failed + 1))
    fi
  done
  (( failed == 0 ))
}

run_suite() {
  local name=$1 backend=$2
  shift 2
  discover_v2_cases
  if (( ${#V2_CASES[@]} == 0 )); then
    echo "[$V2_PROFILE] suite $name: no tests/*.nim files yet (skipped)"
    return 0
  fi

  # Extract target & cc labels for cache isolation and validate profile flags.
  local target="amd64" cc="native" arg flags_raw=""
  if [[ $backend == c ]]; then cc="$GCC"; fi
  for arg in "$@"; do
    flags_raw+="$arg "
    case "$arg" in
      --cpu:*) target="${arg#--cpu:}" ;;
      --cpuExtension:*) target+="-${arg#--cpuExtension:}" ;;
      --cc:*) cc="${arg#--cc:}" ;;
      -d:simdfonyArkhamSse2|--define:simdfonyArkhamSse2)
        if [[ $V2_PROFILE != PIN ]]; then
          echo "Error: simdfonyArkhamSse2 is forbidden on profile $V2_PROFILE" >&2
          exit 2
        fi
        ;;
      -d:simdfonyNextAmd64Policy|--define:simdfonyNextAmd64Policy)
        if [[ $V2_PROFILE == PIN ]]; then
          echo "Error: simdfonyNextAmd64Policy is forbidden on profile PIN" >&2
          exit 2
        fi
        if (( ! V2_NEXT_VERIFIED )); then
          echo "Error: simdfonyNextAmd64Policy requires a SHA-verified NEXT profile" >&2
          exit 2
        fi
        ;;
      -d:simdfonyVerifiedNextProfile|--define:simdfonyVerifiedNextProfile)
        if [[ $V2_PROFILE == PIN ]]; then
          echo "Error: simdfonyVerifiedNextProfile is forbidden on profile PIN" >&2
          exit 2
        fi
        ;;
    esac
  done
  local cc_label flags_tag
  cc_label="$(basename "$cc")"
  flags_tag="$(v2_hash_text "$name|${V2_PROFILE_DEFINES[*]:-}|$flags_raw")"

  local f base failed=0
  for f in "${V2_CASES[@]}"; do
    base="$(basename "$f" .nim)"
    v2_artifact_paths "$backend" "$target" "$cc_label" "$name-$flags_tag" "$base"
    rm -rf "$V2_CACHE" "$V2_EXE" "$V2_LOG"
    echo "[$V2_PROFILE] $name: $f"
    local -a cmd=("$V2_NIMONY" "$backend" "${V2_PROFILE_DEFINES[@]}" "$@" --silentMake "--path:$SIMDFONY_SRC" "--nimcache:$V2_CACHE" "-o:$V2_EXE" "$f")
    if ! "${cmd[@]}" >"$V2_LOG" 2>&1; then
      echo "[$V2_PROFILE] BUILD FAIL ($name): $f" >&2
      cat "$V2_LOG" >&2
      failed=$((failed + 1))
      continue
    fi
    if [[ -n ${RUNNER:-} ]]; then
      if ! SIMDFONY_TEST_RUNNER="$RUNNER" ${RUNNER} "$V2_EXE" >>"$V2_LOG" 2>&1; then
        echo "[$V2_PROFILE] RUN FAIL ($name): $f" >&2
        cat "$V2_LOG" >&2
        failed=$((failed + 1))
      fi
    else
      if ! SIMDFONY_TEST_RUNNER="" "$V2_EXE" >>"$V2_LOG" 2>&1; then
        echo "[$V2_PROFILE] RUN FAIL ($name): $f" >&2
        cat "$V2_LOG" >&2
        failed=$((failed + 1))
      fi
    fi
  done
  (( failed == 0 ))
}

if (( REJECT_ONLY )); then
  run_reject
  exit $?
fi

if (( CHECK_ONLY )); then
  run_check_only
  exit $?
fi

if [[ -n $SUITE_NAME ]]; then
  run_suite "$SUITE_NAME" "${NIMONY_ARGS[@]}"
  exit $?
fi

# Default: reject + release native/gcc/clang on selected profile.
run_reject
run_suite native-release n -d:release
run_suite gcc-release c -d:release "--cc:$GCC"
run_suite clang-release c -d:release "--cc:$CLANG"
