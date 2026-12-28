# Simdfony V2 Public API Reference

Simdfony is a portable, type-checked SIMD library for **Nimony** (Nim 3). It is
organized into **ten public modules** with one public owner per symbol, zero
compatibility shims, and zero heap allocations on hot paths.

## 1. Module Surface

| Module | Exports & Scope |
|---|---|
| `simdfony` | Root facade: re-exports **only** `simdfony/execution`, `simdfony/bytes`, and `simdfony/f32`. Never invokes a compiler plugin. |
| `simdfony/execution` | `Execution` policy enum (`autoSelect`, `reference`, `max128`, `max256`, `max512`). Zero imports. |
| `simdfony/byte_types` | `ByteRun` and `ByteCmp` value types (re-exported by `simdfony/bytes`). |
| `simdfony/bytes` | Seven byte/char read & scan operations (+ `*With`) and in-place byte filtering (`keepBytes`, `removeByte` + `*With`). |
| `simdfony/f32` | `float32` slice kernels: `axpy`, `tryAxpy`, `tryAxpyWithin`, `dotFast`, `dotOrdered`, `dotWide` (+ `*With`). |
| `simdfony/packs` | Fixed logical `Pack[1..64, T]`, canonical `Mask[1..64]`, `GatherPlan[1..64]`, concrete aliases `U8x16..F64x8`. Zero runtime CPU probing. |
| `simdfony/blocks` | Closed holeless-prefix `ActivePack`/`ActiveMask`, block iterators, block algorithms, and byte classification / carry-mask ops. |
| `simdfony/half` | IEEE binary16 storage conversions and arithmetic on `uint16` / `Pack[N, uint16]` plus hoisted whole-slice `*Into` passes. |
| `simdfony/fixed` | Narrow structural concepts and five fixed-width kernels for third-party and move-only vector types. |
| `simdfony/loops` | Opt-in `{.simdLoop.}` / `{.simdLoopWith(name).}` NIF plugin for simple `float32` map loops. |

---

## 2. Error & Span Contracts

Every slice, pack, and block entry point validates lengths, ranges, indices,
and span relations **before** CPU probing, dispatch, callbacks, or any write —
including under `-d:noAssertions`.

- **Panicking forms** call `failedAssertImpl("Simdfony: <code>")` (prints
  `[Assertion Failure] Simdfony: <code>` and exits with status `1`):
  - `length-mismatch`: unequal slice lengths.
  - `invalid-range`: out-of-range offset/count, short slice for full pack, or `lo > hi`.
  - `scratch-short`: `scratch.len < x.len` in `partitionBlocks`.
  - `span-overlap`: prohibited span aliasing (partial overlap on `axpy`/`simdLoop`/`*HalfInto`; any overlap or exact aliasing on `mapBlocksInto` and `partitionBlocks`).
  - `invalid-index`: lane or gather/scatter index outside `0 ..< limit`.
- **Validation order:** shape, length, capacity, and range errors are always
  reported before span-overlap errors; inputs of equal priority are checked in
  parameter order.
- **Non-panicking `try*` forms** (`tryAxpy`, `tryAxpyWithin`, `tryLoad`,
  `tryStore`, `tryGather`, `tryScatter`, `prepareGather`) return `false` or
  `options.none` with zero writes on invalid input.
- `-d:danger` and global check disabling are not supported.

---

## 3. Execution Policy (`simdfony/execution`)

```nim
type Execution* = enum
  autoSelect  ## Zero value. Choose automatically; permits SVE/RVV on scalable builds.
  reference   ## Portable indexed reference without CPU probing or explicit ISA paths.
  max128      ## Fixed-width paths up to 128 bits only.
  max256      ## Fixed-width paths up to 256 bits only.
  max512      ## Fixed-width paths up to 512 bits. Never selects SVE/RVV even at VL <= 512.
```

Operations that support explicit policy selection provide two separate names:
the default `op(...)` (passes `autoSelect`) and `opWith(exec: Execution; ...)`.
There are no hidden default parameters on public functions.

---

## 4. Byte Slice Operations (`simdfony/bytes`, `simdfony/byte_types`)

```nim
type
  ByteRun* = tuple[stop: int, nonAscii: bool]
  ByteCmp* = enum
    byteEq, byteNe, byteLt, byteLe, byteGt, byteGe
```

### 4.1 Read & Scan Operations

