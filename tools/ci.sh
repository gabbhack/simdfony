#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools/audit.sh
tools/language-lint.sh
tools/imports.sh
tools/api.sh
tools/allocations.sh
tools/test.sh
tools/noopt.sh
tools/core2.sh native-debug
tools/core2.sh native-release
tools/test.sh ref c -d:release -d:simdfonyScalar
cat >build/asan-cc <<'SH'
#!/bin/sh
exec clang -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer "$@"
SH
chmod +x build/asan-cc
tools/test.sh sanitize c -d:release --cc:"$PWD/build/asan-cc"
tools/codegen.sh
tools/compaction.sh
tools/profile.sh --smoke
tools/dispatch.sh
tools/wasm.sh
tools/headers.sh
tools/scalable.sh
echo 'All checks passed'
