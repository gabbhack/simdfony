#!/usr/bin/env bash
# Cross-compile ARM helpers, including targets outside Nimony's own ABI.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
clang --target=aarch64-linux-gnu -march=armv8-a+nosimd -ffreestanding \
  -O3 -S tests/headers.c -o build/nosimd.s
"${ZIG:-zig}" cc -target aarch64_be-linux-musl -O3 tests/headers.c -o build/mask-be
"${QEMU_ARM_BE:-qemu-aarch64_be}" build/mask-be

# Optional local compatibility checks. Clang 15 must use the fallback;
# baseline cross-GCC 12 must still produce targeted half arithmetic.
if command -v clang-15 >/dev/null; then
  clang-15 -O2 -S tests/headers.c -o build/clang15-x86.s
  clang-15 --target=aarch64-linux-gnu -ffreestanding -O2 -S tests/headers.c -o build/clang15-arm.s
fi
if command -v aarch64-linux-gnu-gcc-12 >/dev/null; then
  aarch64-linux-gnu-gcc-12 -O2 -S tests/headers.c -o build/gcc12-arm.s
  for op in add sub mul div; do grep -m1 -E "f${op}.*\\.8h" build/gcc12-arm.s; done
fi