All seven read operations take a mandatory `first: int` offset (`0 <= first <= x.len`,
else `invalid-range`), provide both `openArray[byte]` and `openArray[char]`
overloads (accepting `string` with zero copies or allocations; `sizeof(char) == 1`,
unsigned `byte(ord(c))`), and have a `*With(exec: Execution; ...)` companion.
All returned indices are relative to the start of `x`, never `first`.
Passing an untyped empty `[]` is deliberately ambiguous at compile time; use
`""`, `default(array[0, byte])`, or a typed empty slice.

| Function (`X = openArray[byte]` or `openArray[char]`) | Semantics | Empty Suffix (`first == x.len`) |
|---|---|---|
| `scanUntil2OrBelow(x: X; first: int; a, b, below: byte): ByteRun` | First `i >= first` where `u == a`, `u == b`, or `u < below` (else `x.len`). `nonAscii` is true iff any byte in `[first, stop)` is `>= 128` (excluding the stop byte itself). `below == 0` disables the threshold. | `(x.len, false)` |
| `findAnyByte[K](x: X; first: int; keys: array[K, byte]): int` | First `i >= first` with `x[i] in keys` (`1 <= K <= 8`, compile-time checked), else `-1`. | `-1` |
| `skipWhileIn[K](x: X; first: int; keys: array[K, byte]): int` | First `i >= first` with `x[i] notin keys` (`1 <= K <= 8`), else `x.len`. | `x.len` |
| `skipWhileInRange(x: X; first: int; lo, hi: byte): int` | First `i >= first` outside inclusive `[lo, hi]`, else `x.len`. Rejects `lo > hi` (`invalid-range`) even when `first == x.len`. | `x.len` |
| `findByte(x: X; first: int; k: byte): int` | First `i >= first` equal to `k`, else `-1`. | `-1` |
| `countByte(x: X; first: int; k: byte): int` | Count of bytes equal to `k` in `[first, x.len)`. | `0` |
| `isAscii(x: X; first: int): bool` | `true` iff every byte in `[first, x.len)` is `< 128` (NUL is ASCII). | `true` |

For an explicit execution policy, pass it before the slice. For example,
`findByteWith(max128, row, 0, byte(','))` limits the search to paths up to
128 bits wide. The other six entry points are `findAnyByteWith`,
`countByteWith`, `isAsciiWith`, `skipWhileInWith`, `skipWhileInRangeWith`
and `scanUntil2OrBelowWith`.

### 4.2 In-Place Byte Filtering

```nim
func keepBytes*[op: static[ByteCmp]](x: var openArray[byte]; k: byte): int
func keepBytesWith*[op: static[ByteCmp]](exec: Execution; x: var openArray[byte]; k: byte): int
func removeByte*(x: var openArray[byte]; k: byte): int
func removeByteWith*(exec: Execution; x: var openArray[byte]; k: byte): int
```

- Compacts bytes satisfying unsigned `value op k` into a stable prefix
  `x[0 ..< result]` without resizing the container.
- The discarded suffix `x[result ..< x.len]` is unspecified (hardware paths may
  write full 64-byte compressed blocks within `x`). Never writes outside `x`.
- `removeByte` is a thin wrapper over `keepBytes[byteNe]`.
- On x86-64 C builds, each instantiated `op` compiles at most one AVX-512 VBMI2
  body (0 bodies if unused, 1 for one `op` across multiple modules, 6 for all
  six `op`s).

---

## 5. Float32 Slice Kernels (`simdfony/f32`)

```nim
func axpy*(y: var openArray[float32]; x: openArray[float32]; a: float32)
func axpyWith*(exec: Execution; y: var openArray[float32]; x: openArray[float32]; a: float32)
func tryAxpy*(y: var openArray[float32]; x: openArray[float32]; a: float32): bool
func tryAxpyWithin*(buf: var openArray[float32]; dst, src, n: int; a: float32): bool

func dotFast*(x, y: openArray[float32]): float32
func dotFastWith*(exec: Execution; x, y: openArray[float32]): float32
func dotOrdered*(x, y: openArray[float32]): float32
func dotWide*(x, y: openArray[float32]): float64
```

- **`axpy` / `axpyWith` / `tryAxpy`:** computes `y[i] = y[i] + a * x[i]`
  (multiply-add contraction allowed). Requires equal lengths (`length-mismatch`)
  and `relate(y, x) in {spanDisjoint, spanIdentical}` (partial overlap fails with
  `span-overlap` before any write).
