#!/usr/bin/env bash
# Nimony inserts ownership hooks and checks {.error.} overloads after `check`.
set -euo pipefail
cd "$(dirname "$0")/.."
ulimit -c 0
mkdir -p build
n=${NIMONY:-nimony}
tmp=$(mktemp -d build/contracts.XXXXXX)
trap 'rm -rf -- "$tmp"' EXIT

reject() {
  local mode=$1 src=$2 flag=$3 expected=$4
  local dest="$tmp/$mode-$flag" args=()
  if [[ $mode != check ]]; then args=(-d:release -o:"$dest"); fi
  if "$n" "$mode" --path:src --silentMake --nimcache:"$dest.cache" -d:"$flag" "${args[@]}" \
      "tests/$src.nim" >"$dest.log" 2>&1 || ! grep -Fq "$expected" "$dest.log"; then
    cat "$dest.log"; echo "Expected $expected in $mode $src" >&2; exit 1
  fi
  echo "$mode rejected $flag: $expected"
}

# This feature is local to the strict client, not required of library users.
"$n" check --path:src --silentMake --nimcache:"$tmp/static" tests/contracts/staticBounds.nim
reject check contracts/staticBounds simdfonyTestShort 'cannot prove contract'
for mode in n c; do
  reject "$mode" moveOnlyBackend simdfonyTestCopy "'=dup' is not available"
  reject "$mode" forbiddenBindings simdfonyTestBinding "'len' is not available"
done

# Dynamic bad offsets must stop before a raw memory access. A crash or an
# unrelated nonzero exit is not a successful bounds check.
for cc in gcc clang; do
  exe="$tmp/bounds-$cc"
  "$n" c --cc:"$cc" -d:release -d:noAssertions --silentMake --path:src \
    --nimcache:"$exe.cache" -o:"$exe" tests/contracts/runtimeBounds.nim
  for action in load store; do
    "$exe" good "$action" >"$exe.log"
    grep -qx finished "$exe.log"
    for pos in negative high short; do
      if "$exe" "$pos" "$action" >"$exe.log" 2>&1 ||
          ! grep -Eq '0 <= i|i <= len\(xs\) - 16|Simdfony: short (read|write)' "$exe.log"; then
        cat "$exe.log"; echo "Expected a bounds error for $cc $action $pos" >&2; exit 1
      fi
    done
  done
  echo "$cc: checked load/store with assertions disabled"
done

# Don't let a zero-width regression hang CI. Require the exact contract,
# not just an abnormal exit or timeout.
for mode in n c; do
  for action in width count find; do
    args=()
    case $action in
      width) expected='0 < width' ;;
      count) expected='count <= width'; args=(-d:simdfonyCheckBackend) ;;
      find) expected='index < width'; args=(-d:simdfonyCheckBackend) ;;
    esac
    exe="$tmp/$mode-$action"
    "$n" "$mode" -d:release -d:noAssertions "${args[@]}" --silentMake --path:src \
      --nimcache:"$exe.cache" -o:"$exe" tests/contracts/backend.nim
    if timeout 5 "$exe" "$action" >"$exe.log" 2>&1 || ! grep -Fq "$expected" "$exe.log"; then
      cat "$exe.log"; echo "Expected $expected in $mode $action" >&2; exit 1
    fi
  done
done

# A late store failure is not an entry check. Reject before the callback,
# even when the predicate would reject nothing and scratch would stay unused.
for mode in n c; do
  exe="$tmp/$mode-lengths"
  "$n" "$mode" -d:release -d:noAssertions --silentMake --path:src \
    --nimcache:"$exe.cache" -o:"$exe" tests/contracts/collectionLengths.nim
  for action in map partition; do
    "$exe" "$action" equal >"$exe.log"
    grep -qx callback "$exe.log"
    grep -qx finished "$exe.log"
    if [[ $action == map ]]; then
      expected='source == destination'; sizes=(short long)
    else
      expected='length <= capacity'; sizes=(short)
    fi
    for size in "${sizes[@]}"; do
      if "$exe" "$action" "$size" >"$exe.log" 2>&1 || grep -qx callback "$exe.log" ||
          ! grep -Fq "$expected" "$exe.log"; then
        cat "$exe.log"; echo "Expected entry failure for $mode $action $size" >&2; exit 1
      fi
    done
  done
  echo "$mode: collection lengths checked before callbacks"
done

# Check default and explicitly capped entry points without ordinary asserts.
for mode in n c; do
  exe="$tmp/$mode-spans"
  "$n" "$mode" -d:release -d:noAssertions --silentMake --path:src \
    --nimcache:"$exe.cache" -o:"$exe" tests/contracts/loopSpans.nim
  "$exe" ok | grep -qx finished
  for action in short long before after; do
    case $action in
      short|long) expected='simdLoop: unequal span lengths' ;;
      before|after) expected='simdLoop: partially overlapping input' ;;
    esac
    if "$exe" "$action" >"$exe.log" 2>&1 || ! grep -Fq "$expected" "$exe.log"; then
      cat "$exe.log"; echo "Expected $expected for $mode/$action" >&2; exit 1
    fi
  done
  echo "$mode: simdLoop rejects partial overlaps and unequal spans"
done
