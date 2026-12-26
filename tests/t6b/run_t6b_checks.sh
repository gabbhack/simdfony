#!/usr/bin/env bash
# Comprehensive T6b verification & §11.3 paired benchmark on NEXT (c50870a1).
# Also verifies PIN (e5cbbd77) T6a defaults remain 100% unchanged and arm64 is isolated.
# Caches strictly under build/v2-loops-t6b/.
set -euo pipefail
cd "$(dirname "$0")/../.."

for d in /tmp/sfony/boot9.Z3NdrW/nimony/bin /tmp/sfony/boot9.Z3NdrW/zig /tmp/sfony/usr/bin; do
  [[ -d $d ]] && PATH="$PATH:$d"
done
export PATH
NEXT_NIMONY="${NIMONY_NEXT:-/tmp/nimony-3628/bin/nimony-before}"
PIN_NIMONY="${NIMONY_PIN:-$(command -v nimony 2>/dev/null || echo /tmp/sfony/boot9.Z3NdrW/nimony/bin/nimony)}"

[[ -x $NEXT_NIMONY ]] || { echo "NEXT nimony not found: $NEXT_NIMONY" >&2; exit 1; }
[[ -x $PIN_NIMONY ]] || { echo "PIN nimony not found: $PIN_NIMONY" >&2; exit 1; }

CACHE_ROOT="$PWD/build/v2-loops-t6b"
mkdir -p "$CACHE_ROOT/xdg-next" "$CACHE_ROOT/xdg-pin"

run_next() {
  XDG_CACHE_HOME="$CACHE_ROOT/xdg-next" "$NEXT_NIMONY" "$@"
}

echo "=== 1. NEXT check --fullCheck (baseline & T6b policy) ==="
for mode in default nextpol; do
  flags=()
  if [[ $mode == nextpol ]]; then flags+=(-d:simdfonyNextAmd64Policy); fi
  for f in tests/t6b/t6b_next_policy.nim tests/t6/loops_positive.nim tests/t6/loops_bindings.nim tests/t6/loops_differential.nim; do
    base=$(basename "$f" .nim)
    run_next check --fullCheck --path:src --silentMake \
      --nimcache:"$CACHE_ROOT/fullcheck-$mode.cache" "${flags[@]}" "$f"
  done
  echo "PASS [NEXT check --fullCheck] $mode (4/4 files)"
done

echo "=== 2. NEXT T6b Policy Execution (amd64 baseline & V3, both tails, plus C) ==="
for target in base v3; do
  tflags=()
  if [[ $target == v3 ]]; then tflags=(--cpu:amd64 --cpuExtension:x86v3); fi
  for tail in Scalar Padded; do
    exe="$CACHE_ROOT/next-n-$target-$tail"
    run_next n -d:release -d:simdfonyNextAmd64Policy -d:"simdfony${tail}Tail" \
      --path:src --silentMake --nimcache:"$exe.cache" "${tflags[@]}" \
      -o:"$exe" tests/t6b/t6b_next_policy.nim
    out=$("$exe")
    echo "PASS [NEXT n $target $tail] $out"
  done
done

# Also verify C backend with -d:simdfonyNextAmd64Policy is unaffected
exe="$CACHE_ROOT/next-c-base"
run_next c -d:release -d:simdfonyNextAmd64Policy --path:src --silentMake \
  --nimcache:"$exe.cache" -o:"$exe" tests/t6b/t6b_next_policy.nim
echo "PASS [NEXT c base] $("$exe")"

