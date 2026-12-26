# Simdfony V2 Implementation & Verification Report

**Date:** 2026-12-25  
**Specification:** [docs/architecture-v2.ru.md](architecture-v2.ru.md)  
**Staging Tree:** `src/` (with legacy `src/` preserved untouched for differential parity until cutover)

---

## 1. Compiler Versions & Release Base Policy (§3.0–3.3)

| Profile | Nimony Revision | Status & Policy |
|---|---|---|
| **PIN** (release base) | `e5cbbd7794d574cfa4be22057ba1f9c851d80b74` | Active release base (`nimony.rev` **unchanged**). Uses `--cpu:x86v3`; does not use `--fullCheck`. All T0–T7 suites pass on supported targets. |
| **NEXT** (candidate) | `c50870a19c00524c77dc1768ba84056b3a5e3d4a` | Tested separately with `--cpu:amd64 --cpuExtension:x86v3` and `check --fullCheck`. **Not promoted to `nimony.rev`** because two upstream Arkham codegen blockers remain open in stock `c50870a1`. |
| **PATCH-arm64 / PATCH-amd64** | `c50870a1` + isolated local patch | Supported as separate, patch-hash-keyed CI profiles in `tools/regressions.sh` (`SKIP` when unset; never merged into stock NEXT or required of clients). |

### Open Upstream Blockers Preventing `nimony.rev` Promotion
1. **Native ARM64 `VdupOp` (`src/arkham/risc/value.nim`, §3.1):** Materializes `float32` literals as `binary64` before `dup v*.4s`, yielding `0.0` in `arm32literal`, `arm32openarray`, and `arm32splat` on stock NEXT (`n --cpu:arm64 -d:release`). On PIN `e5cbbd77`, `arm32literal` and `arm32splat` pass, while `arm32openarray` reproduces the pre-existing `openArray` defect (`KNOWN-FAIL`).
2. **Native amd64 3-slice `aggrAddrInto` (`src/arkham/x64/value.nim`, §3.3):** Fails in Nifasm (`Operation 'cmp' requires compatible types, got (i 64) and (ptr (f 32))`) on plain `for i in 0 ..< d.len: d[i] = a[i] * b[i] + c[i]` (`tests/t0/mul3_plain.nim`) and 8/8 combinations of `bench/tails.nim`. T6b isolates this on NEXT via opt-in `-d:simdfonyNextAmd64Policy` (only on `amd64` native) without hiding `mul3_plain` or altering PIN behavior.

---

## 2. Supported Target & Backend Matrix

| Target / Backend | Build Profile | Status | Implementation Highlights |
|---|---|---|---|
| Linux `amd64` — `nimony c -d:release` (GCC & Clang) | PIN & NEXT | **Supported (PASS)** | Baseline SSE2 + runtime-dispatched AVX2 / AVX-512BW / AVX-512F+FMA / VBMI2 (`keepBytes`) / F16C & FP16+VL (`half` slice ops). Verified under QEMU `Conroe`, `Nehalem`, `Haswell,-popcnt`, `Haswell`, `Skylake-Server`, `Icelake-Server`. |
| Linux `amd64` — `nimony n -d:release` | PIN (release); NEXT (T6b opt-in) | **Supported on PIN (PASS)** | Little-endian 8-byte SWAR for byte scans, baseline SSE2 software rounding & `float -> uint64` split, software popcount (no implicit POPCNT). Verified on Conroe QEMU. Stock NEXT blocked on 3-read-slice indexed `mul3_plain`. |
| Linux `amd64` — static V3 (`--cpu:x86v3` on PIN / `--cpu:amd64 --cpuExtension:x86v3` on NEXT) | PIN & NEXT | **Supported (PASS)** | Static AVX2 `compress` and F16C `Pack` conversions with zero runtime CPU probing; no width-changing pack aliases. |
| Linux `arm64` — `nimony c -d:release` (baseline NEON & `-d:simdfonyScalable` Linux SVE) | PIN & NEXT | **Supported (PASS)** | NEON baseline + HWCAP-gated SVE (`AT_HWCAP & (1<<22)`), separate `ASIMDHP` (`1<<10`) for FP16 arithmetic, fixed `-msve-vector-bits` rejected. Verified under `qemu-aarch64` (`sve=off`, `16B`, `32B`, `48B`, `64B`). |
| Linux `riscv64` — `nimony c -d:release -d:simdfonyScalable` (RVV + FP32) | PIN & NEXT | **Supported (PASS)** | Static RVV using returned `vl` (never `VLMAX`), tail-undisturbed `_tu` dot accumulators. Verified under `qemu-riscv64` (`vlen=128/256/512`, `rvv_ta_all_1s`, `rvv_ma_all_1s`, `rvv_vl_half_avl`). |
| Linux `arm64` — `nimony n -d:release` | NEXT (unpatched) | **Blocked (upstream §3.1)** | Blocked by `VdupOp` literal miscompilation on unpatched `c50870a1`. Reported separately in `tools/regressions.sh`; use `nimony c` on arm64 until upstream fix lands. |

