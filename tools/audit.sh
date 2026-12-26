#!/usr/bin/env bash
# V2 trusted-boundary audit (§2.2, §10.1):
# Parses unexpanded .nim input (including inactive `when false:` branches) using
# tools/audit/audit.nim and inventories all non-.nim/symlink files.
# Fails if ANY watched token or foreign file appears outside $SRC_DIR/simdfony/private/trusted/.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$NIMONY")")")")}"
SRC_DIR=${SRC_DIR:-src}
OUT_ROOT="$PWD/build/v2-gates"
mkdir -p "$OUT_ROOT"
tmp=$(mktemp -d "$OUT_ROOT/audit.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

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
NIM
scan "$tmp/sample.nim" sample | sort >"$tmp/seen"
printf 'sample addr\nsample cast\nsample copymem\n' | diff -u - "$tmp/seen"

inventory() {
  local src
  find "$1" ! -type d -print0 | while IFS= read -r -d '' src; do
    if [[ $src == *.nim && ! -L $src && -f $src ]]; then
      scan "$src" "$src"
    else
      printf '%s foreign\n' "$src"
    fi
  done | sort
}

mkdir "$tmp/foreign"
touch "$tmp/foreign"/sample.{C,cxx,hh,hxx,unknown}
ln -s sample.hh "$tmp/foreign/alias.nim"
inventory "$tmp/foreign" >"$tmp/seen"
printf '%s foreign\n' "$tmp/foreign"/* | diff -u - "$tmp/seen"

[[ -d "$SRC_DIR" ]] || { echo "Missing SRC_DIR: $SRC_DIR" >&2; exit 2; }
inventory "$SRC_DIR" | uniq -c >"$tmp/current"

if [[ ${1:-} == --list ]]; then
  cat "$tmp/current"
  exit 0
fi

# Strictly forbid any watched token or foreign file outside $SRC_DIR/simdfony/private/trusted/.
awk -v prefix="$SRC_DIR/simdfony/private/trusted/" '
  index($2, prefix) != 1 {
    print "out of trusted boundary:", $0 > "/dev/stderr"
    bad = 1
  }
  END { exit bad + 0 }
' "$tmp/current"

nim_count=$(find "$SRC_DIR" -type f -name '*.nim' | wc -l)
trusted_entries=$(wc -l < "$tmp/current")
echo "V2 audit ok ($SRC_DIR: $nim_count .nim files scanned, $trusted_entries trusted-only inventory lines, 0 violations)"
