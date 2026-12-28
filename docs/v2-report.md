# Simdfony V2 Implementation & Verification Report

The implementation report dates from 2026-12-26. Verification was updated
on 2026-12-28 against [the V2 specification](architecture-v2.ru.md).
The V2 sources live in `src/` with a single dispatcher.

---

## 1. Compiler Versions & Release Base Policy (§3.0–3.3)

| Profile | Nimony Revision | Status & Policy |
|---|---|---|
| **PIN** (release base) | `e5cbbd7794d574cfa4be22057ba1f9c851d80b74` (`nimony.rev`) | Active release base (`nimony.rev` **unchanged**). Uses `--cpu:x86v3`; passes `-d:simdfonyProfilePin`; does not use `--fullCheck`. All T0–T7 suites pass on supported targets. |
| **NEXT** (candidate) | `c50870a19c00524c77dc1768ba84056b3a5e3d4a` (`nimony.next.rev`) | Mandatory PR/push CI coverage (`linux-next` runs `next-gates`, `next-release`, `v2-sanitize` and `v2-cross`), reproducible via `tools/bootstrap.sh --profile NEXT`. Uses `--cpu:amd64 --cpuExtension:x86v3`, `check --fullCheck`, and `-d:simdfonyVerifiedNextProfile` (only when SHA is verified). **Not promoted to `nimony.rev`** because two upstream Arkham codegen blockers remain open in stock `c50870a1`. |
| **PATCH-arm64 / PATCH-amd64** | `c50870a1` + isolated local patch | Supported as separate, patch-hash-keyed CI profiles in `tools/regressions.sh` (`SKIP` when unset; never merged into stock NEXT or required of clients). |

### Strict SHA Verification & Compile-Time Policy Isolation
- `tools/env.sh` contains **zero hardcoded `/tmp/` paths** and verifies the actual compiler SHA against `nimony.rev` / `nimony.next.rev` via `git rev-parse HEAD` or `<nimony_root>/.nimony.rev`, failing immediately on any mismatch (even if `SIMDFONY_ALLOW_UNVERIFIED_SHA=1`). Under explicit local `SIMDFONY_ALLOW_UNVERIFIED_SHA=1`, `V2_NEXT_VERIFIED` stays `0` and `-d:simdfonyVerifiedNextProfile` is never emitted.
- `src/simdfony/private/plugin/policy.nim` gates `useNextAmd64Policy` at compile time behind `defined(simdfonyNextAmd64Policy) and defined(simdfonyVerifiedNextProfile) and (not defined(simdfonyProfilePin)) and (currentArch == archAmd64) and (currentBackend == backendNative)`, emitting hard `{.error.}` rejections for bare `-d:simdfonyNextAmd64Policy` without `-d:simdfonyVerifiedNextProfile` or any combination with `-d:simdfonyProfilePin`.
- `tools/regressions.sh` uses exact per-client and per-diagnostic `KNOWN-FAIL` matching (requiring a non-empty expected diagnostic substring; any unlisted failure or changed diagnostic is `UNEXPECTED-FAIL`).

### Open Upstream Blockers Preventing `nimony.rev` Promotion
1. **Native ARM64 `VdupOp` (`src/arkham/risc/value.nim`, §3.1)** materializes `float32` literals as `binary64` before `dup v*.4s`, yielding `0.0` in `arm32literal`, `arm32openarray`, and `arm32splat` on stock NEXT (`n --cpu:arm64 -d:release`). On PIN `e5cbbd77`, `arm32literal` and `arm32splat` pass, while `arm32openarray` reproduces the pre-existing `openArray` defect (`KNOWN-FAIL`).
2. **Native amd64 3-slice `aggrAddrInto` (`src/arkham/x64/value.nim`, §3.3)** fails in Nifasm (`Operation 'cmp' requires compatible types, got (i 64) and (ptr (f 32))`) on plain `for i in 0 ..< d.len: d[i] = a[i] * b[i] + c[i]` (`tests/t0/mul3_plain.nim`), on `loops_positive` and `loops_differential` with the stock policy, and on all eight combinations of `bench/tails.nim`. T6b isolates this on verified NEXT via `-d:simdfonyVerifiedNextProfile -d:simdfonyNextAmd64Policy` (only on `amd64` native) without hiding `mul3_plain` or altering PIN behavior.

---

## 2. Supported Target & Backend Matrix

