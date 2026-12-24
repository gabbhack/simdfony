# Portable API

`import simdfony` exports vectors, block iterators, concepts and kernels.
`import simdfony/vectors` alone exposes just the value operations.
Packs and masks have value semantics;
`default` means zero or all false. There is no prescribed register/FFI ABI.

* `Pack[N,T]` has 1–64 lanes; use the [named shapes](../src/simdfony/private/aliases.nim)
  for 128/256/512 logical bits. `U8x32` is always 32 lanes, `U8s` is a build
  preference. `I` and `U` use 8/16/32/64-bit integers; `F` uses 32/64-bit floats.
  `V.lanes`, `V.zero`, `V.splat(k)`, `V.iota` (from zero), `v[i]`, `v.len`.
  `items` and `pairs` iterate a snapshot, even if you reassign the pack during iteration.
  The dot notation uses Nim's ordinary call syntax: `V.splat(k)` is `splat(V,k)`.
* `V.load(xs,i)` / `xs.store(i,v)` need a full pack at i, not vector alignment.
  `let (v, n) = V.loadPart(xs,i)` reads up to `V.lanes` elements, zero-filling
  the rest. The tuple fields are `value` and `count`; i may equal `xs.len`.
  `xs.storePart(i,v,n)` writes exactly n lanes. Mask comparisons that can match
  padding with `V.firstN(n)`. `loadInterleaved` / `storeInterleaved` read/write
  two channels in 2N elements. `gather(V,xs,indices)` / `scatter(xs,indices,v)` take an
  `array[N,int]` of valid indices. Scatter snapshots the indices before
  writing (even if they alias the destination); later lanes win at duplicates.
  `xs.tryScatter(indices,v)` returns `false` without writing if any index is
  negative or at least `xs.len`. Otherwise it performs the same scatter and
  returns `true`. This is input validation, not synchronization between threads.
  Keep runtime checks on and satisfy contracts; `-d:danger` isn't supported.
* `eq ne lt le gt ge` produce `Mask[N]`, **not** a numeric vector. Use `and or
  xor not`, `m[i]`, `any all none countTrue firstTrue lastTrue` (-1 if no match).
  `V.firstN(n)` clamps n. `m.toBitMask` / `V.fromBitMask(bits)` map lane 0 to
  bit 0 of a `uint64` and discard unused high bits. `select(m,a,b)` chooses a
  for true, b for false. `masked(m,a)` zeroes false lanes.
* `+ - *` and `reduceAdd` wrap for integers; `satAdd satSub` clamp instead.
  `and or xor not andNot` (a AND NOT b), `shl shr`, unsigned `rotateLeft
  rotateRight` use a scalar count modulo lane bits; signed right shift extends
  the sign. `/ abs sqrt ceil floor round` are for floats. `round` selects
  the nearest integer, breaking ties **away from zero**. `floor`, `ceil`
  and `round` preserve signed zero and leave infinities unchanged; NaNs
  remain NaNs (no payload guarantee). Native amd64 uses integer bit operations
  for these three functions so they do not require SSE4.1. `min max clamp`
  and `reduceMin reduceMax` keep
  the first operand on ties and unordered comparisons, including signed zeros.
  `clamp(v,lo,hi)` is min(max(v,lo),hi). `mulAdd(a,b,c)` allows contraction;
  `mulAddSeparate` requests a rounded float product before the add (no fast-math).
  `reduceAddOrdered` folds from lane zero; `reduceAdd` permits regrouping.
* `convert(V,x)` applies the scalar conversion to each lane, preserving lane
  count. Only convert representable values, not NaN/infinity to integers.
  `widen` / `narrow` additionally check the direction of the size change.
  `reinterpret(V,x)` preserves bytes in machine order and requires equal size.
* `swizzle(a,order)` / `shuffle(a,b,order)` index one pack / their concatenation
  with `array[N,int]`, zeroing invalid lanes. `zip(a,b)` interleaves to `.lo`,
  `.hi`; `unzip(lo,hi)` returns `.a`, `.b`. `compress(a,m)` packs enabled lanes
  stably; `expand(a,m)` scatters that prefix back. Unused lanes are zero.
