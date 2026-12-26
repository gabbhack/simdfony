# Simdfony V2 Implementation & Verification Report

**Date:** 2026-12-26  
**Specification:** [docs/architecture-v2.ru.md](architecture-v2.ru.md)  
**Source Tree:** `src/` (V2 cutover complete; zero compatibility layer, zero second dispatcher)

---

## 1. Compiler Versions & Release Base Policy (§3.0–3.3)

| Profile | Nimony Revision | Status & Policy |
|---|---|---|
| **PIN** (release base) | `e5cbbd7794d574cfa4be22057ba1f9c851d80b74` (`nimony.rev`) | Active release base (`nimony.rev` **unchanged**). Uses `--cpu:x86v3`; passes `-d:simdfonyProfilePin`; does not use `--fullCheck`. All T0–T7 suites pass on supported targets. |
| **NEXT** (candidate) | `c50870a19c00524c77dc1768ba84056b3a5e3d4a` (`nimony.next.rev`) | Mandatory PR/push CI coverage (`linux-next`: `next-gates` + `next-release` in `.github/workflows/ci.yml`), reproducible via `tools/bootstrap.sh --profile NEXT`. Uses `--cpu:amd64 --cpuExtension:x86v3`, `check --fullCheck`, and `-d:simdfonyVerifiedNextProfile` (only when SHA is verified). **Not promoted to `nimony.rev`** because two upstream Arkham codegen blockers remain open in stock `c50870a1`. |
| **PATCH-arm64 / PATCH-amd64** | `c50870a1` + isolated local patch | Supported as separate, patch-hash-keyed CI profiles in `tools/regressions.sh` (`SKIP` when unset; never merged into stock NEXT or required of clients). |

### Strict SHA Verification & Compile-Time Policy Isolation
- `tools/env.sh` contains **zero hardcoded `/tmp/` paths** and verifies the actual compiler SHA against `nimony.rev` / `nimony.next.rev` via `git rev-parse HEAD` or `<nimony_root>/.nimony.rev`, failing immediately on any mismatch (even if `SIMDFONY_ALLOW_UNVERIFIED_SHA=1`). Under explicit local `SIMDFONY_ALLOW_UNVERIFIED_SHA=1`, `V2_NEXT_VERIFIED` stays `0` and `-d:simdfonyVerifiedNextProfile` is never emitted.
- `src/simdfony/private/plugin/policy.nim` gates `useNextAmd64Policy` at compile time behind `defined(simdfonyNextAmd64Policy) and defined(simdfonyVerifiedNextProfile) and (not defined(simdfonyProfilePin)) and (currentArch == archAmd64) and (currentBackend == backendNative)`, emitting hard `{.error.}` rejections for bare `-d:simdfonyNextAmd64Policy` without `-d:simdfonyVerifiedNextProfile` or any combination with `-d:simdfonyProfilePin`.
- `tools/regressions.sh` uses exact per-client and per-diagnostic `KNOWN-FAIL` matching (requiring a non-empty expected diagnostic substring; any unlisted failure or changed diagnostic is `UNEXPECTED-FAIL`).

### Open Upstream Blockers Preventing `nimony.rev` Promotion
1. **Native ARM64 `VdupOp` (`src/arkham/risc/value.nim`, §3.1):** Materializes `float32` literals as `binary64` before `dup v*.4s`, yielding `0.0` in `arm32literal`, `arm32openarray`, and `arm32splat` on stock NEXT (`n --cpu:arm64 -d:release`). On PIN `e5cbbd77`, `arm32literal` and `arm32splat` pass, while `arm32openarray` reproduces the pre-existing `openArray` defect (`KNOWN-FAIL`).
2. **Native amd64 3-slice `aggrAddrInto` (`src/arkham/x64/value.nim`, §3.3):** Fails in Nifasm (`Operation 'cmp' requires compatible types, got (i 64) and (ptr (f 32))`) on plain `for i in 0 ..< d.len: d[i] = a[i] * b[i] + c[i]` (`tests/t0/mul3_plain.nim`) and 8/8 combinations of `bench/tails.nim`. T6b isolates this on verified NEXT via `-d:simdfonyVerifiedNextProfile -d:simdfonyNextAmd64Policy` (only on `amd64` native) without hiding `mul3_plain` or altering PIN behavior.

