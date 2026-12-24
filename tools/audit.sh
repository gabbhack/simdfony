#!/usr/bin/env bash
# Audit unexpanded input, including branches inactive on the current target.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
n=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$n")")")")}"
mkdir -p build
tmp=$(mktemp -d build/audit.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
"$n" n --silentMake --path:"$NIMONY_ROOT/src/lib" -d:release --nimcache:"$tmp/cache" \
  -o:"$tmp/audit" tools/audit/audit.nim
scan() {
  # Nifler may reuse a newer output, so never reuse a previous file's tree.
  rm -f -- "$tmp/input.nif"
  "$NIMONY_ROOT/bin/nifler" p "$1" "$tmp/input.nif"
  "$tmp/audit" "$tmp/input.nif" "$2"
}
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

# Only .nim is parsed. Inventory everything else by path so an unfamiliar
# extension cannot silently escape review.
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

inventory src | uniq -c >"$tmp/current"
if [[ ${1:-} == --list ]]; then cat "$tmp/current"; exit; fi
# Updating the inventory must never be enough to allow operations elsewhere.
awk '$2 !~ /^src\/simdfony\/private\/trusted\// {print "out of boundary:", $0; bad=1}
     END {exit bad+0}' "$tmp/current"
diff -u tools/audit/baseline.txt "$tmp/current"