* `findByte(xs,key)` returns an index or -1; `countByte`, `isAscii` (including
  NUL); `dot(x,y)`, `axpy(y,x,a)` (`y += a*x`, equal lengths, no partial
  overlap). Prefix a vector type for explicit specialization, e.g.
  `U8x64.findByte(xs, key)`. Dot is not bit-reproducible across widths;
  both numeric kernels permit multiply-add contraction, even on part of a span.
* `xs.tryAxpyWithin(dst,src,n,a)` applies `axpy` to two ranges of the same
  float32 buffer. Offsets and `n` count elements, not bytes. Negative or
  out-of-range arguments and partial overlap return `false` before any write.
  Equal or disjoint ranges return `true`. For `n == 0`, both offsets must still
  be in `0 .. xs.len`; no elements are accessed.

## Iteration

`import simdfony/vectors` is enough for value iteration. `for lane in v`
(`items`) and `for i, lane in v` (`pairs`) visit all `v.len` lanes by value
in ascending order. `for i in m.trueLanes` visits just the set indices, from
low to high. An empty mask yields no indices.

`import simdfony` adds three read-only iterators over `openArray[T]` for
`V = Pack[N,T]`. All evaluate the input once and retain the original start
and length, even if the caller rebinds the view during iteration. Elements
are not copied up front; keep the backing storage valid until the loop ends.
The first two yield tuples; unpack them in the loop or access fields by name:

| Call | Yields | Tail |
|---|---|---|
| `xs.fullPacks(V)` | `offset: int`, `value: V` | Skips the final `xs.len mod N` elements. |
| `xs.packs(V)` | `offset: int`, `value: V`, `active: Mask[N]` | Yields any remaining elements in one zero-padded pack. |
| `xs.activePacks(V)` | `ActivePack[N,T]` | Comparisons exclude padding automatically. |

Offsets count **elements from the start of the supplied span**. No
iterator yields a block for empty input. A complete block always has all
lanes active. In a tail, only the first `xs.len - offset` lanes are active.
Use `active` to exclude padding, e.g. `(v.eq(V.zero) and active).countTrue`.
See [bounded search](../examples/search.nim) and [both tail strategies](../bench/search.nim).

### Comparisons without padding

`part.eq(v)` (also `ne`, `lt`, `le`, `gt`, `ge`) compares an `ActivePack[N,T]`
with a `Pack[N,T]` and returns an `ActiveMask[N]`, not a `Mask[N]`. These types
keep the active lanes private. `not` complements within the active prefix;
`and`, `or`, `xor` retain only positions present in **both** inputs, even if
one tail is shorter. Compare corresponding blocks, not unrelated offsets.

`any`, `all`, `none`, `countTrue`, `firstTrue`, `lastTrue` and `trueLanes`
operate only on active lanes. Positions are local to the block; the first/last
index is -1 if nothing matches. For `default(ActiveMask[N])` the domain is
empty: `all` and `none` are true; `any` is false. Use `packs` instead for
explicit access to padding, arithmetic, offsets or raw masks.

## Kernel contracts

The overloads taking a vector type use structural [concepts](../src/simdfony/concepts.nim).
All five require `V.lanes` (positive and constant for the entire call),
`V.load(xs,i)` and `V.splat(k)`. Byte kernels operate on `byte`; numeric
kernels on `float32`. Each requires only the following additional operations:

| Kernel | Vector concept | Additional operations |
|---|---|---|
| `findByte` | `ByteEquality[M]` | `a.eq(b): M`, `M: FirstMatchMask` with `firstTrue` (index or -1) |
| `countByte` | `ByteEquality[M]` | `a.eq(b): M`, `M: CountMask` with `countTrue` |
| `isAscii` | `ByteThreshold[M]` | `a.ge(b): M`, `M: AnyMask` with `any` |
| `dot` | `DotVector` | `+`, `*`, `v.reduceAdd` |
| `axpy` | `AxpyVector` | `+`, `*`, `xs.store(i,v)` |