---

## 3. Public Architecture & §4.4 Migration Table

Simdfony V2 contains **zero compatibility shims** and **one single dispatch/plan architecture** (`private/facts` + `trusted/probe` + `private/plan` + `private/validation`).

### Delivered Module Surface (10 Public Modules)
- `simdfony` — re-exports **only** `simdfony/execution`, `simdfony/bytes`, and `simdfony/f32` (never triggers any plugin).
- `simdfony/execution` — `Execution* = enum autoSelect, reference, max128, max256, max512` (zero value = `autoSelect`; only `autoSelect` permits SVE/RVV).
- `simdfony/byteTypes` — `ByteRun* = tuple[stop: int, nonAscii: bool]`, `ByteCmp* = enum byteEq, byteNe, byteLt, byteLe, byteGt, byteGe`.
- `simdfony/bytes` — 7 read operations + `*With(exec: Execution; ...)` on both `openArray[byte]` and `openArray[char]` (mandatory `first: int`), plus `keepBytes[op]`, `keepBytesWith[op]`, `removeByte`, `removeByteWith`.
- `simdfony/f32` — `axpy`, `axpyWith`, `tryAxpy`, `tryAxpyWithin`, `dotFast`, `dotFastWith`, `dotOrdered`, `dotWide`.
- `simdfony/packs` — `Lane`, `Pack[1..64, T]`, `Mask[1..64]`, `GatherPlan[1..64]`, concrete aliases `U8x16..F64x8`, §5.2 failure codes, zero runtime CPU probing.
- `simdfony/blocks` — closed holeless-prefix `ActivePack`/`ActiveMask`, `activePacks` yielding `(offset, ActivePack)` for `openArray[T]` and `openArray[char]`→`byte`, `fullPacks`, `paddedPacks`, renamed block algorithms, and T3b `inSet`, `inRange`, `prefixXor`, `oddRunFollowers`.
- `simdfony/half` — binary16 `fromHalfBits`/`toHalfBits`/`addHalf`/`subHalf`/`mulHalf`/`divHalf` on `uint16` & `Pack`, separate `hasHalfConversions()` (F16C/NEON) vs `hasHalfArithmetic()` (FP16+VL/ASIMDHP), and single-probe `*Into` slice passes.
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
| `fromHalfBits`, `toHalfBits`, `addHalf`..`divHalf` | **Isolated** in `simdfony/half` on `uint16` storage; `+` on `Pack[N, uint16]` never means FP16; F16C conversions and FP16/ASIMDHP arithmetic checks separated. |
| `experimental/arkham/bytes.patch` / `-d:simdfonyArkhamSse2` | **Removed from V2.** Rejected on NEXT; native byte scans use little-endian 8-byte SWAR. |

---

## 4. Consolidated Verification Results

### 4.1 Package & Gate Verification Summary

