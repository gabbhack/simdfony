## T1 tests for `src/simdfony/private/trusted/spans.nim` (§5.1, §10.1, §11.5).
## Uses explicit `failedAssertImpl` checks so every test remains active under `-d:noAssertions`.
import std/[assertions, syncio, volatile]
import simdfony/private/trusted/spans

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

func oracleRelation(a, b, c, d: int): SpanRelation =
  ## Independent index-based oracle for half-open intervals [a, b) and [c, d).
  if a == b or c == d:
    return spanDisjoint
  if b <= c or d <= a:
    return spanDisjoint
  if a == c and b == d:
    return spanIdentical
  spanOverlap

proc testExhaustive16[T](buf: openArray[T]) =
  must(buf.len == 16, "expected 16-element buffer")
  var pairs = 0
  for a in 0 .. 16:
    for b in a .. 16:
      for c in 0 .. 16:
        for d in c .. 16:
          let expected = oracleRelation(a, b, c, d)
          let got = relate(buf.toOpenArray(a, b - 1), buf.toOpenArray(c, d - 1))
          must(got == expected, "relate mismatch on exhaustive 16-element matrix")
          inc pairs
  must(pairs == 23409, "expected exactly 23409 ordered subrange pairs")

proc testSpecificCases() =
  # §10.1 required case: lenA=8, lenB=2, second starts at element 6 of first, both orders
  var fbuf = default(array[16, float32])
  let sA = fbuf.toOpenArray(0, 7)
  let sB = fbuf.toOpenArray(6, 7)
  must(relate(sA, sB) == spanOverlap, "lenA=8, lenB=2 at offset 6 must overlap")
  must(
    relate(sB, sA) == spanOverlap, "lenB=2 at offset 6, lenA=8 must overlap (symmetry)"
  )

  # Adjacent spans in both orders
  let left = fbuf.toOpenArray(0, 7)
  let right = fbuf.toOpenArray(8, 9)
  must(relate(left, right) == spanDisjoint, "adjacent spans must be disjoint")
  must(relate(right, left) == spanDisjoint, "adjacent spans reversed must be disjoint")

  # Empty spans at identical starting address -> disjoint
  let e1 = fbuf.toOpenArray(5, 4)
  let e2 = fbuf.toOpenArray(5, 4)
  must(relate(e1, e2) == spanDisjoint, "two empty spans at same start must be disjoint")
  must(relate(e1, sA) == spanDisjoint, "empty + non-empty must be disjoint")
  must(relate(sA, e1) == spanDisjoint, "non-empty + empty must be disjoint")

  # Same start, different non-zero lengths -> overlap
  must(
    relate(fbuf.toOpenArray(2, 5), fbuf.toOpenArray(2, 6)) == spanOverlap,
    "same start different length must overlap",
  )
  must(
    relate(fbuf.toOpenArray(2, 6), fbuf.toOpenArray(2, 5)) == spanOverlap,
    "same start different length reversed must overlap",
  )

  # Same start, same non-zero length -> identical
  must(
    relate(fbuf.toOpenArray(2, 5), fbuf.toOpenArray(2, 5)) == spanIdentical,
    "same start and non-zero length must be identical",
  )

  # Full containment in both orders
  must(
    relate(fbuf.toOpenArray(1, 10), fbuf.toOpenArray(3, 5)) == spanOverlap,
    "containment must be overlap",
  )
  must(
    relate(fbuf.toOpenArray(3, 5), fbuf.toOpenArray(1, 10)) == spanOverlap,
    "containment reversed must be overlap",
  )

  # Separate buffers are disjoint
  var b1 = default(array[8, byte])
  var b2 = default(array[8, byte])
  must(relate(b1, b2) == spanDisjoint, "distinct buffers must be disjoint")
  must(relate(b1, b1) == spanIdentical, "same buffer must be identical")

proc runtimeAddress(value: uint): uint {.noinline.} =
  var address = value
  volatileLoad(addr address)

