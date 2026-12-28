# Byte Filtering: `keepBytes[op]` vs `keepBlocks`

## Current V2 Usage

In Simdfony V2, the experimental `simdFilter` compiler plugin was removed
(see [architecture-v2.ru.md §7.6](architecture-v2.ru.md#filters)). All six
unsigned byte comparisons are provided directly by `simdfony/bytes` (re-exported
by `simdfony`) with zero plugin overhead:

```nim
import simdfony, std/assertions

var data = [1'u8, 255, 0, 128, 64]
let n = keepBytes[byteGe](data, 128'u8)       # 2; stable prefix [255, 128]
assert n == 2 and data[0] == 255'u8 and data[1] == 128'u8

var text = [1'u8, 0, 2, 0, 3]
let kept = removeByte(text, 0'u8)             # thin wrapper over keepBytes[byteNe]
assert kept == 3 and text[0] == 1'u8 and text[1] == 2'u8 and text[2] == 3'u8

# Explicit Execution ceiling on the retained prefix (suffix past `kept` is unspecified):
let keptRef = keepBytesWith[byteNe](reference, text.toOpenArray(0, kept - 1), 2'u8)
assert keptRef == 2 and text[0] == 1'u8 and text[1] == 3'u8
```

For arbitrary block predicates where subsequent iterations may inspect the
uncompacted suffix, use `keepBlocks` from `simdfony/blocks` (which writes
exactly `popcount(hits and active)` elements per block):

```nim
import simdfony/[packs, blocks], std/assertions

var buf = [1'u8, 255, 0, 128]
let limit = U8x16.splat(128'u8)
let count = keepBlocks(U8x16, buf, v): v.ge(limit)
assert count == 2 and buf[0] == 255'u8 and buf[1] == 128'u8
```

### V2 Implementation & Verification
- **Single gateway:** `src/simdfony/bytes.nim` delegates `keepBytes[op]` /
  `removeByte` to `src/simdfony/private/trusted/filter.nim` (`keepBytesImpl`).
- **On-demand ELF linking:** `src/simdfony/private/trusted/filter.h` defines
  six `static noinline unused` AVX-512 VBMI2 kernels (`sf_keep_eq` .. `sf_keep_ge`),
  each wrapped by a private non-generic `{.noinline.}` caller in `filter.nim`.
  On Linux x86-64 C release builds (GCC and Clang, without `-ffunction-sections`
  or `--gc-sections`), `tools/predicates.sh` verifies **0 / 1 / 6 / 1 / 0**
  hardware bodies in the final ELF for `import_only`, single `op`, all six `op`s,
  three modules sharing `!=`, and `-d:simdfonyScalar`.
- **Fallback & invariant:** `src/simdfony/private/filterloops.nim` (`finishFilter`)
  handles tails, short spans (`n < 64`), non-VBMI2 CPUs, `reference`/`max128`/`max256`,
  and native/non-x86 targets with proven `0 <= written <= read <= len`.
- Verify locally with:

```sh
tools/predicates.sh
tools/test.sh --cases tests/t4a_filter.nim --suite gcc-release c -d:release
tools/test.sh --cases tests/t4a_filter.nim --suite native-release n -d:release
```

---

## Historical Experiment (Reference Commit `015c8fc`, `perf/predicate-filter`)

> **Historical note:** The measurements below were recorded on pre-V2 commit
> `015c8fc` (`perf/predicate-filter`, Nimony `e5cbbd77`), which evaluated a
> prototype `simdFilter` plugin (`simdfony/experimental`) against `removeByte`
> and `simdKeepIf(U8x64, ...)`. That experiment proved that the contract
> permitting full-block writes within the slice — not a compiler plugin — was
> the source of the 13×–25× speedup over `simdKeepIf`, directly motivating V2's
> plugin-free `keepBytes[op]` design. To reproduce the historical harness,
> check out commit `015c8fc`.

On one Ryzen 7 8845H, for `!=` at 4 KiB and a 1/16 removal probability, the
paired generated/manual time ratios were 1.014 (GCC) and 1.091 (Clang). A
second predicate, unsigned `>=`, exercised the same VBMI2 compress-store
mechanism without a hand-written library kernel.

### Paired results (`015c8fc`, Ryzen 7 8845H)

Medians in ns per pass over nine executions and three offsets. `G/B` is the
median of the **paired** generated/baseline times, not a ratio of the two
median columns. `Pack/G` is the median paired speedup over the pack API
(`simdKeepIf(U8x64, ...)`).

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

### Sensitivity to mask density (`015c8fc`, 4 KiB, `!=`)

| K | GCC | Clang | Native |
| ---: | ---: | ---: | ---: |
| 0 | 0.917 | 1.307 | 0.791 |
| 1 | 1.013 | 1.162 | 0.770 |
| 16 | 1.014 | 1.091 | 0.688 |
| 128 | 1.027 | 1.109 | 0.799 |
| 240 | 1.014 | 1.094 | 0.687 |
| 256 | 1.238 | 1.162 | 0.672 |

See [docs/v2-report.md](v2-report.md) for current V2 verification results and
benchmarks.
