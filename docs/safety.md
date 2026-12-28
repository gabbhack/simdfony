# Safety Boundary & Review Checklist

Use `openArray`, `array[N, T]`, `Pack`, `Mask`, `ActivePack`, and `ActiveMask`
in ordinary library code. Keep all pointer operations, bit casts, FFI
declarations, compiler intrinsics, inline assembly, and C headers strictly
inside [`src/simdfony/private/trusted/`](../src/simdfony/private/trusted/).
This directory is a review boundary, not a sandbox: internal modules are never
supported public entry points.

## Trusted Module Layering (§4.2)

`src/simdfony/private/trusted/` is split into two strict layers:

1. **Base trusted modules** (never import `execution`, `plan`, or public modules):
   - `spans.nim`: `SpanRelation` (`spanDisjoint`, `spanIdentical`, `spanOverlap`), `relate`,
     and cross-type byte-range `relateRaw` / `relateByteRanges`. Never takes
     `addr a[0]` on an empty slice and never computes `len * sizeof(T)` or end
     addresses that could overflow.
   - `probe.h` / `probe.nim`: single centralized CPU/OS feature reader and
     atomic cache (`probeCpu()` projecting into `private/facts.CpuFacts`).
     Enforces exact x86 `OSXSAVE` + `AVX` + `XCR0` (`0x6` / `0xe0`) + `POPCNT`
     + `FMA` + `AVX512F/BW/VBMI2/VL/FP16` and Arm64 `NEON` / `HWCAP_ASIMDHP` /
     `HWCAP_SVE` gates. Never caches scalable vector length (`VL`).
   - `storage.nim`: typed `readArray`, `writeArray`, `readCharArray`, and
     `bitCopy` over `1..64` lanes. Validates `0 <= i <= xs.len - N` before
     taking any address and snapshots one side so `copyMem` always receives
     disjoint storage.
   - `bits.nim` & `bitcount.nim`: bit reinterpretation, software popcount on
     native amd64 (avoiding implicit `POPCNT` on baseline Conroe), and
     zero-guarded `firstSet` / `lastSet` (never passes `0` to `ctz` / `clz`).
   - `bytes.{h,nim}`, `wordbytes.nim`, `compact.{h,nim}`: static-only byte
     comparisons (C compiler macros / native little-endian SWAR) and static-only
     `Pack` compaction — **zero runtime CPU probing** in ordinary `Pack` ops.
   - `bytescan.{h,nim}` & `f32ops.{h,nim}`: targeted C and SWAR scan/numeric
     kernels gated by `private/plan.nim` and `trusted/probe.nim` (no
     unconditional `restrict`; loads precede stores; RVV uses returned `vl` and
     `_tu` tail-undisturbed dot accumulators; SVE rejects fixed
     `-msve-vector-bits`).
   - `half.h`, `halfops.h`, `halfblocks.nim`: static binary16 `Pack` kernels
     plus whole-slice runtime F16C / AVX-512 FP16+VL / NEON / ASIMDHP kernels
     gated exclusively via `probe.nim` (`hasF16c`, `hasAvx512Fp16`, `hasNeon`,
     `hasAsimdhp`) and compile-time `sf_half_ops_compiled()`.
   - `loopops.{h,nim}` & `looptargets.h`: trusted fixed/scalable helpers for
     `simdfony/loops`.
2. **Gateway trusted module** (`filter.{h,nim}`):
   - Single owner of `keepBytesImpl[op]` and private non-generic `{.noinline.}`
     `callEq` .. `callGe` wrappers over the six `static noinline unused`
     AVX-512 VBMI2 C functions in `filter.h`. Ensures 0/1/6/1/0 ELF body
     emission without linker flags and at most one `probeCpu()` per span.

## Reviewing a Change

Run from the repository root with the pinned compiler (`nimony.rev`):

```sh
tools/audit.sh
tools/imports.sh
tools/api.sh
tools/allocations.sh
tools/predicates.sh
tools/compat.sh --if-available
tools/codegen.sh --profile both --src src
tools/test.sh --profile PIN --src src
```

- **`tools/audit.sh`**: parses unexpanded NIF of every `.nim` file in `src/`
  (including inactive `when false:` branches) using `tools/audit/audit.nim`,
  and inventories every non-`.nim` file or symlink as `foreign`. Fails if ANY
  watched token or foreign file appears outside `src/simdfony/private/trusted/`.
  Compare `tools/audit.sh --list` against
  [`tools/audit/baseline.txt`](../tools/audit/baseline.txt) and justify any
  count or file change in review. (Note: `src/simdfony/private/validation.nim`
  is deliberately named `validation`, not `checks`, because `checks` is a
  watched pragma token.)
- **`tools/imports.sh`**: compiles all 10 public modules individually and all
  90 ordered pairs, confirms root `simdfony` leaks no internal or non-facade
  symbols, and confirms plain `import simdfony` creates zero plugin artifacts.
- **`tools/api.sh`**: extracts public semantic declarations across baseline,
  `-d:simdfonyScalar`, static V3, and `-d:simdfonyScalable` (`--cpu:arm64`),
  rejecting any divergence, private re-export, or `func` → `proc` weakening.
- **`tools/allocations.sh`**: intercepts `malloc`/`calloc`/`realloc`/`mi_*` on
  C builds (GCC & Clang × Scalar/Padded tails) with a mandatory `newSeq`
  positive control, and checks native disassembly for zero allocator calls.
- **`tests/guard.nim`**: places `PROT_NONE` guard pages immediately after input
  and output buffers with left/right sentinels across byte scans, filters,
  packs/blocks, `f32`, and `loops`.
- **Dynamic failure contracts (`-d:noAssertions`)**: every panicking entry
  point validates via `src/simdfony/private/validation.nim` calling
  `failedAssertImpl("Simdfony: <code>")` **before** any CPU probe, dispatch,
  callback, or write, tested by child processes compiled with `-d:noAssertions`.

## Internal Loop & Plugin Hygiene

- **Concrete `laneIndices`**: generic loops in `src/simdfony/` must use
  `laneIndices(first, limit)` from `src/simdfony/private/lanes.nim` and
  qualified `system.len`, `system.<`, `system.<=`, `system.==` so hostile
  client overloads (`<`, `!=`, `len`) cannot hijack library semantics.
- **Native amd64 baseline constraints**: preserve software popcount in
  `bitcount.nim` (no implicit `POPCNT`), software `floor`/`ceil`/`round` in
  `private/values/rounding.nim` (no SSE4.1), the `2^63` split in
  `private/values/arithmetic.nim` for `float -> uint64`, and `{.noinline.}`
  `roundedProduct` for `mulAddSeparate` and `dotOrdered` (no FMA contraction).
- **`simdfony/loops` (`MapSpec`)**: `src/simdfony/private/plugin/` parses NIF
  once into a closed flat `MapSpec` (preserving raw `f32` literal tokens without
  `float64`/string round-trips), validates grammar before codegen, uses
  exhaustive `case` over `MapNodeKind`, binds all operations and validation
  checks with `bindSym` and private routines with `genSym`, and gates
  `-d:simdfonyNextAmd64Policy` behind `-d:simdfonyVerifiedNextProfile` (and
  rejects it under `-d:simdfonyProfilePin`).
- **Backend authors (`simdfony/fixed`)**: all five fixed-width kernels validate
  `lanes(V) > 0` before looping and `length-mismatch` / `span-overlap` on
  `axpy`/`dot`. Build with `-d:simdfonyCheckBackend` to additionally check
  `firstTrue` (`-1 ..< width`) and `countTrue` (`0 .. width`) per block.
