# Simdfony

Portable, type-checked SIMD for **Nimony** (Nim 3). Slice-first byte and
`float32` operations, fixed logical packs with holeless-prefix active masks,
binary16 storage/arithmetic, and an opt-in `simdLoop` plugin — with zero heap
allocations on the hot path and explicit, enforceable memory and numerical
contracts.

This library targets **Nimony** (not Nim 2). See
[docs/v2-report.md](docs/v2-report.md) for the full verification report,
migration table, and benchmark measurements, and
[docs/architecture-v2.ru.md](docs/architecture-v2.ru.md) for the architecture
specification.

## Quick Start

Install Nimony at the pinned commit in `nimony.rev` (see
[Nimony build instructions](https://github.com/nim-lang/nimony)). Pass
`--path:src` to `nimony`.

```nim
import simdfony

let input = "  123,abc\"tail"
let start = skipWhileIn(input, 0, [0x20'u8, 0x09, 0x0A, 0x0D])   # 2
let stop = skipWhileInRange(input, start, 0x30'u8, 0x39'u8)       # 5
let comma = findAnyByte(input, stop, [0x2C'u8, 0x5D])             # 5
let run = scanUntil2OrBelow(input, 6, 0x22'u8, 0x5C'u8, 0x20'u8)  # (stop: 9, nonAscii: false)

let line = [65'u8, 66, 13, 10]
let cr = findByte(line, 0, 13'u8)                  # 2 (autoSelect)
let same = findByteWith(max128, line, 0, 13'u8)    # 2 (capped at 128-bit)

var data = [1'u8, 255, 0, 128]
let kept = keepBytes[byteGe](data, 128'u8)         # 2, prefix [255, 128]

var y = [1'f32, 2, 3]
axpy(y, y, 2'f32)                                  # exact aliasing allowed
let score = dotOrdered(y, y)                       # 126'f32
```

Run the self-contained text-scanning example (covering both cursor scans and
block-mask classification):

```sh
mkdir -p build
nimony c --path:src -d:release -o:./build/text_scan examples/text_scan.nim
./build/text_scan
nimony n --path:src -d:release -o:./build/text_scan-n examples/text_scan.nim
./build/text_scan-n
```

Plain `import simdfony` never builds or invokes a compiler plugin.

## Module Layout

Direct imports of the byte types now use `import simdfony/byte_types`.
`import simdfony` and `import simdfony/bytes` still expose both types.

| Module | Exports & Responsibility |
|---|---|
| `simdfony` | Re-exports **only** `simdfony/execution`, `simdfony/bytes`, and `simdfony/f32`. |
| `simdfony/execution` | `Execution = enum autoSelect, reference, max128, max256, max512` (zero imports). |
| `simdfony/byte_types` | `ByteRun = tuple[stop: int, nonAscii: bool]` and `ByteCmp = enum byteEq, byteNe, byteLt, byteLe, byteGt, byteGe`. |
| `simdfony/bytes` | Seven read/scan operations + `*With` on `openArray[byte]` and `openArray[char]` (mandatory `first: int`), plus `keepBytes[op]` and `removeByte` (+ `*With`). |
| `simdfony/f32` | `axpy`, `axpyWith`, `tryAxpy`, `tryAxpyWithin`, `dotFast`, `dotFastWith`, `dotOrdered`, `dotWide`. |
| `simdfony/packs` | `Lane` (10 arithmetic types, no `char`), `Pack[1..64, T]`, `Mask[1..64]`, `GatherPlan[1..64]`, fixed concrete aliases (`U8x16..F64x8`), zero runtime CPU probing. |
| `simdfony/blocks` | Closed holeless-prefix `ActivePack`/`ActiveMask`, `activePacks` yielding `(offset, ActivePack)` on `openArray[T]` and `openArray[char]`→`byte`, `fullPacks`, `paddedPacks`, block algorithms (`mapBlocks`, `mapBlocksInto`, `keepBlocks`, `partitionBlocks`, `findBlocks`, `countBlocks`, `anyBlocks`, `allBlocks`, `foldBlocks`, `positionsOf`), and T3b `inSet`, `inRange`, `prefixXor`, `oddRunFollowers`. |
| `simdfony/half` | IEEE binary16 conversions & arithmetic on `uint16` and `Pack[N, uint16]`, separate `hasHalfConversions()` (F16C/NEON) vs `hasHalfArithmetic()` (FP16+VL/ASIMDHP), and whole-slice `*Into` passes. |
| `simdfony/fixed` | Narrow structural concepts and 5 fixed-width kernels (`findByte`, `countByte`, `isAscii`, `axpy`, `dot`) for third-party and move-only (`=copy` deleted) vector types. |
| `simdfony/loops` | Opt-in `{.simdLoop.}` / `{.simdLoopWith(name).}` NIF plugin preserving exact public callback signatures on all builds. |

## Execution Policy & Contracts

Every slice operation validates lengths, ranges, and span relations **before**
CPU feature probing, dispatch, callbacks, or any memory write — including under
`-d:noAssertions` (`[Assertion Failure] Simdfony: <code>`, exit code 1):

- Failure codes: `length-mismatch`, `invalid-range`, `scratch-short`,
  `span-overlap`, `invalid-index`.
- Non-panicking `try*` forms (`tryAxpy`, `tryAxpyWithin`, `tryLoad`, `tryStore`,
  `tryGather`, `tryScatter`, `prepareGather`) return `false` or `none` without
  writing on invalid input.
- `Execution` policies:
  - `autoSelect` (default / zero value): permits all compiled & host-supported
    paths, including SVE/RVV on `-d:simdfonyScalable` builds.
  - `reference`: portable indexed reference without CPU probing.
  - `max128`, `max256`, `max512`: fixed-width ceilings; **`max512` never selects
    SVE or RVV**, even when hardware VL ≤ 512 bits.
- Each read operation in `simdfony/bytes` takes an explicit `first: int` (pass
  `0` for the whole slice) and supports both `openArray[byte]` and
  `openArray[char]` (`string`) with zero copies or allocations. Ambiguous
  untyped `[]` is rejected at compile time.

## Block Classification & Carry-Preserving Masks

Use `simdfony/packs` and `simdfony/blocks` to classify multiple byte classes in
one pass and propagate bit state cleanly across arbitrary chunk boundaries
(see [examples/text_scan.nim](examples/text_scan.nim) and
[examples/text_masks.nim](examples/text_masks.nim)):

```nim
import simdfony/[packs, blocks]

func endOfLine(xs: openArray[byte]): int =
  let cr = U8x16.splat(13'u8)
  let lf = U8x16.splat(10'u8)
  for offset, part in xs.activePacks(U8x16):
    let j = (part.eq(cr) or part.eq(lf)).firstTrue
    if j >= 0: return offset + j
  -1
```

`ActivePack` and `ActiveMask` maintain a closed holeless-prefix invariant
(`active == firstN(k)`): `not` never turns padded lanes into matches, and
`prefixXor` / `oddRunFollowers` compute `carryOut` strictly at position `k - 1`
(preserving `carryIn` on an empty domain).

## Opt-in `simdLoop` Plugin

Import `simdfony/loops` only where needed. Annotated functions keep their
**exact** public signature on every backend and build (including
`-d:simdfonyScalable`), with no hidden policy parameter:

```nim
import simdfony/loops

func blend*(dst: var openArray[float32]; a, b: openArray[float32];
            gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

# Works identically on baseline and -d:simdfonyScalable builds:
let callback: proc(dst: var openArray[float32]; a, b: openArray[float32];
                   gain: float32) = blend
```

To expose an explicit-policy companion under a separate public name, use
`{.simdLoopWith(blendWith).}`. All slice parameters (including unused ones) are
validated for equal length and non-partial-overlap before dispatch or writing.

## Supported Targets & Compiler Profiles

| Target / Backend | PIN (`e5cbbd77`) | NEXT (`c50870a1`) | Notes |
|---|---|---|---|
| Linux `amd64` `nimony c` (GCC & Clang) | Supported | Supported | SSE2 baseline; runtime AVX2 / AVX-512BW / AVX-512F+FMA / VBMI2 / F16C / FP16+VL. |
| Linux `amd64` `nimony n` | Supported | Opt-in T6b (`mul3` open upstream) | Little-endian SWAR byte scans; baseline SSE2-safe rounding & popcount (Conroe-verified). |
| Linux `arm64` `nimony c` (NEON & `-d:simdfonyScalable` SVE) | Supported | Supported | HWCAP-gated SVE (`-msve-vector-bits=scalable`); separate `ASIMDHP` check for FP16 arithmetic. |
| Linux `riscv64` `nimony c -d:simdfonyScalable` (RVV) | Supported | Supported | Static RVV using returned `vl` and tail-undisturbed dot accumulators. |
| Linux `arm64` `nimony n` | Partial (`openArray` defect) | **Blocked upstream (`VdupOp`)** | Use `nimony c` on arm64 until upstream Arkham `VdupOp` fix lands. |

Compiler profile flags:
- **PIN (`e5cbbd77`, default in `nimony.rev`):** static V3 uses `--cpu:x86v3`;
  plain `nimony check`.
- **NEXT (`c50870a1`, candidate):** static V3 uses
  `--cpu:amd64 --cpuExtension:x86v3`; supports `nimony check --fullCheck`.
- Always use a fresh `--nimcache` directory after editing any C header in
  `src/simdfony/private/trusted/`.

## Running V2 Tests, Quality Gates & Benchmarks

On Linux x86-64, install the pinned toolchain and linters once, then run
the same [style and memory checks](docs/validation.md#lint) as CI.

```sh
tools/bootstrap.sh --profile NEXT
tools/bootstrap_lint.sh
tools/lint.sh
```

Use `tools/lint.sh --format` to apply formatting locally. The default check
leaves source files untouched. Name modules in lowercase with underscores
between words, for example `byte_types.nim`.

The test and benchmark commands below use the `src/` tree by default.

```sh
# Compiler profile & upstream regression checks (PIN + NEXT, isolated caches)
tools/regressions.sh --profile all --src src

# V2 test suites and CI groups
tools/ci.sh

# Quality gates
tools/audit.sh          # unexpanded NIF scan: zero unsafe tokens outside private/trusted/
tools/imports.sh        # 10 single + 90 ordered pairs + zero plugin artifacts on import simdfony
tools/api.sh            # identical public API across baseline/scalar/V3/scalable
tools/allocations.sh    # zero heap allocations on C (GCC/Clang) & native disassembly
tools/predicates.sh     # 0/1/6/1/0 ELF hardware filter bodies on GCC & Clang
tools/codegen.sh        # resolved hot-loop ISA checks & Conroe baseline verification
tools/scalable.sh       # QEMU Arm64 SVE (off/16..256B) & RISC-V RVV (128..1024b)
tools/mutations.sh      # 15 mutants in 14 categories on disposable copies

# Benchmarks (--smoke for quick verified run; omit --smoke for full 9-trial median/IQR)
nimony c --path:src -d:release -o:./build/bench_scans bench/byte_scans.nim && ./build/bench_scans --smoke
nimony c --path:src -d:release -o:./build/bench_masks bench/byte_masks.nim && ./build/bench_masks --smoke
nimony c --path:src -d:release -o:./build/bench_ch bench/compress_half.nim && ./build/bench_ch --smoke
nimony c --path:src -d:release -o:./build/bench_f32 bench/f32.nim && ./build/bench_f32 --smoke
```
