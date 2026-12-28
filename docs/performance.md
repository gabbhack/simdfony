# Kernel policy: one x86-64 host (Historical Pre-V2 Report)

> **Historical measurement report (pre-V2 commit `797c04b`, reference branch `015c8fc`):**
> The commands (`tools/profile.sh`) and API names (`simdKeepIf`, `removeByte` V1)
> below describe commit `797c04b` and are retained as historical justification
> referenced by [architecture-v2.ru.md §2.3](architecture-v2.ru.md). For current
> V2 APIs, verification gates, and benchmarks, see [docs/api.md](api.md),
> [docs/validation.md](validation.md), and [docs/v2-report.md](v2-report.md).

This is a measurement of an experimental revision, not a portability or speed
promise. The question is whether a checked, natural Nimony loop can approach
a hand-written SIMD kernel. It depends on the operation, length, lowering
and compiler. A logical pack alone is not a guarantee of machine code.

See the [subsequent tail experiment](tails.md) for all short lengths and
seven expressions. The measurements below predate that change.

## Reproduction

- Source `797c04b` (the subsequent guard-page client does not change library
  or benchmark code), Nimony `e5cbbd77`, Linux amd64, Ryzen 7 8845H with usable
  AVX-512BW and VBMI2. GCC 16.2.1, Clang 23.1.7 and the pinned native backend.
