#!/usr/bin/env bash
# V2 trusted-boundary audit (§2.2, §10.1):
# Parses unexpanded .nim input (including inactive `when false:` branches) using
# tools/audit/audit.nim and inventories all non-.nim/symlink files.
# Fails if ANY watched token or foreign file appears outside $SRC_DIR/simdfony/private/trusted/.
# Changes within the trusted inventory require a reviewed baseline update.
set -euo pipefail
ORIG_PWD=$PWD
cd "$(dirname "$0")/.."
source tools/paths.sh
v2_set_src "$ORIG_PWD"
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$NIMONY")")")")}"
v2_temp_dir "${V2_AUDIT_OUT:-$V2_BUILD_ROOT/gates}" audit

"$NIMONY" n --silentMake --path:"$NIMONY_ROOT/src/lib" -d:release \
  --nimcache:"$tmp/cache" -o:"$tmp/audit" tools/audit/audit.nim

scan() {
  rm -f -- "$tmp/input.nif"
  "$NIMONY_ROOT/bin/nifler" p "$1" "$tmp/input.nif"
  "$tmp/audit" "$tmp/input.nif" "$2"
}

# Self-test: verify audit.nim catches watched ops inside `when false:` and foreign/symlink files.
cat >"$tmp/sample.nim" <<'NIM'
# No addr, cast, importc, ptr here
let msg = "ptr byte; importc; copyMem; cast; addr"
when false:
  let demo = cast[uint32](1'f32)
  let another = addr demo
  copy_Mem(another, another, 0)
  `copy Mem`(`ad dr` demo, another, 0)
  {.overflowChecks: off.}
  template bad() {.plugin: "unknown".}
NIM
scan "$tmp/sample.nim" sample | sort >"$tmp/seen"
printf 'sample %s\n' addr addr cast copymem copymem overflowchecks plugin | diff -u - "$tmp/seen"

cat >"$tmp/generator.nim" <<'NIM'
import plugins
b.bindSym "compiles"
b.addRaw "(cast (u 32) x)"
b.addRaw "(call copy_Mem.0.system x y 4)"
b.addIdent "broadcast"
b.addTag "cast"
b.withTree CastX
b.withTree AddrX
b.withTree PtrT
b.withTree UarrayT
b.withTree EmitS
b.withTree ImportcP
b.addTag CastTagId
NIM
scan "$tmp/generator.nim" src/simdfony/private/plugin/generator.nim | sort >"$tmp/seen"
printf 'src/simdfony/private/plugin/generator.nim %s\n' \
  addr cast cast cast cast copymem emit importc ptr uncheckedarray | diff -u - "$tmp/seen"

inventory() {
  # Use stable labels for every checkout, including alternate roots with spaces.
  local src label
  find -H "$1" ! -type d -print0 | while IFS= read -r -d '' src; do
    label="src/${src#"$1"/}"
    if [[ $src == *.nim && ! -L $src && -f $src ]]; then
      scan "$src" "$label"
    else
      printf '%s foreign\n' "$label"
    fi
  done | sort
}

mkdir "$tmp/foreign"
touch "$tmp/foreign"/sample.{C,cxx,hh,hxx,unknown}
ln -s sample.hh "$tmp/foreign/alias.nim"
inventory "$tmp/foreign" >"$tmp/seen"
printf 'src/%s foreign\n' alias.nim sample.{C,cxx,hh,hxx,unknown} | diff -u - "$tmp/seen"

inventory "$SRC_DIR" | uniq -c >"$tmp/current"

if [[ ${1:-} == --list ]]; then
  cat "$tmp/current"
  exit 0
fi

# Strictly forbid any watched token or foreign file outside $SRC_DIR/simdfony/private/trusted/.
"$tmp/audit" --check-boundary "src/simdfony/private/trusted/" "$tmp/current"
diff -u tools/audit/baseline.txt "$tmp/current"

nim_count=$(find -H "$SRC_DIR" -type f -name '*.nim' | wc -l)
trusted_entries=$(wc -l < "$tmp/current")
echo "V2 audit ok ($SRC_DIR: $nim_count .nim files scanned, $trusted_entries trusted-only inventory lines, 0 violations)"
