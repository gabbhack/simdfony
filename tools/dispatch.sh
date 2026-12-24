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

# QEMU 8 may print raw bytes rather than mnemonics. Resolve YMM products
# in the full-block helper with objdump, then trace just those PCs. One
# instruction per translation block makes the filter exact on both QEMUs.
products=$(objdump -d -Mintel --no-show-raw-insn --disassemble=sf_dot32 "$exe" |
  awk '$2 ~ /^v(mul|fmadd[0-9]+)ps$/ && $3 ~ /^ymm/ {
    sub(/:$/, "", $1); print "0x" $1 "+1"
  }' | paste -sd,)
[[ -n $products ]] || { echo 'No YMM product in sf_dot32' >&2; exit 1; }
for cpu in Haswell-noTSX Nehalem; do
  trace="$exe.$cpu.dot.trace"
  "${QEMU:-qemu-x86_64}" -cpu "$cpu" -one-insn-per-tb -d in_asm -dfilter "$products" \
    -D "$trace" "$exe"
  if [[ ( $cpu == Haswell-noTSX && ! -s $trace ) || ( $cpu == Nehalem && -s $trace ) ]]; then
    echo "Unexpected sf_dot32 trace on $cpu (see $trace)" >&2; exit 1
  fi
done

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

# Exercise the mixed F16C prefix (8 + 4) and scalar tail (1) on an emulated
# v3 CPU, independently of the runner's ISA. A baseline build uses software.
cc="$PWD/build/musl-v3-cc"
cat >"$cc" <<'CC'
#!/bin/sh
exec "${ZIG:-zig}" cc -target x86_64-linux-musl -mcpu=x86_64_v3 -Wno-unknown-warning-option "$@"
CC
chmod +x "$cc"
exe="$PWD/build/cpu-half-v3"
"${NIMONY:-nimony}" c --silentMake --cc:"$cc" --path:src --nimcache:"$exe.cache" \
  -d:release -d:simdfonyV3 -o:"$exe" tests/half.nim
objdump -d -Mintel "$exe" >"$exe.s"
for reg in ymm xmm; do
  grep -m1 -E "vcvtph2ps +$reg" "$exe.s"
  grep -m1 -E "vcvtps2ph +[^,]+,$reg" "$exe.s"
done
"${QEMU:-qemu-x86_64}" -cpu Haswell-noTSX "$exe"
