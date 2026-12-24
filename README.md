# Simdfony

Portable, type-checked SIMD for **Nimony** (Nim 3). Fixed logical vectors,
opaque masks and specialized kernels over `openArray`, without heap allocation.
This is a development library; it does not target the Nim 2 compiler.

## Use

Install Nimony at the commit in `nimony.rev` (see its [build instructions](https://github.com/nim-lang/nimony)).
Clone this repo and pass `--path:/path/to/simdfony/src` to `nimony`.
The Nimble manifest describes the layout; build with `nimony`, not `nim`.

```nim
import simdfony, std/syncio

let data = [1'u8, 2'u8, 3'u8]
echo data.findByte(2'u8)          # 1
let (v, n) = U8s.loadPart(data, 0)
let active = U8s.firstN(n)
echo (v.eq(U8s.zero) and active).countTrue  # 0
```

```sh
mkdir -p build
nimony c --path:src -d:release -o:./build/search examples/search.nim
./build/search
tools/test.sh                          # native, GCC, Clang and rejection tests
tools/test.sh fast n -d:release        # one configuration (name, backend, flags)
```

- [API and numerical contracts](docs/api.md)
- [Safety boundary and compiler checks](docs/safety.md)
- [FP16 storage and arithmetic](docs/api.md#ieee-754-binary16-storage)
- [Example: bounded CR/LF search](examples/search.nim)
- [Five reusable kernels](src/simdfony/kernels.nim) and [structural concepts](src/simdfony/concepts.nim)

Overloads and type families are declared with ordinary Nimony templates.
The core requires no external code generator, plugin or pre-build step.

## Iterating over packs

For comparisons, `activePacks` excludes the zero padding in the last block.
Even `not` only inverts the lanes that belong to the input:

```nim
import simdfony

func countZeros(xs: openArray[byte]): int =
  result = 0
  for part in xs.activePacks(U8s):
    result = result + part.eq(U8s.zero).countTrue
```

For this particular operation you can also call `xs.countByte(0'u8)`.
For raw vectors and offsets, `for offset, v, active in xs.packs(U8s)` gives
explicit control. Mask comparisons that can match padding, for example
`for i in (v.eq(U8s.zero) and active).trueLanes`, then add `offset` to `i`.
Without `and active`, padding would count as real zeros.

Use `for offset, v in xs.fullPacks(U8s)` to handle the tail yourself.
Offsets count **elements**, not bytes. No iterator yields a block for empty
input. See [iteration contracts](docs/api.md#iteration) and the
[CR/LF example](examples/search.nim).

## Checked writes

`tryScatter` validates every index before writing. `tryAxpyWithin` accepts
only equal or disjoint ranges of one float32 buffer. Both return `false`
without writing on invalid input. Use them when the indices come from data;
`scatter` and `axpy` still accept prevalidated inputs.

```nim
import simdfony, std/assertions

var samples = [1'f32, 2'f32, 3'f32, 4'f32]
let ok = samples.tryAxpyWithin(dst = 2, src = 0, n = 2, a = 2'f32)
assert ok and samples[2] == 5'f32 and samples[3] == 8'f32
let written = samples.tryScatter([0, 1, 2, 4], F32x4.zero)
assert not written and samples[0] == 1'f32
```

## Target selection

| Build | Preference | Implementation |
|---|---:|---|
| `nimony c` amd64 / arm64 | 128 | SSE2 / NEON |
| `nimony c --cpu:x86v3 -d:simdfonyV3` | 256 | AVX2 |
| `nimony c --cc:/path/to/v4-cc -d:simdfonyV4` | 512 | compiler wrapper adding `-march=x86-64-v4` |
| `nimony n -d:release` amd64 / arm64 | 128 | SSE / NEON `dot` and `axpy`, word-parallel byte kernels |
| `nimony n -d:simdfonyArkhamSse2` amd64 | 128 | [optional compiler experiment](experimental/arkham/README.md): SSE2 byte comparisons, search, count and ASCII |
| `-d:simdfonyScalar` | 128 | reference loops, compiler auto-vectorization still possible |

Static flags set requirements for the **whole program**. The library definitions
select preferred pack sizes; the C compiler's actual feature macros select
instructions. Smaller targets split wide packs. The explicit C intrinsics are
for all six `uint8` comparisons, FP16 storage and arithmetic, and full blocks
of `dot` in the AVX2/AVX-512 dispatcher. Other pack arithmetic uses compiler
vectorization.
Other ops can be scalar. Debug native avoids an allocator limitation in the
pinned compiler. Neither C intrinsics nor `nimony n` require a patched compiler.
`nimony l/j/w` are not supported targets; `tools/wasm.sh` tests the SIMD128
comparison **helper** with Zig and Node, not a Nimony WASM application.

Additional checks (Linux):

```sh
tools/codegen.sh  # x86 objdump smoke checks; does not execute AVX2
tools/test.sh ref c -d:release -d:simdfonyScalar
tools/test.sh avx c -d:release --cpu:x86v3 -d:simdfonyV3  # x86-64-v3 host only
RUNNER=qemu-aarch64 tools/test.sh arm n --cpu:arm64 -d:release
RUNNER=qemu-aarch64 tools/test.sh neon c --cpu:arm64 --cc:/path/to/arm-cc -d:release
```

A cross-compiler wrapper can be `exec zig cc -target aarch64-linux-musl "$@"`.
Linux native and C runs also put buffers against a protected page. Start with a fresh
`build/` after changing a C header; Nimony does not track header dependencies.

## Variable hardware widths (SVE and RVV)

`-d:simdfonyScalable` on the **C backend** enables vector-length agnostic
versions of the five default kernels: `findByte`, `countByte`, `isAscii`, `dot`
and `axpy`, as well as `simdLoop` functions called without an explicit level.
`scalableBytes()` reports the current byte width or zero for a
non-scalable path. Widths greater than 64 bytes are supported: scalable
predicates and registers never need to fit a fixed `Pack` or `Mask`.

* AArch64 Linux: build with a baseline compiler supporting the SVE intrinsics
  and per-function target attributes. Leave `-msve-vector-bits=scalable` at
  its default: fixed-width SVE assumptions are rejected because a different
  runtime vector length would skip or duplicate elements. Use integrated
  preprocessing with GCC: `-save-temps` and `-no-integrated-cpp` can hide
  the SVE width and are rejected when the check cannot run.
  A `getauxval(AT_HWCAP)` check precedes
  the first SVE instruction. If SVE is absent the ordinary arm64 paths run.
  Do **not** enable SVE globally: doing so loses the baseline guarantee and
  some compilers assume power-of-two lengths for unrelated vectorized loops.
* RISC-V Linux: the toolchain must enable V including FP32 (e.g. `rv64gcv`).
  This is a static target; **the whole binary requires V**. RVV advances by
  the *returned* VL, not a constant, with tail-undisturbed dot accumulators.
* Both use predicated loads/stores or a bounded VL even on the last block.
  Their reductions can change order; do not expect bitwise-identical floats.
  `simdfonyScalar` takes priority. Explicit `Pack` overloads, `SimdLevel`
  ceilings and explicit `simdKernel` functions retain fixed logical widths.

Run `tools/scalable.sh` with Zig, LLVM objdump and QEMU user mode (overrides:
`ZIG`, `LLVM_OBJDUMP`, `QEMU_ARM`, `QEMU_RV`). It generates baseline Arm and V
cross-compiler wrappers in `build/`, checks the machine code and runs actual
Nimony applications with several vector lengths and with SVE disabled.
A QEMU trace restricted to the generated kernel entry checks that automatic
calls use variable widths when available, while explicit ceilings never do.
On supporting QEMU versions an extra RVV run exercises tail-agnostic lanes
and a non-maximal intermediate VL.
For example, after running the script:

```sh
nimony c --cpu:arm64 --cc:"$PWD/build/sve-cc" -d:simdfonyScalable \
  -d:release --path:src -o:./build/search-arm examples/search.nim
qemu-aarch64 -cpu max,sve=off ./build/search-arm
```

## Optional runtime dispatch

Use `import simdfony/dispatch` for the extra overloads. For example:

```nim
import simdfony/dispatch
let data = [1'u8, 2'u8, 3'u8]
let host = detectSimd()
let found = host.findByte(data, 3'u8)
```

Pass a level first to `findByte`, `countByte`, `isAscii`, `dot` or `axpy`.
It is an **upper bound**: `supported(avx512)` returns at most the host level.
`scalar` requests a one-lane loop, not a ban on compiler auto-vectorization.
The default kernels do not perform x86 dispatch. On a scalable Arm build
they check SVE availability at runtime. Wide logical types alone
never constitute permission to execute a hardware instruction.

For one redistributable x86 binary use `nimony c -d:release` and a baseline
C toolchain and runtime. Do not pass global `-march=native`, `--cpu:x86v3`
or link against a runtime requiring newer hardware. The x86 dispatcher caches
a CPUID + XCR0 check, then branches **outside** the loop. Its AVX2 and
AVX-512F/BW entry points have per-function C target attributes and both
require POPCNT. On native amd64, arm64 and scalable RISC-V the fixed-width
ceiling is `simd128`. It selects the 128-bit logical kernel even with a
wider static preference. Other platforms fall back to `scalar`. Test x86-64
against Nehalem and Haswell (with and without POPCNT) using `tools/dispatch.sh`
(Zig and QEMU user mode).

## In-place transforms

```nim
import simdfony

proc amplify(values: var openArray[float32]; gain: float32) =
  let scale = F32s.splat(gain)
  simdMap(F32s, values, sample):
    sample * scale
```

`simdMap` binds a mutable view once and evaluates the expression once per
nonempty block. Use a lane-local expression that returns the same pack type.
The last block is zero-padded, so invalid lanes may still participate in
computation (e.g. division by zero). Only active lanes are written. Reductions,
cross-lane transforms and other operations that care about padding should
use `packs` or explicit `loadPart`/`firstN`. See [tests](tests/blocks.nim).

## Measuring a kernel

Run `tools/bench.sh` for native and C release builds. The [numeric
benchmark](bench/numeric.nim) compares an ordinary loop, static `simdMap`,
`simdKernel` with `simdMap`, `simdLoop` and (on amd64 C) explicit SSE2. It
reports median ns per in-place pass, five timed trials after a warm-up.
The gain is loaded once with a volatile read outside timing to prevent
constant folding into subtraction in only some implementations.
Every pass uses the previous output: alternate `-x` and `-x + 1` so the exact
result after each pair is `x + 1`. All elements are checked outside the timer.
These are warm-buffer measurements, not guarantees about speedup.

On Linux x86-64, compare an ordinary Nimony search, hand-written SSE2, a
static default specialization and a runtime-selected search on the same buffers:

```sh
mkdir -p build
nimony c -d:release --path:src -o:./build/bench bench/search.nim
./build/bench
```

The [search benchmark](bench/search.nim) also compares `while` with `fullPacks`
(scalar tail), `packs` (explicit mask) and `activePacks` (automatic mask),
holding `U8s` and the input fixed. Results are nanoseconds per full scan, best of three timed runs after one
warm-up, with a checked checksum. Checks in both benchmarks remain active
with `-d:noAssertions`. Three of four keys are absent; one is at
the last byte. The working set is reused. This is not a cache-cold benchmark
or a prediction of which width is best for every length. In particular,
dispatch and tail costs can dominate very short spans.

On Linux amd64/arm64, use `nimony n -d:release --path:src -o:./build/bench-native bench/search.nim`
to measure the same search without the C-only SSE2 control.
With the unmodified compiler both native modes use **SWAR**, not a vector ISA, for the default byte kernels
and byte comparisons: operate on eight bytes in a `uint64` and process the tail
without reading past the end. This relies on little-endian unaligned word loads
on the two native targets. `-d:simdfonyScalar` disables the fast paths.

## Specializing a user function (optional plugin)

```nim
import simdfony/multiversion

simdKernel(float32, V):
  func affine*(samples: var openArray[float32]; gain, bias: float32) =
    let scale = V.splat(gain)
    let offset = V.splat(bias)
    simdMap(V, samples, x):
      x * scale + offset

var samples = [1'f32, 2'f32, 3'f32]
affine(samples, 2'f32, 1'f32)          # automatic
# Optional final argument: limit the width for this call.
affine(samples, 2'f32, 1'f32, simd128)
```

`multiversion` re-exports the **public symbols** of `simdfony` and
`simdfony/dispatch`, not the two module names. This is a compatibility change:
the pinned compiler counts a re-export twice when both facades are imported,
making qualified `Lane` and `SimdLevel` ambiguous. If you qualify or forward a
module, import it explicitly. For example, change `import simdfony/multiversion`
in a forwarding module to:

```nim
import simdfony, simdfony/multiversion
export simdfony

func width*(): int {.simdKernel(float32, V).} = V.lanes
```

Likewise, add `import simdfony/dispatch` for `dispatch.SimdLevel` or
`export dispatch`. Unqualified calls need no extra imports. The first use of
`simdKernel` asks Nimony to build and run the [NIF template plugin](src/simdfony/private/expandkernels.nim)
on the **build host**. No separate installation, preprocessing or Python.
Ordinary `import simdfony` and `import simdfony/dispatch` never run it.

The equivalent annotation syntax is also supported:

```nim
func width*(): int {.simdKernel(float32, V).} = V.lanes
```

Use a single module-level `func` or `proc` with a name, plain typed parameters
(no defaults or `varargs`), and no generics or additional pragmas. `V` names a
local `Pack` type inside its body. The lane argument must be a built-in `Lane`
spelling or `byte`; it always denotes the built-in type, not a local alias.
Keep width-dependent types out of the signature. The
wrapper has the original visibility and an extra trailing parameter
`simdfonyMax: SimdLevel = avx512`. This would be ambiguous after `varargs`.
Each argument is evaluated once, including arguments for `_` parameters.
The ceiling applies to this invocation only. Recursive calls and calls to
other kernels go through their public wrappers and select independently.

Nimony type checks the generated declarations in the caller. The wrapper
caps the requested level at host capabilities as in `simdfony/dispatch`.
It chooses a one-lane or 128-bit implementation, plus 256 and 512 bits on
eligible x86 C builds. Only the latter two get per-function target attributes.
This specializes **explicit** vector code; it does not rewrite a scalar loop,
force inlining of callees or guarantee a particular instruction sequence.
Expect extra build time and code size. See [example](examples/affine.nim),
[other kernels](tests/deps/userkernels.nim) and [cross-module tests](tests/multiversion.nim).

## Vectorizing a scalar loop (optional plugin)

```nim
import simdfony/multiversion

func affine*(xs: var openArray[float32]; gain, bias: float32) {.simdLoop.} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i] * gain + bias

var samples = [1'f32, 2'f32, 3'f32]
affine(samples, 2'f32, 1'f32)          # [3, 5, 7]
affine(samples, 2'f32, 1'f32, simd128) # explicit ceiling

# Adapt to a callback type that has no ceiling parameter, on every backend.
proc applyAffine(xs: var openArray[float32]; gain, bias: float32) =
  affine(xs, gain, bias)
let cb: proc(xs: var openArray[float32]; a, b: float32) = applyAffine
cb(samples, 2'f32, 1'f32)
```

The `{.simdLoop.}` annotation and the original `simdLoop:` block invoke
the same plugin and generate the same overloads. Use either form, not both.
See the [example](examples/loop.nim). The declaration must be a `func` or `proc`
returning nothing, without defaults, generics or additional pragmas. Its first parameter must be
`var openArray[float32]`, followed by scalar `float32` parameters and/or
read-only `openArray[float32]` inputs. For example:

```nim
import simdfony/multiversion

func blend(dst: var openArray[float32]; a, b: openArray[float32];
           weight: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * weight + b[i]
```

All spans must have the same length. Each input must either be identical to
or disjoint from the destination. Read-only inputs may overlap each other.
Lengths and overlaps are checked before dispatch, even with `-d:noAssertions`.
Empty spans are valid. Reads of the destination and inputs are at `i` only.

The span and loop index must be named. Unused scalar parameters may be `_`.
Documentation comments (`##`) are allowed in the function and loop bodies.
The plugin checks the exact full-span range shown above, with one write to the current
element. The RHS may use that element repeatedly, scalar parameters, `f32`
literals, parentheses, unary minus and binary `+ - * /`. Names may vary.
These are built-in operations, not user-defined overloads. Neighbour accesses,
calls, captured globals, reductions, index arithmetic and extra statements
are rejected at compile time. Use `simdKernel` for more general algorithms.

By default on C the plugin emits `simdMap` specializations for one span
and a shared block offset with separate loads for multiple spans. Ordinary builds
have a single wrapper with a default `avx512` ceiling: `let callback = affine`
works and `callback(samples, 2'f32, 1'f32, simd128)` passes an explicit level.

**Callback compatibility change:** on ordinary builds the generated routine
no longer has a separate overload with just the original parameters. A default
argument can be omitted at a call site, but is still part of the procedure type.
For a callback without `SimdLevel`, assign `applyAffine` as above, not `affine`
directly. The adapter omits the ceiling at the call site so it also preserves
automatic dispatch on scalable targets.

For fewer than 32 elements on amd64 with the default ceiling (omitted or
explicit), it uses the baseline 128-bit loop to avoid dispatch and a wide
partial block. Lower ceilings and `simdKernel` skip this heuristic. On native,
small literal-free expressions keep their array form for Arkham's vectorizer.
Larger expressions and literals retain explicit packs: the pinned vectorizer
can run out of registers or broadcast an incorrect constant. For
native performance prefer scalar parameters to literals. Not every loop
is vectorized (e.g. division can stay scalar).

Only `-d:simdfonyScalable` builds on SVE or RVV use two overloads. For a
callback, disambiguate with an explicit type, e.g.
`let cb: proc(xs: var openArray[float32]; a, b: float32; cap: SimdLevel) = affine`.
Without a ceiling a scalable loop runs. Only the active lanes are loaded and
stored. Even an explicit `avx512` ceiling selects fixed-width dispatch, since
a variable-length vector can be wider than 512 bits. If SVE is disabled the
same binary falls back to fixed width. The plugin binds typed intrinsics in
the NIF tree; it does not interpolate identifiers or expressions in C.

For controlled experiments, select **at most one** `simdLoop` plan at build
time. The default is automatic. These defines do not change `simdKernel`,
public signatures, ISA gates or the span checks:

| Define | Lowering |
| --- | --- |
| `-d:simdfonyLoopScalar` | One logical lane (`Pack[1]`), no CPU query or wide dispatch. |
| `-d:simdfonyLoopArray` | Ordinary indexed loop. On native, expressions outside the literal-free register budget are rejected rather than miscompiled. |
| `-d:simdfonyLoopFixed` | Explicit packs; use the supported width up to the ceiling even for short spans. |
| `-d:simdfonyLoopScalable` | Requires a `simdfonyScalable` build. Only uncapped calls on a supported CPU use SVE/RVV; other calls fall back to fixed width. |

These are source lowerings. In particular, a compiler may auto-vectorize a
one-lane loop or leave an array loop scalar. `tools/loopplans.sh` checks
which code is reached in the semantic NIF, then runs the same client with
each plan. `tools/scalable.sh` also traces the variable-width entry in QEMU.

Select at most one **fixed-pack tail** independently of that plan:

- `-d:simdfonyPaddedTail` (default): compute a padded pack and store only valid lanes.
- `-d:simdfonyScalarTail`: stop after the last complete pack, then run the
  original expression on the remaining indices. The compiler may vectorize
  that loop. A width of one leaves no remainder.

Neither changes the array loop or a running SVE/RVV body. A fixed-width
fallback still honors the selected tail. See the [tail experiment](docs/tails.md)
for short lengths, matching SSE2 controls and separate input-check timings.

Ordinary imports stay plugin-free. Floating-point contraction
may differ between targets; like `simdMap`, the fixed-width tail may compute
on padded lanes. Do not use this API with trapping FP exceptions.

## Filtering bytes in place (experimental plugin)

```nim
import simdfony/experimental, std/assertions

func atLeast(data: var openArray[byte]; key: byte): int {.simdFilter.} =
  for x in data: keep x >= key

func nonzero(data: var openArray[byte]): int {.simdFilter.} =
  for x in data: keep x != 0'u8

var data = [1'u8, 255'u8, 0'u8, 128'u8]
let n = atLeast(data, 128'u8)
assert n == 2 and data[0] == 255 and data[1] == 128
```

The result is the length of the stable prefix, **not** a resized array. The
remaining bytes are unspecified. `keep` is syntax inside the annotation, not
an exported function. Use one unsigned comparison (`==`, `!=`, `<`, `<=`,
`>`, `>=`) with the item on the left and a byte parameter or `u8` literal on
the right. No callbacks, external reads or other statements. The plugin
binds the comparison itself, not a client overload.

This opt-in experiment does not change `import simdfony`, `removeByte` or
`simdKeepIf`. On x86-64 C, full blocks can use AVX-512 VBMI2 after one
capability check per span. The remainder and other targets use a scalar
Nimony loop. See the [predicate experiment](docs/predicates.md) for paired
measurements and limitations.

## Reproducing CI

[Measured kernel trade-offs](docs/performance.md) compare the ordinary loop,
checked `simdLoop`, explicit packs, direct intrinsics and dispatch on one host.

See [mutation checks and paired host profiles](docs/validation.md) for
`tools/mutations.sh` and `tools/profile.sh` (`--smoke`, `--full`, `--perf`).

On Linux x86-64, install Git, curl, xz, a C build toolchain (including GCC 12+
for AVX-512 FP16 inspection), binutils, Clang, LLVM, Node and QEMU user-mode
emulators (`qemu-user`). In a fresh checkout:

```sh
tools/bootstrap.sh   # installs pinned Nim, Zig and Nimony in .tools only
export PATH="$PWD/.tools/nimony/bin:$PWD/.tools/zig:$PATH"
tools/ci.sh
```

If these tools are already installed, skip bootstrap and run the test script
directly. The [source audit](docs/safety.md) needs the pinned Nimony checkout,
not just the driver binary. Set `NIMONY_ROOT` if its `bin/` is not the directory
containing `nimony`. With no arguments this runs every group locally. On PRs and main, Actions
runs `tools/ci.sh contracts`, `release`, `sanitize`, `x86` and `cross` in
parallel on clean checkouts. `tools/ci.sh debug` runs nightly, and a manual
run includes all six groups. The patched Arkham compiler has its own manual
workflow; it is never a prerequisite for the library.
`tools/headers.sh` also compiles ARM without NEON and runs a big-endian ARM
mask test (`QEMU_ARM_BE` overrides `qemu-aarch64_be`). If `clang-15` or
`aarch64-linux-gnu-gcc-12` is on PATH it checks the baseline FP16 headers
with those compilers too. A separate Debian 12 job runs `tools/compat.sh`
with **both** compilers required. It checks that GCC rejects fixed SVE widths
in an otherwise baseline build and retains a runtime width when scalable.
It does not assume AVX2, AVX-512 or FP16 on the host. A failing check aborts
CI; instruction checks on unsupported hardware compile but never run that ISA.

`tools/ci.sh` also runs the native test binaries on emulated Core 2 (Conroe),
without POPCNT, SSE4.1 or AVX. To repeat just that check after `tools/test.sh`,
run `tools/core2.sh native-release` or `tools/core2.sh native-debug`. On the
pinned native amd64 backend the library avoids the standard library's SSE4.1
rounding instructions for `Pack` values. This does not change scalar `std/math`
operations elsewhere in your program. See [numeric semantics](docs/api.md).
