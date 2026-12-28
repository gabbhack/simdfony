#!/usr/bin/env bash
# Exercise the same entry points as CI in a disposable checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/paths.sh
v2_temp_dir "$V2_BUILD_ROOT" check-lint
git init -q "$tmp"
mkdir -p "$tmp"/{tools,examples,src/simdfony}
cp tools/{lint,paths,env,cases}.sh "$tmp/tools/"
cp nimony{,.next}.rev "$tmp/"
ln -s "$PWD/.tools" "$tmp/.tools"
cd "$tmp"
(cd tools && ./lint.sh --help) | grep -F 'Usage: tools/lint.sh' >/dev/null

reject() {
  local rc=0
  tools/lint.sh "$1" >log 2>&1 || rc=$?
  if [[ $rc != "$2" ]] || ! grep -Fq "$3" log; then
    cat log >&2
    echo "Expected $1 to exit $2 and report $3, got $rc" >&2
    exit 1
  fi
}

echo 'let x=1' >examples/badName.nim
echo 'let y=2' >src/simdfony/fixed.nim
reject --check-format 1 badName.nim
mv examples/{badName,bad_name}.nim
reject --check-format 1 bad_name.nim
grep -qx 'let x=1' examples/bad_name.nim
echo 'let x = 1' >examples/bad_name.nim
reject --check-format 1 fixed.nim
grep -qx 'let y=2' src/simdfony/fixed.nim
tools/lint.sh --format
tools/lint.sh --check-format

printf 'proc loseBlock() =\n  discard alloc0(8)\nloseBlock()\n' >examples/leak.nim
reject --lengi 102 'lengi: error: leak:'
