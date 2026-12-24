#!/usr/bin/env bash
# Each ordered pair must resolve its own qualified names in a fresh client.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
tmp=$(mktemp -d build/imports.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
modules=(simdfony simdfony/vectors simdfony/blocks simdfony/dispatch simdfony/multiversion)
probe() {
  local m=${1##*/}
  case $m in
    blocks) echo 'discard default(blocks.ActiveMask[4])' ;;
    dispatch) echo 'let level: dispatch.SimdLevel = dispatch.detectSimd()' ;;
    *) echo "func id$m[T: $m.Lane](x: T): T = $m.Pack[1, T].splat(x)[0]"
       echo "discard id$m(1'u8)" ;;
  esac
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
