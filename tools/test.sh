#!/usr/bin/env bash
# Run from any directory. Caches never cross configurations.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/cases.sh
mkdir -p build
n=${NIMONY:-nimony}
reject() {
  for f in tests/reject/*.nim tests/plugins/reject/*.nim; do
    case $f in
      *varargs*) expect="varargs would conflict" ;;
      *predicateType*) expect="simdFilter: expected built-in" ;;
      *predicate*) expect="simdFilter:" ;;
      *loopDiscardIndex*) expect="expected a named loop index" ;;
      *loopDiscardSpan*) expect="expected a named span" ;;
      *loopPragmaExtra*) expect="additional routine pragmas are not supported" ;;
      *loopShadowFloat*) expect="simdLoop: expected built-in float32" ;;
      *loopShadowSpan*) expect="simdLoop: expected built-in openArray" ;;
      *loop*) expect='simdLoop:' ;;
      *badBody*) expect='undeclared identifier: V' ;;
      *badLane*) expect='built-in SIMD lane' ;;
      *badName*) expect='conflicting simdKernel parameter' ;;
      *twoBodies*) expect='expected one func or proc' ;;
      *default*) expect='plain parameters without defaults' ;;
      *sumTooSmall*) expect="accumulator cannot hold" ;;
      *sumSign*) expect="signed lanes require" ;;
      *satDirection*) expect="narrowSat requires" ;;
      *activeMaskConversion*) expect="type mismatch: got: ActiveMask" ;;
      *planField*) expect="undeclared field: 'indices'" ;;
      *activePackField*) expect="undeclared field: 'value'" ;;
      *filterMask*) expect="type mismatch: got: Mask" ;;
      *filterImmutable*|*mapImmutable*) expect="cannot pass data to var/out" ;;
      *map*Result*) expect="type mismatch: got: Pack" ;;
      *borrow*) expect="borrowed and cannot be mutated" ;;
      *effect*) expect="global/thread-local" ;;
      *privateCompare*) expect="undeclared identifier: 'rawCompare'" ;;
      *shortLoad*|*shortStorage*) expect='contract violated' ;;
      *byteMaskWidth*|*tooWide*|*zeroMask*|*zeroPack*) expect='1..64 lanes' ;;
      *reinterpretSize*|*storageBits*) expect='equal byte sizes' ;;
      *) expect='Type mismatch' ;;
    esac
    if "$n" check --silentMake --path:src --nimcache:build/reject "$f" >build/diagnostic 2>&1 ||
        ! grep -Fq "$expect" build/diagnostic; then
      cat build/diagnostic; echo "expected $expect: $f"; exit 1
    fi
  done
}
case ${1:-} in
  --reject) reject; exit ;;
  --suite) shift; [[ $# -ge 2 ]] || { echo 'Expected suite name and backend' >&2; exit 2; } ;;
  *) reject ;;
esac
suite() {
  local name=$1; shift
  local cases=() src actual
  for src in "${test_cases[@]}"; do cases+=("tests/$src.nim"); done
  cases+=(examples/search.nim examples/runtime.nim examples/affine.nim examples/loop.nim)
  for src in "${cases[@]}"; do
    local exe="$PWD/build/$name-${src%/*}-$(basename "$src" .nim)"
    echo "$name: $src"
    "$n" "$@" --silentMake --path:src --nimcache:"$exe.cache" -o:"$exe" "$src"
    if [[ $src == examples/*.nim ]]; then
      actual=$(${RUNNER:-} "$exe")
      case $src in
        examples/affine.nim|examples/loop.nim) [[ $actual == 7.0 ]] ;;
        *) [[ $actual == 2 ]] ;;
      esac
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
