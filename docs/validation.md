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
| Re-export `Lane` via a private module | Combined import client |
| Insert a cast in a disabled branch | Boundary audit |
| Change `func` to `proc` | Semantic API snapshot |
| Allocate a temporary sequence | Allocator hook |
| Require AVX in addition to SSSE3 to shuffle | Nehalem profile under QEMU |
| Infer VBMI2 from AVX-512BW | Raw CPUID decoder fixture without VBMI2 |
| Scalarize full search blocks but keep a SIMD tail | Assembly loop check |
| Truncate `single` or remove the tail of `four` (two mutants) | Per-key smoke checks |
| Alternate +1 and -1 in filter counts by row alignment | Per-row smoke check |

The `SIMD mutation checks` workflow is manual or weekly (Monday 04:17 UTC)
once the workflow is on the default branch. The curated edits are coupled to
implementation details and compiler diagnostics; update them when intentional
refactors invalidate an edit. This isn't an exhaustive mutation score.

## Paired performance profiles

```sh
# Fast correctness run; also part of tools/ci.sh
tools/profile.sh --smoke
# Default sweep on the C backend, including offsets and short inputs
tools/profile.sh >gcc.csv
# Pin to an available logical CPU, include large working sets
CPU=3 CC=clang tools/profile.sh --full --perf >clang.csv
BACKEND=n tools/profile.sh >native.csv
```

Run after other builds have finished. The default sizes are 15/16/17,
31/32/33, 63/64/65 bytes, 4 KiB, 16 KiB and 256 KiB. `--full` adds 4 MiB and 64 MiB.
These are working set **proxies** for L1/L2/L3/DRAM, not a way to force cache
placement or cold misses. Compare them to the host cache sizes. Offsets 0, 1
and 7 are relative to the allocation, not promises of absolute alignment.

* `dependent`: the previous count feeds the next key, a latency-oriented chain.
* `independent`: four interleaved chains for throughput. Both use a simple loop,
  one pack accumulator and four independent pack accumulators. The simple loop
  may itself be autovectorized. This measures whole passes, not instruction latency.
* `filter`: simple stable filtering versus default-width `removeByte` (`U8s`)
  and explicit `removeByte(U8x64, ...)`. Rows are
  reset **outside** the timer. `offset` for batches is the start of the first
  row; subsequent rows are tightly packed. An untimed pass checks each
  row's return value separately so opposite errors cannot cancel. The timed
  batch total and every retained byte must also agree with the reference. The benchmark uses roughly 1/16 zeros.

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
