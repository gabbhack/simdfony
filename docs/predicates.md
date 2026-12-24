# Can a user predicate approach `removeByte`?

On one Ryzen 7 8845H, **yes for a simple byte comparison**, not for an
arbitrary callback. For `!=` at 4 KiB and a 1/16 removal probability, the
paired generated/manual time ratios were 1.014 (GCC) and 1.091 (Clang).
A second predicate, unsigned `>=`, exercises the same mechanism without a
corresponding hand-written library kernel. This is not a new default for
collections or evidence of equivalent code on every CPU.

## What the plugin does

```nim
import simdfony/experimental

func exclude(data: var openArray[byte]; key: byte): int {.simdFilter.} =
  for x in data: keep x != key

func upper(data: var openArray[byte]; key: byte): int {.simdFilter.} =
  for x in data: keep x >= key
```

The result counts the retained bytes in the original order at the start of
`data`. Bytes after that prefix are unspecified. `keep` is syntax inside
the annotation, not a callback. The [validator](../src/simdfony/private/expandfilter.nim)
accepts one comparison of the item against a byte argument, or against a
`u8` literal if there is no argument. No user operations can inspect the
span while it is being compacted. `simdKeepIf` remains the general pack
interface and does not inherit this permission to overwrite the suffix.

The plugin emits a wrapper and, for x86-64 C, a separate target-specific
function. A compile-time tag selects both the scalar comparison and the
unsigned instruction immediate. Below 64 bytes the wrapper skips feature
detection. Otherwise it checks usable VBMI2 once before entering the
[generated loop](../src/simdfony/private/trusted/predicates.nim). There is
no call to `removeByte`. The manual C loop and the generated Nimony loop
share the policy, not the implementation. Neither the per-block predicate
nor the CPU query is an indirect call. The [scalar path](../src/simdfony/private/filterloops.nim)
handles tails and the entire span on other targets, including native.

