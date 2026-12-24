# Testing the tests and profiling the host

## Mutation checks

On the Linux amd64 CI toolchain (`tools/bootstrap.sh`, Clang, GCC and QEMU),
run `tools/mutations.sh`. The script copies the current `src`, `tests`, `tools`
and `bench` trees **including local edits** into disposable directories under
`build`. It first runs the unmodified controls. Each mutant gets its own tree
and compilation cache; a missing edit, a surviving mutant, or a failure without
the expected diagnostic fails the check. The original source is never edited.

| Mutation | Expected detector |
| --- | --- |
| Drop the tail mask | Active-prefix differential test |
| Skip an exactly full last block | Full-pack coverage test |
| Increment a native loop by five instead of four | Loop invariant |
| Select max instead of min ISA | Dispatch postcondition |
| Copy the needle per iteration | Move-only backend |
| Generate generic `..<` in `simdLoop` | Native client with an overloaded integer `<` |
| Force fixed `simdLoop` to ignore AVX2 and AVX-512 | Resolve each `blend` dispatch arm to its pack width in semantic NIF |
| Ignore a requested scalar tail without changing the result | Check reachable `tailStart` and `laneIndices` in the fixed pack body |
| Ignore scalar suffix only for single-span loops | Check `affine` separately from `blend` in semantic NIF |
| Replace SSE2 division by addition | Run nonidentity inputs through each timed implementation before emitting CSV |
| Re-export `Lane` via a private module | Combined import client |
| Insert a cast in a disabled branch | Boundary audit |
| Change `func` to `proc` | Mandatory effect policy |
| Allocate a temporary sequence | Allocator hook |
| Require AVX in addition to SSSE3 to shuffle | Nehalem profile under QEMU |
| Skip the SSSE3 leaf with correct CPUID | Missing executed shuffle PC in the Nehalem probe |
| Skip the VBMI2 span kernel at exactly 64 bytes | Whole-span call counter with simulated features |
| Infer VBMI2 from AVX-512BW | Raw CPUID decoder fixture without VBMI2 |
| Advance output by two for a selected byte | Scalar filter loop invariant |
| Skip generated filter at exactly 64 bytes | Count comparisons in the test register model |
| Lower unsigned `>=` to `>` | Compare prefix and count with the independent byte oracle |
| Scalarize full search blocks but keep a SIMD tail | Assembly loop check |
| Truncate `single` or remove the tail of `four` (two mutants) | Per-key smoke checks |
| Alternate +1 and -1 in filter counts by row alignment | Per-row smoke check |

The `SIMD mutation checks` workflow is manual or weekly (Monday 04:17 UTC)
once the workflow is on the default branch. The curated edits are coupled to
implementation details and compiler diagnostics; update them when intentional
refactors invalidate an edit. This isn't an exhaustive mutation score.

## Differential loop tests

`tools/loopplans.sh` resolves calls from the `blend` and `affine` wrappers to their
local pack aliases and widths in the semantic NIF. It checks all four arms,
not just the presence of a wide function in the file. The scalar plan has
one direct call. It also checks the fixed scalar suffix is emitted only when
requested, and exercises guard pages and operator shadowing on that path.

`tools/differential.sh` generates Nimony source with a reproducible 32-bit
seed (`LOOP_SEED=42 tools/differential.sh` to change it). See the two clients
in `build/differential/`. Each expression is compiled as a `noinline` scalar
oracle and as a separate annotated kernel. The default 16 expressions use
current-index reads, the old destination, scalar parameters, literals, unary
minus, parentheses and `+ - * /`. Small dyadic values and nonzero power-of-two
divisors keep the comparisons exact; this is not a test of rounding modes.
Each kernel runs disjoint and fully aliased, with guards, four explicit
ceilings and lengths 0–65, 127–129, 255–257. The forced native array client
uses just the first eight expressions to respect the register budget. Auto
and Fixed each run with both tails, Array and Scalar once, on both backends.

## Paired performance profiles

See [one measured host](performance.md) and the [short-length sweep](tails.md) for paired ratios, code sizes and limitations.