| Target / Backend | Build Profile | Status | Implementation Highlights |
|---|---|---|---|
| Linux `amd64` — `nimony c -d:release` (GCC & Clang) | PIN & NEXT | **Supported (PASS)** | Baseline SSE2 + runtime-dispatched AVX2 / AVX-512BW / AVX-512F+FMA / VBMI2 (`keepBytes`) / F16C & FP16+VL (`half` slice ops). Verified under QEMU `Conroe`, `Nehalem`, `Haswell,-popcnt`, `Haswell,-fma`, `Haswell`, `Skylake-Server`, `Icelake-Server`. |
| Linux `amd64` — `nimony n -d:release` | PIN (release); NEXT (verified T6b opt-in) | **Supported on PIN (PASS)** | Little-endian 8-byte SWAR for byte scans, Shoggoth-vectorized `f32Plain` default for `axpy`/`dotFast` (SSE2 `mulps`/`addps`, 2.08×–3.05× faster than explicit `Float128`), baseline SSE2 software rounding & `float -> uint64` split, software popcount (no implicit POPCNT). Verified on Conroe QEMU. Stock NEXT blocked on 3-read-slice indexed `mul3_plain`. |
| Linux `amd64` — static V3 (`--cpu:x86v3` on PIN / `--cpu:amd64 --cpuExtension:x86v3` on NEXT) | PIN & NEXT | **Supported (PASS)** | Static AVX2 `compress` and F16C `Pack` conversions with zero runtime CPU probing; no width-changing pack aliases. |
| Linux `arm64` — `nimony c -d:release` (baseline NEON & `-d:simdfonyScalable` Linux SVE) | PIN & NEXT | **Supported (PASS)** | NEON baseline + HWCAP-gated SVE (`AT_HWCAP & (1<<22)`), separate `ASIMDHP` (`1<<10`) for FP16 arithmetic via centralized `probe.nim`, fixed `-msve-vector-bits` rejected. Verified under `qemu-aarch64` (`cortex-a53`, `max`, `sve=off`, `16B`, `32B`, `48B`, `64B`, `128B`, `256B`). |
| Linux `riscv64` — `nimony c -d:release -d:simdfonyScalable` (RVV + FP32) | PIN & NEXT | **Supported (PASS)** | Static RVV using returned `vl` (never `VLMAX`), tail-undisturbed `_tu` dot accumulators and little-endian `vcompress.vm` pack compaction. Verified under `qemu-riscv64` (`vlen=128/256/512/1024`, `rvv_ta_all_1s`, `rvv_ma_all_1s`, `rvv_vl_half_avl`). |
| Linux `arm64` — `nimony n -d:release` | NEXT (unpatched) | **Blocked (upstream §3.1)** | Blocked by `VdupOp` literal miscompilation on unpatched `c50870a1`. Reported separately in `tools/regressions.sh`; use `nimony c` on arm64 until upstream fix lands. |

---

## 3. Public Architecture & §4.4 Migration Table

Simdfony V2 contains **zero compatibility shims** and **one single dispatch/plan/probe architecture** (`private/facts` + `trusted/probe` + `private/plan` + `private/validation`). All runtime CPU/OS feature detection — including F16C, AVX-512 FP16+VL, NEON, and Linux `HWCAP_ASIMDHP` for `simdfony/half` — is centralized exclusively in `src/simdfony/private/trusted/probe.{h,nim}` (zero duplicate CPUID/XCR0/`getauxval`/atomic caches in `halfops.h`).

