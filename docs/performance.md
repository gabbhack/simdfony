# Performance

On x86-64 with the C backend, `scanUntil2OrBelow` checks the first 16
bytes with SSE2 when a full block is available. If the delimiter is in
that block, the search finishes before CPU feature detection.
Measure the inputs you actually process, including where the search stops.

## Choose a target

Use the [pinned compiler](../nimony.rev) with `-d:release`.
The commands below assume Linux and a [project with Simdfony](guide.md).

| CPU | Backend | What to expect |
| --- | --- | --- |
| x86-64 | `nimony c` | SSE2 baseline. Slice operations can select AVX2 and AVX-512 paths on supported CPUs. |
| x86-64 | `nimony n` | Native code, including word-at-a-time byte scans and vectorized float32 loops. |
| arm64 | `nimony c` | NEON baseline. Add `-d:simdfonyScalable` to allow SVE on capable machines. |
| riscv64 | `nimony c` | The scalable build requires a target with RVV and float32 support. |

Use the C backend on arm64. The native compiler can produce incorrect
float32 values when it broadcasts a constant into a vector.

## Control vector width

By default, slice operations choose a path using the target, available
CPU features and input length. A `With` operation lets you cap that width.
For example, [findByteWith](../examples/find_comma.nim) accepts `max128`,
`max256` or `max512`. All three allow shorter vectors and scalar code.
Use `reference` to compare against the scalar implementation.

A pack is a fixed number of values. `U8x16` always contains 16 bytes.
Pack operations use the build target and skip runtime CPU detection.
Use [active packs](../examples/line_breaks.nim) to process a final short
block without treating padding as data.

## Search for a delimiter

The table records the [previous scalar prefix](https://github.com/gabbhack/simdfony/tree/50d3e138e660359194323f8dfb92df1a297489f6)
on an AMD Ryzen 7 8845H running Linux x86-64 with
Nimony `e5cbbd77`, the C backend and GCC 16.2.1. Each entry is the median
time per call across nine trials after warm-up. The buffer holds 8,192
bytes. The `autoSelect` column shows `scanUntil2OrBelow` with its default
execution policy.

| Stop offset | Plain loop | `autoSelect` | `reference` |
| ---: | ---: | ---: | ---: |
| 2 | 4.35 ns | 2.78 ns | 3.57 ns |
| 15 | 16.70 ns | 15.17 ns | 11.94 ns |
| 64 | 56.29 ns | 29.08 ns | 41.64 ns |
| 8,191 | 7,818.05 ns | 268.58 ns | 5,411.43 ns |

At byte 15 the scalar reference won on that revision. The current SSE2
prefix handles this case in a single block. For longer runs the AVX2
path checks four blocks at once and searches them in order on a hit.
[Run the benchmark](#run-the-benchmarks) to compare `autoSelect` with
`max256` on your machine.

## Validate a string

On x86-64 the C backend uses SSE2 for character slices of 64 bytes or more.
Shorter slices, other targets, native builds and `-d:simdfonyScalar` use
`std/unicode.validateUtf8`. The 64-byte threshold is a tuning choice.
Measure short fields and long strings separately on your target.

## Choose a dot product

For 1,024 float32 pairs on the same machine, rounding requirements
changed the cost of each call.

| Operation | Rounding | Time |
| --- | --- | ---: |
| `dotFast` | Allows fused operations and regrouping | 82 ns |
| `dotWide` | Multiplies and accumulates in float64 | 772 ns |
| `dotOrdered` | Rounds each product and sum to float32 in input order | 1,878 ns |

[Compare the results](../examples/dot_precision.nim) on a three-element
input where rounding loses the middle term.

## Run the benchmarks

From the repository root, run the following with a free CPU core in place
of `3`. Each program checks its results outside the timed section and
prints CSV. Add `--smoke` to the executable for a shorter check.

```sh
mkdir -p build
for name in byte_scans byte_masks compress_half f32; do
  nimony c --cc:gcc --path:src -d:release -o:"build/$name" "bench/$name.nim"
  taskset -c 3 "build/$name" > "build/$name.csv"
done
```

In `byte_scans`, the `scanUntil2OrBelow/first=1` rows skip one byte.
Both the buffer length and the hit distance are relative to that starting
point. Equal values indicate a scan that reached the end.

Compare runs on the same hardware with the same compiler flags. For a
streaming workload, include the expected input sizes, alignment, match
frequency and position of the first match.
