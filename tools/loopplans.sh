#!/usr/bin/env bash
# Different lowerings may optimize into identical assembly. Inspect the
# semantic tree of the actual client, then run each program on the same data.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
n=${NIMONY:-nimony}
for backend in n c; do
  for shape in Scalar-Padded Array-Scalar Fixed-Padded Fixed-Scalar; do
    plan=${shape%-*}
    tail=${shape#*-}
    exe="$PWD/build/loop-$backend-$shape"
    "$n" "$backend" -d:release --path:src --silentMake --nimcache:"$exe.cache" \
      -d:"simdfonyLoop$plan" -d:"simdfony${tail}Tail" -o:"$exe" tests/loopInputs.nim
    tree=$(grep -lE '^\(stmts@,[^,]*,tests/loopInputs.nim' "$exe.cache"/*.s.nif)
    awk -v backend="$backend" -v plan="$plan" -v tail="$tail" -f tools/audit/loopplans.awk "$tree"
    echo "simdLoop $backend: $shape"
    "$exe"
  done
  # In particular, single-span maps normally go through padded simdMap.
  # Exercise the alternate path with hostile operators and at a page end.
  for client in pluginbindings guard; do
    exe="$PWD/build/tail-$backend-$client"
    "$n" "$backend" -d:release --path:src --silentMake --nimcache:"$exe.cache" \
      -d:simdfonyLoopFixed -d:simdfonyScalarTail -o:"$exe" "tests/$client.nim"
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
reject c tails loopInputs 'select at most one tail' -d:simdfonyPaddedTail -d:simdfonyScalarTail
reject c conflict loopInputs 'select at most one plan' -d:simdfonyLoopFixed -d:simdfonyLoopScalar
reject c missingVL loopInputs 'scalable plan needs simdfonyScalable' -d:simdfonyLoopScalable
reject n literal pluginbindings 'expression outside native array budget' -d:simdfonyLoopArray
