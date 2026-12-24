#!/usr/bin/env bash
# Each ordered pair must resolve its own qualified names in a fresh client.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
tmp=$(mktemp -d build/imports.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
modules=(simdfony simdfony/vectors simdfony/blocks simdfony/dispatch simdfony/multiversion simdfony/experimental)
probe() {
  local m=${1##*/}
  case $m in
    blocks) echo 'discard default(blocks.ActiveMask[4])' ;;
    experimental) echo 'func zeros(xs: var openArray[byte]): int {.simdFilter.} ='
                  echo "  for v in xs: keep v == 0'u8" ;;
    dispatch) ;;
    *) echo "func id$m[T: $m.Lane](x: T): T = $m.Pack[1, T].splat(x)[0]"
       echo "discard id$m(1'u8)" ;;
  esac
  if [[ $m == dispatch || $m == multiversion ]]; then
    echo "let level$m: $m.SimdLevel = $m.detectSimd()"
    echo "discard $m.supported(level$m)"
    for value in scalar simd128 avx2 avx512; do echo "discard $m.$value"; done
  fi
}
for a in "${modules[@]}"; do
  for b in "${modules[@]}"; do
    [[ $a != "$b" ]] || continue
    f="$tmp/${a##*/}And${b##*/}.nim"
    { echo "import $a, $b"; probe "$a"; probe "$b"; } >"$f"
    "${NIMONY:-nimony}" check --silentMake --path:src --nimcache:"$tmp/cache" "$f"
  done
done
echo 'Public import pairs ok'
