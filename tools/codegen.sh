#!/usr/bin/env bash
# Disassemble, never execute a binary just because it targeted a newer CPU.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
inspect() {
  local name=$1; shift
  local exe="$PWD/build/cg-$name"
  "${NIMONY:-nimony}" "$@" --silentMake --path:src -d:release --nimcache:"$exe.cache" -o:"$exe" tests/kernels.nim
  objdump -d -Mintel "$exe" >"$exe.s"
  if [[ $name == native ]]; then
    grep -m1 -E '\bmulps\b' "$exe.s"
    grep -m1 -E '\baddps\b' "$exe.s"
  else
    local reg=xmm
    if [[ $name == avx2 ]]; then reg=ymm; fi
    grep -m1 -E "v?pcmpeqb +$reg" "$exe.s"
    grep -m1 -E "v?pmovmskb +[^,]*,$reg" "$exe.s"
  fi
}
inspect native n
inspect sse2 c --cc:gcc
inspect avx2 c --cc:gcc --cpu:x86v3 -d:simdfonyV3