- **`tryAxpyWithin`:** applies `axpy` to `buf[dst ..< dst + n]` and
  `buf[src ..< src + n]`. Validates `0 <= n <= buf.len`, `0 <= dst <= buf.len - n`,
  `0 <= src <= buf.len - n`, and disjoint or equal ranges (`dst == src`). Permits
  `n == 0` at `dst == buf.len` or `src == buf.len`; returns `false` with zero
  writes on any invalid range or partial overlap.
- **`dotFast` / `dotFastWith`:** fast dot product allowing FMA and
  reassociation. Arbitrary overlap allowed; unequal lengths fail with
  `length-mismatch`; empty returns `+0.0'f32` without probing the CPU.
- **`dotOrdered`:** strictly left-to-right from `+0.0'f32` with separate
  binary32 rounding after each multiply and each add (no FMA, no reassociation).
- **`dotWide`:** widens both operands to `float64` before multiplying and
  accumulates in `float64`; empty returns `+0.0'f64`.

---

## 6. Fixed Logical Packs & Masks (`simdfony/packs`)

`packs` provides portable value semantics with **zero runtime CPU probing**
(only compile-time static SIMD macros and compiler auto-vectorization). There
is no prescribed hardware-register ABI.

### 6.1 Types & Concrete Aliases

- `Lane* = uint8 | int8 | uint16 | int16 | uint32 | int32 | uint64 | int64 | float32 | float64`
  (`char` is deliberately excluded).
- `Pack*[N: static[int]; T: Lane]`: `N` is validated in `1..64` in the type
  itself (`N` is lane count, never byte count). `default(Pack[N, T])` is all
  zeros. Lane `0` corresponds to the lowest memory address.
- `Mask*[N: static[int]]`: closed canonical lane mask (`1..64`). Bit `i` maps
  to lane `i`; trailing bits `>= N` are always zero; `N = 64` is handled
  without shifting by 64.
- `GatherPlan*[N: static[int]]`: immutable snapshot of `N` non-negative indices
  plus their `maximum` (never `max + 1`). `default(GatherPlan[N])` repeats
  index `0` and requires `xs.len >= 1`.
- Fixed concrete aliases (variable-width aliases do not exist):
  - `U8x16`, `U8x32`, `U8x64`, `I8x16`, `I8x32`, `I8x64`
  - `U16x8`, `U16x16`, `U16x32`, `I16x8`, `I16x16`, `I16x32`
  - `U32x4`, `U32x8`, `U32x16`, `I32x4`, `I32x8`, `I32x16`
  - `U64x2`, `U64x4`, `U64x8`, `I64x2`, `I64x4`, `I64x8`
  - `F32x4`, `F32x8`, `F32x16`, `F64x2`, `F64x4`, `F64x8`

### 6.2 Construction, Memory & Checked Bounds

| Operation | Success Precondition (never computes `i + N` / `i + n` before check) | Failure Code |
|---|---|---|
| `V.load(xs, i)`, `xs.store(i, v)` | `0 <= i <= xs.len - N` (short slice fails) | `invalid-range` |
| `V.loadInterleaved(xs, i)`, `xs.storeInterleaved(i, a, b)` | `0 <= i <= xs.len - 2*N` | `invalid-range` |
| `V.loadPart(xs, i)` | `0 <= i <= xs.len` (`i == xs.len` returns `(zero, 0)`) | `invalid-range` |
| `xs.storePart(i, v, n)` | `0 <= n <= N` and `0 <= i <= xs.len - n` (`i == xs.len, n == 0` ok; `i > xs.len, n == 0` fails) | `invalid-range` |
| `V.gather(xs, indices)`, `xs.scatter(indices, v)` | Every index in `0 ..< xs.len` (checked before any read/write; `scatter` snapshots aliased indices; last duplicate wins) | `invalid-index` |
| `xs.gather(plan)` | `0 <= plan.maximum < xs.len` | `invalid-index` |
| `v[i]`, `m[i]` | `0 <= i < N` | `invalid-index` |

Non-panicking counterparts:

- `V.tryLoad(xs, i): Option[Pack[N, T]]`, `xs.tryStore(i, v): bool`
- `V.tryGather(xs, indices): Option[Pack[N, T]]`, `xs.tryGather(plan): Option[Pack[N, T]]`
- `prepareGather(indices): Option[GatherPlan[N]]` (checks non-negativity only)
- `xs.tryScatter(indices, v): bool` (snapshots indices, checks all before writing)

