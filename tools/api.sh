#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
n=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$n")")")")}"
mkdir -p build
tmp=$(mktemp -d build/api.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
"$n" n -d:release --silentMake --path:"$NIMONY_ROOT/src/lib" --nimcache:"$tmp/cache" \
    -o:"$tmp/api" tools/audit/publicapi.nim
printf 'import simdfony, simdfony/multiversion\n' >"$tmp/client.nim"
"$n" check --silentMake --path:src --nimcache:"$tmp/sem" "$tmp/client.nim"
for src in src/simdfony.nim src/simdfony/*.nim src/simdfony/private/trusted/selection.nim; do
  name=$(basename "$src" .nim)
  file=$(grep -lF "(stmts@,1,$src" "$tmp/sem/"*.s.nif)
  [[ -f $file ]] || { echo "Missing or ambiguous semantic module: $src" >&2; exit 1; }
  "$tmp/api" "$file" "$name" semantic
  "$NIMONY_ROOT/bin/nifler" p "$src" "$tmp/$name.nif"
  "$tmp/api" "$tmp/$name.nif" "$name" parsed
done | sort >"$tmp/signatures"
if [[ ${1:-} == --list ]]; then cat "$tmp/signatures"; exit; fi
diff -u tools/audit/api.txt "$tmp/signatures"
