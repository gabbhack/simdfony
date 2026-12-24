#!/usr/bin/env bash
# Each group runs from a clean checkout after bootstrap, just as on Actions.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
if [[ $# == 0 ]]; then set -- contracts release sanitize x86 cross debug; fi
for group in "$@"; do
  echo "Checking $group"
  case $group in
    contracts)
      tools/audit.sh
      tools/language-lint.sh
      tools/imports.sh
      # Semantic NIF indices contain physical paths even through a checkout symlink.
      (
        dir=$(mktemp -d)
        trap 'rm -rf -- "$dir"' EXIT
        ln -s "$PWD" "$dir/checkout"
        "$dir/checkout/tools/api.sh"
      )
      tools/allocations.sh
      tools/test.sh --reject
      ;;
    release)
      tools/test.sh --suite native-release n -d:release
      tools/test.sh --suite gcc-release c -d:release --cc:gcc
      tools/core2.sh native-release
      tools/test.sh --suite ref c -d:release -d:simdfonyScalar
      ;;
    sanitize)
      tools/test.sh --suite clang-release c -d:release --cc:clang
      cat >build/asan-cc <<'SH'
#!/bin/sh
exec clang -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer "$@"
SH
      chmod +x build/asan-cc
      tools/test.sh --suite sanitize c -d:release --cc:"$PWD/build/asan-cc"
      ;;
    x86)
      tools/noopt.sh
      tools/codegen.sh
      tools/loopplans.sh
      tools/differential.sh
      tools/compaction.sh
      tools/predicates.sh
      tools/profile.sh --smoke
      tools/profile.sh --smoke --predicates
      tools/profile.sh --smoke --loops
      BACKEND=n tools/profile.sh --smoke --loops
      tools/profile.sh --smoke --tails=scalar
      BACKEND=n tools/profile.sh --smoke --loops=fixed --tails=padded
      tools/dispatch.sh
      ;;
    cross)
      tools/wasm.sh
      tools/headers.sh
      tools/scalable.sh
      ;;
    debug)
      tools/test.sh --suite native-debug n
      tools/test.sh --suite gcc-debug c --cc:gcc
      tools/core2.sh native-debug
      ;;
    *) echo "Unknown CI group: $group" >&2; exit 2 ;;
  esac
done
echo 'All checks passed'
