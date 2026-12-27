#!/usr/bin/env bash
# T4a byte-filter verification (§7.6, §7.7, §10.1, §11.5):
# - ELF body counts on Linux amd64 C release WITHOUT -ffunction-sections/--gc-sections:
#   importOnly=0, one(byteNe)=1, all=6, shared(3 modules, byteNe)=1, simdfonyScalar=0
#   Checks nm + objdump per-function boundaries for reachable vpcompressb zmm and exact op names.
# - Forced-include model verification (probe counts, BW-without-VBMI2 rejection, block counts).
# - Full t4a_filter execution on native, GCC, Clang, and QEMU x86-64 CPU tiers.
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
ZIG=${ZIG:-zig}
QEMU=${QEMU:-qemu-x86_64}
RAW_SRC="${SRC_DIR:-${SIMDFONY_PATH:-src}}"
if [[ $RAW_SRC != /* && $ORIG_PWD != "$PWD" && -e "$ORIG_PWD/$RAW_SRC" ]]; then
  SRC_PATH="$(cd "$ORIG_PWD" && realpath "$RAW_SRC" 2>/dev/null || printf '%s/%s' "$ORIG_PWD" "$RAW_SRC")"
else
  SRC_PATH="$RAW_SRC"
fi
export SRC_DIR="$SRC_PATH"
export SIMDFONY_SRC="$SRC_PATH"
OUT_DIR="${V2_BUILD_ROOT:-$PWD/build}/v2-filter"
mkdir -p "$OUT_DIR"

CHECKCODEGEN="${CHECKCODEGEN:-$OUT_DIR/checkcodegen}"
if [[ ! -x $CHECKCODEGEN || tools/audit/checkcodegen.nim -nt $CHECKCODEGEN ]]; then
  rm -rf "$OUT_DIR/checkcodegen.cache" "$CHECKCODEGEN"
  "$NIMONY" n -d:release --silentMake --nimcache:"$OUT_DIR/checkcodegen.cache" \
    -o:"$CHECKCODEGEN" tools/audit/checkcodegen.nim
fi

# Verify hardware filter bodies in an unstripped ELF binary via nm + objdump + checkcodegen.
# Args: <exe> <expected_count> <expected_ops_csv_or_empty>
verify_elf() {
  local exe=$1
  local expected_count=$2
  local expected_ops=$3
  local nm_file="$exe.nm"
  local asm_file="$exe.s"

  nm --defined-only "$exe" > "$nm_file"
  objdump -d -Mintel --no-show-raw-insn "$exe" > "$asm_file"

  "$CHECKCODEGEN" filter-elf "$asm_file" "$expected_count" "$expected_ops"
}

build_client() {
  local label=$1 cc=$2 src=$3
  shift 3
  exe="$OUT_DIR/$label"
  rm -rf "$exe.cache" "$exe"
  "$NIMONY" c -d:release --path:"$SRC_PATH" --silentMake --cc:"$cc" \
    --nimcache:"$exe.cache" -o:"$exe" "$@" "$src"
}

echo "=== 1. ELF body-count checks (GCC & Clang, default linking, NO gc-sections) ==="
for cc in gcc clang; do
  if ! command -v "$cc" >/dev/null 2>&1; then
    echo "SKIP: $cc not found"
    continue
  fi
  echo "--- compiler: $cc ---"

  build_client "elf-$cc-importOnly" "$cc" tests/filter_elf/importOnly.nim
  "$exe"
  verify_elf "$exe" 0 ""

  build_client "elf-$cc-one" "$cc" tests/filter_elf/one.nim
  "$exe"
  verify_elf "$exe" 1 "sf_keep_ne"

  build_client "elf-$cc-all" "$cc" tests/filter_elf/all.nim
  "$exe"
  verify_elf "$exe" 6 "sf_keep_eq,sf_keep_ne,sf_keep_lt,sf_keep_le,sf_keep_gt,sf_keep_ge"

  build_client "elf-$cc-shared" "$cc" tests/filter_elf/shared.nim
  "$exe"
  verify_elf "$exe" 1 "sf_keep_ne"

  build_client "elf-$cc-scalar" "$cc" tests/filter_elf/all.nim -d:simdfonyScalar
  "$exe"
  verify_elf "$exe" 0 ""
done

echo "=== 2. Model-harness verification (probe counts, BW-without-VBMI2, ceilings) ==="
cat > "$OUT_DIR/model-cc" <<SH
#!/bin/sh
exec gcc -include "$PWD/tests/filter_elf/model.h" "\$@"
SH
chmod +x "$OUT_DIR/model-cc"
exe="$OUT_DIR/t4a-model"
rm -rf "$exe.cache" "$exe"
"$NIMONY" c -d:release -d:simdfonyFilterModel --path:"$SRC_PATH" --silentMake \
  --cc:"$OUT_DIR/model-cc" --nimcache:"$exe.cache" -o:"$exe" tests/t4a_filter.nim
"$exe"

echo "=== 3. Full t4a_filter execution (native, GCC, Clang, -d:simdfonyScalar) ==="
for b in n c; do
  exe="$OUT_DIR/t4a-$b"
  rm -rf "$exe.cache" "$exe"
  "$NIMONY" "$b" -d:release --path:"$SRC_PATH" --silentMake \
    --nimcache:"$exe.cache" -o:"$exe" -r tests/t4a_filter.nim
done
if command -v clang >/dev/null 2>&1; then
  build_client "t4a-clang" clang tests/t4a_filter.nim
  "$exe"
fi
build_client "t4a-scalar" gcc tests/t4a_filter.nim -d:simdfonyScalar
"$exe"

echo "=== 4. Cross-CPU QEMU x86-64 verification (Conroe, Haswell, Skylake-Server, Icelake-Server) ==="
if command -v "$ZIG" >/dev/null 2>&1 && command -v "$QEMU" >/dev/null 2>&1; then
  cat > "$OUT_DIR/musl-cc" <<SH
#!/bin/sh
exec "$ZIG" cc -target x86_64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "\$@"
SH
  chmod +x "$OUT_DIR/musl-cc"
  build_client "t4a-musl" "$OUT_DIR/musl-cc" tests/t4a_filter.nim
  for cpu in Conroe Haswell-noTSX Skylake-Server Icelake-Server; do
    echo "QEMU -cpu $cpu:"
    "$QEMU" -cpu "$cpu" "$exe"
  done
fi

echo "=== predicates.sh (T4a) ALL PASSED ==="
