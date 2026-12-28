#!/usr/bin/env bash
# Usage: tools/lint.sh [--check-format | --format | --lengi]
# By default check filenames and formatting, then run Lengi. Only --format writes sources.
set -euo pipefail
export LC_ALL=C

case "${1:-}" in
  ''|--check-format|--format|--lengi) ;;
  -h|--help) sed -n '2,3p' "$0"; exit 0 ;;
  *) echo "Unknown lint option: $1" >&2; exit 2 ;;
esac
(( $# <= 1 )) || { echo 'Expected at most one lint option.' >&2; exit 2; }

ORIG_PWD=$PWD
cd "$(dirname "$0")/.."
source tools/env.sh
if [[ ! -d .tools/lint ]]; then
  echo 'Run tools/bootstrap.sh --profile NEXT and tools/bootstrap_lint.sh first.' >&2
  exit 1
fi
v2_temp_dir "$V2_BUILD_ROOT" lint

if [[ ${1:-} != --lengi ]]; then
  # nph 0.7 cannot parse Nimony's 'concept of' in this module.
  fixed=src/simdfony/fixed.nim
  files=()
  git ls-files -z --cached --others --exclude-standard -- '*.nim' '*.nims' '*.nimble' >"$tmp/files"
  while IFS= read -r -d '' file; do
    [[ -e $file ]] || continue
    if [[ -L $file ]]; then
      echo "Refusing to format a symbolic link: $file" >&2
      exit 1
    fi
    if [[ ! ${file##*/} =~ ^[a-z][a-z0-9]*(_[a-z0-9]+)*\.nim(s|ble)?$ ]]; then
      echo "Expected a lowercase snake_case filename: $file" >&2
      exit 1
    fi
    if [[ $file != "$fixed" ]]; then files+=("./$file"); fi
  done <"$tmp/files"

  pretty=(.tools/nim/bin/nimpretty --indent:2 --maxLineLen:80)
  if [[ ${1:-} == --format ]]; then
    .tools/lint/nph "${files[@]}"
    "${pretty[@]}" "$fixed"
    exit 0
  fi
  .tools/lint/nph --check --diff "${files[@]}"
  "${pretty[@]}" --out:"$tmp/fixed.nim" "$fixed"
  diff -u "$fixed" "$tmp/fixed.nim"
  if [[ ${1:-} == --check-format ]]; then exit 0; fi
fi

source tools/cases.sh
clients=(examples/*.nim)
for client in "${test_cases[@]}"; do
  # Lengi cannot interpret mprotect. Keep guard in the native and C suites.
  if [[ $client != guard ]]; then clients+=("tests/$client.nim"); fi
done
v2_set_src "$ORIG_PWD"
v2_load_profile NEXT
(( V2_PROFILE_AVAILABLE )) || { echo 'NEXT Nimony unavailable' >&2; exit 1; }
# Lengi writes nimcache/lengi under the working directory. Isolate each run.
lengi=("$PWD/.tools/lint/lengi" --nimony:"$(realpath "$V2_NIMONY")" --leaks --array-bounds
       -d:simdfonyScalar --path:"$PWD/$SRC_DIR")
cd "$tmp"
for client in "${clients[@]}"; do
  echo "Lengi: $client"
  "${lengi[@]}" "$V2_REPO_ROOT/$client"
done