Also: `V.lanes`, `v.len`, `V.zero`, `V.splat(k)`, `V.iota`, `items(v)`,
`pairs(v)` (iterate snapshot in ascending lane order), `select(m, a, b)`,
`masked(m, a)`.

### 6.3 Masks, Operators, Arithmetic & Reorder

- **Masks:** `V.firstN(n)` (clamped to `0..N`), `V.fromBitMask(bits)`,
  `m.toBitMask`, `any`, `all`, `none`, `countTrue`, `firstTrue` / `lastTrue`
  (`-1` if empty; never calls `ctz`/`clz` on `0`), `m[i]`, `and`, `or`, `xor`,
  `not` (inverts only bits `0 ..< N`), `m.trueLanes`.
- **Comparisons:** `eq`, `ne`, `lt`, `le`, `gt`, `ge` returning `Mask[N]`
  (preserving IEEE unordered NaN semantics).
- **Integer ops:** wrapping `+`, `-`, `*`, `reduceAdd`, `reduceAddOrdered`;
  clamping `satAdd`, `satSub`; bitwise `and`, `or`, `xor`, `not`, `andNot`;
  `shl`, `shr` (arithmetic for signed, logical for unsigned), `rotateLeft`,
  `rotateRight` (all counts modulo lane bitwidth); `reduceAddAs(U, v)`
  (compile-time checks accumulator fits any single-pack sum and sign);
  `narrowSat(Pack[N, U], v)` (clamps in source type before conversion).
- **Float ops:** `+`, `-`, `*`, `/`, unary `-`, `abs`, `sqrt`, `floor`, `ceil`,
  `round` (ties away from zero; baseline SSE2-safe software implementation on
  native amd64); left-biased `min`, `max`, `clamp`, `reduceMin`, `reduceMax`
  (preserve left operand on ties, `±0`, and NaNs); `reduceAddOrdered` (starts
  from lane `0`, preserving lone `-0.0`); `reduceAdd`; `mulAdd` (allows FMA);
  `mulAddSeparate` (two separate roundings via `noinline` product).
- **Conversions & Permutations:** `convert`, `widen`, `narrow`, `reinterpret`
  (equal byte size, machine byte order), `swizzle(a, order)` /
  `shuffle(a, b, order)` (out-of-range indices yield zero without overflow),
  `zip` (`.lo`, `.hi`), `unzip` (`.a`, `.b`), `compress(a, m)` (stable prefix +
  zero tail, preserves NaN payloads and signed zeros), `expand(a, m)`
  (`expand(compress(v, m), m) == masked(m, v)` bit-for-bit).

---

## 7. Blocks, Active Prefixes & Byte Masks (`simdfony/blocks`)

### 7.1 Holeless-Prefix Invariant (`ActivePack`, `ActiveMask`)

`ActivePack[N, T]` and `ActiveMask[N]` have closed private fields enforcing the
invariant `active == firstN(k)` for some `k in 0..N` (no holes; no constructor
accepts an arbitrary mask as domain; `default` has `k == 0`; no implicit
conversion to `Mask[N]`):

- `part.activeCount` / `m.activeCount`: active prefix length `k`.
- Comparisons (`eq`, `ne`, `lt`, `le`, `gt`, `ge`) on `(ActivePack, Pack)` or
  `(ActivePack, ActivePack)` return `ActiveMask[N]`.
- `not` complements strictly within `active` (`active xor hits`).
- `and`, `or`, `xor` on `ActiveMask` and `+`, `-`, `*`, `/` on `ActivePack`
  intersect domains to `firstN(min(k1, k2))`.
- `any`, `none`, `all`, `countTrue`, `firstTrue`, `lastTrue`, `trueLanes`:
  for empty domain (`k == 0`), `all` and `none` are `true`, `any` is `false`.
- `reduceAdd`, `reduceAddOrdered` (`0` on empty, preserves lone `-0.0`),
  `reduceAddAs`, `reduceMin`, `reduceMax` (`Option[T]`, `none` on empty).

### 7.2 Iterators

All iterators snapshot the span descriptor once before yielding and yield zero
blocks for empty input; offsets count elements from the start of the span.

