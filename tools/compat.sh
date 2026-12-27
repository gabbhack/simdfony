#!/usr/bin/env bash
# Compiler-compatibility check for all V2 trusted C headers (§6.3, §10.2).
# CI installs Clang 15 and AArch64 GCC 12 (debian:bookworm-slim).
# Pass --if-available locally to skip missing cross/older compilers and also
# run host gcc/clang/zig header checks when available.
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/.."
export LC_ALL=C

RAW_SRC="${SRC_DIR:-${SIMDFONY_SRC:-src}}"
if [[ $RAW_SRC != /* && $ORIG_PWD != "$PWD" && -e "$ORIG_PWD/$RAW_SRC" ]]; then
  SRC_DIR="$(cd "$ORIG_PWD" && realpath "$RAW_SRC" 2>/dev/null || printf '%s/%s' "$ORIG_PWD" "$RAW_SRC")"
else
  SRC_DIR="$RAW_SRC"
fi
export SRC_DIR="$SRC_DIR"
export SIMDFONY_SRC="$SRC_DIR"
OUT_DIR="${V2_COMPAT_OUT:-$PWD/build/v2-compat}"
mkdir -p "$OUT_DIR"

# Generate C test units referencing all 10 V2 headers under $SRC_DIR/simdfony/private/trusted/.
cat >"$OUT_DIR/headers_v2.c" <<EOF
#include "$SRC_DIR/simdfony/private/trusted/probe.h"
#include "$SRC_DIR/simdfony/private/trusted/bytes.h"
#include "$SRC_DIR/simdfony/private/trusted/bytescan.h"
#include "$SRC_DIR/simdfony/private/trusted/compact.h"
#include "$SRC_DIR/simdfony/private/trusted/f32ops.h"
#include "$SRC_DIR/simdfony/private/trusted/half.h"
#include "$SRC_DIR/simdfony/private/trusted/halfops.h"
#if defined(__x86_64__)
#include "$SRC_DIR/simdfony/private/trusted/filter.h"
#include "$SRC_DIR/simdfony/private/trusted/looptargets.h"
#endif

uint32_t compat_probe(void) { return sf_probe_features(); }
uint64_t compat_cmp(const uint8_t *a, const uint8_t *b) { return sf_compare(a, b, 16, 0); }
size_t compat_half_ops(const uint16_t *a, const uint16_t *b, uint16_t *dst, int op) {
    return sf_half_ops_runtime(a, b, dst, 16, op) + sf_half_ops_static(a, b, dst, 16, op);
}
size_t compat_half_rt(const uint16_t *src, float *work, uint16_t *dst) {
    size_t n = sf_half_load_static(src, work, 16);
    return sf_half_store_static(work, dst, n) + sf_half_load_f16c(src, work, 16) + sf_half_store_f16c(work, dst, 16);
}
EOF

cat >"$OUT_DIR/sve_v2.c" <<EOF
#define SF_ENABLE_SVE 1
#include "$SRC_DIR/simdfony/private/trusted/bytescan.h"
#include "$SRC_DIR/simdfony/private/trusted/f32ops.h"
#include "$SRC_DIR/simdfony/private/trusted/loopops.h"

#ifdef __ARM_FEATURE_SVE
#error SVE leaked into the baseline target
#endif

ptrdiff_t compat_sve_find(const uint8_t *p, size_t n, uint8_t k) {
    return sf_find_byte_sve(p, n, k);
}
void compat_sve_axpy(float *y, const float *x, float a, size_t n) {
    sf_axpy_sve(y, x, a, n);
}
__attribute__((target(SF_LOOP_TARGET)))
size_t compat_sve_step(size_t left) {
    return sf_step(left);
}
EOF

ran=0

if [[ ${1:-} != --if-available ]] || command -v clang-15 >/dev/null 2>&1; then
  echo "=== compat: clang-15 (x86-64 & freestanding aarch64) ==="
  clang-15 -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/headers_v2.c" -o "$OUT_DIR/clang15-x86.s"
  clang-15 --target=aarch64-linux-gnu -ffreestanding -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/headers_v2.c" -o "$OUT_DIR/clang15-arm.s"
  ran=$((ran + 1))
fi

if [[ ${1:-} != --if-available ]] || command -v aarch64-linux-gnu-gcc-12 >/dev/null 2>&1; then
  echo "=== compat: aarch64-linux-gnu-gcc-12 (FP16 .8h & scalable vs fixed SVE) ==="
  cc=aarch64-linux-gnu-gcc-12
  "$cc" -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/headers_v2.c" -o "$OUT_DIR/gcc12-arm.s"
  for op in add sub mul div; do
    grep -m1 -E "f${op}.*\\.8h" "$OUT_DIR/gcc12-arm.s" >/dev/null
  done
  "$cc" -march=armv8-a -msve-vector-bits=scalable -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/sve_v2.c" -o "$OUT_DIR/gcc12-sve.s"
  grep -m1 -wE 'cntb|cntw|rdvl' "$OUT_DIR/gcc12-sve.s" >/dev/null
  for bits in 128 256 512; do
    for mode in integrated save-temps=obj no-integrated-cpp; do
      flags=()
      if [[ $mode != integrated ]]; then flags=("-$mode"); fi
      name="$OUT_DIR/gcc12-$mode-$bits"
      if "$cc" -march=armv8-a -msve-vector-bits="$bits" "${flags[@]}" -O2 -I. -S "$OUT_DIR/sve_v2.c" \
          -o "$name.s" >"$name.log" 2>&1 || ! grep -Eq 'simdfonyScalable .*[-]msve-vector-bits=scalable' "$name.log"; then
        cat "$name.log" >&2
        echo "Expected GCC to reject fixed SVE width $bits ($mode)" >&2
        exit 1
      fi
    done
  done
  ran=$((ran + 1))
fi

if [[ ${1:-} == --if-available ]]; then
  for cc in gcc clang; do
    if command -v "$cc" >/dev/null 2>&1; then
      echo "=== compat (--if-available): host $cc (all x86-64 V2 headers) ==="
      "$cc" -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/headers_v2.c" -o "$OUT_DIR/host-$cc.s"
      ran=$((ran + 1))
    fi
  done
  if command -v clang >/dev/null 2>&1; then
    echo "=== compat (--if-available): host clang freestanding aarch64 ==="
    clang --target=aarch64-linux-gnu -ffreestanding -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/headers_v2.c" -o "$OUT_DIR/host-clang-arm.s"
    ran=$((ran + 1))
  fi
  if command -v zig >/dev/null 2>&1; then
    echo "=== compat (--if-available): zig cc aarch64 (headers + FP16 .8h + scalable SVE + fixed SVE reject) ==="
    zig cc -target aarch64-linux-musl -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/headers_v2.c" -o "$OUT_DIR/zig-arm.s"
    for op in add sub mul div; do
      grep -m1 -E "f${op}.*\\.8h" "$OUT_DIR/zig-arm.s" >/dev/null
    done
    zig cc -target aarch64-linux-musl -std=c11 -Wall -Wextra -Werror -O2 -I. -S "$OUT_DIR/sve_v2.c" -o "$OUT_DIR/zig-sve.s"
    grep -m1 -wE 'cntb|cntw|rdvl' "$OUT_DIR/zig-sve.s" >/dev/null
    if zig cc -target aarch64-linux-musl -mcpu=baseline+sve -msve-vector-bits=256 -O2 -I. -S "$OUT_DIR/sve_v2.c" \
        -o "$OUT_DIR/zig-sve-256.s" >"$OUT_DIR/zig-sve-256.log" 2>&1 || \
       ! grep -Eq 'simdfonyScalable .*[-]msve-vector-bits=scalable' "$OUT_DIR/zig-sve-256.log"; then
      cat "$OUT_DIR/zig-sve-256.log" >&2
      echo "Expected zig cc to reject -msve-vector-bits=256" >&2
      exit 1
    fi
    ran=$((ran + 1))
  fi
fi

if (( ran == 0 )); then
  echo "No compatibility compilers were invoked!" >&2
  exit 1
fi
echo "V2 compiler-compatibility checks PASSED ($ran compiler suites)"
