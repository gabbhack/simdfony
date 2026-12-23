#!/usr/bin/env bash
# Run one statically linked baseline binary on different virtual CPUs.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# Widen the preferred Pack, not the target CPU. Native debug lacks the
# dedicated register kernel, but simd128 must still accumulate four lanes.
for v in 3 4; do
  exe="$PWD/build/native-debug-v$v-runtime"
  "${NIMONY:-nimony}" n --silentMake --path:src --nimcache:"$exe.cache" \
    "-d:simdfonyV$v" -o:"$exe" tests/runtime.nim
  "$exe"
done
cc="$PWD/build/musl-cc"
cat >"$cc" <<'SH'
#!/bin/sh
exec "${ZIG:-zig}" cc -target x86_64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "$@"
SH
chmod +x "$cc"
exe="$PWD/build/cpu-test"
"${NIMONY:-nimony}" c --silentMake --cc:"$cc" --path:src --nimcache:"$exe.cache" \
  -d:release -o:"$exe" tests/runtime.nim
check() {
  local cpu="$1" expected="$2"
  echo "$cpu:"
  "${QEMU:-qemu-x86_64}" -cpu "$cpu" "$exe" | tee "$exe.log"
  grep -qx "avx512 -> $expected" "$exe.log"
}
check Nehalem simd128
check Haswell-noTSX avx2
check Haswell-noTSX,-popcnt simd128

# In a fresh process, trace only the full-block AVX2 helper, not axpy or
# any scalar tail. Ensure the dispatched dot actually reaches a YMM product.
read -r addr size < <(nm -S "$exe" | awk '$4 == "sf_dot32" {print $1, $2}')
"${QEMU:-qemu-x86_64}" -cpu Haswell-noTSX -d in_asm -dfilter "0x$addr+0x$size" \
  -D "$exe.dot.trace" "$exe"
grep -m1 -E 'v(mul|fmadd[0-9]+)ps .*ymm' "$exe.dot.trace"

# A user-defined kernel in a separate module uses the same host gate.
exe="$PWD/build/cpu-plugin"
"${NIMONY:-nimony}" c --silentMake --cc:"$cc" --path:src --nimcache:"$exe.cache" \
  -d:release -o:"$exe" tests/multiversion.nim
for cpu in Nehalem Haswell-noTSX Haswell-noTSX,-popcnt; do
  lanes=8
  if [[ $cpu == Haswell-noTSX ]]; then lanes=16; fi
  echo "$cpu:"
  "${QEMU:-qemu-x86_64}" -cpu "$cpu" "$exe" | tee "$exe.log"
  grep -qx "plugin lanes: $lanes" "$exe.log"
done
