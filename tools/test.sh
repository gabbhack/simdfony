#!/usr/bin/env bash
# Run from any directory. Caches never cross configurations.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
n=${NIMONY:-nimony}
for f in tests/reject/*.nim tests/plugins/reject/*.nim; do
  case $f in
    *loopPragmaExtra*) expect="additional routine pragmas are not supported" ;;
    *loop*) expect='simdLoop:' ;;
    *badBody*) expect='undeclared identifier: V' ;;
    *badLane*) expect='built-in SIMD lane' ;;
    *badName*) expect='conflicting simdKernel parameter' ;;
    *twoBodies*) expect='expected one func or proc' ;;
    *default*) expect='plain parameters without defaults' ;;
    *mapImmutable*) expect="cannot pass data to var/out" ;;
    *map*Result*) expect="type mismatch: got: Pack" ;;
    *shortLoad*) expect='contract violated' ;;
    *tooWide*|*zeroMask*|*zeroPack*) expect='1..64 lanes' ;;
    *reinterpretSize*) expect='equal byte sizes' ;;
    *) expect='Type mismatch' ;;
  esac
  if "$n" check --silentMake --path:src --nimcache:build/reject "$f" >build/diagnostic 2>&1 ||
      ! grep -Fq "$expect" build/diagnostic; then
    cat build/diagnostic; echo "expected $expect: $f"; exit 1
  fi
done
suite() {
  local name=$1; shift
  local cases=(tests/comparisons.nim tests/core.nim tests/rounding.nim tests/half.nim tests/blocks.nim tests/kernels.nim tests/runtime.nim tests/multiversion.nim examples/search.nim examples/runtime.nim)
  if [[ $1 == c && $(uname -s) == Linux ]]; then cases+=(tests/guard.nim); fi
  for src in "${cases[@]}"; do
    local exe="$PWD/build/$name-${src%/*}-$(basename "$src" .nim)"
    echo "$name: $src"
    "$n" "$@" --silentMake --path:src --nimcache:"$exe.cache" -o:"$exe" "$src"
    if [[ $src == examples/*.nim ]]; then
      [[ $(${RUNNER:-} "$exe") == 2 ]]
    else
      ${RUNNER:-} "$exe"
    fi
  done
}
if [[ $# -gt 0 ]]; then
  suite "$@"
else
  suite native-debug n
  suite native-release n -d:release
  suite gcc-debug c --cc:gcc
  suite gcc-release c -d:release --cc:gcc
  suite clang-release c -d:release --cc:clang
fi
