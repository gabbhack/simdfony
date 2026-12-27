#!/usr/bin/env bash
# V2 codegen & ISA verification script (§3.0, §6.2, §7.6, §10.2).
# Adapts tools/codegen.sh for V2 (SRC_DIR=${SRC_DIR:-src}) and both
# PROFILE=PIN (--cpu:x86v3) and PROFILE=NEXT (--cpu:amd64 --cpuExtension:x86v3).
#
# Resolves actual hot-loop symbols dynamically from public entry wrappers via
# nm + objdump (never hardcoding fragile tmp.1 / tmp_4 names).
# Verifies:
#   - Native amd64 baseline: SSE2 mulps/addps in hot loops, NO forbidden AVX/AVX2/POPCNT/SSE4.1,
#     and executes cleanly under qemu-x86_64 -cpu Conroe.
#   - C amd64 baseline: SSE2 byte scans, reachable AVX2 (ymm) & AVX-512 (zmm) dispatch targets
#     for bytes/f32/simdLoop, AVX-512 VBMI2 vpcompressb for keepBytes, NO FMA in dotOrdered,
#     and executes cleanly under qemu-x86_64 -cpu Conroe.
#   - C amd64 static V3 (profile-specific V3 flags): AVX2 byte scans (vpcmpeqb/vpmovmskb ymm),
#     F16C half conversions (vcvtph2ps/vcvtps2ph ymm), AVX-512 FP16 ops on GCC>=12, and
#     max128 ceiling does not leak ymm instructions.
#   - Native amd64 static V3 (profile-specific V3 flags): AVX vmulps/vaddps in hot loop.
#
# Usage:
#   tools/codegen.sh [--profile PIN|NEXT|both] [--src src]
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh

PROFILE_MODE="${PROFILE:-PIN}"
SIMDFONY_SRC="${SRC_DIR:-$SIMDFONY_SRC}"

while (( $# > 0 )); do
  case "$1" in
    --profile) shift; PROFILE_MODE="$1" ;;
    --profile=*) PROFILE_MODE="${1#*=}" ;;
    --src) shift; SIMDFONY_SRC="$1" ;;
    --src=*) SIMDFONY_SRC="${1#*=}" ;;
    -h|--help)
      sed -n '2,23p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

case "$PROFILE_MODE" in
  PIN) PROFILES=(PIN) ;;
  NEXT) PROFILES=(NEXT) ;;
  both) PROFILES=(PIN NEXT) ;;
  *) echo "Unknown --profile: $PROFILE_MODE (expected PIN, NEXT, both)" >&2; exit 2 ;;
esac

v2_discover_tools

# Build an index of defined text symbols: "addr size name" (hex addr, hex size).
index_symbols() {
  local exe=$1 sym_file=$2
  nm -S --defined-only "$exe" >"$sym_file.raw"
  "$V2_CHECKCODEGEN" nm-text "$sym_file.raw" >"$sym_file"
}