# Also verify -d:simdfonyLoopArray under T6b rejects 3-read-slice form cleanly
cat > "$CACHE_ROOT/reject_t6b_3slice.nim" <<'NIM'
import simdfony/loops
func mul3(dst: var openArray[float32]; a, b, c: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] * b[i] + c[i]
NIM
if run_next n -d:release -d:simdfonyNextAmd64Policy -d:simdfonyLoopArray --path:src \
    --silentMake --nimcache:"$CACHE_ROOT/reject-3slice.cache" -o:"$CACHE_ROOT/reject-3slice" \
    "$CACHE_ROOT/reject_t6b_3slice.nim" >"$CACHE_ROOT/reject-3slice.log" 2>&1 || \
   ! grep -Fq "simdLoop: expression form not supported by native array policy" "$CACHE_ROOT/reject-3slice.log"; then
  cat "$CACHE_ROOT/reject-3slice.log" >&2
  echo "FAIL: expected T6b native array policy rejection for 3-slice form" >&2
  exit 1
fi
echo "PASS [NEXT T6b reject] 3-slice form rejected under -d:simdfonyLoopArray"

echo "=== 3. NIF Plan Verification on NEXT amd64 (T6b) AND Arm64 Isolation Check ==="
amd64_tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6b/t6b_next_policy.nim' "$CACHE_ROOT/next-n-base-Scalar.cache"/*.s.nif)
python3 - "$amd64_tree" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
funcs = {}
i = 0
while i < len(lines):
  m = re.match(r'\s*\((func|proc)[^\s]*\s+:([^\s]+)', lines[i])
  if m:
    name = m.group(2)
    buf = [lines[i]]
    bal = lines[i].count('(') - lines[i].count(')')
    i += 1
    while i < len(lines) and bal > 0:
      buf.append(lines[i])
      bal += lines[i].count('(') - lines[i].count(')')
      i += 1
    funcs[name] = "\n".join(buf)
  else:
    i += 1

def targets_of(base):
  for k, v in funcs.items():
    if k.startswith(base + "With."):
      raw = re.findall(r'\(call[^\s]*\s+(tmp\.[^\s\)]+)', v)
      return list(dict.fromkeys(t.split('@')[0] for t in raw))
  raise AssertionError(f"missing {base}With")

# 0..2 distinct read slices MUST be single indexed body!
for k in ("constant", "offset", "six", "horner", "blend"):
  ts = targets_of(k)
  assert len(ts) == 1, f"T6b amd64 {k}: expected 1 indexed body, got {len(ts)}"
  b = funcs[ts[0]]
  assert "laneIndices." in b and "hasFullBlock." not in b, f"T6b amd64 {k}: not indexed!"

# 3+ distinct read slices MUST be Pack[1]+Pack[4] with padded tail and ZERO laneIndices!
for k in ("triplePlus", "tripleMinus", "triplePerm1", "triplePerm2",
          "readsDstTwoInputs", "fourInputs", "fourInputsReadsDst"):
  ts = targets_of(k)
  assert len(ts) == 2, f"T6b amd64 {k}: expected 2 fixed bodies (Pack[1], Pack[4]), got {len(ts)}"
  for t in ts:
    b = funcs[t]
    assert "hasFullBlock." in b, f"T6b amd64 {k} ({t}): missing hasFullBlock"
    assert "laneIndices." not in b, f"T6b amd64 {k} ({t}): forbidden laneIndices emitted!"
  assert "partBlockStore." in funcs[ts[1]], f"T6b amd64 {k}: Pack[4] missing padded tail!"

print("PASS [NIF T6b amd64] 5/5 (0..2 slices) = single indexed; 7/7 (3+ slices) = Pack[1]+Pack[4] padded, 0 indexed")
PY

# Arm64 isolation check: even WITH -d:simdfonyNextAmd64Policy, arm64 MUST keep PIN budget!
run_next check --fullCheck --cpu:arm64 --define:nimNativeBackend -d:simdfonyNextAmd64Policy \
  --path:src --silentMake --nimcache:"$CACHE_ROOT/arm64-iso.cache" tests/t6b/t6b_next_policy.nim
