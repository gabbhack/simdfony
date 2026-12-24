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
import simdfony, simdfony/multiversion, simdfony/concepts, simdfony/experimental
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
case ${1:-} in
  --strict|'') ;;
  *) echo "Usage: $0 [--list|--strict]" >&2; exit 2 ;;
esac
# Drift is informative, not permission to change effects or leak internals.
# Test those checks independently of the snapshot's current contents.
policy() { awk -f tools/audit/policy.awk "$1" "$2"; }
echo 'sample.foo func . (params) .' >"$tmp/base"
for change in 'sample.foo proc . (params) .' 'sample (export simdfony/private/trusted/filter.nim)' \
  'dispatch (fromexport simdfony/private/trusted/selection.nim capLevel)'; do
  echo "$change" >"$tmp/change"
  if policy "$tmp/base" "$tmp/change" 2>"$tmp/error" || ! grep -q '^Unexpected ' "$tmp/error"; then
    echo "API policy accepted $change" >&2; exit 1
  fi
done
# Dropping one proc and weakening a different overload keeps the count
# unchanged. Conversely, renaming a parameter is only snapshot drift.
cat >"$tmp/base" <<'API'
sample.foo func . (params (param x . . (i 64) .)) (i 64)
sample.foo proc . (params (param x . . (f 32) .)) (f 32)
API
echo 'sample.foo proc . (params (param y . . (f 32) .)) (f 32)' >"$tmp/change"
policy "$tmp/base" "$tmp/change"
echo 'sample.foo proc . (params (param y . . (i 64) .)) (f 32)' >"$tmp/change"
if policy "$tmp/base" "$tmp/change" 2>"$tmp/error" || ! grep -Fq 'Unexpected proc for func API: sample.foo' "$tmp/error"; then
  echo 'Effect policy accepted a replaced overload' >&2; exit 1
fi
snapshot=tools/audit/api.txt
if diff -u "$snapshot" "$tmp/signatures" >"$tmp/diff"; then
  :
else
  rc=$?; [[ $rc == 1 ]] || exit "$rc"
  cat "$tmp/diff"
  if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    { echo '### Experimental API changes'; echo '```diff'; cat "$tmp/diff"; echo '```'; } >>"$GITHUB_STEP_SUMMARY"
  fi
  if [[ ${1:-} == --strict ]]; then exit 1; fi
fi
policy "$snapshot" "$tmp/signatures"
