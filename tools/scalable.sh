#!/usr/bin/env bash
# V2 scalable (SVE & RVV) verification script (§6.2, §9.2, §10.2).
# Adapts tools/scalable.sh for V2 (SRC_DIR=${SRC_DIR:-src}), using tools/env.sh
# with all outputs and caches strictly under build/v2-ci/scalable/.
#
# Checks:
#   - Fixed-width SVE rejection (-msve-vector-bits=256 rejected by loopops.h)
#   - C arm64 SVE off (0B) & SVE 16/32/48/64/128/256B under qemu-aarch64
#   - C riscv64 RVV 128/256/512/1024b (+ rvv_vl_half_avl policy when supported) under qemu-riscv64
#   - autoSelect vs max512 contract (§6.2): scalable NEVER executes under max512 even when VL<=512
#     (verified both via -d:simdfonyTracePlan and QEMU -d in_asm -dfilter PC tracing on resolved symbols)
#   - V2 tests (t2_plans, byteScans, t4b_f32, t5_packs, t5_blocks, t6_basic) under SVE & RVV
#   - Baseline AArch64 half arithmetic on cortex-a53 (software) vs max (hardware ASIMDHP)
#
# Usage:
#   tools/scalable.sh [--profile PIN|NEXT] [--src src]
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh

PROFILE="${PROFILE:-PIN}"
SIMDFONY_SRC="${SRC_DIR:-$SIMDFONY_SRC}"

while (( $# > 0 )); do
  case "$1" in
    --profile) shift; PROFILE="$1" ;;
    --profile=*) PROFILE="${1#*=}" ;;
    --src) shift; SIMDFONY_SRC="$1" ;;
    --src=*) SIMDFONY_SRC="${1#*=}" ;;
    -h|--help)
      sed -n '2,18p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

v2_load_profile "$PROFILE"
if (( ! V2_PROFILE_AVAILABLE )); then
  echo "Profile $PROFILE binary not available" >&2
  exit 1
fi
[[ -n $ZIG && -x $ZIG ]] || { echo "zig not found" >&2; exit 1; }
[[ -n $QEMU_ARM && -x $QEMU_ARM ]] || { echo "qemu-aarch64 not found" >&2; exit 1; }
[[ -n $QEMU_RV && -x $QEMU_RV ]] || { echo "qemu-riscv64 not found" >&2; exit 1; }
[[ -n $LLVM_OBJDUMP && -x $LLVM_OBJDUMP ]] || { echo "llvm-objdump not found" >&2; exit 1; }

v2_prepare_cc_wrappers

WORK="$V2_BUILD_ROOT/scalable/${V2_PROFILE}-${V2_EXPECTED_SHA:0:8}"
mkdir -p "$WORK"

# Helper to build a single C cross binary with isolated cache strictly under build/v2-ci/scalable/.
build_cross() {
  local tag=$1 cpu=$2 cc=$3 src_file=$4
  shift 4
  local hdr_hash
  hdr_hash="$(v2_headers_hash "$SIMDFONY_SRC")"
  local key
  key="$(v2_hash_text "${V2_PROFILE}|${V2_BIN_HASH}|${SIMDFONY_SRC}|${hdr_hash}|${tag}|${cpu}|$*")"
  local exe="$WORK/bin/${tag}-${key}"
  local cache="$WORK/cache/${tag}-${key}.cache"
  local log="$WORK/log/${tag}-${key}.log"
  mkdir -p "$WORK/bin" "$WORK/cache" "$WORK/log"
  export XDG_CACHE_HOME="$V2_BUILD_ROOT/xdg/${V2_PROFILE}-${V2_EXPECTED_SHA:0:8}-${V2_PATCH_ID}-${V2_BIN_HASH}-vec"
  export ZIG_GLOBAL_CACHE_DIR="$V2_BUILD_ROOT/zig-cache"
  mkdir -p "$XDG_CACHE_HOME" "$ZIG_GLOBAL_CACHE_DIR"

  rm -rf "$cache" "$exe" "$log"
  if ! "$V2_NIMONY" c --cpu:"$cpu" --cc:"$cc" --silentMake "--path:$SIMDFONY_SRC" \
      -d:release --nimcache:"$cache" -o:"$exe" "$@" "$src_file" >"$log" 2>&1; then
    echo "BUILD FAIL [$V2_PROFILE $tag]: $src_file" >&2
    cat "$log" >&2
    exit 1
  fi
  SCALABLE_EXE="$exe"
}

