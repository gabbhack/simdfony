# Vectorized bodies and scalar tails (Historical Pre-V2 Report)

> **Historical measurement report (pre-V2 commit `0e5550a`, reference branch `015c8fc`):**
> The commands (`tools/profile.sh`) and internal symbol names (`checkLoopInput`,
> `loopRead`) below belong to commit `0e5550a` and are retained as historical
> evidence referenced by [architecture-v2.ru.md §2.3 & §3.3](architecture-v2.ru.md).
> In Simdfony V2, `-d:simdfonyScalarTail` is now the default for `simdfony/loops`
> (`-d:simdfonyPaddedTail` is opt-in); see [docs/api.md](api.md) and
> [docs/v2-report.md](v2-report.md) for current V2 results.

**Finding:** on this AVX-512 laptop, the extra element at length 33 was
expensive mainly because of the padded last block, not the span checks.
Keeping exactly the same width selector but emitting an indexed remainder
cut the measured time for `blend` from 35.08 to 8.52 ns (GCC) and from 20.25
to 6.62 ns (Clang). SSE2 was still faster here. This is not a universal
threshold or a reason to change the default on unmeasured CPUs.

## What changes

A fixed body consumes complete `Pack[N, float32]` blocks. The padded default
also reads one zero-padded block if necessary, evaluates the expression and
stores just its valid prefix. With `-d:simdfonyScalarTail`, the full-block
iterator stops there. The generator reuses the already validated expression,
with the same bound operations as the array lowering, over
`len - len mod N ..< len`. There is no round-up, masked out-of-range access
or runtime tail selector. Exact aliases are safe: every read is at the index
being assigned. This doesn't relax the equal-length and overlap checks.

“Scalar” describes the suffix in the generated source. For example, in the
GCC wide `blend` entry, `objdump` showed packed ZMM FMA in the main loop and
scalar FMA in the remainder path, plus compiler-generated vector code. The
padded entry called `loopRead` for partial loads. The optimizer sees a
different whole function: even exact multiples need not time identically.
Changing the suffix does not make trapping FP supported.

## `blend` automatic, ns per pass

`d[i] = a[i] * gain + b[i]`. Each row shows padded → scalar, then the manual
SSE2 reference. Both generated versions include dispatch and input checks.
The reference does neither; it uses four lanes, not the same ISA as the
widest plugin entry. See [the harness](../bench/tails.nim) and
[the reference](../bench/tails.h).

| Floats | GCC padded → scalar | GCC SSE2 | Clang padded → scalar | Clang SSE2 |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 1.75 → 1.53 | 1.84 | 2.17 → 1.45 | 1.47 |
| 3 | 13.90 → 3.52 | 3.91 | 7.03 → 3.74 | 3.70 |
| 4 | 3.68 → 3.52 | 3.65 | 4.19 → 3.69 | 3.69 |
| 5 | 12.55 → 3.54 | 3.65 | 6.04 → 3.79 | 3.64 |
| 15 | 15.07 → 4.86 | 4.08 | 9.73 → 4.13 | 4.00 |
| 16 | 3.91 → 4.13 | 3.87 | 5.07 → 3.75 | 3.97 |
| 17 | 13.57 → 4.52 | 3.88 | 6.61 → 4.09 | 4.02 |
| 31 | 16.13 → 7.01 | 4.63 | 10.00 → 6.28 | 4.56 |
| 32 | 6.77 → 7.49 | 4.17 | 8.54 → 6.92 | 4.40 |
| 33 | 35.08 → 8.52 | 4.90 | 20.25 → 6.62 | 4.23 |
| 63 | 41.77 → 12.56 | 6.23 | 28.34 → 9.48 | 6.51 |
| 64 | 8.20 → 7.71 | 5.72 | 9.92 → 7.51 | 6.00 |
| 65 | 35.33 → 8.17 | 5.98 | 24.15 → 7.87 | 6.32 |
| 127 | 44.93 → 14.29 | 10.85 | 31.61 → 12.31 | 11.71 |
| 128 | 13.74 → 10.49 | 10.06 | 12.68 → 10.29 | 10.45 |
| 129 | 37.63 → 11.16 | 10.69 | 29.27 → 10.69 | 10.97 |
| 255 | 52.84 → 25.20 | 21.76 | 44.45 → 18.09 | 20.78 |
| 256 | 17.93 → 18.32 | 22.97 | 23.72 → 15.34 | 20.23 |
| 257 | 42.94 → 18.29 | 20.91 | 39.68 → 15.98 | 20.44 |
| 1024 | 60.44 → 62.94 | 84.69 | 100.81 → 56.66 | 81.09 |
| 65536 | 8718 → 8944 | 9401 | 8360 → 6840 | 7762 |

For context, at 33 floats the unannotated loop took 13.47 / 4.38 / 8.38 ns
(GCC / Clang / native). Native automatic uses an array body here, **not**
an explicit remainder: 10.29 and 10.03 ns in the two builds. Variation on
that path is a noise control, not a tail optimization.

