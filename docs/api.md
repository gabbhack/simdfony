# Portable API

`import simdfony` exports vectors, concepts and kernels. `import simdfony/vectors`
alone exposes just the value operations. Packs and masks have value semantics;
`default` means zero or all false. There is no prescribed register/FFI ABI.

* `Pack[N,T]` has 1–64 lanes; use the [named shapes](../src/simdfony/private/aliases.nim)
  for 128/256/512 logical bits. `U8x32` is always 32 lanes, `U8s` is a build
  preference. `I` and `U` use 8/16/32/64-bit integers; `F` uses 32/64-bit floats.
  `lanes(V)`, `zero(V)`, `splat(V,k)`, `iota(V)` (from zero), `v[i]`.
* `load(V,xs,i)` / `store(xs,i,v)` need a full pack at i, not vector alignment.
  `loadPart(V,xs,i)` returns `.value` (zero-padded), `.count`; i may equal len.
  `storePart(xs,i,v,n)` writes exactly n lanes. Mask padding before comparing
  against zero! `loadInterleaved` / `storeInterleaved` read/write two channels
  in 2N elements. `gather(V,xs,indices)` / `scatter(xs,indices,v)` take an
  `array[N,int]` of valid indices. Scatter snapshots the indices before
  writing (even if they alias the destination); later lanes win at duplicates.
  Keep runtime checks on and satisfy contracts; `-d:danger` isn't supported.
* `eq ne lt le gt ge` produce `Mask[N]`, **not** a numeric vector. Use `and or
  xor not`, `m[i]`, `any all none countTrue firstTrue lastTrue` (-1 if no match).
  `firstN(V,n)` clamps n. `toBitMask(m)` / `fromBitMask(V,bits)` map lane 0 to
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
  `findByte(U8x64, xs, key)`. Dot is not bit-reproducible across widths;
  both numeric kernels permit multiply-add contraction, even on part of a span.

Public generic kernels are checked against small structural `concept`s before specialization.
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
the input pack. Use a stable, mutable slice; the block must not resize or
otherwise invalidate it. `simdfony/dispatch` is an explicit separate import.

### IEEE 754 binary16 storage

```nim
let bits = load(U16x8, input, 0)   # 8 binary16 encodings in native byte order
let v = fromHalfBits(bits)         # F32x8
let scaled = v * splat(F32x8, 2'f32)
store(output, 0, toHalfBits(scaled))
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
when unavailable. It is not a valid replacement for `lanes(V)`. In particular,
the vector length can be thread-specific on Linux SVE. Do not cache it as an
ABI constant. The returned width is not used to size any public pack or mask.

### Arithmetic on binary16 encodings

```nim
let x = load(U16x8, input, 0)
let two = splat(U16x8, toHalfBits(2'f32))
let square = mulHalf(x, x)
let resultBits = divHalf(addHalf(square, x), two)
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