### Delivered Module Surface (10 Public Modules — see [docs/api.md](api.md))
- `simdfony` — re-exports **only** `simdfony/execution`, `simdfony/bytes`, and `simdfony/f32` (never triggers any plugin).
- `simdfony/execution` — `Execution* = enum autoSelect, reference, max128, max256, max512` (zero value = `autoSelect`; only `autoSelect` permits SVE/RVV).
- `simdfony/byte_types` — `ByteRun* = tuple[stop: int, nonAscii: bool]`, `ByteCmp* = enum byteEq, byteNe, byteLt, byteLe, byteGt, byteGe`.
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
| **T0 · Toolchain, CI & Regressions** (`tools/{env,bootstrap,regressions,test,ci}.sh`, `.github/workflows/ci.yml`) | **PASS** — Both PR profiles run the public API, imports, allocation, example, benchmark smoke, release, sanitizer and cross-target checks. T0 records the exact client and diagnostic for each compiler blocker. The six T6a clients run with stock NEXT on amd64 as well as with the opt-in policy. Native arm64 has its own 19-client sweep. |
| **T1 + T2 · Core Foundation** (`execution`, `byte_types`, `trusted/spans`, `validation`, `facts`, `trusted/probe`, `plan`) | **PASS** — The span tests cover 23,409 byte and 23,409 float pairs, cross-type ranges and runtime addresses across the sign bit. The validators run 18 child-process checks, including with assertions disabled. Plan tests check the C feature bits against Nimony, the fixed-width ceilings and probe counts. |
| **T3a + Byte T4b · Byte Scans** (`bytes`, `scan_impl`, `bytes_impl`, `trusted/bytescan.*`) | **PASS** — Production and trace calls share the 0–16 byte prefix path and the out-of-line scan. The public tests cover empty inputs, runtime byte sets, invalid sizes, and QEMU CPUs from Conroe to Haswell with and without POPCNT. Both profiles build and run `examples/text_scan.nim` on `n` and `c`. |
| **T3b + T5 · Values, Blocks, Half, Fixed** (`packs`, `blocks`, `half`, `fixed`, `byte_masks`) | **PASS** — The scalable matrix runs `byte_masks` and all four T5 clients. RVV disassembly checks `vcompress.vm` and the runtime checks cover split masks and tails. Tests also cover overload capture in `foldBlocks`, one- and four-lane move-only backends, and ASIMDHP half arithmetic on arm64 with and without the feature. |
| **T4a · Byte Filter** (`filterloops`, `trusted/filter.{h,nim}`, `tools/predicates.sh`) | **PASS** — The public `simdfony/bytes` tests exercise all 65,536 `(key, byte)` pairs for each of six operations on native and C builds. QEMU coverage ranges from Conroe to Icelake-Server and includes Haswell without POPCNT. `-d:simdfonyFilterModel` checks probe and block counts. The ELF checks count linked filter bodies (§4.3). |
| **T4b · Float32 Kernels** (`f32`, `float_impl`, `trusted/f32ops.*`, `plan.nim`) | **PASS** — `chooseF32` and its trace distinguish AVX2 with and without FMA. Native amd64 defaults to `f32Plain` (§5.4). The four-lane controls check `dotNative4` and `axpyNative4`, including disjoint and identical AXPY spans. Tests cover overlap and length failures, cancellation in `dotOrdered`, and SVE and RVV vector lengths. The x86 disassembly check rejects FMA in functions reachable from `dotOrdered`. |
| **T6a · `simdLoop` on `MapSpec`** (`loops`, `private/plugin/*`, `trusted/loopops.nim`) | **PASS** — 48 loop rejections and 5 invalid configurations on PIN and NEXT. A separate NIF check requires a single indexed body for each of the seven expressions on portable C riscv64 without RVV. PIN checks 8 additional flag and budget errors and 16 dynamic failures with `-d:noAssertions`. The Linux amd64 job checks seven plan classifications and eight plan and tail combinations per target for native amd64, C amd64 and native arm64. These include Fixed without a tail flag. |
| **T6b · NEXT Native amd64 Policy** (`-d:simdfonyVerifiedNextProfile -d:simdfonyNextAmd64Policy`) | **PASS** — NEXT `--fullCheck` covers the six T6a clients and the policy probe, with and without T6b. On amd64 the automatic plan indexes five expressions and uses padded blocks for seven expressions with at least three reads. Forced Fixed checks both tails on the first five and requires padded tails on the other seven. The arm64 check verifies a single `Pack[1]` fallback outside the PIN budget. Differential tests cover three seeds on baseline and V3. |
| **T7 · Quality Gates** (`audit.sh`, `imports.sh`, `api.sh`, `allocations.sh`, `guard.nim`, `codegen.sh`, `compat.sh`) | **PASS** — See §4.2–4.4 below (`codegen.sh` PASS on both PIN and NEXT). |

### 4.2 Trusted Boundary, API, Import, Allocation & Guard-Page Gates
- **Source Audit (`tools/audit.sh` & `tools/audit/baseline.txt`):** **PASS** — `46` `.nim` files scanned across `src/`, `58` trusted-only inventory lines matching `tools/audit/baseline.txt` exactly (`halfblocks.nim` `header`/`importc` reduced from `8` to `7` after centralizing FP16 probing in `probe.nim`), **0 violations** outside `src/simdfony/private/trusted/`.
- **Module Imports (`tools/imports.sh`):** **PASS** — `10/10` single public imports, `90/90` ordered import pairs, `0` root symbol leaks (`Pack`, `Lane`, `ActivePack`, `SimdLevel`, `detectSimd`, `simdLoop`, `U8s`, `F32s`), and plain `import simdfony` produces **0** plugin artifacts (verified against `{.simdLoop.}` positive control).
- **Public API stability** checks 268 declarations across baseline, reference, V3 and scalable builds. The checker rejects private types in exported signatures and public mutable globals. `tools/api.sh` also compares 195 individual `func` signatures with `tools/audit/api_purity.txt` to catch lost overloads and purity changes.
- **Zero heap allocations** covers `half` and `fixed` alongside the other kernels. `tools/allocations.sh` uses GCC and Clang with scalar and padded tails and a `newSeq` positive control. The native scan traverses the call graph from `checkNoAllocRegion` and rejects unresolved indirect transfers outside recognized compiler patterns, including transfers with x86 instruction prefixes.
- **Guard pages** in `tests/guard.nim` put `PROT_NONE` immediately after input and output buffers. Distinct float32 sentinels before each slice expose left-shifted reads and writes. Lengths cover 0 to 257, 511 to 513, 521 and 1023 to 1025 elements. They exercise byte scans, masks, filters, float operations, loops, padded packs, half conversions and arithmetic, and fixed kernels.

