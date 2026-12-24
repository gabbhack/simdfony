#!/usr/bin/env bash
# Machine-readable medians and IQR on stdout, optional perf counters on stderr.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=quick
perf=0
costs=0
suite=normal
src=profile
tail=
args=()
runner=()
for arg in "$@"; do
  case $arg in
    --smoke) mode=smoke; args=(-d:profileSmoke) ;;
    --full) mode=full; args=(-d:profileFull) ;;
    --costs) costs=1 ;;
    --density) suite=density ;;
    --predicates) suite=predicates ;;
    --loops|--loops=auto) suite=loops-auto ;;
    --loops=scalar|--loops=array|--loops=fixed) suite=loops-${arg#*=} ;;
    --tails=padded|--tails=scalar) tail=${arg#*=} ;;
    --direct) suite=direct ;;
    --perf) perf=1 ;;
    *) echo "Usage: $0 [--smoke|--full] [--density|--predicates|--direct|--loops[=auto|scalar|array|fixed]] [--tails=padded|scalar] [--costs] [--perf]" >&2; exit 2 ;;
  esac
done
backend=${BACKEND:-c}
case $backend in
  c) compiler=${CC:-gcc}; args+=(--cc:"$compiler") ;;
  n) compiler=native ;;
  *) echo 'BACKEND must be n or c' >&2; exit 2 ;;
esac
case $suite in
  density) args+=(-d:profileDensity) ;;
  predicates) args+=(-d:profileDensity -d:profilePredicates) ;;
  loops-*)
    src=loops
    plan=${suite#loops-}
    if [[ $plan != auto ]]; then args+=(-d:"simdfonyLoop${plan^}"); fi ;;
  direct)
    [[ $backend == c && $(uname -m) == x86_64 ]] || { echo 'direct requires x86-64 C' >&2; exit 2; }
    args+=(-d:profileDirect) ;;
esac
if [[ -n $tail ]]; then
  if [[ $suite == normal ]]; then suite=loops-auto; fi
  [[ $suite == loops-* ]] || { echo '--tails requires a loop profile' >&2; exit 2; }
  src=tails
  suite+=-$tail
  args+=(-d:"simdfony${tail^}Tail")
fi
mkdir -p build
exe="$PWD/build/profile-${compiler##*/}-$mode-$suite"
cache="$exe.cache"
if (( costs )); then
  cache=$(mktemp -d build/profile.XXXXXX)
  trap 'rm -rf -- "$cache"' EXIT
fi
compile() {
  "${NIMONY:-nimony}" "$backend" -d:release --silentMake --path:src "${args[@]}" \
      --nimcache:"$cache" -o:"$exe" "bench/$src.nim" >&2
}
if (( costs )); then
  TIMEFORMAT='clean build (seconds): %3R'
  time compile
  echo "executable (bytes): $(stat -c %s "$exe")" >&2
  size "$exe" >&2
else
  compile
fi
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
