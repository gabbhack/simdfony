#!/usr/bin/env bash
# All x86 kernels must coexist in a baseline binary. QEMU need not support
# VBMI2; require its lowering but execute it only on a capable host.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# Exercise the real decoder independently of both host CPUID and the
# instruction-selection test doubles below.
gcc -O2 tests/contracts/cpuid.c -o build/compact-cpuid
build/compact-cpuid
exe="$PWD/build/compact-x86"
"${NIMONY:-nimony}" c --cc:gcc --path:src --silentMake --nimcache:"$exe.cache" \
  -d:release -o:"$exe" tests/compaction.nim
"$exe"
objdump -d -Mintel "$exe" >"$exe.s"
for op in pshufb vpshufb vpcompressb vpcompressw vpcompressd vpcompressq; do
  grep -m1 -w "$op" "$exe.s"
done
# The host dynamic loader can require AVX. Run a static baseline build instead.
cat >build/compact-musl-cc <<'SH'
#!/bin/sh
exec "${ZIG:-zig}" cc -target x86_64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "$@"
SH
chmod +x build/compact-musl-cc
exe="$PWD/build/compact-musl"
"${NIMONY:-nimony}" c --cc:"$PWD/build/compact-musl-cc" --path:src --silentMake \
  --nimcache:"$exe.cache" -d:release -o:"$exe" tests/compaction.nim
check() {
  "${QEMU:-qemu-x86_64}" -cpu "$1" "$exe" | tee "$exe.log"
  grep -qx "bytes: $2" "$exe.log" || { echo "Wrong compaction profile: $1 expected $2" >&2; exit 1; }
}
check qemu64,-ssse3 portable
check Nehalem ssse3
check Haswell-noTSX avx2
check Haswell-noTSX,-popcnt ssse3

# QEMU need not emulate AVX-512. Supply a BW-only profile to the real
# dispatcher and replace the instruction helpers with observable test doubles.
cat >build/compact-bw-cc <<'SH'
#!/bin/sh
exec gcc -include "$(dirname "$0")/../tests/contracts/noVbmi2.h" "$@"
SH
chmod +x build/compact-bw-cc
exe="$PWD/build/compact-bw"
"${NIMONY:-nimony}" c --cc:"$PWD/build/compact-bw-cc" --path:src --silentMake \
  --nimcache:"$exe.cache" -d:release -o:"$exe" tests/contracts/noVbmi2.nim
"$exe"

# A capability report is not evidence that the hardware leaf ran. Use a
# single 64-lane shape: the full suite also intentionally exercises smaller
# shapes that dispatch to a different leaf. Trace just the shuffle PCs;
# older QEMU prints raw instruction bytes, not mnemonics.
exe="$PWD/build/compact-probe"
"${NIMONY:-nimony}" c --cc:"$PWD/build/compact-musl-cc" --path:src --silentMake \
  --nimcache:"$exe.cache" -d:release -o:"$exe" tests/contracts/compactProbe.nim
for op in pshufb vpshufb; do
  pcs=$(objdump -d -Mintel --no-show-raw-insn "$exe" |
    awk -v op="$op" '$2 == op && $3 ~ /^[xy]mm/ {sub(/:$/, "", $1); print "0x" $1 "+1"}' | paste -sd,)
  [[ -n $pcs ]] || { echo "No $op in byte compaction probe" >&2; exit 1; }
  for cpu in qemu64,-ssse3 Nehalem Haswell-noTSX Haswell-noTSX,-popcnt; do
    case $cpu in
      qemu64*) expected=none ;;
      Haswell-noTSX) expected=vpshufb ;;
      *) expected=pshufb ;;
    esac
    trace="$exe.$cpu.$op.trace"
    "${QEMU:-qemu-x86_64}" -cpu "$cpu" -one-insn-per-tb -d in_asm -dfilter "$pcs" -D "$trace" "$exe"
    if [[ ( $op == "$expected" && ! -s $trace ) || ( $op != "$expected" && -s $trace ) ]]; then
      echo "Wrong executed compaction path: $cpu expected $expected (see $trace)" >&2; exit 1
    fi
  done
done

# Verify register compression in the specialized whole-span filter, not the
# unrelated value-level helpers linked into the same executable.
exe="$PWD/build/filter-x86"
"${NIMONY:-nimony}" c --cc:gcc --path:src --silentMake --nimcache:"$exe.cache" \
  -d:release -o:"$exe" tests/collections.nim
"$exe"
objdump -d -Mintel --no-show-raw-insn --disassemble=sf_remove64 "$exe" >"$exe.s"
grep -m1 -E 'vpcompressb +zmm' "$exe.s"
