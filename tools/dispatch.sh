#!/usr/bin/env bash
# Run one statically linked baseline binary on different virtual CPUs.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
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
