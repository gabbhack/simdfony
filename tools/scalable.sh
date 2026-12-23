#!/usr/bin/env bash
# Nimony -> Zig cc -> static Linux binaries. Each ISA uses the same binary
# across vector lengths. SVE is optional even at run time, RVV is not.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
n=${NIMONY:-nimony}
objdump=${LLVM_OBJDUMP:-llvm-objdump}
cat >build/sve-cc <<'SH'
#!/bin/sh
exec "${ZIG:-zig}" cc -target aarch64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "$@"
SH
cat >build/rvv-cc <<'SH'
#!/bin/sh
exec "${ZIG:-zig}" cc -target riscv64-linux-musl -mcpu=baseline+v -Wno-unknown-warning-option "$@"
SH
chmod +x build/{sve,rvv}-cc
build() {
  local isa=$1 cpu=$2 src exe
  for src in kernels guard runtime multiversion; do
    exe="$PWD/build/$isa-$src"
    "$n" c --cpu:"$cpu" --cc:"$PWD/build/$isa-cc" -d:simdfonyScalable \
      --silentMake --path:src --nimcache:"$exe.cache" -d:release -o:"$exe" "tests/$src.nim"
  done
  "$objdump" -d "build/$isa-kernels" >"build/$isa-kernels.s"
  # The second simdLoop in userloops contains all five operators. Isolate
  # its variable-width specialization from unrelated auto-vectorized code.
  # LLVM 18 labels individual RVV instructions with <.L0 >. A label is
  # not a function boundary; use the address and size of each ELF function.
  local addr size binary="build/$isa-multiversion"
  "$objdump" -t "$binary" >"$binary.symbols"
  while read -r addr size; do
    "$objdump" -d --start-address="0x$addr" --stop-address="$((16#$addr + 16#$size))" "$binary"
  done < <(awk '$3=="F" && $4==".text" && $NF ~ /^tmp_9_use/ {print $1,$5}' \
    "$binary.symbols") >"build/$isa-expression.s"
  if [[ ! -s build/$isa-expression.s ]]; then
    echo "Missing $isa user loop in $binary.symbols" >&2
    exit 1
  fi
}
check() {
  local isa=$1 runner=$2 cpu=$3 bytes=$4
  echo "$isa: $cpu"
  "$runner" -cpu "$cpu" "build/$isa-kernels" | tee "build/$isa-$bytes.log"
  grep -qx "scalable bytes: $bytes" "build/$isa-$bytes.log"
  "$runner" -cpu "$cpu" "build/$isa-guard"
  "$runner" -cpu "$cpu" "build/$isa-runtime"
  "$runner" -cpu "$cpu" "build/$isa-multiversion"
}
build sve arm64
grep -m1 -E 'fdiv.*z[0-9]+\.s, p[0-9]+/m' build/sve-expression.s
grep -m1 'brkb' build/sve-kernels.s
grep -m1 -E 'fmla.*p[0-9]+/m' build/sve-kernels.s
check sve "${QEMU_ARM:-qemu-aarch64}" 'max,sve=off' 0
for vq in 1 2 3 4 8 16; do
  check sve "${QEMU_ARM:-qemu-aarch64}" "max,sve-max-vq=$vq,sve-default-vector-length=$((vq*16))" "$((vq*16))"
done
build rvv riscv64
grep -m1 -E 'vfdiv\.v[fv]' build/rvv-expression.s
grep -m1 'vfirst.m' build/rvv-kernels.s
grep -m1 'vfredusum.vs' build/rvv-kernels.s
for bits in 128 256 512 1024; do
  check rvv "${QEMU_RV:-qemu-riscv64}" "rv64,v=true,vlen=$bits" "$((bits/8))"
done

# One baseline AArch64 binary, with and without hardware half arithmetic.
exe="$PWD/build/arm-half"
"$n" c --cpu:arm64 --cc:"$PWD/build/sve-cc" -d:release --silentMake \
  --path:src --nimcache:"$exe.cache" -o:"$exe" tests/half.nim
"$objdump" -d "$exe" >"$exe.s"
for op in add sub mul div; do grep -m1 -E "f${op}.*\\.8h" "$exe.s"; done
for cpu in cortex-a53 max; do
  hardware=false
  if [[ $cpu == max ]]; then hardware=true; fi
  "${QEMU_ARM:-qemu-aarch64}" -cpu "$cpu" "$exe" | tee "$exe.log"
  grep -qx "half arithmetic: $hardware" "$exe.log"
done
