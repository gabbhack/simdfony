#!/usr/bin/env bash
# CI installs both compilers. Only the local, general-purpose header suite
# may skip a compiler that isn't on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
if [[ ${1:-} != --if-available ]] || command -v clang-15 >/dev/null; then
  clang-15 -O2 -S tests/headers.c -o build/clang15-x86.s
  clang-15 --target=aarch64-linux-gnu -ffreestanding -O2 -S tests/headers.c -o build/clang15-arm.s
fi
if [[ ${1:-} != --if-available ]] || command -v aarch64-linux-gnu-gcc-12 >/dev/null; then
  cc=aarch64-linux-gnu-gcc-12
  "$cc" -O2 -S tests/headers.c -o build/gcc12-arm.s
  for op in add sub mul div; do grep -m1 -E "f${op}.*\\.8h" build/gcc12-arm.s; done
  "$cc" -march=armv8-a -msve-vector-bits=scalable -O2 -S tests/sve.c -o build/gcc12-sve.s
  grep -m1 -wE 'cntb|rdvl' build/gcc12-sve.s
  # Run the compiler, not just -E: GCC evaluates the target pragma in cc1.
  # When a separate preprocessor cannot see the width, reject that mode
  # rather than silently accepting a constant svcntb().
  for bits in 128 256 512; do
    for mode in integrated save-temps=obj no-integrated-cpp; do
      flags=()
      if [[ $mode != integrated ]]; then flags=("-$mode"); fi
      name="build/gcc12-$mode-$bits"
      if "$cc" -march=armv8-a -msve-vector-bits="$bits" "${flags[@]}" -O2 -S tests/sve.c \
          -o "$name.s" >"$name.log" 2>&1 || ! grep -Eq 'simdfonyScalable .*[-]msve-vector-bits=scalable' "$name.log"; then
        cat "$name.log" >&2; echo "Expected GCC to reject fixed SVE width $bits ($mode)" >&2; exit 1
      fi
    done
  done
fi