## All seven expressions, 1–257 floats

Median **scalar / padded time**, smaller is better. Separate inputs of equal
length; offsets 0, 1, 7 floats. On this host C auto uses width 4 below 32
and width 16 otherwise; C fixed uses 16 throughout; native fixed uses 4.
“Partial” means `n mod width != 0`. “Relative” divides each time by the
in-process reference before pairing to reduce sensitivity to clock changes.

| Backend, plan | Partial | Partial, relative | Partial ≤64 | Exact multiple |
| --- | ---: | ---: | ---: | ---: |
| GCC auto | 0.393 | 0.414 | 0.339 | 0.989 |
| GCC fixed | 0.411 | 0.407 | 0.289 | 1.004 |
| Clang auto | 0.401 | 0.417 | 0.448 | 0.852 |
| Clang fixed | 0.394 | 0.392 | 0.319 | 0.876 |
| Native fixed | 0.929 | 0.973 | 0.841 | 0.984 |

| Expression, partial blocks | GCC auto | Clang auto | Native fixed |
| --- | ---: | ---: | ---: |
| `a` | 0.834 | 0.516 | 0.927 |
| `a + b` | 0.358 | 0.336 | 0.929 |
| `a * gain` | 0.520 | 0.408 | 0.932 |
| `a * gain + b` | 0.315 | 0.356 | 0.930 |
| `a * b + c` | 0.359 | 0.451 | 0.923 |
| `(a + b) / c` | 0.406 | 0.570 | 0.934 |
| `d + a * gain` | 0.305 | 0.324 | 0.926 |

Native auto keeps all seven in array form. Its reference is an ordinary
loop with the same span checks, not handwritten intrinsics. Native fixed
remains slow in absolute terms: improving the suffix cannot repair the full
pack cost. Whole-harness text sizes (bytes, auto padded → scalar) were
143191 → 140103 GCC, 118565 → 103637 Clang and 106652 → 106652 native.

## Span checks alone

Identical `noinline` call pattern and volatile length store, with zero, one
or two calls to `checkLoopInput` and **no arithmetic or CPU detection**. At
33 floats, ns per call, automatic builds:

| Backend | Zero checks | One disjoint | Two disjoint | Two identical |
| --- | ---: | ---: | ---: | ---: |
| GCC | 1.36 | 1.68 | 2.01 | 1.86 |
| Clang | 1.35 | 1.57 | 2.08 | 2.00 |
| Native | 2.13 | 5.12 | 7.67 | 6.50 |

The GCC code contains length and address comparisons; the zero control
only stores the marker. These are control timings, not costs to subtract
from another optimized function. The CSV also covers 0, 1 and 1024.

## Reproduction and limits

Source `0e5550a`, Nimony `e5cbbd77`, Ryzen 7 8845H, Linux amd64, GCC 16.2.1,
Clang 23.1.7. Build first, then run with no concurrent project builds. No
frequency lock or exclusive CPU reservation. The earlier series overlapping
compilation is excluded. No CI timing threshold.

```bash
export CPU=3
for cc in gcc clang native; do
  export BACKEND=c CC=$cc
  if [[ $cc == native ]]; then export BACKEND=n; fi
  for plan in auto fixed; do
    for tail in padded scalar; do
      tools/profile.sh --loops="$plan" --tails="$tail" --costs >/dev/null
    done
  done
done
for run in 1 2 3; do
  order='scalar padded'; if [[ $run == 2 ]]; then order='padded scalar'; fi
  for cc in gcc clang native; do
    for plan in auto fixed; do
      for tail in $order; do
        taskset -c "$CPU" "build/profile-$cc-quick-loops-$plan-$tail" \
          >"$run-$cc-$plan-$tail.csv"
      done
    done
  done
done
```

Each of 36 files contains 16,404 data rows: 260 lengths (0–257, 1024,
65536) × three offsets × seven expressions × three implementations plus
24 check controls. `bytes` and `offset` refer to one span. `gain` is loaded
through a volatile read and equals one. Inputs keep every pass exact and
bounded; alternate source and destination, except for the in-place update.
A subsequent review added an untimed preflight, also in smoke mode: one
pass per implementation with gain 3.25, non-unit factors and power-of-two
divisors, checked against an independent single-element oracle before any
CSV output. The timed inputs above did not change.
Check both buffers and end sentinels outside timing. The trial order is
[balanced](https://github.com/gabbhack/simdfony/blob/015c8fc5173bdf0db2c227a6ce67d2d6a2dec384/docs/validation.md#paired-performance-profiles), with one warm-up and
nine timed trials. CSV gives median and IQR. For absolute times take the
median over runs and offsets (pool both builds for a common reference).
For ratios, pair by run, expression, offset and length, take the median
of the three run ratios, then the median over the requested group. This
compares separately compiled programs, not a switch inside a timed loop.
Narrower-pack and explicitly masked hardware tails were not tested.
