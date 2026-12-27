#!/usr/bin/env bash
# V2 public API surface gate (§4.2–4.4, §10.1):
# Extracts semantic public signatures of all V2 public modules across:
#   1. baseline
#   2. reference (-d:simdfonyScalar)
#   3. V3 (PIN: --cpu:x86v3; NEXT: --cpu:amd64 --cpuExtension:x86v3)
#   4. scalable (--cpu:arm64 -d:simdfonyScalable)
# Verifies:
# - ZERO private re-exports (`simdfony/private/...`) from any public module
# - Root `simdfony.nim` re-exports ONLY `simdfony/{execution,bytes,f32}.nim`
# - ZERO `func` -> `proc` weakening across configurations
# - Identical public API surface across baseline, reference, V3, and scalable builds
set -euo pipefail
cd -P "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$NIMONY")")")")}"
SRC_DIR=${SRC_DIR:-src}
PROFILE=${PROFILE:-PIN}
PURITY_FILE="${V2_API_PURITY:-$PWD/tools/audit/api_purity.txt}"
OUT_ROOT="${V2_API_OUT:-$PWD/build/v2-gates}"
mkdir -p "$OUT_ROOT"
tmp=$(mktemp -d "$OUT_ROOT/api.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

[[ -f "$PURITY_FILE" ]] || { echo "Missing committed API purity baseline: $PURITY_FILE" >&2; exit 1; }

"$NIMONY" n -d:release --silentMake --path:"$NIMONY_ROOT/src/lib" \
  --nimcache:"$tmp/tool-cache" -o:"$tmp/api" tools/audit/publicapi.nim

# Build V2-strict policy awk script:
# - Forbids ANY private re-export from ANY public module (unlike V1's selection.nim carveout).
# - Forbids ANY public `proc` declaration (func->proc weakening) across all 10 V2 modules (§4.3/§10.1).
# - Verifies EVERY pure `func` listed in committed `tools/audit/api_purity.txt` stays a `func`.
# - Enforces root `simdfony.nim` exports ONLY execution, bytes, f32.
cat >"$tmp/v2_policy.awk" <<'AWK'
function overload(    key,i,token,depth,params) {
  key = $1
  for (i = 3; i <= NF; i++) {
    token = $i
    if (token ~ /^\(params/) params = 1
    if ($(i-1) != "(param") key = key " " token
    depth += gsub(/\(/, "", token)
    depth -= gsub(/\)/, "", token)
    if (params && !depth) break
  }
  return key
}
NR == FNR {
  if ($0 ~ /^[[:space:]]*#/ || NF == 0) next
  required_func[$1] = 1
  next
}
$2 == "func" {
  seen_func[$1] = 1
}
$2 == "proc" {
  if ($1 in required_func) {
    print "FAIL: func->proc weakening against api_purity.txt:", overload() > "/dev/stderr"
  } else {
    print "FAIL: unexpected public proc (func->proc weakening):", overload() > "/dev/stderr"
  }
  failed = 1
}
$2 ~ /^\((export|fromexport|exportexcept)$/ && $3 ~ /^simdfony\/private\// {
  print "Unexpected private re-export:", $0 > "/dev/stderr"
  failed = 1
}
$1 == "simdfony" && $2 ~ /^\((export|fromexport|exportexcept)$/ {
  target = $3
  sub(/\)$/, "", target)
  if (target != "simdfony/execution.nim" &&
      target != "simdfony/bytes.nim" &&
      target != "simdfony/f32.nim") {
    print "Unexpected root simdfony re-export:", $0 > "/dev/stderr"
    failed = 1
  }
}
END {
  for (sym in required_func) {
    if (!(sym in seen_func)) {
      print "FAIL: missing required pure func from api_purity.txt:", sym > "/dev/stderr"
      failed = 1
    }
  }
  exit failed + 0
}
AWK

# Self-test the policy script independently:
# Start from a passing baseline fixture matching its own purity list, verify positive
# control passes, then mutate ONLY one rule per negative test and assert BOTH non-zero
# exit AND the exact expected diagnostic (with zero unrelated rule failures).
printf 'sample.foo\n' >"$tmp/p_purity"
cat >"$tmp/p_good" <<'EOF'
sample.foo func . (params) .
simdfony (export simdfony/execution.nim)
simdfony (export simdfony/bytes.nim)
simdfony (export simdfony/f32.nim)
EOF

if ! awk -f "$tmp/v2_policy.awk" "$tmp/p_purity" "$tmp/p_good" 2>"$tmp/p_err" || [[ -s "$tmp/p_err" ]]; then
  echo "FAIL: V2 API policy positive self-test failed:" >&2
  cat "$tmp/p_err" >&2
  exit 1
fi

self_test_reject() {
  local label=$1 expected=$2 max_lines=$3 fixture=$4
  if awk -f "$tmp/v2_policy.awk" "$tmp/p_purity" "$fixture" 2>"$tmp/p_err"; then
    echo "FAIL: V2 API policy self-test '$label' unexpectedly passed" >&2
    exit 1
  fi
  if ! grep -Fq "$expected" "$tmp/p_err"; then
    echo "FAIL: V2 API policy self-test '$label' missed expected diagnostic '$expected':" >&2
    cat "$tmp/p_err" >&2
    exit 1
  fi
  local got_lines
  got_lines=$(wc -l < "$tmp/p_err")
  if (( got_lines > max_lines )); then
    echo "FAIL: V2 API policy self-test '$label' emitted unexpected extra errors ($got_lines > $max_lines):" >&2
    cat "$tmp/p_err" >&2
    exit 1
  fi
}

# 1. private-reexport: valid baseline + 1 private re-export
{ cat "$tmp/p_good"; echo 'bytes (export simdfony/private/trusted/filter.nim)'; } >"$tmp/p_priv"
self_test_reject "private-reexport" "Unexpected private re-export:" 1 "$tmp/p_priv"

# 2. root-leak: valid baseline + 1 unexpected root simdfony re-export
{ cat "$tmp/p_good"; echo 'simdfony (export simdfony/packs.nim)'; } >"$tmp/p_root"
self_test_reject "root-leak" "Unexpected root simdfony re-export:" 1 "$tmp/p_root"

# 3. missing-pure-func: valid baseline minus the required pure func
grep -Fv 'sample.foo func' "$tmp/p_good" >"$tmp/p_missing"
self_test_reject "missing-pure-func" "FAIL: missing required pure func from api_purity.txt: sample.foo" 1 "$tmp/p_missing"

# 4. func-to-proc: valid baseline with required func weakened to proc
sed 's/^sample\.foo func /sample.foo proc /' "$tmp/p_good" >"$tmp/p_weaken"
self_test_reject "func-to-proc" "FAIL: func->proc weakening against api_purity.txt: sample.foo" 2 "$tmp/p_weaken"

# 5. public-proc-disallowed: valid baseline + 1 extra public proc not in purity list
{ cat "$tmp/p_good"; echo 'sample.extra proc . (params) .'; } >"$tmp/p_proc"
self_test_reject "public-proc-disallowed" "FAIL: unexpected public proc (func->proc weakening): sample.extra" 1 "$tmp/p_proc"

collect_profile() {
  local label=$1
  shift
  local sem="$tmp/sem-$label"
  local out="$tmp/sigs-$label"
  local client="$tmp/all_public.nim"
  cat >"$client" <<'NIM'
import simdfony
import simdfony/[execution, bytes, byteTypes, f32, packs, blocks, half, fixed, loops]
NIM
  "$NIMONY" check --silentMake --path:"$SRC_DIR" --nimcache:"$sem" "$@" "$client"

  local src name file src_abs
  src_abs=$(realpath "$SRC_DIR")
  {
    for src in "$SRC_DIR/simdfony.nim" "$SRC_DIR"/simdfony/*.nim; do
      name=$(basename "$src" .nim)
      file=$(grep -lF "(stmts@,1,$src" "$sem/"*.s.nif)
      [[ -f "$file" ]] || { echo "Missing or ambiguous semantic module for $label: $src" >&2; exit 1; }
      "$tmp/api" "$file" "$name" "$src_abs/"
      "$tmp/api" "${file%.nif}.idx.nif" "$name" "$src_abs/"
    done
  } | sort >"$out"
}

echo "=== 1. Collecting V2 public API across baseline, reference, V3 ($PROFILE), scalable ==="
collect_profile baseline
if [[ ${1:-} == --list ]]; then
  cat "$tmp/sigs-baseline"
  exit 0
fi

collect_profile reference -d:simdfonyScalar

if [[ "$PROFILE" == NEXT ]]; then
  collect_profile v3 --cpu:amd64 --cpuExtension:x86v3
else
  collect_profile v3 --cpu:x86v3
fi

collect_profile scalable --cpu:arm64 -d:simdfonyScalable

echo "=== 2. Enforcing V2 policy (no private leaks, exact root exports, committed api_purity.txt) ==="
for cfg in baseline reference v3 scalable; do
  awk -f "$tmp/v2_policy.awk" "$PURITY_FILE" "$tmp/sigs-$cfg"
  # Verify root simdfony exports all 3 required modules
  for req in simdfony/execution.nim simdfony/bytes.nim simdfony/f32.nim; do
    if ! grep -Fq "simdfony (export $req)" "$tmp/sigs-$cfg"; then
      echo "FAIL ($cfg): root simdfony missing required re-export: $req" >&2
      exit 1
    fi
  done
done

echo "=== 3. Verifying identical public signatures across baseline / reference / V3 / scalable ==="
for cfg in reference v3 scalable; do
  if ! diff -u "$tmp/sigs-baseline" "$tmp/sigs-$cfg" >"$tmp/diff-$cfg"; then
    echo "FAIL: public API differed between baseline and $cfg:" >&2
    cat "$tmp/diff-$cfg" >&2
    exit 1
  fi
done

sig_count=$(wc -l < "$tmp/sigs-baseline")
echo "V2 API gate ALL PASSED ($sig_count public declarations identical across baseline, reference, V3, and scalable; 0 private leaks; 0 func->proc weakenings)"