dump_addr_sym() {
  local exe=$1 addr=$2 size=$3 out=$4
  local start=$((16#$addr))
  local stop=$((start + 16#$size))
  objdump -d -Mintel --no-show-raw-insn \
    "--start-address=$(printf '0x%x' "$start")" \
    "--stop-address=$(printf '0x%x' "$stop")" "$exe" >"$out"
}

# Disassemble a unique (or first non-clone) symbol matching pattern.
dump_func() {
  local exe=$1 sym_file=$2 regex=$3 out=$4
  local row a s n
  row="$("$V2_CHECKCODEGEN" sym-match "$sym_file" "$regex" --first-nonclone)"
  if [[ -z $row ]]; then
    echo "Missing symbol matching /$regex/ in $exe" >&2
    exit 1
  fi
  read -r a s n <<<"$row"
  dump_addr_sym "$exe" "$a" "$s" "$out"
  DUMPED_SYM="$n"
}

# Resolve a hot-loop callee reachable from a wrapper symbol (including GCC IPA clones,
# direct call/jmp by exact target address up to depth 3) whose disassembly matches
# insn_regex. Avoids depending on Nimony's internal tmp.N numbering (§10.2).
resolve_callee_with_insn() {
  local exe=$1 sym_file=$2 wrapper_regex=$3 insn_regex=$4 out=$5
  local -a queue=()
  mapfile -t queue < <("$V2_CHECKCODEGEN" sym-match "$sym_file" "$wrapper_regex" --addrs)
  if (( ${#queue[@]} == 0 )); then
    echo "Missing wrapper symbol matching /$wrapper_regex/ in $exe" >&2
    exit 1
  fi

  local -A sym_size=() sym_name=() seen=()
  local a s n
  while read -r a s n; do
    local norm
    norm="$(printf '%x' "0x$a")"
    sym_size[$norm]="$s"
    sym_name[$norm]="$n"
  done <"$sym_file"

  local -a norm_queue=()
  for a in "${queue[@]}"; do
    norm_queue+=("$(printf '%x' "0x$a")")
  done

  local depth=0 cur next
  while (( depth <= 3 && ${#norm_queue[@]} > 0 )); do
    local -a next_queue=()
    for cur in "${norm_queue[@]}"; do
      [[ -n $cur && -z ${seen[$cur]:-} && -n ${sym_size[$cur]:-} ]] || continue
      seen[$cur]=1
      dump_addr_sym "$exe" "$cur" "${sym_size[$cur]}" "$out.cand"
      if grep -Eq "$insn_regex" "$out.cand"; then
        mv "$out.cand" "$out"
        RESOLVED_SYM="${sym_name[$cur]}"
        return 0
      fi
      while IFS= read -r next; do
        [[ -n $next && -z ${seen[$next]:-} && -n ${sym_size[$next]:-} ]] && next_queue+=("$next")
      done < <("$V2_CHECKCODEGEN" branch-targets "$out.cand")
      rm -f "$out.cand"
    done
    norm_queue=("${next_queue[@]}")
    depth=$((depth + 1))
  done

  echo "Could not resolve callee from $wrapper_regex matching /$insn_regex/ in $exe" >&2
  exit 1
}

# Walk the ENTIRE transitive call graph reachable from root_regex (unlimited BFS
# over defined text symbols via direct call/jmp/j* targets):
#   - Fails if ANY reachable function contains ANY FMA instruction
#     (v?fn?m(add|sub)[0-9]+(ss|sd|ps|pd)).
#   - Fails if NO reachable function contains a non-fused scalar float32 multiply
#     (v?mulss), proving the actual dotOrdered leaf (roundedProduct) was inspected.
verify_callgraph_no_fma_and_mulss() {
  local exe=$1 sym_file=$2 root_regex=$3 out_prefix=$4
  local -a roots=()
  mapfile -t roots < <("$V2_CHECKCODEGEN" sym-match "$sym_file" "$root_regex" --addrs)
  if (( ${#roots[@]} == 0 )); then
    echo "Missing root symbol matching /$root_regex/ in $exe" >&2
    exit 1
  fi

  local -A sym_size=() sym_name=() seen=()
  local a s n
  while read -r a s n; do
    local norm
    norm="$(printf '%x' "0x$a")"
    sym_size[$norm]="$s"
    sym_name[$norm]="$n"
  done <"$sym_file"

  local -a queue=()
  for a in "${roots[@]}"; do
    queue+=("$(printf '%x' "0x$a")")
  done

  local visited=0 mulss_sym="" cur next
  while (( ${#queue[@]} > 0 )); do
    local -a next_queue=()
    for cur in "${queue[@]}"; do
      [[ -n $cur && -z ${seen[$cur]:-} && -n ${sym_size[$cur]:-} ]] || continue
      seen[$cur]=1
      visited=$((visited + 1))
      local cur_name="${sym_name[$cur]}"
      local asm_out="${out_prefix}-${cur}.s"
      dump_addr_sym "$exe" "$cur" "${sym_size[$cur]}" "$asm_out"

      if grep -Eq '\bv?fn?m(add|sub)[0-9]+(ss|sd|ps|pd)\b' "$asm_out"; then
        echo "FAIL [$V2_PROFILE]: FMA instruction found in reachable callee '$cur_name' from /$root_regex/!" >&2
        grep -m5 -E '\bv?fn?m(add|sub)[0-9]+(ss|sd|ps|pd)\b' "$asm_out" >&2
        exit 1
      fi
      if [[ -z $mulss_sym ]] && grep -Eq '\bv?mulss\b' "$asm_out"; then
        mulss_sym="$cur_name"
      fi

      while IFS= read -r next; do
        [[ -n $next && -z ${seen[$next]:-} && -n ${sym_size[$next]:-} ]] && next_queue+=("$next")
      done < <("$V2_CHECKCODEGEN" branch-targets "$asm_out")
    done
    queue=("${next_queue[@]}")
  done

  if [[ -z $mulss_sym ]]; then
    echo "FAIL [$V2_PROFILE]: No non-fused scalar mulss/vmulss found in $visited reachable callees from /$root_regex/!" >&2
    exit 1
  fi
  CALLGRAPH_VISITED="$visited"
  CALLGRAPH_MULSS_SYM="$mulss_sym"
}

# Walk the ENTIRE transitive call graph reachable from a max128 LTO entry point:
#   - Fails if ANY reachable callee is sf_probe_features/sf_probe_uncached/sf_read_xcr0
#     or any wide AVX2/AVX-512 kernel (*_avx2*, *_avx512*).
#   - In strict mode (C baseline LTO), fails if ANY reachable callee contains
#     ymm, zmm, cpuid, or xgetbv.
#   - In v3 mode (C static V3 LTO), fails if ANY reachable callee contains
#     zmm, cpuid, or xgetbv (and still forbids all *_avx2* / *_avx512* / probe callees).
#   - Fails if NO reachable callee matches required_xmm_regex (proving the 128-bit
#     SSE2/VEX-128 kernel was reached).
verify_callgraph_max128() {
  local exe=$1 sym_file=$2 root_regex=$3 required_xmm_regex=$4 mode=$5 out_prefix=$6
  local -a roots=()
  mapfile -t roots < <("$V2_CHECKCODEGEN" sym-match "$sym_file" "$root_regex" --addrs)
  if (( ${#roots[@]} == 0 )); then
    echo "Missing max128 root symbol matching /$root_regex/ in $exe" >&2
    exit 1
  fi

  local -A sym_size=() sym_name=() seen=()
  local a s n
  while read -r a s n; do
    local norm
    norm="$(printf '%x' "0x$a")"
    sym_size[$norm]="$s"
    sym_name[$norm]="$n"
  done <"$sym_file"

  local -a queue=()
  for a in "${roots[@]}"; do
    queue+=("$(printf '%x' "0x$a")")
  done

  local forbid_insn='\b(ymm[0-9]+|zmm[0-9]+|cpuid|xgetbv)\b'
  if [[ $mode == v3 ]]; then
    forbid_insn='\b(zmm[0-9]+|cpuid|xgetbv)\b'
  fi

  local visited=0 xmm_sym="" cur next
  while (( ${#queue[@]} > 0 )); do
    local -a next_queue=()
    for cur in "${queue[@]}"; do
      [[ -n $cur && -z ${seen[$cur]:-} && -n ${sym_size[$cur]:-} ]] || continue
      seen[$cur]=1
      visited=$((visited + 1))
      local cur_name="${sym_name[$cur]}"
      if [[ $cur_name =~ ^sf_probe_features|^sf_probe_uncached|^sf_read_xcr0|^sf_.*_(avx2|avx512) ]]; then
        echo "FAIL [$V2_PROFILE]: Forbidden wide/probe callee '$cur_name' reachable from max128 root /$root_regex/!" >&2
        exit 1
      fi
      local asm_out="${out_prefix}-${cur}.s"
      dump_addr_sym "$exe" "$cur" "${sym_size[$cur]}" "$asm_out"

      if grep -Eq "$forbid_insn" "$asm_out"; then
        echo "FAIL [$V2_PROFILE]: Forbidden wide/probe instruction ($mode) in reachable callee '$cur_name' from max128 root /$root_regex/!" >&2
        grep -m5 -E "$forbid_insn" "$asm_out" >&2
        exit 1
      fi
      if [[ -z $xmm_sym ]] && grep -Eq "$required_xmm_regex" "$asm_out"; then
        xmm_sym="$cur_name"
      fi

      while IFS= read -r next; do
        [[ -n $next && -z ${seen[$next]:-} && -n ${sym_size[$next]:-} ]] && next_queue+=("$next")
      done < <("$V2_CHECKCODEGEN" branch-targets "$asm_out")
    done
    queue=("${next_queue[@]}")
  done

  if [[ -z $xmm_sym ]]; then
    echo "FAIL [$V2_PROFILE]: No 128-bit xmm kernel matching /$required_xmm_regex/ found in $visited reachable callees from max128 root /$root_regex/!" >&2
    exit 1
  fi
  CALLGRAPH_VISITED="$visited"
  CALLGRAPH_XMM_SYM="$xmm_sym"
}

check_dot_loop_accum() {
  local asm_file=$1 reg=$2
  "$V2_CHECKCODEGEN" dot-accum "$asm_file" "$reg"
}

run_profile_codegen() {
  local profile=$1
  v2_load_profile "$profile"
  if (( ! V2_PROFILE_AVAILABLE )); then
    echo "Profile $profile binary not available" >&2
    exit 1
  fi
  v2_ensure_checkcodegen
  v2_print_profile_header

  local work="$V2_BUILD_ROOT/codegen/${V2_PROFILE}-${V2_EXPECTED_SHA:0:8}"
  mkdir -p "$work/bin" "$work/cache" "$work/log" "$work/asm"

  local probe_nim="$work/v2_codegen_probe.nim"
  cat >"$probe_nim" <<'NIM'
## V2 codegen verification client covering bytes, f32, half, and simdLoop.
import std/[assertions, syncio]
import simdfony
import simdfony/half
import simdfony/loops

proc cgFind*(x: openArray[byte]; k: byte): int {.noinline.} =
  findByte(x, 0, k)

proc cgFindMax128*(x: openArray[byte]; k: byte): int {.noinline.} =
  findByteWith(max128, x, 0, k)

proc cgCount*(x: openArray[byte]; k: byte): int {.noinline.} =
  countByte(x, 0, k)

proc cgAscii*(x: openArray[byte]): bool {.noinline.} =
  isAscii(x, 0)

proc cgKeepNe*(x: var openArray[byte]; k: byte): int {.noinline.} =
  keepBytes[byteNe](x, k)

proc cgAxpy*(y: var openArray[float32]; x: openArray[float32]; a: float32) {.noinline.} =
  axpy(y, x, a)

proc cgDotFast*(x, y: openArray[float32]): float32 {.noinline.} =
  dotFast(x, y)

proc cgDotOrdered*(x, y: openArray[float32]): float32 {.noinline.} =
  dotOrdered(x, y)

func cgLinearLoop*(d: var openArray[float32]; a, b: openArray[float32]; k: float32) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i] * k + b[i]

proc cgHalfOps*(dst: var openArray[uint16]; fdst: var openArray[float32];
                a, b: openArray[uint16]; src: openArray[float32]) {.noinline.} =
  fromHalfBitsInto(fdst, a)
  toHalfBitsInto(dst, src)
  addHalfInto(dst, a, b)
  subHalfInto(dst, a, b)
  mulHalfInto(dst, a, b)
  divHalfInto(dst, a, b)

proc main() =
  var bytes = default(array[131, byte])
  for i in 0 ..< bytes.len:
    bytes[i] = byte((i mod 50) + 40)
  bytes[97] = 0x22'u8
  assert cgFind(bytes, 0x22'u8) == 97
  assert cgFindMax128(bytes, 0x22'u8) == 97
  assert cgCount(bytes, 0x22'u8) == 1
  assert cgAscii(bytes)
  let kept = cgKeepNe(bytes, 0x22'u8)
  assert kept == 130

  var x, y, d = default(array[65, float32])
  for i in 0 ..< 65:
    x[i] = float32((i mod 7) + 1)
    y[i] = float32((i mod 5) + 2)
  cgAxpy(y, x, 2'f32)
  assert cgDotFast(x, x) > 0'f32
  assert cgDotOrdered(x, x) > 0'f32
  cgLinearLoop(d, x, y, 3'f32)
  assert d[0] == x[0] * 3'f32 + y[0]

  var h1, h2, hdst = default(array[16, uint16])
  var fdst, fsrc = default(array[16, float32])
  for i in 0 ..< 16:
    fsrc[i] = float32(i + 1)
    h1[i] = toHalfBits(float32(i + 2))
    h2[i] = toHalfBits(2'f32)
  cgHalfOps(hdst, fdst, h1, h2, fsrc)
  assert fdst[0] == 2'f32
  echo "codegen probe ok"

main()
NIM

  compile_probe() {
    local tag=$1 backend=$2
    shift 2
    local hdr_hash key
    hdr_hash="$(v2_headers_hash "$SIMDFONY_SRC")"
    key="$(v2_hash_text "${V2_PROFILE}|${V2_BIN_HASH}|${SIMDFONY_SRC}|${hdr_hash}|${tag}|${backend}|$*")"
    CG_EXE="$work/bin/${tag}-${key}"
    local cache="$work/cache/${tag}-${key}.cache"
    local log="$work/log/${tag}-${key}.log"
    export XDG_CACHE_HOME="$V2_BUILD_ROOT/xdg/${V2_PROFILE}-${V2_EXPECTED_SHA:0:8}-${V2_PATCH_ID}-${V2_BIN_HASH}-vec"
    mkdir -p "$XDG_CACHE_HOME"
    rm -rf "$cache" "$CG_EXE" "$log"
    if ! "$V2_NIMONY" "$backend" -d:release --silentMake "--path:$SIMDFONY_SRC" \
        --nimcache:"$cache" -o:"$CG_EXE" "$@" "$probe_nim" >"$log" 2>&1; then
      echo "BUILD FAIL [$V2_PROFILE $tag]:" >&2
      cat "$log" >&2
      exit 1
    fi
  }

  # 1. Native amd64 baseline: SSE2 hot loops, zero AVX/POPCNT/SSE4.1, passes QEMU Conroe.
  echo "[$V2_PROFILE] codegen: native amd64 baseline"
  compile_probe "native-base" n
  index_symbols "$CG_EXE" "$work/asm/n-base.syms"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/n-base.syms" '^cgAxpy[.]' '\b(mulps|addps)\b' "$work/asm/n-base-axpy.s"
  grep -m1 -w mulps "$work/asm/n-base-axpy.s" >/dev/null
  grep -m1 -w addps "$work/asm/n-base-axpy.s" >/dev/null
  echo "  native baseline axpy : $RESOLVED_SYM (mulps/addps ok)"

  resolve_callee_with_insn "$CG_EXE" "$work/asm/n-base.syms" '^cgDotFast[.]' '\b(mulps|addps)\b' "$work/asm/n-base-dot.s"
  grep -m1 -w mulps "$work/asm/n-base-dot.s" >/dev/null
  grep -m1 -w addps "$work/asm/n-base-dot.s" >/dev/null
  echo "  native baseline dot  : $RESOLVED_SYM (mulps/addps ok)"

  resolve_callee_with_insn "$CG_EXE" "$work/asm/n-base.syms" '^cgLinearLoop[.]' '\b(mulps|addps)\b' "$work/asm/n-base-loop.s"
  grep -m1 -w mulps "$work/asm/n-base-loop.s" >/dev/null
  grep -m1 -w addps "$work/asm/n-base-loop.s" >/dev/null
  echo "  native baseline loop : $RESOLVED_SYM (mulps/addps ok)"

  # Baseline native binary must not emit AVX/AVX2/AVX-512/POPCNT/SSE4.1 instructions.
  objdump -d -Mintel --no-show-raw-insn "$CG_EXE" >"$work/asm/n-base-full.s"
  if grep -Eq '\b(ymm[0-9]+|zmm[0-9]+|popcnt|roundss|roundps|vmovups|vmulps|vaddps)\b' "$work/asm/n-base-full.s"; then
    echo "FAIL [$V2_PROFILE]: forbidden post-SSE2 instruction in native baseline binary!" >&2
    grep -m5 -E '\b(ymm[0-9]+|zmm[0-9]+|popcnt|roundss|roundps|vmovups|vmulps|vaddps)\b' "$work/asm/n-base-full.s" >&2
    exit 1
  fi
  echo "  native baseline ISA  : zero forbidden AVX/POPCNT/SSE4.1 instructions"
  if [[ -n $QEMU_X86 && -x $QEMU_X86 ]]; then
    "$QEMU_X86" -cpu Conroe "$CG_EXE" >/dev/null
    echo "  native baseline Conroe QEMU: ok"
  fi

  # 2. C amd64 baseline: SSE2 baseline + reachable AVX2/AVX-512/VBMI2 multi-target + no-FMA dotOrdered.
  echo "[$V2_PROFILE] codegen: C amd64 baseline (GCC)"
  compile_probe "c-base" c "--cc:$GCC"
  index_symbols "$CG_EXE" "$work/asm/c-base.syms"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgFind_' 'pcmpeqb[ \t]+xmm' "$work/asm/c-base-find.s"
  grep -m1 -E 'pmovmskb[ \t]+[^,]*,xmm' "$work/asm/c-base-find.s" >/dev/null
  echo "  C baseline findByte  : $RESOLVED_SYM (pcmpeqb/pmovmskb xmm ok)"

  # Multi-target AVX2 (ymm) and AVX-512 (zmm) dispatch symbols reachable from public wrappers.
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgFind_' 'vpcmpeqb.*ymm' "$work/asm/c-base-find-avx2.s"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgFind_' 'vpcmp.*zmm' "$work/asm/c-base-find-avx512.s"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgCount_' 'vpcmpeqb.*ymm' "$work/asm/c-base-count-avx2.s"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgCount_' 'vpcmp.*zmm' "$work/asm/c-base-count-avx512.s"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgAscii_' 'vpmovmskb.*ymm' "$work/asm/c-base-ascii-avx2.s"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgAscii_' '(vpcmp|vpmovb2m).*zmm' "$work/asm/c-base-ascii-avx512.s"

  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgAxpy_' 'v(mul|fmadd[0-9]+)ps.*ymm' "$work/asm/c-base-axpy-avx2.s"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgAxpy_' 'v(mul|fmadd[0-9]+)ps.*zmm' "$work/asm/c-base-axpy-avx512.s"

  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgDotFast_' 'v(mul|fmadd[0-9]+)ps.*ymm' "$work/asm/c-base-dot-avx2.s"
  check_dot_loop_accum "$work/asm/c-base-dot-avx2.s" ymm
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgDotFast_' 'v(mul|fmadd[0-9]+)ps.*zmm' "$work/asm/c-base-dot-avx512.s"
  check_dot_loop_accum "$work/asm/c-base-dot-avx512.s" zmm

  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgKeepNe_' 'vpcompressb[ \t]+zmm' "$work/asm/c-base-keep-ne.s"
  echo "  C baseline multi-ISA : AVX2 (ymm), AVX-512 (zmm), VBMI2 ($RESOLVED_SYM) reachable & verified"

  # simdLoop C multi-target: resolve ymm and zmm callees directly from cgLinearLoop.
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgLinearLoop_' 'v(mul|fmadd[0-9]+)ps.*ymm' "$work/asm/c-base-loop-ymm.s"
  echo "  C simdLoop AVX2      : $RESOLVED_SYM (ymm ok)"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-base.syms" '^cgLinearLoop_' 'v(mul|fmadd[0-9]+)ps.*zmm' "$work/asm/c-base-loop-zmm.s"
  echo "  C simdLoop AVX-512   : $RESOLVED_SYM (zmm ok)"

  # dotOrdered must never emit FMA anywhere in its transitive call graph,
  # and MUST emit non-fused scalar mulss/vmulss in its reachable leaf (roundedProduct).
  verify_callgraph_no_fma_and_mulss "$CG_EXE" "$work/asm/c-base.syms" '^cgDotOrdered_' "$work/asm/c-base-dot-ordered"
  echo "  C dotOrdered no-FMA  : ok (0 FMA across $CALLGRAPH_VISITED reachable callees; mulss in $CALLGRAPH_MULSS_SYM)"

  "$CG_EXE" >/dev/null
  echo "  C baseline host exec : ok"

  if [[ -n $ZIG && -x $ZIG && -n $QEMU_X86 && -x $QEMU_X86 ]]; then
    local musl_cc="$work/x86-musl-cc"
    cat >"$musl_cc" <<SH
#!/bin/sh
exec "$ZIG" cc -target x86_64-linux-musl -mcpu=x86_64 -Wno-unknown-warning-option "\$@"
SH
    chmod +x "$musl_cc"
    export ZIG_GLOBAL_CACHE_DIR="$V2_BUILD_ROOT/zig-cache"
    mkdir -p "$ZIG_GLOBAL_CACHE_DIR"
    compile_probe "c-base-musl" c "--cc:$musl_cc"
    "$QEMU_X86" -cpu Conroe "$CG_EXE" >/dev/null
    echo "  C baseline Conroe QEMU (static musl): ok"
  fi

  # 3. C amd64 static V3 (profile-appropriate flags; no -d:simdfonyV3 needed for V2!).
  echo "[$V2_PROFILE] codegen: C amd64 static V3 (${V2_V3_FLAGS[*]})"
  compile_probe "c-v3" c "--cc:$GCC" "${V2_V3_FLAGS[@]}"
  index_symbols "$CG_EXE" "$work/asm/c-v3.syms"

  # Under static V3 (where -march=x86-64-v3 enables FMA), dotOrdered MUST STILL have
  # zero FMA across its entire transitive call graph and keep non-fused vmulss.
  verify_callgraph_no_fma_and_mulss "$CG_EXE" "$work/asm/c-v3.syms" '^cgDotOrdered_' "$work/asm/c-v3-dot-ordered"
  echo "  C V3 dotOrdered no-FMA: ok (0 FMA across $CALLGRAPH_VISITED reachable callees; vmulss in $CALLGRAPH_MULSS_SYM)"

  # Check AVX-512 FP16 ops on GCC>=12 via reachable cgHalfOps callees.
  if (( $(gcc -dumpversion | cut -d. -f1) >= 12 )); then
    local hop
    for hop in add sub mul div; do
      resolve_callee_with_insn "$CG_EXE" "$work/asm/c-v3.syms" '^cgHalfOps_' "v${hop}ph[ \t]+xmm" "$work/asm/c-v3-fp16-$hop.s"
    done
  fi
  echo "  C V3 FP16 ops        : ok"
  if v2_host_supports_v3; then
    "$CG_EXE" >/dev/null
    echo "  C V3 host execution  : ok"
  fi

  # 3a. Dedicated max128 ceiling verification client (calls ONLY public *With(max128, ...)
  #     on 256-byte / 256-float inputs, NEVER autoSelect/max256/max512):
  #     - Whole-program LTO (-flto) transitive call-graph BFS on BOTH C baseline and C V3
  #       proves ZERO sf_probe_features/avx2/avx512 callees and ZERO cpuid/xgetbv/zmm
  #       (and ZERO ymm on baseline) reachable from cgMax128FindByte, cgMax128ScanUntil,
  #       cgMax128Axpy, cgMax128DotFast — works even with QEMU_X86_64=""!
  #     - -d:simdfonyTracePlan host check asserts <=128-bit paths (scanBlock16, f32Block4)
  #       and probeCalls == 0 on 256-byte / 256-float inputs.
  #     - When zig + qemu-x86_64 are available, static musl builds ALSO verify Nehalem
  #       execution and cpu max -d in_asm (0 ymm/zmm/cpuid executed at runtime).
  local max128_nim="$work/v2_max128_probe.nim"
  cat >"$max128_nim" <<'NIM'
import std/[assertions, syncio]
import simdfony
import simdfony/private/[facts, plan, bytesImpl, scanImpl]

proc cgMax128FindByte*(x: openArray[byte]; k: byte): int {.noinline.} =
  findByteWith(max128, x, 0, k)

proc cgMax128ScanUntil*(x: openArray[byte]; a, b, below: byte): ByteRun {.noinline.} =
  scanUntil2OrBelowWith(max128, x, 0, a, b, below)

proc cgMax128Axpy*(y: var openArray[float32]; x: openArray[float32]; a: float32) {.noinline.} =
  axpyWith(max128, y, x, a)

proc cgMax128DotFast*(x, y: openArray[float32]): float32 {.noinline.} =
  dotFastWith(max128, x, y)

proc main() =
  var bytes = default(array[256, byte])
  for i in 0 ..< bytes.len:
    bytes[i] = byte((i mod 50) + 40)
  bytes[241] = 0x22'u8
  assert cgMax128FindByte(bytes, 0x22'u8) == 241
  let run = cgMax128ScanUntil(bytes, 0x22'u8, 0x5c'u8, 0x20'u8)
  assert run.stop == 241 and not run.nonAscii

  var x, y = default(array[256, float32])
  for i in 0 ..< 256:
    x[i] = float32((i mod 7) + 1)
    y[i] = float32((i mod 5) + 2)
  let y0 = y[0]
  cgMax128Axpy(y, x, 2.0'f32)
  assert y[0] == y0 + 2.0'f32 * x[0]
  assert cgMax128DotFast(x, y) > 0.0'f32

  when defined(simdfonyTracePlan):
    var t = default(PlanTrace)
    let r1 = traceFindByte(t, max128, bytes, 0, 0x22'u8)
    assert r1 == 241 and t.lastPathId == ord(scanBlock16) and t.probeCalls == 0
    t.reset()
    let r2 = traceScanUntil2OrBelow(t, max128, bytes, 0, 0x22'u8, 0x5c'u8, 0x20'u8)
    assert r2.stop == 241 and t.lastPathId == ord(scanBlock16) and t.probeCalls == 0
    t.reset()
    let pAxpy = traceF32(t, currentBuild, cpuAvx512Vbmi2, max128, 256, f32OpAxpy)
    assert pAxpy == f32Block4 and t.lastPathId == ord(f32Block4) and t.probeCalls == 0
    t.reset()
    let pDot = traceF32(t, currentBuild, cpuAvx512Vbmi2, max128, 256, f32OpDotFast)
    assert pDot == f32Block4 and t.lastPathId == ord(f32Block4) and t.probeCalls == 0

  echo "max128 probe ok"

main()
NIM
  local orig_probe="$probe_nim"
  probe_nim="$max128_nim"

  local gcc_lto_cc="$work/gcc-lto-cc"
  cat >"$gcc_lto_cc" <<SH
#!/bin/sh
exec "$GCC" -flto "\$@"
SH
  chmod +x "$gcc_lto_cc"

  compile_probe "c-base-max128" c "--cc:$gcc_lto_cc" -d:simdfonyTracePlan
  index_symbols "$CG_EXE" "$work/asm/c-base-max128.syms"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-base-max128.syms" '^cgMax128FindByte_' 'v?pmovmskb[ \t]+[^,]*,xmm' strict "$work/asm/c-base-max128-find"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-base-max128.syms" '^cgMax128ScanUntil_' 'v?pmovmskb[ \t]+[^,]*,xmm' strict "$work/asm/c-base-max128-scan"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-base-max128.syms" '^cgMax128Axpy_' 'v?(mul|add|fmadd[0-9]+)ps.*xmm' strict "$work/asm/c-base-max128-axpy"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-base-max128.syms" '^cgMax128DotFast_' 'v?(mul|add|fmadd[0-9]+)ps.*xmm' strict "$work/asm/c-base-max128-dot"
  "$CG_EXE" >/dev/null
  echo "  C baseline max128    : ok (4/4 LTO call-graph BFS 0 ymm/zmm/cpuid/probe + PlanTrace probeCalls=0)"

  compile_probe "c-v3-max128" c "--cc:$gcc_lto_cc" "${V2_V3_FLAGS[@]}" -d:simdfonyTracePlan
  index_symbols "$CG_EXE" "$work/asm/c-v3-max128.syms"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-v3-max128.syms" '^cgMax128FindByte_' 'v?pmovmskb[ \t]+[^,]*,xmm' v3 "$work/asm/c-v3-max128-find"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-v3-max128.syms" '^cgMax128ScanUntil_' 'v?pmovmskb[ \t]+[^,]*,xmm' v3 "$work/asm/c-v3-max128-scan"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-v3-max128.syms" '^cgMax128Axpy_' 'v?(mul|add|fmadd[0-9]+)ps.*xmm' v3 "$work/asm/c-v3-max128-axpy"
  verify_callgraph_max128 "$CG_EXE" "$work/asm/c-v3-max128.syms" '^cgMax128DotFast_' 'v?(mul|add|fmadd[0-9]+)ps.*xmm' v3 "$work/asm/c-v3-max128-dot"
  if v2_host_supports_v3; then
    "$CG_EXE" >/dev/null
  fi
  echo "  C V3 max128 ceiling  : ok (4/4 LTO call-graph BFS 0 zmm/cpuid/avx2/avx512/probe + PlanTrace probeCalls=0)"

  if [[ -n $ZIG && -x $ZIG && -n $QEMU_X86 && -x $QEMU_X86 ]]; then
    local musl_cc="$work/x86-musl-cc"
    compile_probe "c-base-max128-musl" c "--cc:$musl_cc" -d:simdfonyTracePlan
    "$QEMU_X86" -cpu Nehalem "$CG_EXE" >/dev/null
    local text_range qtrace
    LC_ALL=C objdump -h "$CG_EXE" >"$work/asm/c-base-max128-musl.hdrs"
    text_range="$("$V2_CHECKCODEGEN" text-range "$work/asm/c-base-max128-musl.hdrs")"
    qtrace="$work/asm/c-base-max128-qemu-max.log"
    "$QEMU_X86" -cpu max -d in_asm -dfilter "$text_range" -D "$qtrace" "$CG_EXE" >/dev/null
    if grep -Eq '\b(ymm[0-9]+|zmm[0-9]+|cpuid|xgetbv)\b' "$qtrace"; then
      echo "FAIL [$V2_PROFILE]: baseline max128 executed forbidden ymm/zmm/cpuid/xgetbv under qemu-x86_64 -cpu max!" >&2
      grep -m5 -E '\b(ymm[0-9]+|zmm[0-9]+|cpuid|xgetbv)\b' "$qtrace" >&2
      exit 1
    fi
    grep -Eq 'pmovmskb.*xmm' "$qtrace" || { echo "FAIL [$V2_PROFILE]: baseline max128 did not execute 128-bit pmovmskb xmm under QEMU!" >&2; exit 1; }
    grep -Eq '(mul|add)ps.*xmm' "$qtrace" || { echo "FAIL [$V2_PROFILE]: baseline max128 did not execute 128-bit mulps/addps xmm under QEMU!" >&2; exit 1; }

    local musl_v3_cc="$work/x86-musl-v3-cc"
    cat >"$musl_v3_cc" <<SH
#!/usr/bin/env bash
set -euo pipefail
args=()
for a in "\$@"; do
  [[ \$a == "-march=x86-64-v3" ]] && continue
  args+=("\$a")
done
exec "$ZIG" cc -target x86_64-linux-musl -mcpu=x86_64_v3 -Wno-unknown-warning-option "\${args[@]}"
SH
    chmod +x "$musl_v3_cc"
    compile_probe "c-v3-max128-musl" c "--cc:$musl_v3_cc" "${V2_V3_FLAGS[@]}" -d:simdfonyTracePlan
    local sf_ranges
    LC_ALL=C nm -S --defined-only "$CG_EXE" >"$work/asm/c-v3-max128-musl.nm"
    sf_ranges="$("$V2_CHECKCODEGEN" sf-ranges "$work/asm/c-v3-max128-musl.nm")"
    qtrace="$work/asm/c-v3-max128-qemu-max.log"
    "$QEMU_X86" -cpu max -d in_asm -dfilter "$sf_ranges" -D "$qtrace" "$CG_EXE" >/dev/null
    if grep -Eq '\b(ymm[0-9]+|zmm[0-9]+|cpuid|xgetbv)\b' "$qtrace"; then
      echo "FAIL [$V2_PROFILE]: static V3 max128 executed forbidden ymm/zmm/cpuid/xgetbv under qemu-x86_64 -cpu max!" >&2
      grep -m5 -E '\b(ymm[0-9]+|zmm[0-9]+|cpuid|xgetbv)\b' "$qtrace" >&2
      exit 1
    fi
    grep -Eq 'v?pmovmskb.*xmm' "$qtrace" || { echo "FAIL [$V2_PROFILE]: static V3 max128 did not execute 128-bit pmovmskb xmm under QEMU!" >&2; exit 1; }
    grep -Eq 'v?(mul|add|fmadd[0-9]+)ps.*xmm' "$qtrace" || { echo "FAIL [$V2_PROFILE]: static V3 max128 did not execute 128-bit f32 xmm under QEMU!" >&2; exit 1; }
    echo "  C max128 QEMU        : ok (Nehalem pass + baseline & V3 cpu max in_asm 0 ymm/zmm/cpuid, xmm verified)"
  fi
  probe_nim="$orig_probe"

  # 3b. Dedicated minimal static-only F16C Pack conversion client (NEVER imports/calls
  #     dynamic fromHalfBitsInto/toHalfBitsInto slices). Verifies vcvtph2ps/vcvtps2ph
  #     strictly inside functions reachable from cgStaticFromHalf / cgStaticToHalf.
  local static_f16c_nim="$work/v2_static_f16c_probe.nim"
  cat >"$static_f16c_nim" <<'NIM'
import std/[assertions, syncio]
import simdfony/packs
import simdfony/half

proc cgStaticFromHalf*(src: Pack[8, uint16]): Pack[8, float32] {.noinline.} =
  fromHalfBits(src)

proc cgStaticToHalf*(src: Pack[8, float32]): Pack[8, uint16] {.noinline.} =
  toHalfBits(src)

proc main() =
  var f = default(array[8, float32])
  for i in 0 ..< 8:
    f[i] = float32(i + 1)
  let fp = load(F32x8, f, 0)
  let hp = cgStaticToHalf(fp)
  let back = cgStaticFromHalf(hp)
  assert back[0] == 1'f32 and back[7] == 8'f32
  echo "static f16c ok"

main()
NIM
  probe_nim="$static_f16c_nim"
  compile_probe "c-v3-static-f16c" c "--cc:$GCC" "${V2_V3_FLAGS[@]}"
  probe_nim="$orig_probe"
  index_symbols "$CG_EXE" "$work/asm/c-v3-static-f16c.syms"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-v3-static-f16c.syms" '^cgStaticFromHalf_' 'vcvtph2ps[ \t]+ymm' "$work/asm/c-v3-static-fromhalf.s"
  local from_sym="$RESOLVED_SYM"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/c-v3-static-f16c.syms" '^cgStaticToHalf_' 'vcvtps2ph.*ymm' "$work/asm/c-v3-static-tohalf.s"
  local to_sym="$RESOLVED_SYM"
  echo "  C V3 static Pack F16C: fromHalf=$from_sym (vcvtph2ps ymm), toHalf=$to_sym (vcvtps2ph ymm)"
  if v2_host_supports_v3; then
    "$CG_EXE" >/dev/null
    echo "  C V3 static F16C exec: ok"
  fi

  # 4. Native amd64 static V3 (profile-appropriate flags).
  echo "[$V2_PROFILE] codegen: native amd64 static V3 (${V2_V3_FLAGS[*]})"
  compile_probe "native-v3" n "${V2_V3_FLAGS[@]}"
  index_symbols "$CG_EXE" "$work/asm/n-v3.syms"
  resolve_callee_with_insn "$CG_EXE" "$work/asm/n-v3.syms" '^cgLinearLoop[.]' '\bv?(mul|add|fmadd[0-9]+)ps\b.*ymm' "$work/asm/n-v3-loop.s"
  echo "  native V3 loop       : $RESOLVED_SYM (ymm AVX2/FMA ok)"
  if v2_host_supports_v3; then
    "$CG_EXE" >/dev/null
    echo "  native V3 host exec  : ok"
  fi
}

for p in "${PROFILES[@]}"; do
  run_profile_codegen "$p"
done

echo "V2 codegen checks PASSED (${PROFILES[*]}, src=$SIMDFONY_SRC)"
