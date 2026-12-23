#!/usr/bin/env bash
# Re-run each native test on the baseline CPU without POPCNT or SSE4.1.
# Give the name used with tools/test.sh; do not glob stale build artifacts.
set -euo pipefail
cd "$(dirname "$0")/.."
label=${1:-native-release}
for src in comparisons core rounding half blocks kernels runtime multiversion; do
  echo "Conroe: $label/$src"
  "${QEMU:-qemu-x86_64}" -cpu Conroe "build/$label-tests-$src"
done