- `CPU=3`, release, warm buffers, default sizes. No fixed CPU frequency, cold
  cache claims, perf counter estimates or emulated timings. Run after builds
  finish. See [the harness](https://github.com/gabbhack/simdfony/blob/015c8fc5173bdf0db2c227a6ce67d2d6a2dec384/docs/validation.md#paired-performance-profiles) for
  trial balancing, data generation, working sets and correctness checks.
- Three sweeps. Each cell below is the median of nine CSV medians (three
  offsets × three sweeps), in **ns per pass** unless indicated. Each CSV
  median in turn has nine timed trials and an IQR. Ratios are medians of
  paired ratios, not quotients of separately rounded numbers. Different
  plans and backends are separate builds; compare against the reference
  timed in the same process, especially on a frequency-scaling laptop.

```sh
export CPU=3
for run in 1 2 3; do
  for compiler in gcc clang native; do
    export CC=$compiler BACKEND=c
    if [ "$compiler" = native ]; then export BACKEND=n; fi
    for mode in --loops=auto --loops=array --loops=scalar --loops=fixed --density --direct normal; do
      if [ "$compiler" = native ] && [ "$mode" = --direct ]; then continue; fi
      file="run$run-$compiler-${mode##*[-=]}"
      if [ "$mode" = normal ]; then mode=; fi
      tools/profile.sh --costs $mode >"$file.csv" 2>"$file.cost"
    done
  done
done
```

`--direct` requires VBMI2; omit it on other machines. `normal` is the
unadorned sweep. `--full` additionally measures 4 MiB and 64 MiB inputs.

## Byte removal

`filter`, 4 KiB, about 1/16 zeros. First three columns from `--density`;
last three from the **separate** `--direct` program on the same logical data.
`keep64` is the general predicate, not a specialized `removeByte` overload.

| Backend | Plain loop | keep64 | Default | Direct register | Default in direct run | Direct memory compress-store |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| GCC | 1901 | 2363 | 78.9 | 78.9 | 78.9 | 2368 |
| Clang | 1857 | 1096 | 66.4 | 63.9 | 67.6 | 2372 |
| Native | 1956 | 8146 | 1914 | — | — | — |

Before the change (`e134501`, one density sweep, median of three offsets),
the default took 4104 / 3131 / 9081 ns respectively. That was a different
build, not an interleaved before/after trial. The native fallback now uses an
ordinary byte loop. On x86-64 C, **only with usable VBMI2**, dispatch once,
compress into a register and store a whole block, allowing writes past the
kept prefix but never beyond the loaded input. A generic predicate cannot assume that suffix is dead.
The memory-destination control is a separate implementation, not an isolated
instruction-latency measurement.

- Dispatch vs direct register at 64 bytes: 3.89 vs 2.64 ns (GCC), 3.48 vs
  3.27 ns (Clang). At 4096 bytes the paired ratios are 1.00 and 1.02.
  This includes call boundaries, not just the cached CPU check. An equal
  median is not proof of zero overhead.
- At 4096 bytes with drop thresholds 0, 1, 16, 128, 240, 256 out of 256,
  default times were 65, 79, 79, 79, 84, 48 ns (GCC) and 51, 64, 66, 66,
  69, 51 ns (Clang). In particular all-kept and all-dropped blocks avoid
  the mixed-mask path. These thresholds describe the seeded generator, not
  exact populations.

## Two-input `blend`

Automatic `simdLoop`, 1024 floats per span. The plugin checks lengths and
aliases at every entry. The SSE2 reference assumes equal lengths. The x86
plugin may use wider instructions; this is **not** a same-ISA comparison.

| Backend | Plain loop | Automatic | Hand SSE2 | Auto/SSE2, 17 floats | Auto/SSE2, 1024 floats | Auto/SSE2, 65536 floats |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| GCC | 333 | 58.4 | 73.0 | 3.62 | 0.76 | 0.93 |
| Clang | 80.5 | 84.4 | 71.1 | 1.97 | 1.18 | 1.01 |
| Native | 88.5 | 92.4 | — | — | — | — |

Native's automatic array lowering took 1.04× the plain loop at 1024 floats,
versus 81× for forced fixed packs. Its explicit four-lane reference (not
intrinsics) took 4668 ns in the automatic run. In C, forced array / fixed
ratios to their respective SSE2 controls were 1.25 / 0.75 on GCC and
0.96 / 1.18 on Clang. A single universally best plan did not emerge.

An earlier fixed lowering decided full vs tail on **each** source. Clang
hoisted tail calculations into the hot loop. Carrying the destination's
full-block decision to both checked loads reduced the 512-bit specialization
from 1823 to 961 bytes. In a separate alternating comparison of `184a70c`
and `797c04b` (five automatic runs per version, three offsets), the median
paired Clang ratio to SSE2 fell from 3.32 to 1.11 at 1024 floats. This is
why the block kind travels with its offset rather than changing the public
pack representation.

## Byte count and active prefixes

Normal sweep, 4096 bytes. `serial` uses predetermined keys. The dependent
and feedback columns use the **same single-accumulator** pack scan; neither
is a measurement of one instruction's latency. Only `×4` has four independent
accumulators **inside** one scan.

| Backend | Serial loop | Serial pack16 | Serial pack16×4 | Dependent | Feedback4 | Active mask | Prefix count | Split tail |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| GCC | 589 | 331 | 261 | 331 | 331 | 274 | 329 | 274 |
| Clang | 1093 | 305 | 191 | 307 | 303 | 306 | 303 | 302 |
| Native | 2224 | 4384 | 4288 | 4393 | 4385 | 4351 | 4380 | 4584 |

Prefix counts did not consistently beat masks. Keep the existing `ActivePack`
representation. Native explicit packs can lose badly to an ordinary loop;
these numbers do not establish parity for arbitrary algorithms.

## Compilation cost

`--loops=auto --costs`, median of three fresh Nimony caches. `size` text
and file bytes include the **whole harness**, not the isolated kernel. Host
compiler, filesystem and standard-library caches were not flushed.

| Backend | Build seconds | ELF bytes | `size` text | Forced array ELF | Forced fixed ELF |
| --- | ---: | ---: | ---: | ---: | ---: |
| GCC | 1.75 | 98960 | 76991 | 93912 | 98904 |
| Clang | 1.33 | 86472 | 62605 | 85632 | 86472 |
| Native | 0.97 | 67128 | 55908 | 67128 | 71832 |
