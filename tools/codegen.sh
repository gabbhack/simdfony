#!/usr/bin/env bash
# Disassemble, never execute a binary just because it targeted a newer CPU.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# Require exactly one match. A match in a test helper, another kernel or
# compiler runtime is not evidence that the desired loop was optimized.
inspect() {
  local prefix=$1 out=$2
  local -a matches
  mapfile -t matches < <(nm "$exe" | awk -v prefix="^$prefix" '$3 ~ prefix {print $3}')
  if (( ${#matches[@]} != 1 )); then
    echo "Expected one $prefix in $exe, found ${#matches[@]}" >&2; exit 1
  fi
  objdump -d -Mintel --no-show-raw-insn --disassemble="${matches[0]}" "$exe" >"$out"
}
compile() {
  local name=$1 src=$2; shift 2
  exe="$PWD/build/cg-$name"
  "${NIMONY:-nimony}" "$@" --silentMake --path:src -d:release --nimcache:"$exe.cache" -o:"$exe" "tests/$src.nim"
}
compile native kernels n
for op in nativeDot nativeAxpy; do
  inspect "$op" "$exe-$op.s"
  grep -m1 -w mulps "$exe-$op.s"
  grep -m1 -w addps "$exe-$op.s"
done
for isa in sse2 avx2; do
  args=(); reg=xmm
  if [[ $isa == avx2 ]]; then args=(--cpu:x86v3 -d:simdfonyV3); reg=ymm; fi
  compile "$isa" kernels c --cc:gcc "${args[@]}"
  for op in findByte countByte isAscii; do
    inspect "${op}_1_ker" "$exe-$op.s"
    grep -m1 -E "v?pcmpeqb +$reg" "$exe-$op.s"
    grep -m1 -E "v?pmovmskb +[^,]*,$reg" "$exe-$op.s"
  done
done

compile runtime runtime c --cc:gcc
for op in find count ascii dot axpy; do
  case $op in
    find|count) public=${op}Byte ;;
    ascii) public=isAscii ;;
    *) public=$op ;;
  esac
  # Follow the public entry (and its optional contract body) to each ISA.
  for name in $(nm "$exe" | awk -v p="^${public}(X60Qbody)?_0_dis" '$3 ~ p {print $3}'); do
    objdump -d -Mintel --disassemble="$name" "$exe"
  done >"$exe-$op.s"
  for width in 32 64; do
    reg=ymm; if [[ $width == 64 ]]; then reg=zmm; fi
    symbol="${op}${width}_"
    if [[ $op == dot ]]; then symbol="sf_dot$width"; fi
    grep -m1 -E "(call|jmp) +[0-9a-f]+ <${symbol}" "$exe-$op.s"
    inspect "$symbol" "$exe-$op$width.s"
    case $op in
      dot)
        # Only the first loop processes full blocks. A packed multiply
        # in a compiler-generated cleanup loop proves nothing about it.
        awk -v reg="$reg" '
          $1 ~ /^[0-9a-f]+:$/ { line[$1] = NR }
          $2 == "vmulps" && $3 ~ reg { mul = NR }
          $2 == "vaddps" && $3 ~ reg { add = NR }
          $2 ~ /^vfmadd[0-9]+ps$/ && $3 ~ reg { fused = NR }
          $2 ~ /^j/ && ($3 ":") in line {
            start = line[$3 ":"]
            ok = fused >= start || (mul >= start && add >= start)
            exit
          }
          END { if (!ok) {print "Missing " reg " dot accumulation in " FILENAME; exit 1} }
        ' "$exe-$op$width.s"
        continue ;;
      axpy) insn='v(mul|fmadd[0-9]+)ps' ;;
      ascii) insn='vpcmp(eq|[a-z]*)u?b' ;;
      *) insn=vpcmpeqb ;;
    esac
    grep -m1 -E "$insn .*$reg" "$exe-$op$width.s"
  done
done

# A wider build preference must not leak into the 128-bit dispatch branch.
cat >build/v4-cc <<'SH'
#!/bin/sh
exec gcc -march=x86-64-v4 "$@"
SH
chmod +x build/v4-cc
for v in 3 4; do
  args=(--cc:gcc --cpu:x86v3)
  if [[ $v == 4 ]]; then args=(--cc:"$PWD/build/v4-cc"); fi
  compile "ceiling$v" runtime c "${args[@]}" "-d:simdfonyV$v"
  for op in findByte countByte isAscii; do
    inspect "${op}_0_dis" "$exe-$op.s"
    grep -m1 -E 'v?pmovmskb +[^,]*,xmm' "$exe-$op.s"
  done