---

## 2. Supported Target & Backend Matrix

| Target / Backend | Build Profile | Status | Implementation Highlights |
|---|---|---|---|
| Linux `amd64` — `nimony c -d:release` (GCC & Clang) | PIN & NEXT | **Supported (PASS)** | Baseline SSE2 + runtime-dispatched AVX2 / AVX-512BW / AVX-512F+FMA / VBMI2 (`keepBytes`) / F16C & FP16+VL (`half` slice ops). Verified under QEMU `Conroe`, `Nehalem`, `Haswell,-popcnt`, `Haswell`, `Skylake-Server`, `Icelake-Server`. |
| Linux `amd64` — `nimony n -d:release` | PIN (release); NEXT (verified T6b opt-in) | **Supported on PIN (PASS)** | Little-endian 8-byte SWAR for byte scans, Shoggoth-vectorized `f32Plain` default for `axpy`/`dotFast` (SSE2 `mulps`/`addps`, 2.08×–3.05× faster than explicit `Float128`), baseline SSE2 software rounding & `float -> uint64` split, software popcount (no implicit POPCNT). Verified on Conroe QEMU. Stock NEXT blocked on 3-read-slice indexed `mul3_plain`. |
| Linux `amd64` — static V3 (`--cpu:x86v3` on PIN / `--cpu:amd64 --cpuExtension:x86v3` on NEXT) | PIN & NEXT | **Supported (PASS)** | Static AVX2 `compress` and F16C `Pack` conversions with zero runtime CPU probing; no width-changing pack aliases. |
| Linux `arm64` — `nimony c -d:release` (baseline NEON & `-d:simdfonyScalable` Linux SVE) | PIN & NEXT | **Supported (PASS)** | NEON baseline + HWCAP-gated SVE (`AT_HWCAP & (1<<22)`), separate `ASIMDHP` (`1<<10`) for FP16 arithmetic via centralized `probe.nim`, fixed `-msve-vector-bits` rejected. Verified under `qemu-aarch64` (`cortex-a53`, `max`, `sve=off`, `16B`, `32B`, `48B`, `64B`). |
| Linux `riscv64` — `nimony c -d:release -d:simdfonyScalable` (RVV + FP32) | PIN & NEXT | **Supported (PASS)** | Static RVV using returned `vl` (never `VLMAX`), tail-undisturbed `_tu` dot accumulators. Verified under `qemu-riscv64` (`vlen=128/256/512`, `rvv_ta_all_1s`, `rvv_ma_all_1s`, `rvv_vl_half_avl`). |
| Linux `arm64` — `nimony n -d:release` | NEXT (unpatched) | **Blocked (upstream §3.1)** | Blocked by `VdupOp` literal miscompilation on unpatched `c50870a1`. Reported separately in `tools/regressions.sh`; use `nimony c` on arm64 until upstream fix lands. |

---

## 3. Public Architecture & §4.4 Migration Table

Simdfony V2 contains **zero compatibility shims** and **one single dispatch/plan/probe architecture** (`private/facts` + `trusted/probe` + `private/plan` + `private/validation`). All runtime CPU/OS feature detection — including F16C, AVX-512 FP16+VL, NEON, and Linux `HWCAP_ASIMDHP` for `simdfony/half` — is centralized exclusively in `src/simdfony/private/trusted/probe.{h,nim}` (zero duplicate CPUID/XCR0/`getauxval`/atomic caches in `halfops.h`).