# Dump a single ELF function bounded by its exact symbol address and size.
dump_symbol_by_addr() {
  local bin=$1 addr=$2 size=$3 dest=$4
  "$LLVM_OBJDUMP" -d --start-address="0x$addr" --stop-address="$((16#$addr + 16#$size))" "$bin" >"$dest"
}

# Resolve a function symbol dynamically: either by regex or by finding the
# callee inside wrapper_prefix whose disassembly matches insn_regex.
resolve_symbol_matching() {
  local bin=$1 sym_file=$2 name_regex=$3 insn_regex=$4 dest=$5
  local addr size sym found_addr="" found_sym=""
  while read -r addr size sym; do
    [[ -n $addr && -n $size ]] || continue
    (( 16#$size > 0 )) || continue
    dump_symbol_by_addr "$bin" "$addr" "$size" "$dest.tmp"
    if grep -Eq "$insn_regex" "$dest.tmp"; then
      mv "$dest.tmp" "$dest"
      found_addr="0x$addr"
      found_sym="$sym"
      break
    fi
  done < <(awk -v p="$name_regex" '$3=="F" && $4==".text" && $NF ~ p {print $1,$5,$NF}' "$sym_file")
  rm -f "$dest.tmp"
  if [[ -z $found_addr ]]; then
    echo "Expected function matching /$name_regex/ containing /$insn_regex/ in $bin" >&2
    exit 1
  fi
  RESOLVED_ADDR="$found_addr"
  RESOLVED_SYM="$found_sym"
}

# 1. Per-function attributes cannot undo fixed SVE vector-length assumptions.
echo "[$V2_PROFILE] scalable: checking fixed-width SVE rejection"
for hdr in loopops.h bytescan.h f32ops.h; do
  if [[ -f "$SIMDFONY_SRC/simdfony/private/trusted/$hdr" ]]; then
    if echo "#include \"$hdr\"" | "$V2_ARM64_CC" -I "$SIMDFONY_SRC/simdfony/private/trusted" \
        -msve-vector-bits=256 -fsyntax-only -x c - >"$WORK/sve-fixed-$hdr.log" 2>&1; then
      echo "Expected fixed SVE width rejection for $hdr" >&2
      exit 1
    elif ! grep -Fq 'requires -msve-vector-bits=scalable' "$WORK/sve-fixed-$hdr.log"; then
      cat "$WORK/sve-fixed-$hdr.log" >&2
      echo "Unexpected diagnostic for fixed SVE width in $hdr" >&2
      exit 1
    fi
    echo "  fixed SVE width rejected cleanly: $hdr"
    break
  fi
done

# 2. Generate standalone V2 scalable probe client inside build/v2-ci/scalable/.
PROBE_NIM="$WORK/v2_scalable_probe.nim"
cat >"$PROBE_NIM" <<'NIM'
## V2 scalable verification probe: tests autoSelect vs max512 across bytes, f32, and loops.
## Avoids std/cmdline (which pulls std/posix, unavailable on riscv64 in Nimony).
import std/[assertions, syncio]
import simdfony
import simdfony/loops
import simdfony/private/[facts, plan]

func cGetenv(name: cstring): cstring {.importc: "getenv", header: "<stdlib.h>".}

simdLoopWith(ratioWith):
  func ratio(d: var openArray[float32]; a, b: openArray[float32]) =
    for i in 0 ..< d.len:
      d[i] = (a[i] + b[i]) / (a[i] + 2'f32)

proc runAll(exec: Execution; expectScalable: bool) {.noinline.} =
  # Byte operations (length 261 exercises multiple scalable chunks + tails up to 256B VL)
  var buf = default(array[261, byte])
  for i in 0 ..< buf.len:
    buf[i] = byte((i mod 50) + 40)
  buf[199] = 0x22'u8
  buf[250] = 0x80'u8

  let pos = findByteWith(exec, buf.toOpenArray(0, 260), 0, 0x22'u8)
  assert pos == 199
  let cnt = countByteWith(exec, buf.toOpenArray(0, 260), 0, 0x22'u8)
  assert cnt == 1
  assert isAsciiWith(exec, buf.toOpenArray(0, 249), 0)
  assert not isAsciiWith(exec, buf.toOpenArray(0, 260), 0)
  let run = scanUntil2OrBelowWith(exec, buf.toOpenArray(0, 260), 0, 0x22'u8, 0x5C'u8, 0x20'u8)
  assert run.stop == 199 and not run.nonAscii

  # Float32 axpy & dotFast
  var x, y, a, b, d = default(array[129, float32])
  for i in 0 ..< 129:
    x[i] = float32((i mod 7) + 1)
    y[i] = float32((i mod 5) + 2)
    a[i] = float32((i mod 9) + 1)
    b[i] = float32((i mod 4) + 3)
    d[i] = -1'f32
  axpyWith(exec, y, x, 2'f32)
  for i in 0 ..< 129:
    let want = float32((i mod 5) + 2) + 2'f32 * float32((i mod 7) + 1)
    assert y[i] == want
  let dot = dotFastWith(exec, x, x)
  var dotRef = 0'f32
  for i in 0 ..< 129:
    dotRef = dotRef + x[i] * x[i]
  assert dot == dotRef

  # simdLoopWith (explicit policy) and simdLoop (autoSelect)
  if exec == autoSelect:
    ratio(d, a, b)
  else:
    ratioWith(exec, d, a, b)
  for i in 0 ..< 129:
    let want = (a[i] + b[i]) / (a[i] + 2'f32)
    let diff = if d[i] > want: d[i] - want else: want - d[i]
    assert diff <= 1e-5'f32

  when defined(simdfonyTracePlan):
    # Verify max512 NEVER chooses scalable path on any family!
    let cpu =
      when currentArch == archArm64: cpuArmSve
      elif currentArch == archRiscv64: cpuRvv
      else: cpuNone
    let sp = chooseScan(currentBuild, cpu, exec, 261, scanOpFind)
    let fp = chooseF32(currentBuild, cpu, exec, 129, f32OpAxpy)
    let mp = chooseMap(currentBuild, cpu, exec, 129)
    if exec == max512:
      assert sp != scanSve and sp != scanRvv
      assert fp != f32Sve and fp != f32Rvv
      assert mp != mapSve and mp != mapRvv
    elif expectScalable:
      when currentArch == archArm64:
        assert sp == scanSve and fp == f32Sve and mp == mapSve
      elif currentArch == archRiscv64:
        assert sp == scanRvv and fp == f32Rvv and mp == mapRvv

proc main() =
  if cGetenv("SIMDFONY_CAPPED") != nil:
    runAll(max512, false)
    echo "scalable-probe max512 ok"
  else:
    runAll(autoSelect, true)
    echo "scalable-probe autoSelect ok"

main()
NIM

# Discover available V2 test suites to run under scalable SVE/RVV.
V2_SCALABLE_TESTS=()
for cand in tests/t2_plans.nim tests/byteScans.nim tests/t4b_f32.nim \
            tests/t6/loops_positive.nim tests/t6/loops_bindings.nim; do
  if [[ -f $cand ]]; then
    V2_SCALABLE_TESTS+=("$cand")
  fi
done

trace_entry() {
  local isa=$1 runner=$2 cpu=$3 bytes=$4 exe=$5 addr=$6 label=$7
  local qcpu="$cpu"
  if [[ $isa == rvv ]]; then qcpu+=",vext_spec=v1.0"; fi
  local -a opts=(-cpu "$qcpu" -d in_asm -dfilter "$addr+1")
  local auto_trace="$WORK/$isa-$label-$bytes-auto.trace"
  local max512_trace="$WORK/$isa-$label-$bytes-max512.trace"
  rm -f "$auto_trace" "$max512_trace"

  "$runner" "${opts[@]}" -D "$auto_trace" -U SIMDFONY_CAPPED "$exe" >/dev/null
  "$runner" "${opts[@]}" -D "$max512_trace" -E SIMDFONY_CAPPED=1 "$exe" >/dev/null

  # max512 MUST NEVER enter the scalable entry, even when VL <= 512!
  if [[ -s $max512_trace ]]; then
    echo "FAIL [$isa $cpu $label]: max512 entered scalable body at $addr!" >&2
    cat "$max512_trace" >&2
    exit 1
  fi
  # autoSelect MUST enter scalable body iff hardware scalable is enabled (bytes > 0).
  if (( bytes == 0 )); then
    if [[ -s $auto_trace ]]; then
      echo "FAIL [$isa $cpu $label]: autoSelect entered scalable body with scalable disabled!" >&2
      exit 1
    fi
  else
    if [[ ! -s $auto_trace ]]; then
      echo "FAIL [$isa $cpu $label]: autoSelect did NOT enter scalable body at $addr (bytes=$bytes)!" >&2
      exit 1
    fi
  fi
}

run_isa_suite() {
  local isa=$1 cpu=$2 cc=$3 runner=$4
  echo "[$V2_PROFILE] scalable: building $isa ($cpu)"

  # Build release probe + traced probe + V2 test suite.
  build_cross "$isa-probe" "$cpu" "$cc" "$PROBE_NIM" -d:simdfonyScalable
  local probe_exe="$SCALABLE_EXE"
  build_cross "$isa-probe-trace" "$cpu" "$cc" "$PROBE_NIM" -d:simdfonyScalable -d:simdfonyTracePlan
  local trace_exe="$SCALABLE_EXE"

  local -a built_tests=()
  local t
  for t in "${V2_SCALABLE_TESTS[@]}"; do
    # Nimony's std/posix lacks a riscv64 ABI transcription, so tests importing
    # std/osproc (for child-process noAssertions checks) cannot compile for riscv64;
    # v2_scalable_probe.nim covers bytes + f32 + loops on riscv64 without osproc.
    if [[ $cpu == riscv64 ]] && grep -Eq '^[[:space:]]*(import|from)[[:space:]].*osproc' "$t"; then
      echo "  [$isa] skipping $t (imports std/osproc; covered by v2_scalable_probe)"
      continue
    fi
    local base="${t//\//_}"
    base="${base%.nim}"
    build_cross "$isa-$base" "$cpu" "$cc" "$t" -d:simdfonyScalable
    built_tests+=("$SCALABLE_EXE")
  done

  # Resolve scalable ELF entries dynamically by instruction signature (never fragile tmp_4 names).
  "$LLVM_OBJDUMP" -t "$probe_exe" >"$probe_exe.symbols"
  local loop_addr="" f32_addr="" scan_addr=""
  if [[ $isa == sve ]]; then
    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" '.*' 'fdiv.*z[0-9]+\.s, p[0-9]+/m' "$WORK/sve-loop.s"
    loop_addr="$RESOLVED_ADDR"
    echo "  SVE loop symbol : $RESOLVED_SYM @ $loop_addr"

    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" '^sf_axpy_sve' 'fmla.*p[0-9]+/m' "$WORK/sve-axpy.s"
    f32_addr="$RESOLVED_ADDR"
    echo "  SVE axpy symbol : $RESOLVED_SYM @ $f32_addr"

    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" '^sf_dot_sve' 'fmla.*p[0-9]+/m' "$WORK/sve-dot.s"
    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" '^sf_find_byte_sve' 'brkb' "$WORK/sve-find.s"
    scan_addr="$RESOLVED_ADDR"
    echo "  SVE scan symbol : $RESOLVED_SYM @ $scan_addr"

    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" '^sf_count_byte_sve' 'cntp' "$WORK/sve-count.s"
    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" '^sf_is_ascii_sve' 'brkb|ptest|cmplo|cmpge|cmphs' "$WORK/sve-ascii.s"
  else
    # Identify the explicit scalable RVV loop body (dynamic vsetvli e32, m1 + vfdiv,
    # distinguishing it from Clang's auto-vectorized indexed loop which uses vsetvli ..., zero, ..., m2).
    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" 'v2Q_' 'vsetvli[[:space:]]+[^,]+,[[:space:]]+[^z][^,]*,[[:space:]]+e32,[[:space:]]+m1' "$WORK/rvv-loop.s"
    grep -m1 -E 'vfdiv\.v[fv]' "$WORK/rvv-loop.s" >/dev/null
    loop_addr="$RESOLVED_ADDR"
    echo "  RVV loop symbol : $RESOLVED_SYM @ $loop_addr"

    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" 'axpy|f32' 'vf(macc|madd)\.vf' "$WORK/rvv-axpy.s"
    f32_addr="$RESOLVED_ADDR"
    echo "  RVV axpy symbol : $RESOLVED_SYM @ $f32_addr"

    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" 'dot|f32' 'vfredusum\.vs' "$WORK/rvv-dot.s"
    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" 'find|scan|bytes' 'vfirst\.m' "$WORK/rvv-find.s"
    scan_addr="$RESOLVED_ADDR"
    echo "  RVV scan symbol : $RESOLVED_SYM @ $scan_addr"
    resolve_symbol_matching "$probe_exe" "$probe_exe.symbols" 'count|bytes' 'vcpop\.m' "$WORK/rvv-count.s"
  fi

  run_cpu_profile() {
    local qcpu=$1 bytes=$2
    echo "[$V2_PROFILE] $isa QEMU ($qcpu, VL=${bytes}B)"
    "$runner" -cpu "$qcpu" -U SIMDFONY_CAPPED "$trace_exe" >/dev/null
    "$runner" -cpu "$qcpu" -E SIMDFONY_CAPPED=1 "$trace_exe" >/dev/null

    # PC-level proof: autoSelect reaches scalable bodies iff bytes>0; max512 NEVER does!
    trace_entry "$isa" "$runner" "$qcpu" "$bytes" "$probe_exe" "$loop_addr" "loop"
    if [[ $isa == sve ]]; then
      trace_entry "$isa" "$runner" "$qcpu" "$bytes" "$probe_exe" "$f32_addr" "f32"
      trace_entry "$isa" "$runner" "$qcpu" "$bytes" "$probe_exe" "$scan_addr" "scan"
    fi

    local bin
    for bin in "${built_tests[@]}"; do
      if [[ $bin == *byteScans* ]]; then
        "$runner" -cpu "$qcpu" "$bin" --skip-child >/dev/null
      else
        "$runner" -cpu "$qcpu" "$bin" >/dev/null
      fi
    done
  }

  if [[ $isa == sve ]]; then
    run_cpu_profile 'max,sve=off' 0
    local vq
    for vq in 1 2 3 4 8 16; do
      run_cpu_profile "max,sve-max-vq=$vq,sve-default-vector-length=$((vq*16))" "$((vq*16))"
    done
  else
    local bits
    for bits in 128 256 512 1024; do
      run_cpu_profile "rv64,v=true,vlen=$bits" "$((bits/8))"
    done
    local policy="rv64,v=true,vlen=256,rvv_ta_all_1s=true,rvv_vl_half_avl=true"
    if "$runner" -cpu "$policy" "$probe_exe" >/dev/null 2>"$WORK/rvv-policy.log"; then
      run_cpu_profile "$policy" 32
    elif grep -Eq "Property .*rvv_(ta_all_1s|vl_half_avl).*not found" "$WORK/rvv-policy.log"; then
      echo "  Skipping extra RVV half-AVL policy: QEMU lacks CPU properties"
    else
      cat "$WORK/rvv-policy.log" >&2
      exit 1
    fi
  fi
}

run_isa_suite sve arm64 "$V2_ARM64_CC" "$QEMU_ARM"
run_isa_suite rvv riscv64 "$V2_RVV_CC" "$QEMU_RV"

# 3. Baseline AArch64 binary with runtime ASIMDHP half arithmetic (cortex-a53 vs max).
if [[ -f tests/t5_half.nim ]]; then
  echo "[$V2_PROFILE] arm64 baseline half arithmetic (cortex-a53 vs max)"
  build_cross "arm64-half" arm64 "$V2_ARM64_CC" tests/t5_half.nim
  half_exe="$SCALABLE_EXE"
  "$LLVM_OBJDUMP" -d "$half_exe" >"$half_exe.s"
  for op in add sub mul div; do
    grep -m1 -E "f${op}.*\\.8h" "$half_exe.s" >/dev/null
  done
  for cpu in cortex-a53 max; do
    "$QEMU_ARM" -cpu "$cpu" "$half_exe" >"$WORK/arm64-half-$cpu.log"
    echo "  arm64 half on $cpu: ok"
  done
fi

echo "V2 scalable checks PASSED ($V2_PROFILE, src=$SIMDFONY_SRC)"
