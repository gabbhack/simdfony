#!/usr/bin/env bash
# Reuse exactly the same expressions across plans and compilers. Keep the
# source and isolated compiler caches under build/ for reproducing failures.
set -euo pipefail
cd "$(dirname "$0")/.."
n=${NIMONY:-nimony}
seed=${LOOP_SEED:-20261224}
work="$PWD/build/differential"
mkdir -p "$work"
"$n" n -d:release --silentMake --nimcache:"$work/gen.cache" -o:"$work/gen" tools/audit/loopexprs.nim
for size in small all; do
  cat tests/contracts/loopOracle.nim >"$work/$size.nim"
  "$work/gen" "$seed" "$size" >>"$work/$size.nim"
done
check() {
  local mode=$1 plan=$2 tail=$3 size=all exe="$work/$1-$2-$3"
  local args=()
  [[ $mode != n || $plan != Array ]] || size=small
  [[ $plan == Auto ]] || args+=(-d:"simdfonyLoop$plan")
  echo "Differential seed=$seed $mode $plan $tail ($size)"
  "$n" "$mode" -d:release --silentMake --path:src --nimcache:"$exe.cache" -o:"$exe" \
    "${args[@]}" -d:"simdfony${tail}Tail" "$work/$size.nim"
  "$exe"
}
for mode in n c; do
  for plan in Scalar Array; do check "$mode" "$plan" Padded; done
  for plan in Fixed Auto; do
    for tail in Scalar Padded; do check "$mode" "$plan" "$tail"; done
  done
done
