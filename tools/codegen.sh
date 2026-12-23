#!/usr/bin/env bash
# Disassemble, never execute a binary just because it targeted a newer CPU.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
inspect() {
  local name=$1; shift
  local exe="$PWD/build/cg-$name"
  "${NIMONY:-nimony}" "$@" --silentMake --path:src -d:release --nimcache:"$exe.cache" -o:"$exe" tests/kernels.nim
  objdump -d -Mintel "$exe" >"$exe.s"
  if [[ $name == native ]]; then
    grep -m1 -E '\bmulps\b' "$exe.s"
    grep -m1 -E '\baddps\b' "$exe.s"
  else
    local reg=xmm
    if [[ $name == avx2 ]]; then reg=ymm; fi
    grep -m1 -E "v?pcmpeqb +$reg" "$exe.s"
    grep -m1 -E "v?pmovmskb +[^,]*,$reg" "$exe.s"
  fi
}
inspect native n
inspect sse2 c --cc:gcc
inspect avx2 c --cc:gcc --cpu:x86v3 -d:simdfonyV3
# Verify the named kernels rather than an unrelated vectorized loop.
exe="$PWD/build/cg-runtime"
"${NIMONY:-nimony}" c -d:release --cc:gcc --path:src --nimcache:"$exe.cache" \
  --silentMake -o:"$exe" tests/runtime.nim
for width in 32 64; do
  name=$(nm "$exe" | awk -v prefix="^find${width}_" '$3 ~ prefix {print $3}' | head -1)
  [[ -n "$name" ]]
  reg=ymm; if [[ $width == 64 ]]; then reg=zmm; fi
  objdump -d -Mintel --disassemble="$name" "$exe" >"$exe-$width.s"
  grep -m1 -E "vpcmpeqb .*$reg" "$exe-$width.s"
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

# A successful native simdLoop lift must leave recognizable array code for
# Arkham. Only inspect the affine functions of the two plugin test modules.
exe="$PWD/build/cg-native-plugin"
"${NIMONY:-nimony}" n --silentMake --path:src --nimcache:"$exe.cache" \
  -d:release -o:"$exe" tests/multiversion.nim
for name in $(nm "$exe" | awk '$3 ~ /^tmp\.1\.use/ {print $3}'); do
  objdump -d -Mintel --disassemble="$name" "$exe"
done >"$exe.s"
grep -m1 -E '\bmulps\b' "$exe.s"
grep -m1 -E '\baddps\b' "$exe.s"