proc testPureDistanceMath() =
  # Overflow-safe unsigned address arithmetic tests without computing end addresses.
  const hi = high(uint)

  # Exercise unsigned ordering across the sign bit without folding the addresses.
  let lo = runtimeAddress(uint(high(int)) - 7'u)
  let upper = runtimeAddress(uint(high(int)) + 1'u)
  must(
    relateAddresses(lo, upper, 2, 1, 4'u) == spanDisjoint, "adjacent across sign bit"
  )
  must(
    relateAddresses(upper, lo, 1, 2, 4'u) == spanDisjoint,
    "adjacent reversed across sign bit",
  )
  must(
    relateByteRanges(lo, upper, 3, 1, 4'u, 2'u) == spanOverlap,
    "overlap across sign bit",
  )
  must(
    relateByteRanges(upper, lo, 1, 3, 2'u, 4'u) == spanOverlap,
    "overlap reversed across sign bit",
  )

  # Empty spans at any address (even identical) -> disjoint
  must(relateAddresses(0'u, 0'u, 0, 0, 4'u) == spanDisjoint, "empty 0,0")
  must(relateAddresses(hi, hi, 0, 5, 4'u) == spanDisjoint, "empty at high(uint)")
  must(relateAddresses(hi, hi, 5, 0, 4'u) == spanDisjoint, "empty B at high(uint)")
  must(
    relateAddresses(100'u, 100'u, -1, 5, 4'u) == spanDisjoint,
    "negative len treated empty",
  )

  # Equal addresses
  must(relateAddresses(hi, hi, 1, 1, 4'u) == spanIdentical, "identical at high(uint)")
  must(
    relateAddresses(hi, hi, 1, 2, 4'u) == spanOverlap,
    "same addr diff len at high(uint)",
  )

  # Extreme address span: 0 vs high(uint)
  must(relateAddresses(0'u, hi, 1, 1, 4'u) == spanDisjoint, "0 vs high(uint) disjoint")
  must(relateAddresses(hi, 0'u, 1, 1, 4'u) == spanDisjoint, "high(uint) vs 0 disjoint")

  # Huge length near high(int) that would overflow `len * sizeof(float32)` or `pa + len*4`
  let hugeLen = high(int)
  must(
    relateAddresses(1000'u, 1000'u + 400'u, hugeLen, 2, 4'u) == spanOverlap,
    "hugeLen earlier overlaps later",
  )
  must(
    relateAddresses(1000'u + 400'u, 1000'u, 2, hugeLen, 4'u) == spanOverlap,
    "later with earlier hugeLen overlaps",
  )

  # Boundary near high(uint) without wrapping
  must(
    relateAddresses(hi - 8'u, hi - 4'u, 1, 1, 4'u) == spanDisjoint,
    "adjacent near high(uint) elemSize=4",
  )
  must(
    relateAddresses(hi - 8'u, hi - 5'u, 1, 1, 4'u) == spanOverlap,
    "sub-element offset 3 < 4 near high(uint) must overlap",
  )
  must(
    relateAddresses(hi - 8'u, hi - 4'u, 2, 1, 4'u) == spanOverlap,
    "lenA=2 overlaps at +4 near high(uint)",
  )

  # Earlier-length vs min-length bug trap (lenA=8, lenB=2, offset=6)
  for elemSize in [1'u, 2'u, 4'u, 8'u]:
    let pa = 1024'u
    let pbOverlap = pa + 6'u * elemSize
    let pbAdj = pa + 8'u * elemSize
    must(
      relateAddresses(pa, pbOverlap, 8, 2, elemSize) == spanOverlap,
      "8 vs 2 at +6 overlap",
    )
    must(
      relateAddresses(pbOverlap, pa, 2, 8, elemSize) == spanOverlap,
      "2 vs 8 at +6 overlap",
    )
    must(
      relateAddresses(pa, pbAdj, 8, 2, elemSize) == spanDisjoint,
      "8 vs 2 at +8 adjacent",
    )
    must(
      relateAddresses(pbAdj, pa, 2, 8, elemSize) == spanDisjoint,
      "2 vs 8 at +8 adjacent",
    )

  # Cross-type byte-range distance math (`relateByteRanges`: e.g. float32 (4B) vs uint16 (2B))
  must(
    relateByteRanges(1024'u, 1024'u, 0, 0, 4'u, 2'u) == spanDisjoint,
    "cross-type empty same addr",
  )
  must(
    relateByteRanges(1024'u, 1024'u, 0, 3, 4'u, 2'u) == spanDisjoint,
    "cross-type empty A",
  )
  must(
    relateByteRanges(1024'u, 1024'u, 3, 0, 4'u, 2'u) == spanDisjoint,
    "cross-type empty B",
  )
  must(
    relateByteRanges(1024'u, 1024'u, 3, 3, 4'u, 2'u) == spanOverlap,
    "same start addr with sizeA=4 != sizeB=2 must be overlap (never identical)",
  )
  must(
    relateByteRanges(1024'u, 1024'u, 3, 3, 2'u, 4'u) == spanOverlap,
    "same start addr with sizeA=2 != sizeB=4 must be overlap",
  )
  must(
    relateByteRanges(1024'u, 1024'u, 3, 6, 4'u, 2'u) == spanOverlap,
    "same byte footprint with different element size is overlap",
  )
  must(
    relateByteRanges(1024'u, 1024'u, 3, 3, 4'u, 4'u) == spanIdentical,
    "same start, same size, same len is identical",
  )
  # float32[0..2] = bytes [0..12), uint16[5..7] = bytes [10..16) -> overlap; uint16[6..8] = [12..18) -> disjoint
  must(
    relateByteRanges(1024'u, 1024'u + 10'u, 3, 3, 4'u, 2'u) == spanOverlap,
    "f32[0..2] vs u16 at +10",
  )
  must(
    relateByteRanges(1024'u, 1024'u + 11'u, 3, 3, 4'u, 2'u) == spanOverlap,
    "f32[0..2] vs u16 at +11",
  )
  must(
    relateByteRanges(1024'u, 1024'u + 12'u, 3, 3, 4'u, 2'u) == spanDisjoint,
    "f32[0..2] vs u16 at +12",
  )
  # Reversed: u16[0..2] = bytes [0..6), f32 at +4 -> overlap, f32 at +5 -> overlap, f32 at +6 -> disjoint
  must(
    relateByteRanges(1024'u + 4'u, 1024'u, 3, 3, 4'u, 2'u) == spanOverlap,
    "f32 at +4 vs u16[0..2]",
  )
  must(
    relateByteRanges(1024'u + 5'u, 1024'u, 3, 3, 4'u, 2'u) == spanOverlap,
    "f32 at +5 vs u16[0..2]",
  )
  must(
    relateByteRanges(1024'u + 6'u, 1024'u, 3, 3, 4'u, 2'u) == spanDisjoint,
    "f32 at +6 vs u16[0..2]",
  )
  # Overflow safety with huge len and different sizes
  must(
    relateByteRanges(1000'u, 1000'u + 400'u, hugeLen, 3, 4'u, 2'u) == spanOverlap,
    "cross-type hugeLen A",
  )
  must(
    relateByteRanges(1000'u + 400'u, 1000'u, 3, hugeLen, 4'u, 2'u) == spanOverlap,
    "cross-type hugeLen B",
  )
  must(
    relateByteRanges(hi - 12'u, hi - 4'u, 2, 2, 4'u, 2'u) == spanDisjoint,
    "cross-type adjacent near high(uint)",
  )
  must(
    relateByteRanges(hi - 12'u, hi - 5'u, 2, 2, 4'u, 2'u) == spanOverlap,
    "cross-type overlap near high(uint)",
  )

proc testCrossTypeLiveViews() =
  # Exhaustive cross-type live aliased views over one shared 32-byte backing buffer:
  # float32 (8 elems, 4B each) vs uint16 (16 elems, 2B each).
  var raw = default(array[8, float32])
  let u16p = cast[ptr UncheckedArray[uint16]](addr raw[0])
  for fa in 0 .. 8:
    for fb in fa .. 8:
      let fs = raw.toOpenArray(fa, fb - 1)
      let fByteA = fa * 4
      let fByteB = fb * 4
      for ua in 0 .. 16:
        for ub in ua .. 16:
          let us = u16p.toOpenArray(ua, ub - 1)
          let uByteA = ua * 2
          let uByteB = ub * 2
          let expected =
            if fByteA == fByteB or uByteA == uByteB or fByteB <= uByteA or
                uByteB <= fByteA:
              spanDisjoint
            else:
              spanOverlap # sizeA (4) != sizeB (2), so never identical
          must(relateRaw(fs, us) == expected, "relateRaw(f32, u16) mismatch")
          must(relateRaw(us, fs) == expected, "relateRaw(u16, f32) mismatch")
  # Distinct buffers of different types -> disjoint
  var separateU16 = default(array[8, uint16])
  must(
    relateRaw(raw, separateU16) == spanDisjoint,
    "distinct f32 and u16 buffers must be disjoint",
  )

proc testHostileOverloads() =
  # Verify generic `relate[T]` and `relateRaw[A, B]` are immune to caller-scoped hostile overloads.
  func len(x: openArray[byte]): int =
    999
  func len(x: openArray[uint16]): int =
    999
  func `<`(a, b: uint): bool =
    false
  func `<=`(a, b: int): bool =
    false
  var data = default(array[8, byte])
  var raw = default(array[4, float32])
  let u16p = cast[ptr UncheckedArray[uint16]](addr raw[0])
  must(
    relate(data.toOpenArray(0, 3), data.toOpenArray(4, 7)) == spanDisjoint,
    "hostile overloads broke disjoint",
  )
  must(
    relate(data.toOpenArray(0, 3), data.toOpenArray(2, 5)) == spanOverlap,
    "hostile overloads broke overlap",
  )
  must(
    relate(data.toOpenArray(0, 3), data.toOpenArray(0, 3)) == spanIdentical,
    "hostile overloads broke identical",
  )
  must(
    relateRaw(raw.toOpenArray(0, 1), u16p.toOpenArray(0, 1)) == spanOverlap,
    "hostile overloads broke cross-type overlap",
  )
  must(
    relateRaw(raw.toOpenArray(0, 1), u16p.toOpenArray(4, 5)) == spanDisjoint,
    "hostile overloads broke cross-type disjoint",
  )

var byteBuf16 = default(array[16, byte])
var f32Buf16 = default(array[16, float32])
testExhaustive16(byteBuf16)
testExhaustive16(f32Buf16)
testSpecificCases()
testPureDistanceMath()
testCrossTypeLiveViews()
testHostileOverloads()
echo "t1_spans ok (23409 byte pairs + 23409 float32 pairs + cross-type matrix + pure distance + hostile overloads)"