Both C compilers emitted a byte comparison, mask tests, register-destination
`vpcompressb`, an ordinary store and `popcnt`. Outside the timing runs, GDB
single-stepped `vpcompressb` in **both** generated leaves of **each** C
benchmark binary; the next instruction was `vmovdqu64` to memory. This is
not a claim of identical assembly. For example, the GCC generated loop
still checks indices before forming block addresses. See [the write bounds
and test model](safety.md#generated-byte-filters).

## Paired results

Medians in ns per pass over nine executions and three offsets. `G/B` is the
median of the **paired** generated/baseline times, not a ratio of the two
median columns. `Pack/G` is the median paired speedup over the pack API.

| Keep | K | Bytes | Backend | Generated | Baseline | Pack | G/B | Pack/G |
| --- | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| `!= 0` | 16 | 63 | GCC | 24.35 | 40.58 | 64.27 | 0.612 | 2.69 |
| `!= 0` | 16 | 63 | Clang | 24.49 | 53.00 | 38.88 | 0.454 | 1.60 |
| `!= 0` | 16 | 64 | GCC | 4.97 | 5.60 | 49.78 | 0.905 | 9.25 |
| `!= 0` | 16 | 64 | Clang | 5.34 | 6.03 | 24.28 | 0.866 | 4.67 |
| `!= 0` | 16 | 65 | GCC | 6.60 | 6.32 | 71.48 | 0.920 | 11.54 |
| `!= 0` | 16 | 65 | Clang | 6.30 | 6.74 | 43.49 | 0.884 | 6.87 |
| `!= 0` | 16 | 4096 | GCC | 102.75 | 100.12 | 2582.25 | 1.014 | 24.75 |
| `!= 0` | 16 | 4096 | Clang | 105.25 | 105.12 | 1435.25 | 1.091 | 13.48 |
| `!= 0` | 16 | 4096 | Native | 1953.62 | 2953.00 | 12465.62 | 0.688 | 6.09 |
| `!= 0` | 16 | 262144 | GCC | 8636.00 | 8646.00 | 189050.00 | 1.008 | 21.45 |
| `!= 0` | 16 | 262144 | Clang | 9187.00 | 9327.00 | 101127.00 | 1.020 | 11.67 |
| `!= 0` | 16 | 262144 | Native | 224647.00 | 284217.00 | 919284.00 | 0.775 | 4.16 |
| `>= 128` | 128 | 4096 | GCC | 102.75 | 3291.12 | 2244.12 | 0.031 | 21.58 |
| `>= 128` | 128 | 4096 | Clang | 110.12 | 3395.00 | 1198.38 | 0.030 | 11.81 |
| `>= 128` | 128 | 4096 | Native | 3537.88 | 3537.88 | 12802.50 | 0.995 | 3.73 |

For `!=`, the baseline is `removeByte(0'u8)` and the pack version compares
against zero. For `>=`, the baseline is a Nimony loop retaining bytes at
least 128, and the pack version uses `ge`. Both use `simdKeepIf(U8x64, ...)`
for the pack column. Each input distribution uses the same keep bits for
both predicates, not the same byte values.

### Sensitivity to mask density

4 KiB, generated / `removeByte` with `!=`, smaller is better. `K` controls
the draw probability K/256, not an exact removal count. A block with no
matches can skip all writes, while an all-kept block skips its write only
if there has been no earlier shift.

| K | GCC | Clang | Native |
| ---: | ---: | ---: | ---: |
| 0 | 0.917 | 1.307 | 0.791 |
| 1 | 1.013 | 1.162 | 0.770 |
| 16 | 1.014 | 1.091 | 0.688 |
| 128 | 1.027 | 1.109 | 0.799 |
| 240 | 1.014 | 1.094 | 0.687 |
| 256 | 1.238 | 1.162 | 0.672 |

Across 4, 16 and 256 KiB with `!=`, the median paired ratios to
`removeByte` (middle half of the observed ratios in brackets) were
1.025 [0.971, 1.158] (GCC),
1.123 [1.034, 1.244] (Clang),
0.728 [0.671, 0.785] (native).
Keeping just K = 1, 16, 128 and 240 gives medians of 1.012, 1.085, 0.738,
respectively. These are paired by size, offset, density and run. The
full and empty masks matter: the generated function is not always faster.

On native there is no VBMI2 kernel. A pilot that always wrote the current
byte and conditionally advanced the output index was substantially slower
than the final scalar loop on the `!=` workload. The final implementation
writes only on a match and states `0 <= written <= read <= len` explicitly.
The native release assembly for `exclude` retained the loop bound and byte
comparison but no per-element bounds-failure calls. This changes both the
control flow and the information available to the compiler, so these runs
do not isolate a cost for the invariant itself.

## Reproduction and limits

```sh
CPU=3 CC=gcc tools/profile.sh --predicates --costs >gcc.csv
CPU=3 CC=clang tools/profile.sh --predicates --costs >clang.csv
CPU=3 BACKEND=n tools/profile.sh --predicates --costs >native.csv
# For additional trials, reuse each executable, e.g.:
taskset -c 3 build/profile-gcc-quick-predicates >gcc-2.csv
```

Linux x86-64, CPU 3, Nimony `e5cbbd77`, release; GCC 16.2.1, Clang 23.1.7
and native. Each executable ran nine times, rotating the order. The first
three runs were followed by six more on the same binaries because of high
variance; all are included. Each run has 12 sizes, three starting offsets,
six probabilities, two predicates and three implementations (1,296 rows;
34,992 total). Inputs and implementation order are deterministic. One
warm-up precedes nine timed samples with balanced order. Each sample
filters `max(1, 32768 div n)` independent copies, restored outside timing.
An independent scalar prefix checks the count of each row before timing,
and the total and all retained bytes after timing. See [the harness](../bench/profile.nim)
and [profile conventions](validation.md#paired-performance-profiles).

The median within-row IQR divided by median time was 5.8%; 6,083
rows exceeded 25%. These are repeated measurements on a shared laptop,
not independent host samples. Do not infer a small win from a single ratio
near 1 or extrapolate from this CPU to AVX2, NEON or another AVX-512 CPU.

| Backend | One clean build (s) | Executable (bytes) | `size` text | Generated `!=` leaf | Manual leaf |
| --- | ---: | ---: | ---: | ---: | ---: |
| GCC | 2.858 | 106608 | 82285 | 368 | 175 |
| Clang | 1.925 | 90096 | 66831 | 408 | 248 |
| Native | 1.107 | 76400 | 64404 | — | — |

Leaf sizes are `nm -S` symbol sizes without the wrapper or shared routines.
Whole binaries include all three implementations, correctness checks and
the timing harness. Build times are not isolated plugin overhead. The
experiment supports a small validated grammar; it neither optimizes
arbitrary pack callbacks nor justifies an ISA threshold on other machines.