| Iterator | Yields | Notes |
|---|---|---|
| `xs.activePacks(V)` (`openArray[T]`) | `(offset: int, value: ActivePack[N, T])` | Safe default; padding excluded automatically. |
| `xs.activePacks(V)` (`openArray[char]`, `V = Pack[N, byte]`) | `(offset: int, value: ActivePack[N, byte])` | Zero-copy, zero-alloc byte view over `string` / `openArray[char]`. |
| `xs.fullPacks(V)` | `(offset: int, value: Pack[N, T])` | Complete blocks only (`xs.len div N` yields). |
| `xs.paddedPacks(V)` | `(offset: int, value: Pack[N, T], active: Mask[N])` | Explicit access to zero-padded tail and raw `Mask[N]`. |
| `xs.positionsOf(V, key)` | `int` | Ascending matching indices (`openArray[T]` and `openArray[char]` with `Pack[N, byte]`). |

### 7.3 Byte Classification & Carry-Preserving Mask Operations

```nim
func inSet*[N, K: static[int]](part: ActivePack[N, byte]; keys: array[K, byte]): ActiveMask[N]
func inRange*[N: static[int]](part: ActivePack[N, byte]; lo, hi: byte): ActiveMask[N]
func prefixXor*[N: static[int]](m: ActiveMask[N]; carryIn: bool):
  tuple[bits: ActiveMask[N], carryOut: bool]
func oddRunFollowers*[N: static[int]](m: ActiveMask[N]; carryIn: bool):
  tuple[bits: ActiveMask[N], carryOut: bool]
```

- `inSet`: compile-time checks `1 <= K <= 8`; exact across all active lanes.
- `inRange`: unsigned `lo <= u <= hi`; rejects `lo > hi` (`invalid-range`) even
  on an empty `ActivePack`.
- `prefixXor` and `oddRunFollowers`: preserve the input domain `firstN(k)`,
  evaluate `carryOut` strictly after position `k - 1` (never bit `N - 1`), and
  preserve `carryIn` unchanged when `k == 0`. Both satisfy exact composition
  across arbitrary chunk splits (`F(A + B, c) == F(A, c) ++ F(B, carryA)`).

### 7.4 Block Algorithms

All require an explicit pack type `V` and preserve callback observability (one
invocation per visited nonempty block, including the zero-padded tail):

- `mapBlocks(V, xs, item): expr` — in-place transform; writes only active lanes.
- `mapBlocksInto(V, dst, src, item): expr` — validates equal length
  (`length-mismatch`) and strict `spanDisjoint` (`span-overlap`) before any yield
  or write.
- `keepBlocks(V, xs, item): pred` — stable in-place filter writing **exact**
  `popcount(hits and active)` elements per block (empty mask writes nothing;
  suffix remains observable between predicate invocations).
- `partitionBlocks(V, xs, scratch, item): pred` — validates
  `scratch.len >= xs.len` (`scratch-short`) and strict `spanDisjoint` for the
  entire `scratch` (`span-overlap`) before any yield or write; leaves
  `scratch[xs.len ..< scratch.len]` untouched.
- `findBlocks(V, xs, item): pred`, `countBlocks(V, xs, item): pred`,
  `anyBlocks(V, xs, item): pred`, `allBlocks(V, xs, item): pred` — short-circuit
  between blocks where applicable.
- `foldBlocks(V, xs, initial, acc, part): expr` — left fold over nonempty
  `ActivePack[N, T]` values in ascending offset order.

---

## 8. IEEE 754 Binary16 (`simdfony/half`)

Raw binary16 bit patterns are stored in `uint16` so they remain compatible with
`Pack` loads, stores, and shuffles; `+` on `Pack[N, uint16]` remains integer
addition.

- **Conversions (nearest, ties-to-even; preserves signed zero, subnormals,
  overflow to signed infinity, NaN sign + high payload bits quieted):**
  - `fromHalfBits(bits: uint16): float32`, `toHalfBits(x: float32): uint16`
  - `fromHalfBits(bits: Pack[N, uint16]): Pack[N, float32]`,
    `toHalfBits(x: Pack[N, float32]): Pack[N, uint16]` (static compiler macros
    only — zero per-pack CPU probing).
- **Arithmetic (rounded to binary16 after each operation; NaN sign/payload
  unspecified):**
  - `addHalf`, `subHalf`, `mulHalf`, `divHalf` on `uint16` and `Pack[N, uint16]`
    (static compiler macros only — zero per-pack CPU probing).
- **Separate Runtime Capability Queries (sourced centrally via `probe.nim`):**
  - `hasHalfConversions(): bool` — F16C (x86-64) or NEON (arm64).
  - `hasHalfArithmetic(): bool` — AVX-512 FP16 + VL with wide OS state (x86-64)
    or Linux `HWCAP_ASIMDHP` (arm64), when built with GCC 12+ / Clang 16+.