### Delivered Module Surface (10 Public Modules — see [docs/api.md](api.md))
- `simdfony` — re-exports **only** `simdfony/execution`, `simdfony/bytes`, and `simdfony/f32` (never triggers any plugin).
- `simdfony/execution` — `Execution* = enum autoSelect, reference, max128, max256, max512` (zero value = `autoSelect`; only `autoSelect` permits SVE/RVV).
- `simdfony/byteTypes` — `ByteRun* = tuple[stop: int, nonAscii: bool]`, `ByteCmp* = enum byteEq, byteNe, byteLt, byteLe, byteGt, byteGe`.
- `simdfony/bytes` — 7 read operations + `*With(exec: Execution; ...)` on both `openArray[byte]` and `openArray[char]` (mandatory `first: int`, shared single-body templates across production and `-d:simdfonyTracePlan`, `{.noinline.}` slow paths for compact leaf 0–16B prefix scanning), plus `keepBytes[op]`, `keepBytesWith[op]`, `removeByte`, `removeByteWith`.
- `simdfony/f32` — `axpy`, `axpyWith`, `tryAxpy`, `tryAxpyWithin`, `dotFast`, `dotFastWith`, `dotOrdered`, `dotWide`.
- `simdfony/packs` — `Lane`, `Pack[1..64, T]`, `Mask[1..64]`, `GatherPlan[1..64]`, concrete aliases `U8x16..F64x8`, §5.2 failure codes, zero runtime CPU probing.
- `simdfony/blocks` — closed holeless-prefix `ActivePack`/`ActiveMask`, `activePacks` yielding `(offset, ActivePack)` for `openArray[T]` and `openArray[char]`→`byte`, `fullPacks`, `paddedPacks`, renamed block algorithms, and T3b `inSet`, `inRange`, `prefixXor`, `oddRunFollowers`.
- `simdfony/half` — binary16 `fromHalfBits`/`toHalfBits`/`addHalf`/`subHalf`/`mulHalf`/`divHalf` on `uint16` & `Pack`, separate `hasHalfConversions()` (F16C/NEON) vs `hasHalfArithmetic()` (FP16+VL/ASIMDHP) sourced exclusively from `probe.nim`, and single-probe `*Into` slice passes.
- `simdfony/fixed` — narrow structural concepts and 5 fixed-width kernels for third-party/move-only types (zero CPU probing, no root re-export).
- `simdfony/loops` — opt-in `{.simdLoop.}` / `{.simdLoopWith(name).}` plugin on `MapSpec` preserving exact public callback signatures without hidden `Execution` parameters.

### §4.4 Legacy-to-V2 Disposition Table

| Legacy V1 API / Feature | V2 Disposition |
|---|---|
| Broad root `import simdfony`, `simdfony/dispatch`, `SimdLevel`, `detectSimd()`, `supported()`, leading level arg | **Removed.** Root exports only slice APIs & `Execution`. Use `findByte(x, 0, k)` or `findByteWith(max256, x, 0, k)`. |
| `U8s`, `F32s`, other width-changing aliases, `-d:simdfonyV3` / `-d:simdfonyV4` | **Removed.** Use fixed concrete aliases (`U8x16`, `F32x4`, `Pack[N, T]`) or width-agnostic slice APIs. Static C codegen uses compiler ISA macros directly. |
| `dot`, `dot(V, ...)`, `findByte(V, ...)` `typedesc` overloads in root | **Renamed / Separated.** Root provides `dotFast` / `dotOrdered` / `dotWide` (no `typedesc`). Exact-width custom types use `simdfony/fixed` or `blocks.fullPacks`. |
| `simdfony/concepts` + aggregating aliases (`SearchMask`, `ByteVector`, `Float32Vector`) | **Moved & Narrowed.** Narrow structural concepts and 5 kernels live in `simdfony/fixed`; aggregating aliases removed; not registered in runtime dispatch. |
| `packs`, `activePacks` (no offset), `fullPacks` | **Updated.** `activePacks` yields `(offset, ActivePack)` (safe default, also supports `openArray[char]`→`byte`); raw padded access explicitly named `paddedPacks`; `fullPacks` & `loadPart` retained. |
| `simdMap`, `simdMapInto`, `simdKeepIf`, `simdPartition`, `simdFindIf`, `simdCountIf`, `simdAnyIt`, `simdAllIt`, `simdReduce`, `positionsOf` | **Moved & Renamed** in `simdfony/blocks` (explicit `V` required, validated via `private/validation.nim`): `mapBlocks`, `mapBlocksInto`, `keepBlocks`, `partitionBlocks`, `findBlocks`, `countBlocks`, `anyBlocks`, `allBlocks`, `foldBlocks`, `positionsOf`. |
| `simdFilter` (`simdfony/experimental` plugin) | **Removed.** Replaced by `keepBytes[op]` / `removeByte` in `simdfony/bytes` (zero plugin, single VBMI2 gateway) and `keepBlocks` for arbitrary predicates. |
| `simdfony/multiversion`, `simdKernel`, `simdLoop` (hidden `SimdLevel` param) | **Replaced.** `simdKernel` removed from stable core; `{.simdLoop.}` moved to `simdfony/loops` on single-pass `MapSpec` with exact callback signature on baseline and scalable builds. |
| `fromHalfBits`, `toHalfBits`, `addHalf`..`divHalf` | **Isolated** in `simdfony/half` on `uint16` storage; `+` on `Pack[N, uint16]` never means FP16; F16C conversions and FP16/ASIMDHP arithmetic checks centralized in `probe.nim`. |
| `experimental/arkham/bytes.patch` / `-d:simdfonyArkhamSse2` | **Removed from V2.** Rejected on NEXT; native byte scans use little-endian 8-byte SWAR. |