### 4.3 T4a Filter ELF Linking Proof (§7.6, §11.5)

`tools/predicates.sh` calls `simdfony/bytes` through the public wrappers. GCC and Clang link the same number of hardware bodies without `-ffunction-sections` or `--gc-sections`.

| Client | Hardware `sf_keep_*` Bodies in ELF | Disassembly Proof |
|---|---:|---|
| `import_only` (calls `isAscii`) | **0** | No `sf_keep_*` symbol or `vpcompressb` |
| `one` (`byteNe` only) | **1** | `sf_keep_ne` with `vpcompressb zmm`, `vpcmp`/`vptest`, `popcnt` |
| `all` (all 6 `ByteCmp` ops) | **6** | `sf_keep_eq`, `sf_keep_ne`, `sf_keep_lt`, `sf_keep_le`, `sf_keep_gt`, `sf_keep_ge` |
| `shared` (3 modules using `byteNe`) | **1** | Single `sf_keep_ne` body, zero cross-module duplication |
| `all -d:simdfonyScalar` | **0** | Zero hardware filter bodies |

### 4.4 Mutation Testing (§10.2)

`tools/mutations.sh` killed **15/15 mutants** in 14 categories on disposable copies under `build/v2-ci/mutations/`. The unmodified controls passed and every mutation changed its target.

| # | Mutant | Target File | Killing Diagnostic |
|---:|---|---|---|
| 1 | `nonAsciiAfterDelim` | `trusted/bytescan.h` | `scanUntil byte mismatch n=32 first=0 stop=16 high=17` |
| 2 | `lostNonAsciiTransition` | `private/scan_impl.nim` | `scanUntil byte mismatch n=17 first=0 stop=16 high=0` |
| 3 | `resetOddRunCarry` | `private/byte_masks.nim` | `oddRunFollowers carryOut mismatch` |
| 4 | `wsInclude0x0B` | `tests/byte_scans.nim` | `skipIn ws byte stopAt=0` |
| 5 | `dropActiveMask` | `blocks.nim` | `not must stay in domain` |
| 6 | `loseLastBlock` | `blocks.nim` | `covered full slice` |
| 7 | `filterStridePlus2` | `private/filterloops.nim` | `cannot prove loop invariant at the end of an iteration` |
| 8a | `filterGeToGtScalar` | `private/filterloops.nim` | Public filter oracle detects the wrong stable prefix |
| 8b | `filterGeToGtVbmi2` | `trusted/filter.h` | Public oracle or incorrect `sf_keep_ge` comparison in disassembly |
| 9 | `vbmi2OnBwAlone` | `trusted/probe.h` | `wide` (CPUID/XCR0 decoder test) |
| 10 | `bypassExecLimit` | `private/plan.nim` | `max512 on SVE build must NOT probe SVE` |
| 11 | `reprobeInDispatch` | `trusted/filter.nim` | `wrong filter probe count` (`-d:simdfonyFilterModel`) |
| 12 | `overlapAfterWrite` | `f32.nim` | `tryAxpy must make zero writes on any error` |
| 13 | `hostileOperatorCapture` | `private/plugin/codegen.nim` | `loops_bindings.nim` assertion failure (`..<` captured) |
| 14 | `falseTailVectorization` | `trusted/f32ops.h` | `False vectorization: missing ymm multiply-add inside sf_dot_avx2 loop` |

---

## 5. Benchmark Summaries (§10.3–10.4, §11.3)

All benchmarks use deterministic fixed-seed inputs and verify every output element/index and guard sentinel outside the timer.

### 5.1 T3a Byte Scans — Short 0–16B & Full Buffer (`bench/byte_scans.nim`, full 9 trials, `taskset -c 3`, 8,192 B, PIN `e5cbbd77`)

After isolating cold SIMD/SWAR dispatch into `{.noinline.}` `*Slow` helpers and eliminating stack-canary / 7-argument spills in `bytes.nim`, `scan_impl.nim`, and `bytes_impl.nim`:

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

### 5.2 T3b Byte Masks (`bench/byte_masks.nim --smoke`, 2 KiB, median GB/s, PIN `e5cbbd77`)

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
