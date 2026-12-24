#!/usr/bin/env bash
# NIMONY must be the experimental compiler, not the user's installed version.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${NIMONY:?set NIMONY to the patched compiler}"
mkdir -p build
# repmovsq invalidates RSI. pmovmskb writes, rather than reads, that register.
"$(dirname "$NIMONY")/nifasm" -o:build/ark-overwrite experimental/arkham/overwrite.nif
for mode in debug release; do
  args=(n -d:simdfonyArkhamSse2)
  if [[ $mode == release ]]; then args+=(-d:release); fi
  tools/test.sh "ark-$mode" "${args[@]}"
  tools/core2.sh "ark-$mode"
done
tools/noopt.sh -d:simdfonyArkhamSse2
check_code() {
  local exe=build/ark-release-tests-$1 prefix=$2 name; shift 2
  name=$(nm "$exe" | awk -v prefix="$prefix" 'index($3,prefix)==1 {print $3}')
  [[ -n "$name" ]]
  objdump -d -Mintel --disassemble="$name" "$exe" >"build/ark-$prefix.s"
  for op; do grep -m1 -w "$op" "build/ark-$prefix.s"; done
  if grep -qw popcnt "build/ark-$prefix.s"; then echo "unexpected POPCNT in $prefix" >&2; exit 1; fi
}
check_code kernels registerFind pcmpeqb pmovmskb
check_code kernels registerCount pcmpeqb pmovmskb
check_code kernels registerAscii pmovmskb
check_code comparisons compareRegisters pmaxub pcmpeqb pmovmskb
echo 'SSE2 checks passed'