---

## 4. Consolidated Verification Results

### 4.1 Package & Gate Verification Summary

| Work Package / Gate | Scope & Verification Result |
|---|---|
| **T0 · Toolchain, CI & Regressions** (`tools/{env,bootstrap,regressions,test,ci}.sh`, `.github/workflows/ci.yml`) | **PASS** — `nimony.rev` + `nimony.next.rev` strict SHA verification; zero `/tmp/` paths; exact per-client/per-diagnostic `KNOWN-FAIL` matching (`PASS=14 KNOWN-FAIL=16 UNEXPECTED-PASS=0 UNEXPECTED-FAIL=0` on NEXT `--with-tails`; `8/8` tails PASS on PIN); mandatory `linux-next` PR CI jobs (`next-gates`, `next-release`). |
| **T1 + T2 · Core Foundation** (`execution`, `byteTypes`, `trusted/spans`, `validation`, `facts`, `trusted/probe`, `plan`) | **PASS** — 26/26 backend×flag runs + 4/4 conflicting-flag rejects; 23,409×2 `relate` pairs; 15 child `-d:noAssertions` failure checks; 14/14 single-bit C↔Nimony probe map; `max512` never picks SVE/RVV; 0 probes on empty/reference/short/max256-filter/native. |
| **T3a + Byte T4b · Byte Scans** (`bytes`, `scanImpl`, `bytesImpl`, `trusted/bytescan.*`) | **PASS** — Deduplicated single-template production+trace bodies & leaf 0–16B prefix fast paths (`{noinline}` `*Slow` dispatch); 7/7 host runs (`n`/`c`, GCC/Clang, `-d:noAssertions`, `-d:simdfonyTracePlan`, `-d:simdfonyScalar`), 12/12 negative compile-time rejects (`ambiguous call` for `[]`, `K=0/9` on PIN & NEXT `--fullCheck`), 3/3 NEXT runs, 7/7 Arm64 SVE & RISC-V RVV QEMU runs, Conroe/Nehalem/Haswell±POPCNT QEMU, and `examples/textScan.nim` 4/4 PASS. |
| **T3b + T5 · Values, Blocks, Half, Fixed** (`packs`, `blocks`, `half`, `fixed`, `byteMasks`) | **PASS** — Centralized `probe.nim` FP16/F16C/ASIMDHP probing (zero duplicate probe logic in `halfops.h`); `docs/api.md` synced; `tools/compat.sh --if-available` 4/4 compiler suites PASS (incl. freestanding aarch64 & zig cc FP16 `.8h`); `tests/t5_half.nim` 6/6 PASS (incl. arm64 QEMU `cortex-a53` `arith=false` & `max` `arith=true`); 28/28 runs across `t5_*`/`byteMasks`, 35 child failure checks, 21/21 compile-time rejects. |
| **T4a · Byte Filter** (`filterloops`, `trusted/filter.{h,nim}`, `tools/predicates.sh`) | **PASS** — All 65,536 `(key, byte)` pairs × 6 ops on `n`/`c` (GCC & Clang) + QEMU `Conroe`/`Haswell-noTSX`/`Skylake-Server`/`Icelake-Server`; `-d:simdfonyFilterModel` probe/block proof; strict ELF body count proof (see §4.3). |
| **T4b · Float32 Kernels** (`f32`, `floatImpl`, `trusted/f32ops.*`, `plan.nim`) | **PASS** — `chooseF32` splits cleanly by `op` & backend; native amd64 defaults to `f32Plain` (`y[i] = y[i] + a * x[i]`, Shoggoth 2× SSE2 unrolling, 2.08×–3.05× speedup matching `plain_for`); 24/24 x86-64 runs (`t2_plans`, `t4b_f32`, `t4b_f32_child`), 15 A2/length child failure checks, `dotOrdered` anti-FMA & cancellation proofs, 3/3 Arm64 SVE QEMU, 5/5 RISC-V RVV QEMU. |
| **T6a · `simdLoop` on `MapSpec`** (`loops`, `private/plugin/*`, `trusted/loopops.nim`) | **PASS** — Single-pass `MapSpec` with exhaustive `case`, exact callback signature on baseline & scalable, 4/4 compile-time PIN/unverified-NEXT policy safety rejects (`tests/t6/reject_next_policy_pin.nim`), 14/14 PIN plan parity, 32/32 compile-time rejects on PIN & NEXT `--fullCheck`, 16/16 dynamic `-d:noAssertions` checks, 6/6 SVE/RVV QEMU runs, zero `/tmp/` paths. |
| **T6b · NEXT Native amd64 Policy** (`-d:simdfonyVerifiedNextProfile -d:simdfonyNextAmd64Policy`) | **PASS** — Bare `-d:simdfonyNextAmd64Policy` rejected on PIN & NEXT; 8/8 NEXT `--fullCheck`, 6/6 NEXT `n`/`c` baseline & V3 runs, 5/5 single-indexed (0..2 read slices) & 7/7 `Pack[1]+Pack[4]` padded (3+ read slices, 0 broken `laneIndices`), 4/4 Arm64 isolation, 6/6 3-seed×16-expr differential runs (96 expr builds+runs, 0 mismatches). |
| **T7 · Quality Gates** (`audit.sh`, `imports.sh`, `api.sh`, `allocations.sh`, `guard.nim`, `codegen.sh`, `compat.sh`) | **PASS** — See §4.2–4.4 below (`codegen.sh` PASS on both PIN and NEXT). |

