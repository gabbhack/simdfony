#!/usr/bin/env bash
# Exercise the real suite setup with a caller that also has a directory named src.
set -euo pipefail
ORIG_PWD=$PWD
cd "$(dirname "$0")/../.."
source tests/t6/common.sh
mkdir -p "$V2_BUILD_ROOT"
work=$(mktemp -d "$V2_BUILD_ROOT/check-paths.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
V2_BUILD_ROOT="$work/build"
shared="$work/shared cache"
mkdir -p "$work/src" "$work/with space" "$shared"/{other.cache,pin-t6,checkallocs,checkallocs.cache}
sentinels=(.hidden note other.cache/data pin-t6/data checkallocs/data checkallocs.cache/data)
for f in "${sentinels[@]}"; do echo keep >"$shared/$f"; done
find "$shared" -print | sort >"$work/before"
(
  ORIG_PWD="$work"
  export V2_T6_CACHE_ROOT="shared cache" V2_T6B_CACHE_ROOT="shared cache" V2_ALLOCATIONS_OUT="shared cache"
  source tools/paths.sh
  [[ $V2_T6_CACHE_ROOT == "$shared" && $V2_T6B_CACHE_ROOT == "$shared" && $V2_ALLOCATIONS_OUT == "$shared" ]]
  SRC_DIR=missing
  init_t6 "$1" "$V2_T6_CACHE_ROOT" --src ./src/
  [[ $SRC_DIR -ef $work/src && $SIMDFONY_SRC == "$SRC_DIR" ]]
  [[ $CACHE_ROOT/.. -ef $shared && $CACHE_ROOT != *" "* ]]
  v2_set_src "$work" "with space"
  [[ $SRC_DIR -ef "$work/with space" && $SRC_DIR != *" "* ]]
  if v2_set_src "$work" "" 2>/dev/null; then exit 1; fi
)
if V2_ALLOCATIONS_OUT="$shared" SRC_DIR="$work/src" NIMONY=false tools/allocations.sh; then exit 1; fi
ln -s "$shared" "$work/src/nested"
if V2_MUTATIONS_OUT="$shared" SRC_DIR="$work/src" NIMONY=false tools/mutations.sh >"$work/log" 2>&1 ||
   ! grep -Fq 'symlink in mutation copy' "$work/log"; then
  cat "$work/log" >&2
  exit 1
fi
for f in "${sentinels[@]}"; do
  grep -qx keep "$shared/$f" || { echo "Changed unrelated cache entry: $f" >&2; exit 1; }
done
find "$shared" -print | sort | diff -u "$work/before" -
echo "PASS [$1] caller paths and shared cache isolation"