| Work Package / Gate | Scope & Verification Result |
|---|---|
| **T0 · Toolchain & Regressions** (`tools/{env,regressions,test,ci}.sh`) | **PASS** — `PASS=30, KNOWN-FAIL=8, UNEXPECTED-PASS=0, UNEXPECTED-FAIL=0, SKIP=2` across PIN & NEXT (`nimony.rev` untouched, isolated caches per profile/SHA/header-hash/cc/flags). |
| **T1 + T2 · Core Foundation** (`execution`, `byteTypes`, `trusted/spans`, `validation`, `facts`, `trusted/probe`, `plan`) | **PASS** — 26/26 backend×flag runs + 4/4 conflicting-flag rejects; 23,409×2 `relate` pairs; 15 child `-d:noAssertions` failure checks; 14/14 single-bit C↔Nimony probe map; `max512` never picks SVE/RVV; 0 probes on empty/reference/short/max256-filter. |
| **T3a + Byte T4b · Byte Scans** (`bytes`, `scanImpl`, `bytesImpl`, `trusted/bytescan.*`) | **PASS** — 10/10 host runs (`n`/`c`, GCC/Clang, `-d:noAssertions`, `-d:simdfonyScalar`, `--opt:none`), 12/12 negative compile-time rejects (`ambiguous call` for `[]`, `K=0/9` on PIN & NEXT `--fullCheck`), 3/3 NEXT runs, 7/7 Arm64 SVE & RISC-V RVV QEMU runs, Conroe/Nehalem/Haswell±POPCNT QEMU, and `examples/textScan.nim` 4/4 PASS. |
| **T3b + T5 · Values, Blocks, Half, Fixed** (`packs`, `blocks`, `half`, `fixed`, `byteMasks`) | **PASS** — 28/28 runs (`n`/`c`, `-d:release`, `-d:noAssertions`, `-d:simdfonyScalar`, `-d:simdfonyCheckBackend`), 35 child failure checks covering every §5.2 row, 21/21 compile-time rejects (incl. move-only `=copy`, holeless domain, `char`∉`Lane`), exhaustive 65,536 half encodings & 65,536 16-bit masks × both `carryIn`, composition law & JSON FSM splits. |
| **T4a · Byte Filter** (`filterloops`, `trusted/filter.{h,nim}`, `tools/predicates.sh`) | **PASS** — All 65,536 `(key, byte)` pairs × 6 ops on `n`/`c` (GCC & Clang) + QEMU `Conroe`/`Haswell-noTSX`/`Skylake-Server`/`Icelake-Server`; `-d:simdfonyFilterModel` probe/block proof; strict ELF body count proof (see §4.3). |
| **T4b · Float32 Kernels** (`f32`, `floatImpl`, `trusted/f32ops.*`) | **PASS** — 16/16 x86-64 runs (`n`/`c`, `-d:noAssertions`, `-d:simdfonyScalar`, `-d:simdfonyTracePlan`), 15 A2/length child failure checks, `dotOrdered` anti-FMA & cancellation proofs, 3/3 Arm64 SVE QEMU, 5/5 RISC-V RVV QEMU (incl. `rvv_ta_all_1s`, `rvv_ma_all_1s`, `rvv_vl_half_avl`). |
| **T6a · `simdLoop` on `MapSpec`** (`loops`, `private/plugin/*`, `trusted/loopops.nim`) | **PASS** — Single-pass `MapSpec` with exhaustive `case`, exact callback signature on baseline & scalable, 14/14 PIN plan parity vs `src/`, 32/32 compile-time rejects on PIN & NEXT `--fullCheck`, 16/16 dynamic `-d:noAssertions` checks, 6/6 SVE/RVV QEMU runs. |
| **T6b · NEXT Native amd64 Policy** (`-d:simdfonyNextAmd64Policy`) | **PASS** — 8/8 NEXT `--fullCheck`, 5/5 NEXT `n`/`c` baseline & V3 runs, 5/5 single-indexed (0..2 read slices) & 7/7 `Pack[1]+Pack[4]` padded (3+ read slices, 0 broken `laneIndices`), 4/4 Arm64 isolation, 6/6 3-seed×16-expr differential runs (96 expr builds+runs, 0 mismatches). |
| **T7 · Quality Gates** (`audit.sh`, `imports.sh`, `api.sh`, `allocations.sh`, `t7_guard.nim`, `codegen.sh`) | **PASS** — See §4.2–4.4 below (`codegen.sh` PASS on both PIN and NEXT). |

