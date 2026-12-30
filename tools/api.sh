#!/usr/bin/env bash
# V2 public API surface gate (§4.2–4.4, §10.1):
# Extracts semantic public signatures of all V2 public modules across:
#   1. baseline
#   2. reference (-d:simdfonyScalar)
#   3. V3 (PIN: --cpu:x86v3; NEXT: --cpu:amd64 --cpuExtension:x86v3)
#   4. scalable (--cpu:arm64 -d:simdfonyScalable)
# Verifies:
# - No private re-exports, private types in signatures or public mutable bindings
# - Root `simdfony.nim` re-exports ONLY `simdfony/{execution,bytes,f32}.nim`
# - Every committed `func` overload keeps its full signature and purity
# - Identical public API surface across baseline, reference, V3, and scalable builds
set -euo pipefail
ORIG_PWD=$PWD
cd -P "$(dirname "$0")/.."
source tools/paths.sh
v2_set_src "$ORIG_PWD"
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
: "${NIMONY_ROOT:=$(dirname "$(dirname "$(realpath "$(command -v "$NIMONY")")")")}"
PROFILE=${PROFILE:-PIN}
PURITY_FILE="${V2_API_PURITY:-$PWD/tools/audit/api_purity.txt}"
v2_temp_dir "${V2_API_OUT:-$V2_BUILD_ROOT/gates}" api

[[ -f "$PURITY_FILE" ]] || { echo "Missing committed API purity baseline: $PURITY_FILE" >&2; exit 1; }

"$NIMONY" n -d:release --silentMake --path:"$NIMONY_ROOT/src/lib" \
  --nimcache:"$tmp/tool-cache" -o:"$tmp/api" tools/audit/publicapi.nim

"$NIMONY" n -d:release --silentMake \
  --nimcache:"$tmp/checkapi-cache" -o:"$tmp/checkapi" tools/audit/checkapi.nim

# Self-test the policy checker independently:
# Start from a passing baseline fixture matching its own purity list, verify positive
# control passes, then mutate ONLY one rule per negative test and assert BOTH non-zero
# exit AND the exact expected diagnostic (with zero unrelated rule failures).
# Two overloads differ only in the module defining their parameter type.
cat >"$tmp/sample.s.nif" <<'EOF'
(.nif27)
(stmts
 (func :foo.0. x . . (params (param :x.0 . . Value.0.left .)) .)
 (func :foo.1. x . . (params (param :x.1 . . Value.0.right .)) .))
EOF
"$tmp/api" "$tmp/sample.s.nif" sample "$tmp/" >"$tmp/p_purity"
printf 'sample.foo func . (params (param x . . Value.%s .)) .\n' left right | diff -u - "$tmp/p_purity"
cp "$tmp/p_purity" "$tmp/p_good"
cat >>"$tmp/p_good" <<'EOF'
simdfony (export simdfony/execution.nim)
simdfony (export simdfony/bytes.nim)
simdfony (export simdfony/f32.nim)
EOF

if ! "$tmp/checkapi" "$tmp/p_purity" "$tmp/p_good" 2>"$tmp/p_err" || [[ -s "$tmp/p_err" ]]; then
  echo "FAIL: V2 API policy positive self-test failed:" >&2
  cat "$tmp/p_err" >&2
  exit 1
fi