### 4.2 Trusted Boundary, API, Import, Allocation & Guard-Page Gates
- **Source Audit (`tools/audit.sh` & `tools/audit/baseline.txt`):** **PASS** — `46` `.nim` files scanned across `src/`, `58` trusted-only inventory lines matching `tools/audit/baseline.txt` exactly (`halfblocks.nim` `header`/`importc` reduced from `8` to `7` after centralizing FP16 probing in `probe.nim`), **0 violations** outside `src/simdfony/private/trusted/`.
- **Module Imports (`tools/imports.sh`):** **PASS** — `10/10` single public imports, `90/90` ordered import pairs, `0` root symbol leaks (`Pack`, `Lane`, `ActivePack`, `SimdLevel`, `detectSimd`, `simdLoop`, `U8s`, `F32s`), and plain `import simdfony` produces **0** plugin artifacts (verified against `{.simdLoop.}` positive control).
- **Public API Stability (`tools/api.sh`):** **PASS** — `268` public declarations identical across baseline, reference (`-d:simdfonyScalar`), V3 (`--cpu:x86v3` / `--cpuExtension:x86v3`), and scalable (`--cpu:arm64 -d:simdfonyScalable`); **0** private re-exports; **0** `func` → `proc` weakenings.
- **Zero Heap Allocations (`tools/allocations.sh` & `tests/contracts/noAlloc.nim`):** **PASS** — `4/4` C runs (GCC & Clang × Scalar/Padded tails, intercepting `malloc`/`calloc`/`realloc`/`mi_*` with mandatory `newSeq` positive control) and native `objdump -d` disassembly (`0` allocator calls inside `<checkNoAllocRegion>`).
- **Guard Pages (`tests/guard.nim`):** **PASS** (`n` & `c` `-d:release`) — `PROT_NONE` guard pages flush against input and output buffers + left/right sentinels across lengths `0..256` (bytes/masks/filters) and `0..64` (f32/loops).