- **Whole-Slice Hoisted Passes (single capability check per slice; validates
  lengths and non-partial-overlap up front):**
  - `fromHalfBitsInto(dst: var openArray[float32]; src: openArray[uint16])`
  - `toHalfBitsInto(dst: var openArray[uint16]; src: openArray[float32])`
  - `addHalfInto`, `subHalfInto`, `mulHalfInto`, `divHalfInto(dst: var openArray[uint16]; a, b: openArray[uint16])`

---

## 9. Fixed-Width Structural Concepts & Kernels (`simdfony/fixed`)

Standalone extension point for custom and move-only (`=copy` deleted) vector
types. Performs zero CPU probing and is not re-exported by `simdfony`.

- **Narrow concepts (no aggregating aliases):**
  - Masks: `FirstMatchMask` (`firstTrue`), `CountMask` (`countTrue`),
    `AnyMask` (`any`).
  - Vectors (all require positive constant `V.lanes`, `V.load(xs, i)`, `V.splat(k)`):
    - `ByteEquality[M]` (`eq(a, b): M`)
    - `ByteThreshold[M]` (`ge(a, b): M`)
    - `DotVector` (`+`, `*`, `reduceAdd`)
    - `AxpyVector` (`+`, `*`, `store(xs, i, v)`)
- **Five fixed-width kernels:**
  - `findByte(V, xs, key): int`, `countByte(V, xs, key): int`,
    `isAscii(V, xs): bool`
  - `axpy(V, y, x, a)` (validates `length-mismatch` and `span-overlap` up front)
  - `dot(V, x, y): float32` (validates `length-mismatch` up front)
- Optional backend author validation flag: `-d:simdfonyCheckBackend`.

---

## 10. Opt-In `simdLoop` Plugin (`simdfony/loops`)

Does not re-export root `simdfony`; the host NIF plugin runs **only** when a
routine carries `{.simdLoop.}` or `{.simdLoopWith(withName).}`.

```nim
import simdfony/loops

func blend*(dst: var openArray[float32]; a, b: openArray[float32];
            gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

# Exact signature preserved on all builds, including -d:simdfonyScalable:
let cb: proc(dst: var openArray[float32]; a, b: openArray[float32];
             gain: float32) = blend
```

- **Signature & Grammar:** module-level void `func`/`proc` without generics,
  default parameters, `varargs`, or extra pragmas. First parameter is named
  `var openArray[float32]`, followed by `float32` scalars (`_` allowed for
  unused scalars) and/or named `openArray[float32]` read-only inputs. Body is a
  single `for i in 0 ..< dst.len: dst[i] = expr` using `dst[i]`, `input[i]`,
  scalar params, `f32` literals, parentheses, unary `-`, and binary `+ - * /`.
  Documentation comments are allowed before the routine in a `simdLoop:` block.
  Only the routine name can carry the export marker `*`. The plugin rejects
  export markers on parameters and loop indices, and pragmas on loop indices.
  Syntax errors identify the source position.
- **Explicit policy companion:** `{.simdLoopWith(blendWith).}` generates two
  distinct public names: `blend(...)` and `blendWith(exec: Execution; ...)`.
- **Upfront checks:** validates equal lengths and non-partial-overlap for **all**
  slice parameters (including unread ones) before dispatch or writing, even
  under `-d:noAssertions`.
- **Optional build-time experiment flags** (at most one plan and one tail flag;
  never alter public signatures or validation):
  - Plans: `-d:simdfonyLoopScalar`, `-d:simdfonyLoopArray`,
    `-d:simdfonyLoopFixed`, `-d:simdfonyLoopScalable` (requires
    `-d:simdfonyScalable`).
  - `-d:simdfonyScalar` rejects `-d:simdfonyScalable` and explicit Array,
    Fixed or Scalable plans. Scalable builds require C on Linux arm64 or C on
    riscv64.
  - Fixed blocks default to a scalar tail on PIN. Select `-d:simdfonyScalarTail`
    or `-d:simdfonyPaddedTail` for experiments. The Scalar and Array controls
    accept both flags for the `bench/tails.nim` matrix but have no fixed block tail.
    On verified native NEXT amd64, a forced Fixed plan defaults to a padded tail
    for three or more read slices. The opt-in T6b policy always protects those
    expressions with a padded tail, even with `-d:simdfonyScalarTail`.
    Native arm64 keeps the PIN expression budget and emits only the single-lane
    fallback for expressions outside that budget.
