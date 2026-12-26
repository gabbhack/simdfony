## T5 tests for `simdfony/packs`: widths 1, 3, 5, 16, 32, 48, 64; boundary shifts;
## integer & float32/64 contracts; compress/expand with NaN payloads; gather/scatter/plan;
## try* non-panicking/no-write; and child-process `-d:noAssertions` tests for EVERY row
## of the §5.2 failure-code table.
import std/[assertions, cmdline, envvars, math, options, osproc, strutils, syncio]
import simdfony/packs

proc must(cond: bool; msg: string) =
  if not cond: failedAssertImpl(msg)

func f32Bits(x: float32): uint32 =
  U32x4.reinterpret(F32x4.splat(x))[0]

func f64Bits(x: float64): uint64 =
  U64x2.reinterpret(F64x2.splat(x))[0]

func fromF32Bits(u: uint32): float32 =
  F32x4.reinterpret(U32x4.splat(u))[0]

func fromF64Bits(u: uint64): float64 =
  F64x2.reinterpret(U64x2.splat(u))[0]

proc checkWidth[N: static[int]]() =
  type V = Pack[N, byte]
  must(V.lanes == N, "lanes mismatch")
  let z = default(V)
  must(z.len == N, "pack len mismatch")
  for i in 0 ..< N: must(z[i] == 0'u8, "default must be zero")

  let full = V.firstN(N)
  let over = V.firstN(N + 17)
  let neg = V.firstN(-5)
  let empty = V.firstN(0)
  must(full.all and full.any and not full.none, "full mask flags")
  must(full.countTrue == N, "full mask count")
  must(full.firstTrue == 0 and full.lastTrue == N - 1, "full mask bounds")
  must(over.toBitMask == full.toBitMask, "firstN clamps above N")
  must(empty.none and not empty.any and not empty.all, "empty mask flags")
  must(empty.firstTrue == -1 and empty.lastTrue == -1 and empty.countTrue == 0, "empty mask ops")
  must(neg.none and neg.toBitMask == 0'u64, "negative firstN")
  must((not empty).toBitMask == full.toBitMask, "not empty == full")
  must((not full).toBitMask == 0'u64, "not full == 0")

  let allOnes = V.fromBitMask(high(uint64))
  must(allOnes.toBitMask == full.toBitMask, "fromBitMask masks high bits")
  must(allOnes.countTrue == N, "fromBitMask count")

  # Canonical check on alternating mask
  let alt = V.fromBitMask(0xAAAAAAAAAAAAAAAA'u64)
  must((alt and (not alt)).none, "alt and not alt")
  must((alt or (not alt)).all, "alt or not alt")
  must((alt xor (not alt)).all, "alt xor not alt")
  var visited = 0
  for lane in alt.trueLanes:
    must(lane >= 0 and lane < N and (lane and 1) == 1, "trueLanes odd")
    must(alt[lane], "mask[] true")
    inc visited
  must(visited == alt.countTrue, "trueLanes count")

  # Load/store/loadPart/storePart across widths
  var buf = default(array[N + 7, byte])
  for i in 0 ..< buf.len: buf[i] = byte((i * 7 + 3) and 255)
  let loaded = V.load(buf, 2)
  for i in 0 ..< N: must(loaded[i] == buf[2 + i], "load value")
  var dst = default(array[N + 7, byte])
  for i in 0 ..< dst.len: dst[i] = 0xAA'u8
  dst.store(3, loaded)
  for i in 0 ..< dst.len:
    if i >= 3 and i < 3 + N: must(dst[i] == buf[2 + i - 3], "store value")
    else: must(dst[i] == 0xAA'u8, "store touched guard")

  # loadPart at end returns zeros and count 0
  let (endV, endN) = V.loadPart(buf, buf.len)
  must(endN == 0, "loadPart at len count")
  for i in 0 ..< N: must(endV[i] == 0'u8, "loadPart at len zeros")

  # storePart n=0 at i=len succeeds and touches nothing
  dst.storePart(dst.len, V.splat(0x55'u8), 0)
  must(dst[dst.len - 1] == 0xAA'u8, "storePart n=0 touched guard")

proc testWidthsAndMasks() =
  checkWidth[1]()
  checkWidth[3]()
  checkWidth[5]()
  checkWidth[16]()
  checkWidth[32]()
  checkWidth[48]()
  checkWidth[64]()

  # Concrete aliases exist and have exact lane counts
  must(U8x16.lanes == 16 and U8x32.lanes == 32 and U8x64.lanes == 64, "U8 aliases")
  must(U16x8.lanes == 8 and U16x16.lanes == 16 and U16x32.lanes == 32, "U16 aliases")
  must(U32x4.lanes == 4 and U32x8.lanes == 8 and U32x16.lanes == 16, "U32 aliases")
  must(U64x2.lanes == 2 and U64x4.lanes == 4 and U64x8.lanes == 8, "U64 aliases")
  must(I8x16.lanes == 16 and I8x32.lanes == 32 and I8x64.lanes == 64, "I8 aliases")
  must(I16x8.lanes == 8 and I16x16.lanes == 16 and I16x32.lanes == 32, "I16 aliases")
  must(I32x4.lanes == 4 and I32x8.lanes == 8 and I32x16.lanes == 16, "I32 aliases")
  must(I64x2.lanes == 2 and I64x4.lanes == 4 and I64x8.lanes == 8, "I64 aliases")
  must(F32x4.lanes == 4 and F32x8.lanes == 8 and F32x16.lanes == 16, "F32 aliases")
  must(F64x2.lanes == 2 and F64x4.lanes == 4 and F64x8.lanes == 8, "F64 aliases")

proc testIntegerContracts() =
  # Wrapping +, -, *
  let maxI8 = I8x16.splat(127'i8)
  let oneI8 = I8x16.splat(1'i8)
  must((maxI8 + oneI8)[0] == -128'i8, "i8 wrap add")
  must((I8x16.splat(-128'i8) - oneI8)[0] == 127'i8, "i8 wrap sub")
  must((I8x16.splat(16'i8) * I8x16.splat(16'i8))[0] == 0'i8, "i8 wrap mul")

  # Saturating add/sub (signed & unsigned)
  must(satAdd(maxI8, oneI8)[0] == 127'i8, "i8 satAdd hi")
  must(satAdd(I8x16.splat(-128'i8), I8x16.splat(-1'i8))[0] == -128'i8, "i8 satAdd lo")
  must(satSub(I8x16.splat(-128'i8), oneI8)[0] == -128'i8, "i8 satSub lo")
  must(satSub(maxI8, I8x16.splat(-1'i8))[0] == 127'i8, "i8 satSub hi")
  must(satAdd(U8x16.splat(250'u8), U8x16.splat(20'u8))[0] == 255'u8, "u8 satAdd")
  must(satSub(U8x16.splat(5'u8), U8x16.splat(20'u8))[0] == 0'u8, "u8 satSub")

  # Boundary shifts modulo bitwidth & arithmetic right shift for signed
  let u8v = U8x16.splat(0x81'u8)
  must((u8v shl 0)[0] == 0x81'u8 and (u8v shl 8)[0] == 0x81'u8, "u8 shl mod 8")
  must((u8v shr 0)[0] == 0x81'u8 and (u8v shr 8)[0] == 0x81'u8, "u8 shr mod 8")
  must((u8v shr 1)[0] == 0x40'u8 and (u8v shr 7)[0] == 1'u8, "u8 logical shr")
  must(rotateLeft(u8v, 1)[0] == 0x03'u8 and rotateRight(u8v, 1)[0] == 0xC0'u8, "u8 rotate")
  must(rotateLeft(u8v, 9)[0] == 0x03'u8 and rotateRight(u8v, 9)[0] == 0xC0'u8, "u8 rotate mod")

  let i8neg = I8x16.splat(-8'i8)
  must((i8neg shr 1)[0] == -4'i8 and (i8neg shr 7)[0] == -1'i8, "i8 arithmetic shr")
  must((i8neg shr 8)[0] == -8'i8 and (i8neg shl 8)[0] == -8'i8, "i8 shift mod 8")

  let u64v = U64x2.splat(0x8000000000000001'u64)
  must((u64v shl 64)[0] == u64v[0] and (u64v shr 64)[0] == u64v[0], "u64 shift mod 64")
  must((u64v shr 63)[0] == 1'u64 and (u64v shl 63)[0] == 0x8000000000000000'u64, "u64 shift 63")
  must(rotateLeft(u64v, 1)[0] == 3'u64 and rotateRight(u64v, 1)[0] == 0xC000000000000000'u64, "u64 rotate")

  let i64neg = I64x2.splat(-4'i64)
  must((i64neg shr 1)[0] == -2'i64 and (i64neg shr 63)[0] == -1'i64, "i64 arithmetic shr")

  # reduceAddAs & narrowSat & widen/narrow/convert
  let maxBytes = U8x64.splat(255'u8)
  must(uint16.reduceAddAs(maxBytes) == 16320'u16, "u8x64 reduceAddAs u16")
  must(int16.reduceAddAs(maxBytes) == 16320'i16, "u8x64 reduceAddAs i16")
  must(int16.reduceAddAs(I8x64.splat(-128'i8)) == -8192'i16, "i8x64 reduceAddAs i16")

  let wideVals = load(I32x4, [-1000'i32, -1'i32, 200'i32, 1000'i32], 0)
  let satU8 = Pack[4, uint8].narrowSat(wideVals)
  must(satU8[0] == 0'u8 and satU8[1] == 0'u8 and satU8[2] == 200'u8 and satU8[3] == 255'u8, "i32->u8 narrowSat")
  let satI8 = Pack[4, int8].narrowSat(wideVals)
  must(satI8[0] == -128'i8 and satI8[1] == -1'i8 and satI8[2] == 127'i8 and satI8[3] == 127'i8, "i32->i8 narrowSat")

  # float -> uint64 above 2^63 (native amd64 workaround check!)
  let bigF64 = load(F64x2, [9223372036854775808.0'f64, 18446744073709549568.0'f64], 0)
  let bigU64 = U64x2.convert(bigF64)
  must(bigU64[0] == 0x8000000000000000'u64, "f64 2^63 -> u64")
  must(bigU64[1] == 0xFFFFFFFFFFFFF800'u64, "f64 >2^63 -> u64")

proc testFloatContracts() =
  let negZero = fromF32Bits(0x80000000'u32)
  let posZero = 0.0'f32
  let qnan1 = fromF32Bits(0x7fc00123'u32)
  let qnan2 = fromF32Bits(0x7fc00456'u32)

  # Left-biased min/max on ±0 and NaN
  let lhs = load(F32x4, [negZero, posZero, qnan1, 2.0'f32], 0)
  let rhs = load(F32x4, [posZero, negZero, 1.0'f32, qnan2], 0)
  let mn = min(lhs, rhs)
  let mx = max(lhs, rhs)
  must(f32Bits(mn[0]) == 0x80000000'u32 and f32Bits(mn[1]) == 0'u32, "min keeps left on ±0")
  must(f32Bits(mx[0]) == 0x80000000'u32 and f32Bits(mx[1]) == 0'u32, "max keeps left on ±0")
  must(f32Bits(mn[2]) == 0x7fc00123'u32 and mn[3] == 2.0'f32, "min keeps left on NaN")
  must(f32Bits(mx[2]) == 0x7fc00123'u32 and mx[3] == 2.0'f32, "max keeps left on NaN")

  # Unordered NaN comparisons
  let eqMask = lhs.eq(lhs)
  must(eqMask[0] and eqMask[1] and not eqMask[2] and eqMask[3], "NaN != NaN")
  must(lhs.ne(lhs)[2], "NaN ne NaN is true")
  must(not lhs.lt(rhs)[2] and not lhs.le(rhs)[2] and not lhs.gt(rhs)[2] and not lhs.ge(rhs)[2], "NaN ordered false")

  # reduceAddOrdered preserves lone -0.0
  let loneNeg = Pack[1, float32].splat(negZero)
  must(f32Bits(loneNeg.reduceAddOrdered) == 0x80000000'u32, "reduceAddOrdered lone -0")

  # round is half-away-from-zero, floor, ceil preserve signed zero
  let rIn = load(F32x4, [-2.5'f32, -0.5'f32, 0.5'f32, 2.5'f32], 0)
  let rOut = round(rIn)
  must(rOut[0] == -3.0'f32 and rOut[1] == -1.0'f32 and rOut[2] == 1.0'f32 and rOut[3] == 3.0'f32, "round half away")
  let fOut = floor(rIn)
  must(fOut[0] == -3.0'f32 and fOut[1] == -1.0'f32 and fOut[2] == 0.0'f32 and fOut[3] == 2.0'f32, "floor")
  let cOut = ceil(rIn)
  must(cOut[0] == -2.0'f32 and cOut[1] == 0.0'f32 and cOut[2] == 1.0'f32 and cOut[3] == 3.0'f32, "ceil")
  must(f32Bits(ceil(F32x4.splat(-0.25'f32))[0]) == 0x80000000'u32, "ceil(-0.25) == -0.0")

  # mulAddSeparate strictly performs two roundings (no FMA fusion)
  let a = F32x4.splat(1.0'f32 + 1.0'f32 / 8192.0'f32)
  let b = F32x4.splat(1.0'f32 - 1.0'f32 / 8192.0'f32)
  let c = F32x4.splat(-1.0'f32)
  must(mulAddSeparate(a, b, c)[0] == 0.0'f32, "mulAddSeparate must not fuse")

  # float64 rounding + NaN payload preservation
  let dNan = fromF64Bits(0x7ff8000000001234'u64)
  must(f64Bits(min(F64x2.splat(dNan), F64x2.splat(1.0'f64))[0]) == 0x7ff8000000001234'u64, "f64 NaN payload")
  let dIn = load(F64x2, [-1.5'f64, 1.5'f64], 0)
  must(round(dIn)[0] == -2.0'f64 and round(dIn)[1] == 2.0'f64, "f64 round half away")

proc testReorderAndCompaction() =
  # swizzle & shuffle zero out-of-range indices including low(int)/high(int)
  let a = load(I32x4, [10'i32, 20, 30, 40], 0)
  let b = load(I32x4, [50'i32, 60, 70, 80], 0)
  let sw = a.swizzle([3, -1, low(int), high(int)])
  must(sw[0] == 40 and sw[1] == 0 and sw[2] == 0 and sw[3] == 0, "swizzle bounds")
  let sh = shuffle(a, b, [7, 0, 8, low(int)])
  must(sh[0] == 80 and sh[1] == 10 and sh[2] == 0 and sh[3] == 0, "shuffle bounds")

  # loadInterleaved / storeInterleaved
  let pairs = [1'u16, 10, 2, 20, 3, 30, 4, 40, 5, 50, 6, 60, 7, 70, 8, 80]
  let (ev, od) = U16x8.loadInterleaved(pairs, 0)
  for i in 0 ..< 8:
    must(ev[i] == uint16(i + 1) and od[i] == uint16((i + 1) * 10), "loadInterleaved")
  var roundTrip = default(array[16, uint16])
  roundTrip.storeInterleaved(0, ev, od)
  for i in 0 ..< 16: must(roundTrip[i] == pairs[i], "storeInterleaved")

  # compress & expand across 16, 32, 48, 64
  proc checkCompress[N: static[int]; T: SomeUnsignedInt](V: typedesc[Pack[N, T]]; bits: uint64) =
    let input = V.iota + V.splat(T(1))
    let m = V.fromBitMask(bits)
    let packed = input.compress(m)
    var j = 0
    for i in 0 ..< N:
      if (bits and (1'u64 shl i)) != 0'u64:
        must(int(packed[j]) == i + 1, "compress value")
        inc j
    while j < N:
      must(int(packed[j]) == 0, "compress zero tail")
      inc j
    let expanded = packed.expand(m)
    let expected = masked(m, input)
    for i in 0 ..< N:
      must(uint64(expanded[i]) == uint64(expected[i]), "expand(compress(v, m), m) == masked(m, v)")

  for i in 0 .. 65535:
    checkCompress(U8x16, uint64(i))
  var bits = high(uint64)
  for i in 0 .. 512:
    checkCompress(U8x32, bits)
    checkCompress(Pack[48, byte], bits)
    checkCompress(U8x64, bits)
    checkCompress(U16x32, bits)
    checkCompress(U32x16, bits)
    checkCompress(U64x8, bits)
    bits = bits * 6364136223846793005'u64 + 1442695040888963407'u64
  for m in [0'u64, 1'u64, 1'u64 shl 63, high(uint64)]:
    checkCompress(U8x64, m)

  # Bitwise NaN payload & -0.0 preservation through compress + expand
  let raw = U32x16.splat(0x7fc00000'u32) + U32x16.iota
  let fp = F32x16.reinterpret(raw)
  let mask = F32x16.fromBitMask(0xA55A'u64)
  let expFp = fp.compress(mask).expand(mask)
  let expRaw = U32x16.reinterpret(expFp)
  let wantRaw = U32x16.reinterpret(masked(mask, fp))
  for i in 0 ..< 16:
    must(expRaw[i] == wantRaw[i], "compress/expand NaN payload mismatch")

proc testGatherScatterAndTry() =
  let xs = [4'i32, 7, 9]
  let g = I32x4.tryGather(xs, [2, 0, 2, 1])
  must(g.isSome and g.get[0] == 9 and g.get[1] == 4 and g.get[2] == 9 and g.get[3] == 7, "tryGather ok")
  for bad in [low(int), -1, 3, high(int)]:
    must(I32x4.tryGather(xs, [2, 0, 2, bad]).isNone, "tryGather bad index")
  must(I32x4.tryGather(xs.toOpenArray(0, -1), [0, 0, 0, 0]).isNone, "tryGather empty")

  # GatherPlan snapshot, high(int) max without overflow, default plan on empty
  var idxs = [2, 1, 0, 2]
  let plan = prepareGather(idxs).get
  idxs[2] = -1
  must(prepareGather(idxs).isNone, "prepareGather negative")
  must(prepareGather([low(int)]).isNone, "prepareGather low(int)")
  let hugePlan = prepareGather([high(int)]).get
  must(xs.tryGather(hugePlan).isNone, "tryGather high(int) plan")
  let gp = xs.gather(plan)
  must(gp[0] == 9 and gp[1] == 8 - 1 and gp[2] == 4 and gp[3] == 9, "gather(plan)")
  must(xs.toOpenArray(0, 1).tryGather(plan).isNone, "plan rejected on shorter span")
  let defPlan = default(GatherPlan[3])
  must(xs.tryGather(defPlan).isSome and xs.tryGather(defPlan).get[2] == 4, "default plan nonempty")
  must(xs.toOpenArray(0, -1).tryGather(defPlan).isNone, "default plan empty")

  # tryScatter: no write on bad index, duplicate last-writer-wins, aliased indices snapshot
  var buf = [9'i32, 8, 7, 6]
  for bad in [low(int), -1, 4, high(int)]:
    must(not buf.tryScatter([1, 2, 0, bad], I32x4.iota), "tryScatter reject")
    must(buf[0] == 9 and buf[1] == 8 and buf[2] == 7 and buf[3] == 6, "tryScatter no write")
  must(not buf.toOpenArray(0, -1).tryScatter([0, 0, 0, 0], I32x4.iota), "tryScatter empty")
  must(buf.tryScatter([0, 0, 1, 1], I32x4.iota), "tryScatter dup")
  must(buf[0] == 1 and buf[1] == 3, "tryScatter last lane wins")
  when sizeof(int) == 8:
    var aliased = [1, 2, 3, 0]
    must(aliased.tryScatter(aliased, I64x4.iota), "tryScatter aliased")
    must(aliased[0] == 3 and aliased[1] == 0 and aliased[2] == 1 and aliased[3] == 2, "aliased snapshot")

  # tryLoad / tryStore across boundary indices and short slices
  var data = default(array[20, byte])
  for n in 0 .. 20:
    for i in [low(int), -1, 0, n - 16, n - 15, n, high(int)]:
      for j in 0 ..< data.len: data[j] = byte(100 + j)
      let ok = i >= 0 and i <= n - 16
      let r = U8x16.tryLoad(data.toOpenArray(0, n - 1), i)
      must(r.isSome == ok, "tryLoad ok flag")
      let w = data.toOpenArray(0, n - 1).tryStore(i, U8x16.iota)
      must(w == ok, "tryStore ok flag")
      for j in 0 ..< data.len:
        if ok and j >= i and j < i + 16:
          must(data[j] == byte(j - i), "tryStore wrote lane")
        else:
          must(data[j] == byte(100 + j), "tryStore untouched guard")

proc runChild(mode: string) =
  let dyn = if paramCount() > 99: 1 else: 0
  var small = default(array[15, byte])
  var buf = default(array[16, byte])
  for i in 0 ..< buf.len: buf[i] = byte(10 + i)
  var i32s = [10'i32, 20, 30, 40]
  case mode
  of "ok":
    let v = U8x16.load(buf, dyn)
    echo "OK:", v[dyn]
  of "load-short":
    discard U8x16.load(small, dyn)
    echo "REACHED"
  of "load-neg":
    discard U8x16.load(buf, -1 - dyn)
    echo "REACHED"
  of "load-oob":
    discard U8x16.load(buf, 1 + dyn)
    echo "REACHED"
  of "load-high":
    discard U8x16.load(buf, high(int) - dyn)
    echo "REACHED"
  of "store-short":
    small.store(dyn, U8x16.iota)
    echo "REACHED"
  of "store-oob":
    buf.store(1 + dyn, U8x16.iota)
    echo "REACHED"
  of "load-interleaved-oob":
    discard U8x16.loadInterleaved(buf, dyn)
    echo "REACHED"
  of "store-interleaved-oob":
    buf.storeInterleaved(dyn, U8x16.zero, U8x16.zero)
    echo "REACHED"
  of "load-part-neg":
    discard U8x16.loadPart(buf, -1 - dyn)
    echo "REACHED"
  of "load-part-oob":
    discard U8x16.loadPart(buf, 17 + dyn)
    echo "REACHED"
  of "store-part-n-neg":
    buf.storePart(0, U8x16.zero, -1 - dyn)
    echo "REACHED"
  of "store-part-n-over":
    buf.storePart(0, U8x16.zero, 17 + dyn)
    echo "REACHED"
  of "store-part-oob":
    buf.storePart(15 + dyn, U8x16.zero, 2)
    echo "REACHED"
  of "store-part-zero-oob":
    # §5.2: i > L with n == 0 MUST fail with invalid-range!
    buf.storePart(17 + dyn, U8x16.zero, 0)
    echo "REACHED"
  of "gather-neg":
    discard I32x4.gather(i32s, [0, 1, 2, -1 - dyn])
    echo "REACHED"
  of "gather-oob":
    discard I32x4.gather(i32s, [0, 1, 2, 4 + dyn])
    echo "REACHED"
  of "gather-plan-short":
    let p = prepareGather([0, 1, 2, 3]).get
    discard i32s.toOpenArray(0, 2 + dyn).gather(p)
    echo "REACHED"
  of "gather-plan-default-empty":
    let p = default(GatherPlan[4])
    discard i32s.toOpenArray(0, -1 + dyn).gather(p)
    echo "REACHED"
  of "scatter-last-bad":
    i32s.scatter([0, 1, 2, 4 + dyn], I32x4.iota)
    echo "REACHED"
  of "pack-idx-neg":
    let v = U8x16.iota
    discard v[-1 - dyn]
    echo "REACHED"
  of "pack-idx-n":
    let v = U8x16.iota
    discard v[16 + dyn]
    echo "REACHED"
  of "mask-idx-neg":
    let m = U8x16.firstN(5)
    discard m[-1 - dyn]
    echo "REACHED"
  of "mask-idx-n":
    let m = U8x16.firstN(5)
    discard m[16 + dyn]
    echo "REACHED"
  else:
    failedAssertImpl("unknown child mode: " & mode)

proc runCmd(cmd: string): (string, int) =
  try:
    result = execCmdEx(cmd)
  except:
    failedAssertImpl("execCmdEx failed: " & cmd)

proc testChildFailures() =
  let runner = getEnv("SIMDFONY_TEST_RUNNER")
  let exe = if runner.len > 0: runner & " " & quoteShell(paramStr(0)) else: quoteShell(paramStr(0))
  let (okOut, okCode) = runCmd(exe & " --child ok")
  must(okCode == 0 and "OK:10" in okOut, "positive child failed: " & okOut)

  const cases = [
    ("load-short", "Simdfony: invalid-range"),
    ("load-neg", "Simdfony: invalid-range"),
    ("load-oob", "Simdfony: invalid-range"),
    ("load-high", "Simdfony: invalid-range"),
    ("store-short", "Simdfony: invalid-range"),
    ("store-oob", "Simdfony: invalid-range"),
    ("load-interleaved-oob", "Simdfony: invalid-range"),
    ("store-interleaved-oob", "Simdfony: invalid-range"),
    ("load-part-neg", "Simdfony: invalid-range"),
    ("load-part-oob", "Simdfony: invalid-range"),
    ("store-part-n-neg", "Simdfony: invalid-range"),
    ("store-part-n-over", "Simdfony: invalid-range"),
    ("store-part-oob", "Simdfony: invalid-range"),
    ("store-part-zero-oob", "Simdfony: invalid-range"),
    ("gather-neg", "Simdfony: invalid-index"),
    ("gather-oob", "Simdfony: invalid-index"),
    ("gather-plan-short", "Simdfony: invalid-index"),
    ("gather-plan-default-empty", "Simdfony: invalid-index"),
    ("scatter-last-bad", "Simdfony: invalid-index"),
    ("pack-idx-neg", "Simdfony: invalid-index"),
    ("pack-idx-n", "Simdfony: invalid-index"),
    ("mask-idx-neg", "Simdfony: invalid-index"),
    ("mask-idx-n", "Simdfony: invalid-index")
  ]
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    must(code == 1, mode & ": expected exit 1, got " & $code & " out=" & outp)
    must(expected in outp, mode & ": expected '" & expected & "' in: " & outp)
    must("REACHED" notin outp, mode & ": reached past failure")

if paramCount() >= 2 and paramStr(1) == "--child":
  runChild(paramStr(2))
else:
  testWidthsAndMasks()
  testIntegerContracts()
  testFloatContracts()
  testReorderAndCompaction()
  testGatherScatterAndTry()
  testChildFailures()
  echo "t5_packs ok (widths, int/float contracts, compress/expand, gather/scatter, 23 child failure tests)"
