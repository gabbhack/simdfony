# Validation, Mutation Checks & Benchmarking

## V2 Verification & Quality Gates

All V2 verification scripts live under `tools/` and enforce strict SHA
verification against `nimony.rev` (PIN `e5cbbd77`) and `nimony.next.rev`
(NEXT `c50870a1`) with isolated caches under `build/`.

```sh
# Bootstrap PIN and/or NEXT toolchains into repo-local .tools/{pin,next}/
tools/bootstrap.sh --profile PIN
tools/bootstrap.sh --profile NEXT

# PIN-only CI groups (work without NEXT installed; always pass --profile PIN)
tools/ci.sh --profile PIN v2-gates
tools/ci.sh --profile PIN v2-check
tools/ci.sh --profile PIN v2-release
tools/ci.sh --profile PIN v2-x86
tools/ci.sh --profile PIN v2-cross
tools/ci.sh --profile PIN v2-sanitize
tools/ci.sh --profile PIN v2-debug

# Mandatory NEXT PR CI groups (require verified NEXT toolchain)
tools/ci.sh --profile NEXT next-gates
tools/ci.sh --profile NEXT next-release

# Combined PIN + NEXT CI groups (require both PIN and NEXT installed)
tools/ci.sh --profile both v2-check v2-release v2-x86
```

Individual quality gates:

| Script | What It Verifies |
|---|---|
| `tools/audit.sh` | Unexpanded NIF scan (`tools/audit/audit.nim`) confirming zero unsafe tokens or foreign files outside `src/simdfony/private/trusted/`, matching `tools/audit/baseline.txt`. |
| `tools/imports.sh` | All 10 public V2 modules individually + all 90 ordered pairs, zero root symbol leaks, and zero plugin artifacts on plain `import simdfony`. |
| `tools/api.sh` | Identical public API across baseline, `-d:simdfonyScalar`, static V3 (`PIN` & `NEXT`), and `-d:simdfonyScalable`; zero private re-exports and zero `func` → `proc` weakenings. |
| `tools/allocations.sh` | Zero heap allocations on C (GCC & Clang × Scalar/Padded tails with mandatory `newSeq` positive control) and native `objdump -d` disassembly. |
| `tools/predicates.sh` | 0/1/6/1/0 hardware VBMI2 filter bodies in default release ELFs (GCC & Clang, no `--gc-sections`), plus `-d:simdfonyFilterModel` probe/block verification and QEMU execution. |
| `tools/codegen.sh` | Resolved hot-loop ISA checks (`PIN` & `NEXT`), baseline SSE2 without forbidden AVX/POPCNT/SSE4.1, Conroe QEMU, `dotOrdered` anti-FMA, and static V3 checks. |
| `tools/scalable.sh` | Cross-compiled Arm64 SVE (`off`, `16B`..`256B`) and RISC-V RVV (`128b`..`1024b`), `autoSelect` vs `max512` ceiling enforcement, and Arm64 baseline ASIMDHP half checks (`cortex-a53` vs `max`). |
| `tools/regressions.sh` | Separate per-profile (`PIN`, `NEXT`, `PATCH-arm64`, `PATCH-amd64`) tracking of upstream compiler regressions (`arm32literal`, `arm32openarray`, `arm32splat`, `mul3_plain`, `mul3_simdloop`, `bench/tails.nim`) with exact per-client/per-diagnostic `KNOWN-FAIL` matching. |
| `tools/compat.sh` | Strict C11 `-Wall -Wextra -Werror` compilation of all 10 trusted C headers across Clang 15, AArch64 GCC 12 (FP16 `.8h` + scalable vs fixed SVE rejection), freestanding AArch64, and host GCC/Clang/Zig (`--if-available`). |
| `tools/mutations.sh` | Curated §10.2 mutation suite (15 mutants across all 14 categories, with `#8a`/`#8b` covering portable scalar and AVX-512 VBMI2 `byteGe`) on disposable copies under `build/` (see below). |
| `tests/t6/run_t6_checks.sh` | Full T6a `simdLoop` suite: positive, bindings, `ignoreStyle`, 16-expr differential, 41 compile-time rejects, 8 flag/budget/PIN policy safety rejects (+ PIN constant control), `-d:noAssertions` failures, NIF plan matrix, and QEMU SVE/RVV. |
| `tests/t6b/run_t6b_checks.sh` | Opt-in NEXT amd64 T6b policy verification: `check --fullCheck`, 3-slice padded guard, Arm64 isolation, 3-seed differential, disassembly, and §11.3 paired benchmark. |

---

## Mutation Checks (`tools/mutations.sh`)

Run `tools/mutations.sh` on Linux amd64 with the pinned toolchain, GCC, Clang,
and QEMU. The script copies `src/`, `tests/`, `tools/`, and `bench/` into
disposable directories under `build/` (the live repository tree is never
mutated). It first verifies that **every** unmodified control test passes; then
each mutant gets an isolated copy and cache. A no-op edit, a surviving mutant,
or a failure without the expected diagnostic fails the run.