```sh
# Fast correctness run; also part of tools/ci.sh
tools/profile.sh --smoke
# Default sweep on the C backend, including offsets and short inputs
tools/profile.sh >gcc.csv
# Pin to an available logical CPU, include large working sets
CPU=3 CC=clang tools/profile.sh --full --perf >clang.csv
BACKEND=n tools/profile.sh >native.csv
# Filter selectivity and build size (the latter on stderr)
CPU=3 tools/profile.sh --density --costs >density.csv
CPU=3 tools/profile.sh --predicates --costs >predicates.csv
# x86-64 C, only on hosts with usable VBMI2
CPU=3 tools/profile.sh --direct >direct.csv
# Same blend expression under each host lowering (or BACKEND=n)
for plan in auto scalar array fixed; do
  CPU=3 CC=gcc tools/profile.sh --loops="$plan" --costs >"blend-$plan.csv"
done
# All lengths 0..257 and two larger controls. Default plan: auto.
CPU=3 CC=clang tools/profile.sh --tails=scalar >scalar.csv
CPU=3 CC=clang tools/profile.sh --tails=padded >padded.csv
```

Run after other builds have finished. The default sizes are 15/16/17,
31/32/33, 63/64/65 bytes, 4 KiB, 16 KiB and 256 KiB. `--full` adds 4 MiB and 64 MiB.
These are working set **proxies** for L1/L2/L3/DRAM, not a way to force cache
placement or cold misses. Compare them to the host cache sizes. Offsets 0, 1
and 7 are relative to the allocation, not promises of absolute alignment.

* `dependent`: the previous count feeds the next key, a latency-oriented chain.
* `feedback4`: four interleaved feedback chains with at least two passes
  per chain. These are **serial calls**, not four simultaneous scans.
* `serial`: independent, predetermined keys with no feedback. Compare
  per-pass throughput here: `loop` (possibly autovectorized), `pack16` (one
  accumulator), `pack16x4` (four accumulators **within** a single pass).
* `active`: same independent calls, comparing ActivePack, a benchmark-only
  prefix-length representation and a full-pack loop with a separate tail.
  This measures equality + count, not the cost of all active arithmetic.
* `filter`: stable loop, default `removeByte` and generic `simdKeepIf(U8x64, ...)`. Restore
  independent tightly packed rows outside timing. The offset applies to the
  first row. Verify each row count separately before timing, then the total
  and every byte of each output prefix. The default input has about 1/16 zeros.
* `--density` adds `dropK` for K = 0, 1, 16, 128, 240 and 256. A byte is
  removed if its draw is below K/256, so inputs are nested, not exactly
  stratified. `--direct` runs just these and `filter` with the same inputs,
  comparing direct register kernel (no dispatch), default dispatch and a separate
  hand-written VBMI2 compress-store loop (including a scalar tail, excluding
  feature detection). No native comparisons are mislabeled as intrinsics.
* `--predicates` compares the generated `x != 0` with `removeByte` and
  `simdKeepIf` on the same `dropK` inputs. `upperDropK` preserves those
  masks but puts removed bytes below 128 and kept bytes at or above 128.
  It compares generated `x >= 128`, a scalar loop and a pack predicate.
  The scalar oracle builds a separate prefix for each distribution outside
  timing. See [the predicate experiment](predicates.md).
* `--loops` builds a separate `float32` client. Each pass writes `dst[i] =
  a[i] * gain + b[i]` on three disjoint spans. Swap the destination and the
  first input between passes. `gain` is loaded via a volatile read outside
  timing and set to one for exact integer checks. Check **both** destinations
  and the unchanged second input after each trial. Compare an ordinary loop,
  `simdLoop` including entry checks and dispatch, and hand-written SSE2 on
  x86-64 C (otherwise an explicit `F32x4` loop). The CSV byte count and offset
  refer to **one** span; the total working set is three spans. Lengths are
  3/4/5, 15/16/17, 31/32/33, 1024, 4096 and 65536 floats, offsets 0/1/7 floats;
  `--full` adds 4 and 64 MiB per span. Compare medians within a build; different
  `--loops` plans use separate executables. `--loops=scalar` requests one
  logical lane, not a global ban on compiler auto-vectorization.
* `--costs` reports wall time with a fresh Nimony cache, ELF file size and
  section sizes of the **whole harness**. Compare like compiler/mode pairs.
  Neither the host compiler cache nor disk caches are flushed.

Input generation is seeded by length only: offsets and sweep modes use the
same logical bytes for a given length. A separate generator shuffles the trial
schedule. After one warm-up, the nine timed trials cover all six permutations
plus a balanced three-order cycle. Each variant runs first, second and third
exactly three times. The CSV reports per-pass median and IQR (seventh minus
third sorted sample). Before timing, both scans must match the loop for every
key from 0 to 15. Timed runs also check each chain checksum. Hardware counters via
`--perf` are optional and aggregate the **whole process**, including setup and
checks. They go to stderr, as does a warning when `perf` is unavailable. Never
use timing thresholds on shared CI runners. The existing `tools/bench.sh`
search and numeric comparisons remain available.