### 4.3 T4a Filter ELF Linking Proof (§7.6, §11.5)

Verified by `tools/predicates.sh` under default release linking (no `-ffunction-sections` or `--gc-sections`), identical on **both GCC and Clang**:

| Client | Hardware `sf_keep_*` Bodies in ELF | Disassembly Proof |
|---|---:|---|
| `importOnly` | **0** | No `sf_keep_*` symbol or `vpcompressb` |
| `one` (`byteNe` only) | **1** | `sf_keep_ne` with `vpcompressb zmm`, `vpcmp`/`vptest`, `popcnt` |
| `all` (all 6 `ByteCmp` ops) | **6** | `sf_keep_eq`, `sf_keep_ne`, `sf_keep_lt`, `sf_keep_le`, `sf_keep_gt`, `sf_keep_ge` |
| `shared` (3 modules using `byteNe`) | **1** | Single `sf_keep_ne` body, zero cross-module duplication |
| `all -d:simdfonyScalar` | **0** | Zero hardware filter bodies |

### 4.4 Mutation Testing (§10.2)

Verified by `tools/mutations.sh` on disposable copies under `build/v2-mutations/`: **14/14 killed, 0 no-op edits** (unmutated control passed first).

| # | Mutant | Target File | Killing Diagnostic |
|---:|---|---|---|
| 1 | `nonAsciiAfterDelim` | `trusted/bytescan.h` | `scanUntil byte mismatch n=32 first=0 stop=16 high=17` |
| 2 | `lostNonAsciiTransition` | `private/scanImpl.nim` | `scanUntil byte mismatch n=17 first=0 stop=16 high=0` |
| 3 | `resetOddRunCarry` | `private/byteMasks.nim` | `oddRunFollowers carryOut mismatch` |
| 4 | `wsInclude0x0B` | `tests/byteScans.nim` | `skipIn ws byte stopAt=0` |
| 5 | `dropActiveMask` | `blocks.nim` | `not must stay in domain` |
| 6 | `loseLastBlock` | `blocks.nim` | `covered full slice` |
| 7 | `filterStridePlus2` | `private/filterloops.nim` | `cannot prove loop invariant at the end of an iteration` |
| 8 | `filterGeToGt` | `trusted/filter.h` | `stable prefix mismatch` |
| 9 | `vbmi2OnBwAlone` | `trusted/probe.h` | `wide` (CPUID/XCR0 decoder test) |
| 10 | `bypassExecLimit` | `private/plan.nim` | `max512 on SVE build must NOT probe SVE` |
| 11 | `reprobeInDispatch` | `trusted/filter.nim` | `wrong filter probe count` (`-d:simdfonyFilterModel`) |
| 12 | `overlapAfterWrite` | `f32.nim` | `tryAxpy must make zero writes on any error` |
| 13 | `hostileOperatorCapture` | `private/plugin/codegen.nim` | `loops_bindings.nim` assertion failure (`..<` captured) |
| 14 | `falseTailVectorization` | `trusted/f32ops.h` | `False vectorization: missing ymm multiply-add inside sf_dot_avx2 loop` |