| # | Mutant | Target | Expected Detector |
|---:|---|---|---|
| 1 | `nonAsciiAfterDelim` | `src/simdfony/private/trusted/bytescan.h` | `scanUntil2OrBelow` byte scan oracle (`nonAscii` excludes delimiter) |
| 2 | `lostNonAsciiTransition` | `src/simdfony/private/scanImpl.nim` | Prefix-to-block `seen` preservation in `tests/byteScans.nim` |
| 3 | `resetOddRunCarry` | `src/simdfony/private/byteMasks.nim` | Exhaustive `oddRunFollowers` carry check in `tests/byteMasks.nim` |
| 4 | `wsInclude0x0B` | `tests/byteScans.nim` | Whitespace set check rejecting VT (`0x0B`) |
| 5 | `dropActiveMask` | `src/simdfony/blocks.nim` | Holeless active-prefix `not` domain check in `tests/t5_blocks.nim` |
| 6 | `loseLastBlock` | `src/simdfony/blocks.nim` | Tail block coverage in `tests/t5_blocks.nim` |
| 7 | `filterStridePlus2` | `src/simdfony/private/filterloops.nim` | Scalar filter loop invariant (`0 <= written <= read <= len`) |
| 8a | `filterGeToGtScalar` | `src/simdfony/private/filterloops.nim` | Exhaustive 65,536-pair `t4a_filter` oracle (portable scalar path, CPU-independent) |
| 8b | `filterGeToGtVbmi2` | `src/simdfony/private/trusted/filter.h` | Exhaustive `t4a_filter` runtime oracle on VBMI2 CPUs + `checkmut vbmi2-ge` disassembly check on non-VBMI2 CPUs |
| 9 | `vbmi2OnBwAlone` | `src/simdfony/private/trusted/probe.h` | Pure CPUID/XCR0 decoder fixture in `tests/t2_plans.nim` |
| 10 | `bypassExecLimit` | `src/simdfony/private/plan.nim` | `max512` never probing/selecting SVE in `tests/t2_plans.nim` |
| 11 | `reprobeInDispatch` | `src/simdfony/private/trusted/filter.nim` | `-d:simdfonyFilterModel` single-probe counter |
| 12 | `overlapAfterWrite` | `src/simdfony/f32.nim` | `tryAxpy` zero-write guarantee on overlap in `tests/t4b_f32.nim` |
| 13 | `hostileOperatorCapture` | `src/simdfony/private/plugin/codegen.nim` | Client-overloaded `<` / `..<` rejection in `tests/t6/loops_bindings.nim` |
| 14 | `falseTailVectorization` | `src/simdfony/private/trusted/f32ops.h` | Disassembly check of main AVX2 loop body (`sf_dot_avx2`) |

---

## V2 Benchmarks

All V2 benchmarks use deterministic fixed-seed inputs, verify every output
element and guard sentinel outside the timer, and support `--smoke` for fast CI
checks or full 9-trial median/IQR sweeps:

```sh
# Byte scans (T3a: early-hit 0..16B latency, K=1..8 runtime sets, full buffers)
nimony c --path:src -d:release -o:build/bench_scans bench/byteScans.nim
taskset -c 3 build/bench_scans --smoke

# Byte classification & carry masks (T3b: inSet, inRange, prefixXor, oddRunFollowers, JSON FSM)
nimony c --path:src -d:release -o:build/bench_masks bench/byteMasks.nim
taskset -c 3 build/bench_masks --smoke

# Compaction & binary16 (T5: compress portable vs static, half scalar/pack/sliceInto)
nimony c --path:src -d:release -o:build/bench_ch bench/compress_half.nim
taskset -c 3 build/bench_ch --smoke

# Float32 kernels (T4b: axpy, dotFast, dotOrdered, dotWide vs plain_for)
nimony c --path:src -d:release -o:build/bench_f32 bench/f32.nim
taskset -c 0 build/bench_f32 --smoke

# T6b NEXT native amd64 simdLoop probe (§11.3: plain, lit, six)
nimony n --path:src -d:release -o:build/bench_t6b bench/t6b_probe.nim
taskset -c 3 build/bench_t6b
```

Never enforce wall-clock timing thresholds on shared CI runners.

---

## Historical V1 Harness Note (`015c8fc`)

Pre-V2 measurement reports ([docs/performance.md](performance.md),
[docs/tails.md](tails.md), and the historical section of
[docs/predicates.md](predicates.md)) were collected on reference commits
`797c04b`, `0e5550a`, and `015c8fc` using the legacy `tools/profile.sh` /
`tools/loopplans.sh` / `tools/differential.sh` scripts. Those scripts were
replaced in V2 by the modular gates and benchmarks listed above; check out
commit `015c8fc` to re-run the legacy profile harness verbatim.
