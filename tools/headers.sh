#!/usr/bin/env bash
# Cross-compile ARM helpers, including targets outside Nimony's own ABI.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
clang --target=aarch64-linux-gnu -march=armv8-a+nosimd -ffreestanding \
  -O3 -S tests/headers.c -o build/nosimd.s
"${ZIG:-zig}" cc -target aarch64_be-linux-musl -O3 tests/headers.c -o build/mask-be
"${QEMU_ARM_BE:-qemu-aarch64_be}" build/mask-be

tools/compat.sh --if-available