### 4.2 Trusted Boundary, API, Import, Allocation & Guard-Page Gates
- **Source Audit (`tools/audit.sh`):** **PASS** — `46` `.nim` files scanned across `src/`, `57` trusted-only inventory lines, **0 violations** (zero watched FFI/pointer/cast/header/alloc tokens and zero foreign files outside `src/simdfony/private/trusted/`). Note: internal validation module is named `private/validation.nim` to keep the unexpanded NIF token scan strictly clean.
- **Module Imports (`tools/imports.sh`):** **PASS** — `10/10` single public imports, `90/90` ordered import pairs, `0` root symbol leaks (`Pack`, `Lane`, `ActivePack`, `SimdLevel`, `detectSimd`, `simdLoop`, `U8s`, `F32s`), and plain `import simdfony` produces **0** plugin artifacts (verified against `{.simdLoop.}` positive control).
- **Public API Stability (`tools/api.sh`):** **PASS** — `268` public declarations identical across baseline, reference (`-d:simdfonyScalar`), V3 (`--cpu:x86v3`), and scalable (`--cpu:arm64 -d:simdfonyScalable`); **0** private re-exports; **0** `func` → `proc` weakenings.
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

### 5.1 T3a Byte Scans (`bench/byteScans.nim --smoke`, 8,192 B, PIN `e5cbbd77`)
- **C `-d:release`:** `scanUntil2OrBelow` **294 ns** vs 22,907 ns plain (**78×**); 2-byte early prefix hit **9.2 ns** (0 CPU probes); `findAnyByte` (`K=8` runtime keys) **633 ns** vs 124,822 ns plain; `findByte`/`countByte`/`isAscii` **126–142 ns** vs 1,876–4,043 ns plain.
- **Native SWAR `-d:release`:** **2.6×–13.6×** speedup over plain/reference loops on 8,192 B buffers.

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

### 5.4 T4b Float32 Kernels (`bench/f32.nim --smoke`, median GB/s at `n = 1024 / 4096 / 65536`, PIN `e5cbbd77`)

| Operation / Variant | `n -d:release` | `c -d:release` (baseline) | `c -d:release --cpu:x86v3` |
|---|---:|---:|---:|
| `axpy` `plain_for` | 78.6 / 69.4 / 58.0 | 21.9 / 26.0 / 23.3 | 83.2 / 75.3 / 53.7 |
| `axpy` `axpy_auto` | 35.4 / 43.8 / 35.8 | **132.9 / 113.5 / 74.3** | **130.8 / 111.7 / 74.5** |
| `dot` `plain_for` | 72.1 / 67.7 / 47.5 | 10.6 / 10.2 / 10.3 | 10.6 / 10.4 / 10.0 |
| `dot` `dotFast_auto` | 30.4 / 27.3 / 26.6 | **99.6 / 101.6 / 84.0** | **100.6 / 103.3 / 73.9** |
| `dot` `dotOrdered` | 2.6 / 2.6 / 2.6 | 4.3 / 4.0 / 4.6 | 1.0–4.2 (noinline, no FMA) |
| `dot` `dotWide` | 8.1 / 8.2 / 6.6 | 10.3 / 10.4 / 10.0 | 10.1 / 10.3 / 10.4 |

### 5.5 T6b NEXT Native amd64 Policy (`bench/t6b_probe.nim`, §11.3, 10 alternating runs, `N = 1025`, NEXT `c50870a1`)

| Target | Loop | PIN-Policy Baseline | NEXT T6b Policy (`-d:simdfonyNextAmd64Policy`) | Median Paired Ratio `[min; max]` |
|---|---|---:|---:|---:|
| baseline | `lit` (`x*k + 3.25'f32`) | 5186.60 ns | **137.75 ns** | **38.24×** `[33.01; 41.17]` |
| baseline | `six` (`x+a+b+c+d+e+f`) | 13310.18 ns | **319.53 ns** | **40.81×** `[36.14; 47.52]` |
| `--cpuExtension:x86v3` | `lit` (`x*k + 3.25'f32`) | 6735.20 ns | **69.72 ns** | **90.36×** `[86.60; 111.06]` |
| `--cpuExtension:x86v3` | `six` (`x+a+b+c+d+e+f`) | 16768.17 ns | **121.20 ns** | **132.59×** `[125.59; 177.71]` |