---

## 5. Benchmark Summaries (§10.3–10.4, §11.3)

All benchmarks use deterministic fixed-seed inputs and verify every output element/index and guard sentinel outside the timer.

### 5.1 T3a Byte Scans — Short 0–16B & Full Buffer (`bench/byteScans.nim`, full 9 trials, `taskset -c 3`, 8,192 B, PIN `e5cbbd77`)

After isolating cold SIMD/SWAR dispatch into `{.noinline.}` `*Slow` helpers and eliminating stack-canary / 7-argument spills in `bytes.nim`, `scanImpl.nim`, and `bytesImpl.nim`:

| Operation / Stop Position | Backend | `plain` | `autoSelect` Before | `autoSelect` After | Speedup vs Before |
|---|---|---:|---:|---:|---:|
| `scanUntil2OrBelow` stop=**2** | `c -d:release` | 4.16 ns | 8.01 ns | **2.73 ns** | **2.93×** (1.52× faster than plain) |
| `scanUntil2OrBelow` stop=**15** | `c -d:release` | 16.41 ns | 19.79 ns | **14.83 ns** | **1.33×** (1.11× faster than plain) |
| `scanUntil2OrBelow` stop=**64** | `c -d:release` | 63.10 ns | 36.27 ns | **34.21 ns** | **1.06×** (1.84× faster than plain) |
| `scanUntil2OrBelow` stop=**8191** | `c -d:release` | 8197.8 ns | 265.78 ns | **256.96 ns** | **1.03×** (31.9× faster than plain) |
| `scanUntil2OrBelow` stop=**2** | `n -d:release` | 8.33 ns | 14.37 ns | **9.25 ns** | **1.55×** (+0.93 ns vs plain) |
| `scanUntil2OrBelow` stop=**15** | `n -d:release` | 20.16 ns | 34.86 ns | **13.81 ns** | **2.52×** (1.46× faster than plain) |
| `scanUntil2OrBelow` stop=**64** | `n -d:release` | 81.17 ns | 78.39 ns | **46.81 ns** | **1.67×** (1.73× faster than plain) |
| `scanUntil2OrBelow` stop=**8191** | `n -d:release` | 15794.8 ns | 4788.0 ns | **3699.2 ns** | **1.29×** (4.27× faster than plain) |
| `skipWhileIn_ws` stop=**3** | `c -d:release` | 3.85 ns | 4.96 ns | **2.03 ns** | **2.45×** (1.90× faster than plain) |
| `skipWhileInRange_digits` stop=**3** | `c -d:release` | 5.76 ns | 6.36 ns | **1.74 ns** | **3.66×** (3.32× faster than plain) |

### 5.2 T3b Byte Masks (`bench/byteMasks.nim --smoke`, 2 KiB, median GB/s, PIN `e5cbbd77`)

| Benchmark | `n -d:release` | `c -d:release` (baseline) | `c -d:release --cpu:x86v3` |
|---|---:|---:|---:|
| `inSet_W16` / `inRange_W16` | 0.08 / 0.14 GB/s | 7.17 / 12.39 GB/s | 7.05 / 14.35 GB/s |
| `prefixXor_W16` / `oddRun_W16` | 0.18 / 0.18 GB/s | 5.31 / 7.57 GB/s | 4.95 / 6.20 GB/s |
| `json_sparse_json_off0_W16` | 0.06 GB/s | 2.14 GB/s | 2.22 GB/s |
| `json_long_string_off0_W16` | 0.06 GB/s | 2.17 GB/s | 2.97 GB/s |

### 5.3 T5 Compaction & Binary16 (`bench/compress_half.nim --smoke`, median GB/s, PIN `e5cbbd77`)

