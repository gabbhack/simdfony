#!/usr/bin/env bash
set -euo pipefail
cd -P "$(dirname "$0")/.."
export LC_ALL=C
n=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$n")")")")}"
mkdir -p build
tmp=$(mktemp -d build/api.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
"$n" n -d:release --silentMake --path:"$NIMONY_ROOT/src/lib" --nimcache:"$tmp/cache" \
    -o:"$tmp/api" tools/audit/publicapi.nim
inventory() {
  local src=$1 name file
  name=$(basename "$src" .nim)
  file=$(grep -lF "(stmts@,1,$src" "$tmp/sem/"*.s.nif)
  [[ -f $file ]] || { echo "Missing or ambiguous semantic module: $src" >&2; exit 1; }
  "$tmp/api" "$file" "$name" "$PWD/src/"
  "$tmp/api" "${file%.nif}.idx.nif" "$name" "$PWD/src/"
}

# Compile a real client so these controls also exercise the compiler's lowering.
cat >"$tmp/client.nim" <<'NIM'
import simdfony, simdfony/multiversion, simdfony/concepts
when true:
  export concepts except DotVector
var myVar*: int
let myLet*: int = 0
var local* {.threadvar.}: int
type
  Parent = concept
    func required(x: Self): int
  Derived* = concept of Parent
NIM
"$n" check --silentMake --path:src --nimcache:"$tmp/sem" "$tmp/client.nim"
inventory "$tmp/client.nim" >"$tmp/control"
grep -Fxq 'client (exportexcept simdfony/concepts.nim DotVector)' "$tmp/control"
grep -Fq 'client.Parent type private' "$tmp/control"
grep -Fq '(func required ' "$tmp/control"
grep -Fq 'client.myVar gvar (i ' "$tmp/control"
grep -Fq 'client.myLet glet (i ' "$tmp/control"
grep -Fq 'client.local tvar (i ' "$tmp/control"

for src in src/simdfony.nim src/simdfony/*.nim src/simdfony/private/trusted/selection.nim; do
  inventory "$src"
done | sort >"$tmp/signatures"
if [[ ${1:-} == --list ]]; then cat "$tmp/signatures"; exit; fi
diff -u tools/audit/api.txt "$tmp/signatures"