`SearchMask`, `ByteVector[M]` and `Float32Vector` remain available as the
combined contracts. See the [minimal backend examples](../tests/backendContracts.nim)
and the [move-only backend](../tests/moveOnlyBackend.nim). `Pack` and `Mask`
remain copyable; the kernels need not assume arbitrary backends are.

Scalar overloads depending on `T` in the implementation use `.untyped.` for
late resolution on Nimony 0.6.5; their public argument types stay constrained.

## How the API is declared

`private/aliases.nim` declares all shape families with `shapes` and
`private/operators.nim` expands `wrapping`, `unary`, `binary`, `comparison`
at module scope. These are private declaration templates, not client-side
arithmetic macros. The result is a normal overload set. Add an operation to
its family there and cover it from a separate importing client. The optional
runtime module uses a different template to attach target attributes to
whole functions; it never synthesizes names by parsing source text.

`simdMap(V, values, item): expression` is a public block template (see
[example](../README.md#in-place-transforms)). The supplied identifier names
the input pack. A private, checked iterator binds the mutable span once and
writes back only the active lanes. The expression must return the same pack
type and must not resize or otherwise invalidate the span.
`simdfony/dispatch` is an explicit separate import.

### IEEE 754 binary16 storage

```nim
let bits = U16x8.load(input, 0)   # 8 binary16 encodings in native byte order
let v = bits.fromHalfBits          # F32x8
let scaled = v * F32x8.splat(2'f32)
output.store(0, scaled.toHalfBits)
```

`fromHalfBits` and `toHalfBits` also accept individual `uint16` and `float32`
values. `+` on two `U16x8` values still adds integers.
The conversion uses round-to-nearest, ties-to-even (overflow to signed infinity),
preserves signed zeros and subnormals, and quiets NaNs, retaining sign and high
payload bits. Assume the default IEEE floating point environment (including on
Arm: no alternate half mode, flush-to-zero, default-NaN mode or enabled traps).
Hardware paths can set floating-point status flags. Scalar overloads, native,
`simdfonyScalar` and non-accelerated lanes use the integer implementation.
The C backend uses F16C on static x86 v3/v4 targets with `__F16C__` and NEON on
AArch64.

### Scalable kernels

`scalableBytes()` is the current byte width of the **default kernels** on a
[scalable build](../README.md#variable-hardware-widths-sve-and-rvv), or zero
when unavailable. It is not a valid replacement for `V.lanes`. In particular,
the vector length can be thread-specific on Linux SVE. Do not cache it as an
ABI constant. The returned width is not used to size any public pack or mask.

### Arithmetic on binary16 encodings

```nim
let x = U16x8.load(input, 0)
let two = U16x8.splat(toHalfBits(2'f32))
let square = x.mulHalf(x)
let resultBits = square.addHalf(x).divHalf(two)
```

`addHalf`, `subHalf`, `mulHalf`, `divHalf` take two `Pack[N,uint16]` and
round to half after **each** operation. Ordinary `+` etc. remain integer
operations. Default IEEE settings as above; arithmetic NaN sign/payload and
floating-point flags are unspecified. `hasHalfArithmetic()` checks whether
this build can execute hardware FP16 arithmetic here. The C backend gates
128-bit hardware operations (eight half values) on Linux Arm64 ASIMDHP or
x86-64 AVX-512 FP16 + VL with the library's wide-state check (GCC 12+ or
Clang 16+ on both architectures). Older compilers, other architectures,
shorter tails, native and `simdfonyScalar` evaluate each operation in float32
before re-encoding. F16C alone does not
imply arithmetic support. The tests compare these paths lane by lane.

## Checked reads and indexing

`import std/options` to use `isSome`, `isNone`, `get` and `get(fallback)`.
`V.tryLoad(xs, i)` and `V.tryGather(xs, indices)` return `Option[Pack[N,T]]`.
A short span or **any** invalid index means `none`, not a padded result.
`xs.tryStore(i, v)` returns `false` without writing unless the entire pack fits.

For shared indices, `prepareGather(indices)` snapshots them and returns
`none` for negative indices. A `GatherPlan[N]` remembers its maximum; applying
it checks this bound against the **current** row, even across element types.
`row.gather(plan)` requires a sufficiently long row. `row.tryGather(plan)`
returns `none` on a short row. The default plan repeats index zero; it requires
at least one element. Repeated indices are valid. Ordinary array bounds checks
may still run for individual reads.

```nim
import simdfony, std/options
let row = [10'i32, 20'i32, 30'i32]
let plan = prepareGather([2, 1, 0, 2]).get
let reordered = row.tryGather(plan).get(I32x4.zero)
```

## Collection operations

```nim
import simdfony
var data = [1'u8, 0, 2, 3, 0]
let first = simdFindIf(U8s, data, x): x.eq(U8s.zero)
let count = simdCountIf(U8s, data, x): x.eq(U8s.zero)
let kept = simdKeepIf(U8s, data, x): x.ne(U8s.zero)
```

* `xs.positionsOf(V, key)` yields matching offsets in ascending order, without
  building a sequence. Byte spans also accept `xs.positionsOf(key)` (`U8s`).
* Predicates produce a same-width `Mask`. `simdFindIf` (-1 on miss),
  `simdAnyIt` and `simdAllIt` short-circuit **between** packs. Empty inputs
  give -1, false and true respectively; `simdCountIf` returns zero.
* `simdKeepIf` and `xs.removeByte(V, key)` (or `xs.removeByte(key)`) compact
  stably in place. Only the returned prefix length is significant; the
  container isn't resized. `simdPartition(V, xs, scratch, x): predicate`
  also preserves the rejected suffix in order and returns the split index.
  Supply disjoint mutable scratch space of at least `xs.len` elements.
* `simdMapInto(V, dst, src, x): expression` needs disjoint spans of equal
  length and lane type. Use `simdMap` for an in-place transformation.
  Both `simdMapInto` and `simdPartition` check lengths before evaluating the
  expression or writing either span. Disjoint storage remains a caller precondition.
* `simdReduce(V, xs, initial, acc, part): expression` is a left fold over
  **ActivePack** values. The expression supplies the next accumulator;
  empty input returns `initial`.

As for `simdMap`, provide lane-local expressions, not loop control statements.
Predicates and maps evaluate whole packs including zero padding. Only active
lanes contribute to matches and writes. Don't mutate the input from the
expression, or invalidate the backing storage during traversal.

## Active arithmetic and numerical policies

* `ActivePack` supports `+`, `-`, `*` and floating `/` with another active
  pack (intersection of prefixes) or a `Pack` in either order. Use `V.splat`
  for scalars. The active domain is unchanged for an ordinary right or left
  operand. Results are as if inactive inputs were zero (one for a denominator).
  This is a guarantee about values, not hardware predication: an optimizer
  may evaluate inactive lanes before masking (e.g. `Inf * 0`). Floating-point
  exception flags are unspecified; trapping FP is not supported.
* `part.reduceMin` and `part.reduceMax` return `Option[T]` (`none` on a
  default empty pack); `part.reduceAdd` and `part.reduceAddOrdered` return T,
  zero for empty. No padded zero participates. Integer addition still wraps.
* `reduceAddAs(uint32, v)` accepts integer packs or active packs. The integer
  accumulator must represent every possible **single pack** sum. Signed inputs
  require signed output. Multiple packs need their own overflow policy.
  `V.narrowSat(v)` clamps to the smaller integer lane type before conversion,
  including changes of signedness.
* For equal-length float32 inputs, `dotOrdered(x, y)` folds from +0 in index
  order with separately rounded binary32 products. `dotWide(x, y)` converts
  both factors before multiplication and accumulates in float64. Neither
  changes the fast `dot` contract. Use standard IEEE arithmetic, not fast-math;
  wider accumulation is not a promise of an exact or reproducible sum.