self_test_reject() {
  local label=$1 expected=$2 max_lines=$3 fixture=$4
  if "$tmp/checkapi" "$tmp/p_purity" "$fixture" 2>"$tmp/p_err"; then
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

# 3. Removing just one overload must fail even though the same name remains.
grep -Fv 'Value.right' "$tmp/p_good" >"$tmp/p_missing"
self_test_reject "missing-pure-overload" "FAIL: missing required pure func from api_purity.txt: sample.foo" 1 "$tmp/p_missing"

# 4. func-to-proc: valid baseline with required func weakened to proc
sed '/Value.left/s/^sample\.foo func /sample.foo proc /' "$tmp/p_good" >"$tmp/p_weaken"
self_test_reject "func-to-proc" "FAIL: func->proc weakening against api_purity.txt: sample.foo" 2 "$tmp/p_weaken"

# 5. public-proc-disallowed: valid baseline + 1 extra public proc not in purity list
{ cat "$tmp/p_good"; echo 'sample.extra proc . (params) .'; } >"$tmp/p_proc"
self_test_reject "public-proc-disallowed" "FAIL: unexpected public proc (func->proc weakening): sample.extra" 1 "$tmp/p_proc"

# 6–10. Resolve Box[Local] -> Local.secret -> Hidden across type declarations.
# Private fields and the template body must not leak into the type check.
cat >"$tmp/hidden.s.nif" <<'EOF'
(.nif27)
(stmts@,1,src/simdfony/private/hidden.nim
 (type :Hidden.0. x . . (object .)))
EOF
cat >"$tmp/selection.s.nif" <<'EOF'
(.nif27)
(stmts@,1,src/simdfony/selection.nim
 (type :Opaque.0. x . . (object . (fld :hidden.0 . . Hidden.0.hidden .)))
 (template :safe.0. x . . (params) Opaque.0. . . (stmts Hidden.0.hidden))
 (type :Alias.0. x . . Hidden.0.hidden)
 (template :returns.0. x . . (params) Box.0.Iabc. . . .)
 (type :Box.0.Iabc. . (at Box.0.other Local.0.) . (object .))
 (type :Local.0. . . . (object . (fld :secret.0 x . Hidden.0.hidden .)))
 (var :v.0. x . (i 64) .)
 (gvar :g.0. x . (i 64) .)
 (tvar :t.0. x . (i 64) .))
EOF
"$tmp/api" --private-types src/simdfony/private/ "$tmp/hidden.s.nif" "$tmp/selection.s.nif" >"$tmp/hidden"
"$tmp/api" "$tmp/selection.s.nif" selection "$tmp/" "$tmp/hidden" >"$tmp/surface"
head -n 2 "$tmp/surface" >>"$tmp/p_good"
"$tmp/checkapi" "$tmp/p_purity" "$tmp/p_good"
for kind in type template var gvar tvar; do
  case $kind in
    type|template) expected='FAIL: private type in public signature:' ;;
    *) expected='FAIL: unexpected public mutable binding:' ;;
  esac
  { cat "$tmp/p_good"; tail -n +3 "$tmp/surface" | grep -F " $kind "; } >"$tmp/p_bad"
  self_test_reject "$kind" "$expected" 1 "$tmp/p_bad"
done

collect_profile() {
  local label=$1
  shift
  local sem="$tmp/sem-$label"
  local out="$tmp/sigs-$label"
  local client="$tmp/all_public.nim"
  cat >"$client" <<'NIM'
import simdfony
import simdfony/[execution, bytes, byte_types, utf8, f32, packs, blocks, half, fixed, loops]
NIM
  "$NIMONY" check --silentMake --path:"$SRC_DIR" --nimcache:"$sem" "$@" "$client"

  "$tmp/api" --private-types "$SRC_DIR/simdfony/private/" "$sem/"*.s.nif >"$sem/private-types"
  local src name file src_abs
  # Semantic indexes preserve the path spelling passed to Nimony, including aliases.
  src_abs=$(realpath --no-symlinks "$SRC_DIR")
  {
    for src in "$SRC_DIR/simdfony.nim" "$SRC_DIR"/simdfony/*.nim; do
      name=$(basename "$src" .nim)
      if ! file=$(grep -lF "(stmts@,1,$src" "$sem/"*.s.nif) || [[ ! -f $file ]]; then
        echo "Missing or ambiguous semantic module for $label: $src" >&2
        exit 1
      fi
      "$tmp/api" "$file" "$name" "$src_abs/" "$sem/private-types"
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
  "$tmp/checkapi" "$PURITY_FILE" "$tmp/sigs-$cfg"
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