arm_tree=$(grep -lE '^\(stmts@,[^,]*,tests/t6b/t6b_next_policy.nim' "$CACHE_ROOT/arm64-iso.cache"/*.s.nif)
python3 - "$arm_tree" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
funcs = {}
i = 0
while i < len(lines):
  m = re.match(r'\s*\((func|proc)[^\s]*\s+:([^\s]+)', lines[i])
  if m:
    name = m.group(2)
    buf = [lines[i]]
    bal = lines[i].count('(') - lines[i].count(')')
    i += 1
    while i < len(lines) and bal > 0:
      buf.append(lines[i])
      bal += lines[i].count('(') - lines[i].count(')')
      i += 1
    funcs[name] = "\n".join(buf)
  else:
    i += 1

def targets_of(base):
  for k, v in funcs.items():
    if k.startswith(base + "With."):
      raw = re.findall(r'\(call[^\s]*\s+(tmp\.[^\s\)]+)', v)
      return list(dict.fromkeys(t.split('@')[0] for t in raw))
  raise AssertionError(f"missing {base}With")

# On arm64, constant/offset/six/horner MUST stay fixed (PIN policy), NOT switched to indexed!
for k in ("constant", "offset", "six", "horner"):
  ts = targets_of(k)
  assert len(ts) == 2 and all("hasFullBlock." in funcs[t] for t in ts), \
    f"Arm64 isolation FAILED on {k}: targets={ts}"
print("PASS [NIF arm64 isolation] arm64 ignores -d:simdfonyNextAmd64Policy (keeps safe PIN policy)")
PY

echo "=== 4. Seeded Differential Tests on NEXT T6b (seeds 20261224, 42, 17 × baseline & V3) ==="
# Build expression generator (reusing tools/audit/loopexprs.nim logic via python/nimony)
gen_exe="$CACHE_ROOT/loopexprs"
run_next n -d:release --silentMake --nimcache:"$gen_exe.cache" -o:"$gen_exe" tools/audit/loopexprs.nim

for seed in 20261224 42 17; do
  client="$CACHE_ROOT/diff-$seed.nim"
  cat > "$client" <<'NIM'
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

template check(expr, expected, actual: untyped) {.untyped.} =
  block:
    var x, y, z, before, after = default(array[259, float32])
    for i in 0 ..< x.len:
      x[i] = float32(i mod 9 - 4)
      y[i] = float32(1 shl (i mod 3))
      z[i] = float32(3 - i mod 7)
      before[i] = float32(1 shl ((i + 1) mod 3))
    for n in 0 .. 257:
      if n > 65 and n notin 127 .. 129 and n < 255: continue
      for same in [false, true]:
        after = before
        var d = after.toOpenArray(1, n)
        if same: actual(d, d, d, d, 2'f32)
        else: actual(d, x.toOpenArray(1, n), y.toOpenArray(1, n), z.toOpenArray(1, n), 2'f32)
        if after[0] != before[0] or after[n + 1] != before[n + 1]:
          failedAssertImpl("generated loop overrun: " & expr)
        for i in 1 .. n:
          let value = if same: expected(before, before, before, before, 2'f32, i)
                      else: expected(before, x, y, z, 2'f32, i)
          if after[i] != value:
            echo "n=", n, " i=", i, " aliased=", same, " got=", after[i], " want=", value
            failedAssertImpl("generated loop mismatch: " & expr)
NIM
  "$gen_exe" "$seed" all >> "$client"
  for target in base v3; do
    tflags=()
    if [[ $target == v3 ]]; then tflags=(--cpu:amd64 --cpuExtension:x86v3); fi
    exe="$CACHE_ROOT/diff-$seed-$target"
    run_next n -d:release -d:simdfonyNextAmd64Policy --path:src --silentMake \
      --nimcache:"$exe.cache" "${tflags[@]}" -o:"$exe" "$client"
    out=$("$exe")
    echo "PASS [NEXT diff seed=$seed $target] 16 exprs: $out"
  done
done

echo "=== 5. §11.3 Paired Benchmark + Disassembly Check (NEXT baseline & V3) ==="
for policy in pinpol nextpol; do
  pflags=()
  if [[ $policy == nextpol ]]; then pflags=(-d:simdfonyNextAmd64Policy); fi
  for target in base v3; do
    tflags=()
    if [[ $target == v3 ]]; then tflags=(--cpu:amd64 --cpuExtension:x86v3); fi
    exe="$CACHE_ROOT/probe-$policy-$target"
    run_next n -d:release --path:src --silentMake --nimcache:"$exe.cache" \
      "${pflags[@]}" "${tflags[@]}" -o:"$exe" bench/t6b_probe.nim
    objdump -d -Mintel --no-show-raw-insn "$exe" > "$exe.s"
  done
done

# Verify SIMD instructions (mulps/addps on base, vmulps/vaddps on v3) in nextpol generated kernels
python3 - "$CACHE_ROOT/probe-nextpol-base.s" "$CACHE_ROOT/probe-nextpol-v3.s" <<'PY'
import re, sys
for label, path, expect_ops in [
  ("base", sys.argv[1], ("mulps", "addps")),
  ("v3",   sys.argv[2], ("vmulps", "vaddps")),
]:
  text = open(path).read()
  # Extract tmp.* / tmp_* functions generated for lit and six
  funcs = re.findall(r'<tmp[._]\d+[._][^>]+>:\n(.*?)(?=\n[0-9a-f]+ <|\Z)', text, re.S)
  assert len(funcs) >= 2, f"{label}: expected >=2 tmp.* kernels, got {len(funcs)}"
  found = {op: any(re.search(rf'\b{op}\b', f) for f in funcs) for op in expect_ops}
  assert all(found.values()), f"{label}: missing expected SIMD ops in tmp.*: {found}"
  print(f"PASS [disasm NEXT {label}] verified {expect_ops} in {len(funcs)} tmp.* kernels")
PY

# Run 10 alternating paired runs (per §11.3 protocol)
for run in {1..10}; do
  order='pinpol-base nextpol-base pinpol-v3 nextpol-v3'
  if (( run % 2 == 0 )); then order='nextpol-v3 pinpol-v3 nextpol-base pinpol-base'; fi
  for cfg in $order; do
    taskset -c "${CPU:-0}" "$CACHE_ROOT/probe-$cfg" > "$CACHE_ROOT/run-$run-$cfg.csv"
  done
done

python3 - "$CACHE_ROOT" <<'PY'
import statistics, sys
root = sys.argv[1]
names = {0: "plain (control)", 1: "simdLoop lit (x*k+3.25)", 2: "simdLoop six (x+a+b+c+d+e+f)"}

def read_medians(path):
  by_id = {0: [], 1: [], 2: []}
  for line in open(path):
    i, ns = line.strip().split(",")
    by_id[int(i)].append(float(ns))
  return {k: statistics.median(v) for k, v in by_id.items()}

print(f"{'Target':<8} {'Loop':<30} {'PIN-pol ns':>11} {'T6b-pol ns':>11} {'Ratio med [min; max]':>24}")
for target in ("base", "v3"):
  pin_runs = [read_medians(f"{root}/run-{r}-pinpol-{target}.csv") for r in range(1, 11)]
  t6b_runs = [read_medians(f"{root}/run-{r}-nextpol-{target}.csv") for r in range(1, 11)]
  for i in (0, 1, 2):
    p_med = statistics.median(r[i] for r in pin_runs)
    t_med = statistics.median(r[i] for r in t6b_runs)
    ratios = [pin_runs[k][i] / t6b_runs[k][i] for k in range(10)]
    r_med = statistics.median(ratios)
    print(f"{target:<8} {names[i]:<30} {p_med:11.2f} {t_med:11.2f} {r_med:7.2f}x [{min(ratios):5.2f}; {max(ratios):6.2f}]")
PY

echo "=== 6. Confirm PIN (e5cbbd77) T6a Plans & Tests Remain 100% Unchanged ==="
bash tests/t6/run_t6_checks.sh | grep -E '^(===|PASS \[parity\]|PASS \[audit\]|=== ALL)'

echo "=== ALL T6b CHECKS PASSED ==="
