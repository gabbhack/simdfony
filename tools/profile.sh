#!/usr/bin/env bash
# Machine-readable medians and IQR on stdout, optional perf counters on stderr.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=quick
perf=0
args=()
runner=()
for arg in "$@"; do
  case $arg in
    --smoke) mode=smoke; args=(-d:profileSmoke) ;;
    --full) mode=full; args=(-d:profileFull) ;;
    --perf) perf=1 ;;
    *) echo "Usage: $0 [--smoke|--full] [--perf]" >&2; exit 2 ;;
  esac
done
backend=${BACKEND:-c}
case $backend in
  c) compiler=${CC:-gcc}; args+=(--cc:"$compiler") ;;
  n) compiler=native ;;
  *) echo 'BACKEND must be n or c' >&2; exit 2 ;;
esac
mkdir -p build
exe="$PWD/build/profile-${compiler##*/}-$mode"
"${NIMONY:-nimony}" "$backend" -d:release --silentMake --path:src "${args[@]}" \
  --nimcache:"$exe.cache" -o:"$exe" bench/profile.nim >&2
if [[ -n ${CPU:-} ]]; then runner+=(taskset -c "$CPU"); fi
if (( perf )); then
  events=cycles,instructions,cache-references,cache-misses
  if command -v perf >/dev/null && perf stat -e "$events" -- true >/dev/null 2>&1; then
    runner+=(perf stat -e "$events" --)
  else
    echo 'perf counters unavailable; running timings only' >&2
  fi
fi
"${runner[@]}" "$exe"
