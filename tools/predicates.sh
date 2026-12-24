#!/usr/bin/env bash
# This client contains only generated filters: no manual removeByte or
# generic pack compaction can supply the audited instructions.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
build() {
  local name=$1
  shift
  exe="$PWD/build/predicate-$name"
  "${NIMONY:-nimony}" c -d:release --path:src --silentMake --nimcache:"$exe.cache" \
    -o:"$exe" "$@" tests/bytePredicates.nim
}
cat >build/predicate-model-cc <<'SH'
#!/bin/sh
exec gcc -include "$(dirname "$0")/../tests/contracts/predicateModel.h" "$@"
SH
chmod +x build/predicate-model-cc
build model --cc:"$PWD/build/predicate-model-cc" -d:simdfonyPredicateModel
"$exe"
for cc in gcc clang; do
  build "$cc" --cc:"$cc"
  "$exe"
  objdump -d -Mintel --no-show-raw-insn "$exe" >"$exe.s"
  # LLVM can invert the compare, swap operands, or use vptestmb for != 0.
  awk '
    function finish() {
      if (compare && compress && population) leaves++
      compare = compress = population = 0
    }
    /^[0-9a-f]+ <.*>:/ { finish() }
    $2 ~ /^(vpcmp|vptest)/ && /zmm/ { compare=1 }
    $2 == "vpcompressb" && $3 ~ /^zmm/ { compress=1 }
    $2 == "popcnt" { population=1 }
    END { finish(); if (leaves != 7) { print "Expected seven generated filter leaves, got", leaves+0; exit 1 } }
  ' "$exe.s"
done
cat >build/predicate-musl-cc <<'SH'
#!/bin/sh
exec "${ZIG:-zig}" cc -target x86_64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "$@"
SH
chmod +x build/predicate-musl-cc
build musl --cc:"$PWD/build/predicate-musl-cc"
for cpu in Conroe Haswell-noTSX; do
  "${QEMU:-qemu-x86_64}" -cpu "$cpu" "$exe"
done
