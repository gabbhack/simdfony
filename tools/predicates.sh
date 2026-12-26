#!/usr/bin/env bash
# T4a byte-filter verification (§7.6, §7.7, §10.1, §11.5):
# - ELF body counts on Linux amd64 C release WITHOUT -ffunction-sections/--gc-sections:
#   importOnly=0, one(byteNe)=1, all=6, shared(3 modules, byteNe)=1, simdfonyScalar=0
#   Checks nm + objdump per-function boundaries for reachable vpcompressb zmm and exact op names.
# - Forced-include model verification (probe counts, BW-without-VBMI2 rejection, block counts).
# - Full t4a_filter execution on native, GCC, Clang, and QEMU x86-64 CPU tiers.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
ZIG=${ZIG:-zig}
QEMU=${QEMU:-qemu-x86_64}
SRC_PATH=${SIMDFONY_PATH:-src}
OUT_DIR="$PWD/build/v2-filter"
mkdir -p "$OUT_DIR"

# Verify hardware filter bodies in an unstripped ELF binary via nm + objdump.
# Args: <exe> <expected_count> <expected_ops_csv_or_empty>
verify_elf() {
  local exe=$1
  local expected_count=$2
  local expected_ops=$3
  local nm_file="$exe.nm"
  local asm_file="$exe.s"

  nm --defined-only "$exe" > "$nm_file"
  objdump -d -Mintel --no-show-raw-insn "$exe" > "$asm_file"

  # Inspect disassembly function-by-function: count functions containing register `vpcompressb zmm`
  # and record their symbol names (handling compiler clones like sf_keep_ne.isra.0 or callNe).
  awk -v expect_n="$expected_count" -v expect_ops="$expected_ops" '
    function flush_fn() {
      if (fn != "" && has_compress) {
        found_count++
        found_list = (found_list == "" ? fn : found_list "," fn)
        if (!has_cmp || !has_popcnt) {
          printf("FAIL: %s has vpcompressb but missing cmp/popcnt (cmp=%d popcnt=%d)\n", fn, has_cmp, has_popcnt) > "/dev/stderr"
          bad = 1
        }
      }
      has_compress = 0; has_cmp = 0; has_popcnt = 0
    }
    /^[0-9a-f]+ <[^>]+>:/ {
      flush_fn()
      fn = $2
      sub(/^</, "", fn)
      sub(/>:$/, "", fn)
      next
    }
    $2 == "vpcompressb" && $3 ~ /^zmm/ { has_compress = 1 }
    $2 ~ /^(vpcmp|vptest)/ && /zmm/     { has_cmp = 1 }
    $2 == "popcnt"                      { has_popcnt = 1 }
    END {
      flush_fn()
      if (found_count + 0 != expect_n + 0) {
        printf("FAIL: expected %d hardware filter bodies, got %d (%s)\n", expect_n, found_count + 0, found_list) > "/dev/stderr"
        exit 1
      }
      if (expect_ops != "") {
        n_ops = split(expect_ops, ops, ",")
        for (i = 1; i <= n_ops; i++) {
          op = ops[i]
          if (index(found_list, op) == 0) {
            printf("FAIL: expected op %s in hardware filter bodies (%s)\n", op, found_list) > "/dev/stderr"
            exit 1
          }
        }
      }
      if (bad) exit 1
      printf("ELF OK: %d hardware filter bodies [%s]\n", found_count + 0, found_list)
    }
  ' "$asm_file"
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
