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
# LLVM 18 labels individual RVV instructions with <.L0 >. Bound the dump
# by the ELF function's address and size, not the next printed label.
dump_function() {
  local bin=$1 pattern=$2 dest=$3 addr size only=${4:-}
  local -a matches
  mapfile -t matches < <(awk -v p="^$pattern" -v a="$only" '$3=="F" && $4==".text" && $NF ~ p && (!a || $1==a) {print $1,$5}' "$bin.symbols")
  if (( ${#matches[@]} != 1 )); then
    echo "Expected one $pattern in $bin, found ${#matches[@]}" >&2; exit 1
  fi
  read -r addr size <<<"${matches[0]}"
  "$objdump" -d --start-address="0x$addr" --stop-address="$((16#$addr + 16#$size))" "$bin" >"$dest"
  if [[ $bin == *-vlprobe* ]]; then echo "0x$addr" >"$bin.entry"; fi
}

build() {
  local isa=$1 cpu=$2 src exe op helper target
  for src in kernels guard compaction activePacks checkedWrites runtime multiversion pluginbindings forbiddenBindings signatures loopInputs bytePredicates vlprobe; do
    exe="$PWD/build/$isa-$src"
    "$n" c --cpu:"$cpu" --cc:"$PWD/build/$isa-cc" -d:simdfonyScalable \
      --silentMake --path:src --nimcache:"$exe.cache" -d:release -o:"$exe" "tests/$src.nim"
  done
  exe="build/$isa-vlprobe"
  "$objdump" -t "$exe" >"$exe.symbols"
  dump_function "$exe" tmp_4_vlp "build/$isa-expression.s"
  # Compare the same expression with an explicit request. Scalable is
  # still gated at runtime; Fixed must not reach the variable-width body.
  for target in Scalable Fixed; do
    exe="build/$isa-vlprobe-$target"
    "$n" c --cpu:"$cpu" --cc:"$PWD/build/$isa-cc" -d:simdfonyScalable -d:simdfonyScalarTail -d:"simdfonyLoop$target" \
      --silentMake --path:src --nimcache:"$exe.cache" -d:release -o:"$exe" tests/vlprobe.nim
    if [[ $target == Scalable ]]; then
      "$objdump" -t "$exe" >"$exe.symbols"
      dump_function "$exe" tmp_4_vlp "$exe.s"
    else
      local tree
      tree=$(grep -lE '^\(stmts@,[^,]*,tests/vlprobe.nim' "$exe.cache"/*.s.nif)
      grep -Eq '\(call[^ ]* tmp\.1\.' "$tree"
      if grep -Eq '\(call[^ ]* tmp\.4\.' "$tree"; then
        echo 'Fixed plan reaches the scalable specialization' >&2; exit 1
      fi
    fi
  done
  "$objdump" -d "build/$isa-compaction" >"build/$isa-compaction.s"
  if [[ $isa == sve ]]; then
    grep -m1 -w tbl "build/$isa-compaction.s"
    grep -m1 -w compact "build/$isa-compaction.s"
  else
    grep -m1 -F vcompress.vm "build/$isa-compaction.s"
  fi
  exe="build/$isa-kernels"
  "$objdump" -t "$exe" >"$exe.symbols"
  for op in findByte countByte isAscii dot axpy; do
    dump_function "$exe" "${op}_1_ker" "$exe-$op.s"
    if [[ $isa == sve ]]; then
      # Follow each public kernel to its own target-attributed C helper.
      # There can be several static copies of sf_axpy in the same binary.
      case $op in dot|axpy) helper=$op ;; *) helper=scan ;; esac
      target=$(awk -v h="<sf_$helper>" '$NF == h && $(NF-2) ~ /^bl?$/ {print $(NF-1); exit}' "$exe-$op.s")
      [[ $target == 0x* ]] || { echo "Missing SVE call in $op" >&2; exit 1; }
      dump_function "$exe" "sf_$helper" "$exe-$op.s" "$(printf '%016x' "$target")"
    fi
  done
}

# Trace translation of the single specialization's entry in a fresh QEMU
# process. An unused implementation can pass an instruction-only check.
probe() {
  local isa=$1 runner=$2 cpu=$3 bytes=$4 exe="build/$1-vlprobe${5:-}"
  local addr; addr=$(cat "$exe.entry")
  # QEMU 8.2 writes its RVV default-version warning to the trace, even if
  # the filtered entry never runs. Keep an unused entry's trace empty.
  if [[ $isa == rvv ]]; then cpu+=,vext_spec=v1.0; fi
  local opts=(-cpu "$cpu" -d in_asm -dfilter "$addr+1")
  "$runner" "${opts[@]}" -D "$exe.auto" -U SIMDFONY_CAPPED "$exe"
  "$runner" "${opts[@]}" -D "$exe.capped" -E SIMDFONY_CAPPED=1 "$exe"
  if [[ -s $exe.capped || ( $bytes == 0 && -s $exe.auto ) || ( $bytes != 0 && ! -s $exe.auto ) ]]; then
    echo "$isa: unexpected scalable entry with $cpu (see $exe.auto and $exe.capped)" >&2; exit 1
  fi
}
check() {
  local isa=$1 runner=$2 cpu=$3 bytes=$4
  echo "$isa: $cpu"
  "$runner" -cpu "$cpu" "build/$isa-kernels" | tee "build/$isa-$bytes.log"
  grep -qx "scalable bytes: $bytes" "build/$isa-$bytes.log"
  "$runner" -cpu "$cpu" "build/$isa-guard"
  "$runner" -cpu "$cpu" "build/$isa-compaction"
  "$runner" -cpu "$cpu" "build/$isa-activePacks"
  "$runner" -cpu "$cpu" "build/$isa-checkedWrites"
  "$runner" -cpu "$cpu" "build/$isa-loopInputs"
  "$runner" -cpu "$cpu" "build/$isa-bytePredicates"
  "$runner" -cpu "$cpu" "build/$isa-runtime"
  "$runner" -cpu "$cpu" "build/$isa-multiversion"
  "$runner" -cpu "$cpu" "build/$isa-pluginbindings"
  "$runner" -cpu "$cpu" "build/$isa-forbiddenBindings"
  "$runner" -cpu "$cpu" "build/$isa-signatures"
  probe "$isa" "$runner" "$cpu" "$bytes"
  probe "$isa" "$runner" "$cpu" "$bytes" -Scalable
  "$runner" -cpu "$cpu" "build/$isa-vlprobe-Fixed"
}
# Per-function attributes cannot undo fixed vector-length assumptions.
if echo '#include "scalable.h"' | build/sve-cc -I src/simdfony/private/trusted -msve-vector-bits=256 \
    -fsyntax-only -x c - >build/sve-fixed.log 2>&1 || ! grep -q 'requires -msve-vector-bits=scalable' build/sve-fixed.log; then
  cat build/sve-fixed.log; echo 'Expected a fixed SVE width diagnostic' >&2; exit 1
fi
build sve arm64
grep -m1 -E 'fdiv.*z[0-9]+\.s, p[0-9]+/m' build/sve-expression.s
for op in findByte isAscii; do grep -m1 'brkb' "build/sve-kernels-$op.s"; done
grep -m1 'cntp' build/sve-kernels-countByte.s
for op in dot axpy; do grep -m1 -E 'fmla.*p[0-9]+/m' "build/sve-kernels-$op.s"; done
check sve "${QEMU_ARM:-qemu-aarch64}" 'max,sve=off' 0
for vq in 1 2 3 4 8 16; do
  check sve "${QEMU_ARM:-qemu-aarch64}" "max,sve-max-vq=$vq,sve-default-vector-length=$((vq*16))" "$((vq*16))"
done
build rvv riscv64
grep -m1 -E 'vfdiv\.v[fv]' build/rvv-expression.s
for op in findByte isAscii; do grep -m1 -F 'vfirst.m' "build/rvv-kernels-$op.s"; done
grep -m1 -F 'vcpop.m' build/rvv-kernels-countByte.s
grep -m1 -F 'vfredusum.vs' build/rvv-kernels-dot.s
grep -m1 -E 'vf(macc|madd)\.vf' build/rvv-kernels-axpy.s
for bits in 128 256 512 1024; do
  check rvv "${QEMU_RV:-qemu-riscv64}" "rv64,v=true,vlen=$bits" "$((bits/8))"
done

# Some older QEMU builds do not expose the two policy properties. Skip
# this extra profile only for an unknown property, never a failing test.
policy=rv64,v=true,vlen=256,rvv_ta_all_1s=true,rvv_vl_half_avl=true
if "${QEMU_RV:-qemu-riscv64}" -cpu "$policy" build/rvv-vlprobe 2>build/rvv-policy.log; then
  check rvv "${QEMU_RV:-qemu-riscv64}" "$policy" 32
elif grep -Eq "Property .*rvv_(ta_all_1s|vl_half_avl).*not found" build/rvv-policy.log; then
  echo 'Skipping extra RVV policy test: QEMU lacks CPU properties'
else
  cat build/rvv-policy.log >&2; exit 1
fi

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