done

# Pin the check to the SIMD plugin's affine() specializations in userkernels.
# genSym names are an implementation detail of the compiler in nimony.rev.
exe="$PWD/build/cg-plugin"
"${NIMONY:-nimony}" c -d:release --cc:gcc --path:src --nimcache:"$exe.cache" \
  --silentMake -o:"$exe" tests/multiversion.nim
for id in 2 3; do
  reg=ymm; if [[ $id == 3 ]]; then reg=zmm; fi
  # Two modules start with the same specialization: hand-written simdMap
  # (userkernels) and the simdLoop lift (userloops). Check both functions.
  mapfile -t names < <(nm "$exe" | awk -v prefix="^tmp_${id}_use" '$3 ~ prefix {print $3}')
  [[ ${#names[@]} == 2 ]]
  for name in "${names[@]}"; do
    objdump -d -Mintel --disassemble="$name" "$exe" >"$exe-$name.s"
    grep -m1 -E "v(mul|fmadd[0-9]+)ps .*$reg" "$exe-$name.s"
  done
done

exe="$PWD/build/cg-half"
"${NIMONY:-nimony}" c -d:release --cc:gcc --path:src --nimcache:"$exe.cache" \
  --cpu:x86v3 -d:simdfonyV3 --silentMake -o:"$exe" tests/half.nim
objdump -d -Mintel "$exe" >"$exe.s"
grep -m1 -E 'vcvtph2ps +ymm' "$exe.s"
grep -m1 -E 'vcvtps2ph .*ymm' "$exe.s"
# AVX-512 FP16 is independent of F16C and normally absent on CI runners.
if (( $(gcc -dumpversion | cut -d. -f1) >= 12 )); then
  for op in add sub mul div; do grep -m1 -E "v${op}ph +xmm" "$exe.s"; done
fi

# Both userkernels.affine and userloops.linear have a tmp.1 specialization.
# Anchor the module suffix to the exported simdLoop, not the manual simdMap.
compile native-plugin multiversion n
mapfile -t modules < <(nm "$exe" | awk '$3 ~ /^linear[.][0-9]+[.]use/ {
  sub(/^linear[.][0-9]+[.]/, "", $3); print $3
}')
[[ ${#modules[@]} == 1 ]]
inspect "tmp[.]1[.]${modules[0]}$" "$exe.s"
grep -m1 -w mulps "$exe.s"
grep -m1 -w addps "$exe.s"

# Even noinline functions can be cloned for constant-length benchmarks.
# Require one SSE2 reference for all sizes, including with assertions off.
reference() {
  local name=$1 symbol=$2
  exe="$PWD/build/cg-$name"
  "${NIMONY:-nimony}" c --silentMake --cc:gcc --path:src --nimcache:"$exe.cache" \
    -d:release -d:noAssertions -o:"$exe" "bench/$name.nim"
  inspect "$symbol([.]|$)" "$exe.s"
}
reference search sf_sse2
grep -m1 -w pcmpeqb "$exe.s"
# Test the iterator kernels themselves, not the manual controls alongside them.
for op in iterScalar iterMask iterActive; do
  inspect "${op}_0_sea" "$exe-$op.s"
  # The first backward jump closes the full-pack loop. Masked searches also
  # emits this pair in its zero-padded tail, which must not count.
  awk '
    $1 ~ /^[0-9a-f]+:$/ { line[$1] = NR }
    $2 == "pcmpeqb" && $3 ~ /^xmm/ { cmp = NR }
    $2 == "pmovmskb" && $3 ~ /,xmm/ { mask = NR }
    $2 ~ /^j/ && ($3 ":") in line {
      start = line[$3 ":"]
      ok = cmp >= start && mask >= start
      exit
    }
    END { if (!ok) {print "Missing pcmpeqb/pmovmskb in full-pack loop of " FILENAME; exit 1} }
  ' "$exe-$op.s"
done
reference numeric sf_affine
grep -m1 -w mulps "$exe.s"
grep -m1 -w addps "$exe.s"
reference loops sf_blend
grep -m1 -w mulps "$exe.s"
grep -m1 -w addps "$exe.s"
