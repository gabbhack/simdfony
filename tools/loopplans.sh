#!/usr/bin/env bash
# Different lowerings may optimize into identical assembly. Inspect the
# semantic tree of the actual client, then run each program on the same data.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
n=${NIMONY:-nimony}
for backend in n c; do
  for plan in Scalar Array Fixed; do
    exe="$PWD/build/loop-$backend-$plan"
    "$n" "$backend" -d:release --path:src --silentMake --nimcache:"$exe.cache" \
      -d:"simdfonyLoop$plan" -o:"$exe" tests/loopInputs.nim
    tree=$(grep -lE '^\(stmts@,[^,]*,tests/loopInputs.nim' "$exe.cache"/*.s.nif)
    # The first kernel is blend: tmp.0 = one lane, tmp.1 = baseline,
    # tmp.2/3 = x86 wide versions. Count calls, not definitions.
    grep -Eq '\(call[^ ]* tmp\.0\.' "$tree"
    if grep -Eq '\(call[^ ]* tmp\.[123]\.' "$tree"; then
      [[ $plan != Scalar ]] || { echo 'Scalar loop reaches a wide entry' >&2; exit 1; }
    elif [[ $plan != Scalar ]]; then
      echo "Missing baseline entry in $plan" >&2; exit 1
    fi
    if [[ $plan == Array ]]; then
      grep -Eq '\(call[^ ]* laneIndices\.' "$tree"
      if grep -Eq '\(call[^ ]* loopRead\.' "$tree"; then echo 'Array loop uses packs' >&2; exit 1; fi
    else
      grep -Eq '\(call[^ ]* loopRead\.' "$tree"
    fi
    echo "simdLoop $backend: $plan"
    "$exe"
  done
done

reject() {
  local mode=$1 name=$2 client=$3 expected=$4 exe="$PWD/build/rejected-$2"
  shift 4
  if "$n" "$mode" -d:release --path:src --silentMake --nimcache:"$exe.cache" \
       -o:"$exe" "$@" "tests/$client.nim" >"$exe.log" 2>&1 || ! grep -Fq "simdLoop: $expected" "$exe.log"; then
    cat "$exe.log"; echo "Expected plan error: $name" >&2; exit 1
  fi
}
reject c conflict loopInputs 'select at most one plan' -d:simdfonyLoopFixed -d:simdfonyLoopScalar
reject c missingVL loopInputs 'scalable plan needs simdfonyScalable' -d:simdfonyLoopScalable
reject n literal pluginbindings 'expression outside native array budget' -d:simdfonyLoopArray
