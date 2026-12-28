# Validation, Mutation Checks & Benchmarking

## Lint

The `next-gates` job uses the same Linux x86-64 checkout of NEXT for the
library and [Lengi](https://github.com/MojzisekJan/lengi). Install the tools
in the ignored `.tools/` directory and run both checks from the repository root.

```sh
tools/bootstrap.sh --profile NEXT
tools/bootstrap_lint.sh
tools/lint.sh
```

* `tools/lint.sh --check-format` checks lowercase filenames and prints diffs
  for tracked and new, non-ignored Nim sources. It never rewrites them.
* `tools/lint.sh --format` applies the same formatters in place. Rename files
  and update their imports manually.
* `tools/lint.sh --lengi` runs the examples and the clients in
  `tools/cases.sh` with `--leaks --array-bounds`. Every nonzero exit fails
  the check, including an unsupported operation.

Use lowercase filenames with underscores between words, following Nimony's
convention. Follow [NEP-1](https://nim-lang.org/docs/nep1.html) for code.
Use PascalCase for types, camelCase for routines and variables, and a common
prefix for internal enum values. The public `Execution` names are stable.
Tests for style-sensitive name resolution intentionally vary identifier spelling.

Prefer 80 columns. [nph 0.7.0](https://github.com/arnetheduck/nph/releases/tag/v0.7.0)
uses its own 88-column layout. For `src/simdfony/fixed.nim`, which uses
Nimony's `concept of` syntax, the checker uses `nimpretty` from the pinned
Nim 2.4.4 distribution with two-space indentation and an 80-column target.
Each file has one formatter.

Lengi checks the portable implementation with `-d:simdfonyScalar`. Its
interpreter cannot execute the platform SIMD intrinsics or the `mprotect`
call in `tests/guard.nim`. The native and C suites still run the guard-page
test. The release, sanitizer and code generation jobs cover hardware paths.
Each Lengi invocation of the suite uses a fresh cache. Set `SRC_DIR` to
exercise an alternate library tree. Formatting always covers this checkout.

## V2 Verification & Quality Gates

`tools/ci.sh` verifies compiler revisions against `nimony.rev` (PIN `e5cbbd77`)
and `nimony.next.rev` (NEXT `c50870a1`). The two profiles use separate caches.
Individual scripts such as `tools/api.sh` use the selected `NIMONY` executable.

Scripts read `SRC_DIR` first and fall back to `SIMDFONY_SRC`. Commands that
accept `--src` give it priority over both variables. Relative paths start in
the caller's working directory. With no override, scripts use the repository's
`src/`. Set `V2_BUILD_ROOT` to change the default output
root (`build/v2-ci/`). T6a and T6b create a fresh temporary directory inside
`V2_T6_CACHE_ROOT` and `V2_T6B_CACHE_ROOT` respectively, defaulting to `t6/`
and `t6b/` under the build root. The API, audit, import, allocation, compatibility
and mutation scripts also create private subdirectories. Each run removes only
its own directory, including on failure.
On Linux, build and T6 cache directories with spaces use a temporary
`/proc` path to keep Nimony's build tool from splitting compiler arguments.

```sh
# Bootstrap PIN and/or NEXT toolchains into repo-local .tools/{pin,next}/
tools/bootstrap.sh --profile PIN
tools/bootstrap.sh --profile NEXT

# PIN-only CI groups (work without NEXT installed; always pass --profile PIN)
tools/ci.sh --profile PIN v2-gates
tools/ci.sh --profile PIN v2-check
tools/ci.sh --profile PIN v2-release
tools/ci.sh --profile PIN v2-x86
tools/ci.sh --profile PIN v2-cross
tools/ci.sh --profile PIN v2-sanitize
tools/ci.sh --profile PIN v2-debug

# Mandatory NEXT PR CI groups (require verified NEXT toolchain)
V2_T6B_SKIP_BENCH=1 tools/ci.sh --profile NEXT next-gates
tools/ci.sh --profile NEXT next-release
tools/ci.sh --profile NEXT v2-sanitize v2-cross

# Nightly checks include the timed T6b runs
tools/ci.sh --profile both v2-debug arm64-native
tools/ci.sh --profile NEXT next-gates

# Combined PIN + NEXT CI groups (require both PIN and NEXT installed)
tools/ci.sh --profile both v2-check v2-release v2-x86
```

Both PR profiles run the common audit, imports, API, allocation, example and
benchmark smoke checks. The release jobs exercise every client in `tools/cases.sh`.
For native amd64 release, NEXT explicitly opts into T6b. `tools/regressions.sh`
also builds the six loop clients with the stock NEXT policy and checks the exact
`cmp` diagnostic for `loops_positive` and `loops_differential`. The native arm64
sweep keeps the minimal compiler reproducers separate from the client tests.

On PRs and pushes, `V2_T6B_SKIP_BENCH=1` skips only the timed T6b runs.
Compilation of all four policy/target combinations and the disassembly checks
still run. Scheduled and manual runs include the timings, as do local runs by
default. Hosts without x86-64-v3 execute only the baseline binaries.

The separate, non-blocking nightly job runs `tools/bootstrap.sh --profile MASTER`
in a fresh workspace. It resolves upstream Nimony `master` once, builds it with
a separate host Nim and reports the SHA alongside both pins. It runs
`check --fullCheck` on the client list and executes the five T0 reproducers on
amd64 and emulated arm64. Only PIN and NEXT participate in the release gates.

For AArch64 musl, use the generated `arm64-cc` wrapper. Nimony treats the
suffix in `cc-arm` as a 32-bit ARM define and selects `lseek64`.
`tools/scalable.sh` isolates the standard library caches for host, Arm and
RISC-V builds. For a manual run
without binfmt support, use `SIMDFONY_TEST_RUNNER=qemu-aarch64 qemu-aarch64 ./exe`
so child processes run under the same emulator. The byte and T5 clients also
accept `--skip-child` for runs that only exercise the main process.

For `max128`, both the runtime trace and QEMU check that the 128-bit kernels
run without a CPU probe or a call to a wider kernel. Baseline also forbids
YMM instructions. A static V3 compiler can use YMM for an ordinary loop
inside a kernel, as allowed by [§6.2](architecture-v2.ru.md).

### Individual quality gates

| Script | What It Verifies |
|---|---|
| `tools/audit.sh` | Unexpanded NIF scan (`tools/audit/audit.nim`) confirming zero unsafe tokens or foreign files outside `src/simdfony/private/trusted/`, matching `tools/audit/baseline.txt`. |
| `tools/imports.sh` | All 10 public V2 modules individually + all 90 ordered pairs, zero root symbol leaks, and zero plugin artifacts on plain `import simdfony`. |
| `tools/api.sh` | Identical public API across baseline, `-d:simdfonyScalar`, static V3 (`PIN` & `NEXT`), and `-d:simdfonyScalable`. Checks reject private types in exported signatures, public mutable globals, lost overloads and purity changes. |
| `tools/allocations.sh` | Zero heap allocations on C (GCC & Clang × Scalar/Padded tails with mandatory `newSeq` positive control) and native transitive `objdump -d` scan including `half` and `fixed`. The scan rejects unresolved indirect transfers outside recognized compiler patterns. |
| `tools/predicates.sh` | 0/1/6/1/0 hardware VBMI2 filter bodies via the public `simdfony/bytes` API in default release ELFs (GCC & Clang, no `--gc-sections`), plus `-d:simdfonyFilterModel` probe/block verification and QEMU execution. |
| `tools/codegen.sh` | Resolved hot-loop ISA checks (`PIN` & `NEXT`), baseline SSE2 without forbidden AVX/POPCNT/SSE4.1, QEMU including Conroe and Haswell without POPCNT or FMA, `dotOrdered` anti-FMA, and static V3 checks. |
| `tools/scalable.sh` | Cross-compiled Arm64 SVE (`off`, `16B`..`256B`) and RISC-V RVV (`128b`..`1024b`), RVV `vcompress.vm` in `t5_packs`, `autoSelect` vs `max512` ceiling enforcement, and Arm64 baseline ASIMDHP half checks (`cortex-a53` vs `max`). |
| `tools/regressions.sh` | Separate per-profile (`PIN`, `NEXT`, `PATCH-arm64`, `PATCH-amd64`) tracking of upstream compiler regressions (`arm32literal`, `arm32openarray`, `arm32splat`, `mul3_plain`, `mul3_simdloop`, `bench/tails.nim`) with exact per-client/per-diagnostic `KNOWN-FAIL` matching. |
| `tools/compat.sh` | Strict C11 `-Wall -Wextra -Werror` compilation of all 10 trusted C headers across Clang 15, AArch64 GCC 12 (FP16 `.8h` + scalable vs fixed SVE rejection), freestanding AArch64, and host GCC/Clang/Zig (`--if-available`). |
| `tools/mutations.sh` | Curated §10.2 mutation suite (15 mutants across all 14 categories, with `#8a`/`#8b` covering portable scalar and AVX-512 VBMI2 `byteGe`) on disposable copies under `build/` (see below). |
| `tests/t6/run_t6_checks.sh` | T6a covers positive examples, bindings, `ignoreStyle` and differential checks for 16 expressions. It verifies 48 loop rejections, 5 configuration conflicts, 8 PIN flag and budget errors, the PIN constant control, failures with `-d:noAssertions`, NIF plans on amd64, arm64 and portable C riscv64, and SVE/RVV execution under QEMU. |
| `tests/t6b/run_t6b_checks.sh` | T6b runs `check --fullCheck` on six loop clients and the policy probe, plus the same 48 loop and 5 configuration rejections. It checks forced Fixed tails, arm64 isolation, three differential seeds, disassembly and the §11.3 paired benchmark. |

---

## Mutation Checks (`tools/mutations.sh`)

The weekly and manual mutation jobs run on both PIN and NEXT. For a local
run on Linux amd64, install GCC and binutils, set `NIMONY` to the chosen
compiler and run `tools/mutations.sh`. The script copies the selected library sources, `tests/` and `tools/`
into disposable directories under `$V2_BUILD_ROOT/mutations/`. It rejects symlinks
inside a copy before making edits, so a link cannot redirect a write to the original.
It runs the unmodified controls before giving each mutant an isolated copy and
cache. A no-op edit, a surviving mutant, or a failure without the expected
diagnostic fails the run.

| # | Mutant | Target | Expected Detector |
|---:|---|---|---|
| 1 | `nonAsciiAfterDelim` | `src/simdfony/private/trusted/bytescan.h` | `scanUntil2OrBelow` byte scan oracle (`nonAscii` excludes delimiter) |
| 2 | `lostNonAsciiTransition` | `src/simdfony/private/scan_impl.nim` | Prefix-to-block `seen` preservation in `tests/byte_scans.nim` |
| 3 | `resetOddRunCarry` | `src/simdfony/private/byte_masks.nim` | Exhaustive `oddRunFollowers` carry check in `tests/byte_masks.nim` |
| 4 | `wsInclude0x0B` | `tests/byte_scans.nim` | Whitespace set check rejecting VT (`0x0B`) |
| 5 | `dropActiveMask` | `src/simdfony/blocks.nim` | Holeless active-prefix `not` domain check in `tests/t5_blocks.nim` |
| 6 | `loseLastBlock` | `src/simdfony/blocks.nim` | Tail block coverage in `tests/t5_blocks.nim` |
| 7 | `filterStridePlus2` | `src/simdfony/private/filterloops.nim` | Scalar filter loop invariant (`0 <= written <= read <= len`) |
| 8a | `filterGeToGtScalar` | `src/simdfony/private/filterloops.nim` | Exhaustive 65,536-pair `t4a_filter` oracle (portable scalar path, CPU-independent) |
| 8b | `filterGeToGtVbmi2` | `src/simdfony/private/trusted/filter.h` | Exhaustive `t4a_filter` runtime oracle on VBMI2 CPUs + `checkmut vbmi2-ge` disassembly check on non-VBMI2 CPUs |
| 9 | `vbmi2OnBwAlone` | `src/simdfony/private/trusted/probe.h` | Pure CPUID/XCR0 decoder fixture in `tests/t2_plans.nim` |
| 10 | `bypassExecLimit` | `src/simdfony/private/plan.nim` | `max512` never probing/selecting SVE in `tests/t2_plans.nim` |
| 11 | `reprobeInDispatch` | `src/simdfony/private/trusted/filter.nim` | `-d:simdfonyFilterModel` single-probe counter |
| 12 | `overlapAfterWrite` | `src/simdfony/f32.nim` | `tryAxpy` zero-write guarantee on overlap in `tests/t4b_f32.nim` |
| 13 | `hostileOperatorCapture` | `src/simdfony/private/plugin/codegen.nim` | Client-overloaded `<` / `..<` rejection in `tests/t6/loops_bindings.nim` |
| 14 | `falseTailVectorization` | `src/simdfony/private/trusted/f32ops.h` | Disassembly check of main AVX2 loop body (`sf_dot_avx2`) |

---

## V2 Benchmarks

The four C benchmarks verify outputs outside the timer. CI uses `--smoke`.
The T6b policy probe has its own paired runner in `tests/t6b/run_t6b_checks.sh`.

```sh
# Byte scans (T3a: early-hit 0..16B latency, K=1..8 runtime sets, full buffers)
nimony c --path:src -d:release -o:build/bench_scans bench/byte_scans.nim
taskset -c 3 build/bench_scans --smoke

# Byte classification & carry masks (T3b: inSet, inRange, prefixXor, oddRunFollowers, JSON FSM)
nimony c --path:src -d:release -o:build/bench_masks bench/byte_masks.nim
taskset -c 3 build/bench_masks --smoke

# Compaction & binary16 (T5: compress portable vs static, half scalar/pack/sliceInto)
nimony c --path:src -d:release -o:build/bench_ch bench/compress_half.nim
taskset -c 3 build/bench_ch --smoke

# Float32 kernels (T4b: axpy, dotFast, dotOrdered, dotWide vs plain_for)
nimony c --path:src -d:release -o:build/bench_f32 bench/f32.nim
taskset -c 0 build/bench_f32 --smoke

# T6b NEXT native amd64 simdLoop probe (§11.3: plain, lit, six)
nimony n --path:src -d:release -o:build/bench_t6b bench/t6b_probe.nim
taskset -c 3 build/bench_t6b
```

Never enforce wall-clock timing thresholds on shared CI runners.

---

## Historical V1 Harness Note (`015c8fc`)

Pre-V2 measurement reports ([docs/performance.md](performance.md),
[docs/tails.md](tails.md), and the historical section of
[docs/predicates.md](predicates.md)) were collected on reference commits
`797c04b`, `0e5550a`, and `015c8fc` using the legacy `tools/profile.sh` /
`tools/loopplans.sh` / `tools/differential.sh` scripts. Those scripts were
replaced in V2 by the modular gates and benchmarks listed above; check out
commit `015c8fc` to re-run the legacy profile harness verbatim.