| Benchmark | `n -d:release` | `c -d:release` (baseline) | `c -d:release --cpu:x86v3` |
|---|---:|---:|---:|
| `compress_u8x64_p128` portable vs pack | 0.46 vs 0.20 GB/s | 1.04 vs 1.04 GB/s | 1.04 vs **4.70 GB/s** (static AVX2, 0 probes) |
| `half_fromBits` scalar / pack16 / sliceInto | 0.54 / 0.23 / 0.51 GB/s | 0.98 / 0.98 / **32.8 GB/s** | 0.98 / **14.0** / **32.8 GB/s** |
| `half_toBits` scalar / pack16 / sliceInto | 0.65 / 0.35 / 0.66 GB/s | 1.39 / 1.39 / **96.3 GB/s** | 1.39 / **9.18** / **96.3 GB/s** |
| `half_add` scalar / pack16 / sliceInto | 0.32 / 0.19 / 0.28 GB/s | 0.83 / 0.81 / 0.91 GB/s | 0.83 / 0.81 / 0.91 GB/s (`halfArith=false`) |

### 5.4 T4b Float32 Kernels (`bench/f32.nim --smoke`, `taskset -c 0`, PIN `e5cbbd77`)

After switching native amd64 `chooseF32` to `f32Plain` (per `op`) and enabling Shoggoth 2× SSE2 unrolling in `axpyPlain`:

| Operation / Length | Native `plain_for` | Native `auto` Before | Native `auto` After | Native Speedup | C Baseline `auto` |
|---|---:|---:|---:|---:|---:|
| `axpy` `n=257` | 23.5 ns (131.4 GB/s) | 80.5 ns (38.3 GB/s) | **26.4 ns (116.7 GB/s)** | **3.05×** | — |
| `axpy` `n=1024` | 78.2 ns (157.1 GB/s) | 183.1 ns (67.1 GB/s) | **81.4 ns (150.9 GB/s)** | **2.25×** | **154.6 GB/s** |
| `axpy` `n=4096` | 343.6 ns (143.1 GB/s) | 799.3 ns (61.5 GB/s) | **352.5 ns (139.4 GB/s)** | **2.27×** | **124.4 GB/s** |
| `axpy` `n=65536` | 8954 ns (87.8 GB/s) | 13087 ns (60.1 GB/s) | **9648 ns (81.5 GB/s)** | **1.36×** | **77.4 GB/s** |
| `dotFast` `n=1024` | 91.9 ns (89.1 GB/s) | 204.9 ns (40.0 GB/s) | **94.2 ns (87.0 GB/s)** | **2.18×** | **106.2 GB/s** |
| `dotFast` `n=4096` | 353.2 ns (92.8 GB/s) | 743.3 ns (44.1 GB/s) | **357.7 ns (91.6 GB/s)** | **2.08×** | **119.8 GB/s** |
| `dotFast` `n=65536` | 8030 ns (65.3 GB/s) | 11612 ns (45.2 GB/s) | **6768 ns (77.5 GB/s)** | **1.72×** | **99.8 GB/s** |

### 5.5 T6b NEXT Native amd64 Policy (`bench/t6b_probe.nim`, §11.3, 10 alternating runs, `N = 1025`, verified NEXT `c50870a1`)

| Target | Loop | PIN-Policy Baseline | NEXT T6b Policy (`-d:simdfonyVerifiedNextProfile -d:simdfonyNextAmd64Policy`) | Median Paired Ratio `[min; max]` |
|---|---|---:|---:|---:|
| baseline | `lit` (`x*k + 3.25'f32`) | 5186.60 ns | **137.75 ns** | **38.24×** `[33.01; 41.17]` |
| baseline | `six` (`x+a+b+c+d+e+f`) | 13310.18 ns | **319.53 ns** | **40.81×** `[36.14; 47.52]` |
| `--cpuExtension:x86v3` | `lit` (`x*k + 3.25'f32`) | 6735.20 ns | **69.72 ns** | **90.36×** `[86.60; 111.06]` |
| `--cpuExtension:x86v3` | `six` (`x+a+b+c+d+e+f`) | 16768.17 ns | **121.20 ns** | **132.59×** `[125.59; 177.71]` |
