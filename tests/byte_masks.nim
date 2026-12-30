## T3b exhaustive tests for `inSet`, `inRange`, `prefixXor`, `oddRunFollowers`,
## and `activePacks` on `char` and `byte` (§7.4, §10.4).
import std/[assertions, syncio]
when not defined(riscv64):
  import support/child_checks
import simdfony/[packs, blocks]

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

# --- Independent scalar bit-by-bit oracle (§7.4) ---

func oraclePrefixXor(
    bits: uint64, k: int, carryIn: bool
): tuple[bits: uint64, carryOut: bool] =
  var p = carryIn
  var outBits = 0'u64
  for i in 0 ..< k:
    let bit = ((bits shr i) and 1'u64) != 0'u64
    p = p xor bit
    if p:
      outBits = outBits or (1'u64 shl i)
  (bits: outBits, carryOut: p)

func oracleOddRunFollowers(
    bits: uint64, k: int, carryIn: bool
): tuple[bits: uint64, carryOut: bool] =
  var odd = carryIn
  var outBits = 0'u64
  for i in 0 ..< k:
    let bit = ((bits shr i) and 1'u64) != 0'u64
    if odd and (not bit):
      outBits = outBits or (1'u64 shl i)
    odd =
      if bit:
        not odd
      else:
        false
  (bits: outBits, carryOut: odd)

func activeMaskToBits[N: static[int]](m: ActiveMask[N]): uint64 =
  result = 0'u64
  for j in m.trueLanes:
    result = result or (1'u64 shl j)

# Build an ActiveMask[N] with exact domain firstN(k) and arbitrary hits pattern
# through public `activePacks` + `eq` only (no internal constructors!).
func makeTestMask[N: static[int]](bits: uint64, k: int): ActiveMask[N] =
  if k == 0:
    return default(ActiveMask[N])
  var buf = default(array[N, byte])
  for i in 0 ..< k:
    buf[i] = if ((bits shr i) and 1'u64) != 0'u64: 1'u8 else: 0'u8
  for _, part in buf.toOpenArray(0, k - 1).activePacks(Pack[N, byte]):
    return part.eq(Pack[N, byte].splat(1'u8))
  default(ActiveMask[N])

proc checkMaskOps[N: static[int]](bits: uint64, k: int) =
  let m = makeTestMask[N](bits, k)
  must(m.activeCount == k, "domain length")
  must(m.toBitMask == activeMaskToBits(m), "active toBitMask mismatch")
  for carryIn in [false, true]:
    let expPx = oraclePrefixXor(bits, k, carryIn)
    let gotPx = prefixXor(m, carryIn)
    must(gotPx.carryOut == expPx.carryOut, "prefixXor carryOut mismatch")
    must(gotPx.bits.activeCount == k, "prefixXor domain changed")
    must(
      gotPx.bits.countTrue + (not gotPx.bits).countTrue == k,
      "prefixXor not complement domain",
    )
    must(activeMaskToBits(gotPx.bits) == expPx.bits, "prefixXor bits mismatch")

    let expOd = oracleOddRunFollowers(bits, k, carryIn)
    let gotOd = oddRunFollowers(m, carryIn)
    must(gotOd.carryOut == expOd.carryOut, "oddRunFollowers carryOut mismatch")
    must(gotOd.bits.activeCount == k, "oddRunFollowers domain changed")
    must(
      gotOd.bits.countTrue + (not gotOd.bits).countTrue == k,
      "oddRunFollowers not complement domain",
    )
    must(activeMaskToBits(gotOd.bits) == expOd.bits, "oddRunFollowers bits mismatch")

proc testExhaustiveUpTo16() =
  # Widths N = 1, 3, 7, 16: check all tail lengths k in 0..N and ALL 2^k masks
  for k in 0 .. 1:
    for m in 0 ..< (1 shl k):
      checkMaskOps[1](uint64(m), k)
  for k in 0 .. 3:
    for m in 0 ..< (1 shl k):
      checkMaskOps[3](uint64(m), k)
  for k in 0 .. 7:
    for m in 0 ..< (1 shl k):
      checkMaskOps[7](uint64(m), k)
  # Exhaustive all 65,536 masks at k = 16, plus all shorter tail lengths k = 0..15!
  for k in 0 .. 12:
    for m in 0 ..< (1 shl k):
      checkMaskOps[16](uint64(m), k)
  for k in 13 .. 16:
    for m in 0 ..< (1 shl k):
      checkMaskOps[16](uint64(m), k)

proc testWide32And64() =
  const edgePatterns = [
    0'u64,
    1'u64,
    2'u64,
    3'u64,
    7'u64,
    0x5555555555555555'u64,
    0xAAAAAAAAAAAAAAAA'u64,
    0x8000000000000000'u64,
    0xC000000000000000'u64,
    0xE000000000000000'u64,
    0x7FFFFFFFFFFFFFFF'u64,
    high(uint64),
    0x0000000080000000'u64,
    0x00000000C0000000'u64,
    0x00000001FFFFFFFF'u64,
    0xFFFFFFFF00000000'u64,
  ]
  for k in 0 .. 32:
    for p in edgePatterns:
      checkMaskOps[32](p, k)
  for k in 0 .. 64:
    for p in edgePatterns:
      checkMaskOps[64](p, k)

  # Fixed-seed PRNG over all tail lengths for N = 32 and N = 64
  var rng = 0x202612259E3779B9'u64
  for round in 0 ..< 512:
    rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
    checkMaskOps[32](rng, round mod 33)
    checkMaskOps[64](rng, round mod 65)

  # Domain intersection min(k1, k2) verified through complements and carries (§10.4)
  let m10 = makeTestMask[16](0x03FF'u64, 10)
  let m5 = makeTestMask[16](0x0005'u64, 5)
  let combined = m10 and m5
  must(combined.activeCount == 5, "min(k1, k2) domain")
  must(
    (not combined).countTrue == 3 and (not combined).activeCount == 5,
    "complement in min domain",
  )
  let px = prefixXor(combined, true)
  let expPx = oraclePrefixXor(0x0005'u64, 5, true)
  must(
    activeMaskToBits(px.bits) == expPx.bits and px.carryOut == expPx.carryOut,
    "prefixXor on intersected domain",
  )
  let od = oddRunFollowers(combined, true)
  let expOd = oracleOddRunFollowers(0x0005'u64, 5, true)
  must(
    activeMaskToBits(od.bits) == expOd.bits and od.carryOut == expOd.carryOut,
    "oddRunFollowers on intersected domain",
  )

proc testCompositionLaw() =
  # F(A + B, c) == F(A, c) ++ F(B, carryA) for arbitrary bit streams and all splits
  var rng = 0xCAFEBABE12345678'u64
  for trial in 0 ..< 200:
    rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
    let totalLen = (trial mod 64) + 1
    let fullMask = makeTestMask[64](rng, totalLen)
    for split in 0 .. totalLen:
      let loBits =
        if split == 0:
          0'u64
        elif split == 64:
          rng
        else:
          rng and ((1'u64 shl split) - 1'u64)
      let hiBits =
        if split == 64:
          0'u64
        else:
          rng shr split
      let partA = makeTestMask[64](loBits, split)
      let partB = makeTestMask[64](hiBits, totalLen - split)
      for c in [false, true]:
        # prefixXor composition
        let wholePx = prefixXor(fullMask, c)
        let aPx = prefixXor(partA, c)
        let bPx = prefixXor(partB, aPx.carryOut)
        let gluedPx =
          activeMaskToBits(aPx.bits) or
          (if split < 64: activeMaskToBits(bPx.bits) shl split else: 0'u64)
        must(
          gluedPx == activeMaskToBits(wholePx.bits) and bPx.carryOut == wholePx.carryOut,
          "prefixXor composition law failed",
        )
        # oddRunFollowers composition
        let wholeOd = oddRunFollowers(fullMask, c)
        let aOd = oddRunFollowers(partA, c)
        let bOd = oddRunFollowers(partB, aOd.carryOut)
        let gluedOd =
          activeMaskToBits(aOd.bits) or
          (if split < 64: activeMaskToBits(bOd.bits) shl split else: 0'u64)
        must(
          gluedOd == activeMaskToBits(wholeOd.bits) and bOd.carryOut == wholeOd.carryOut,
          "oddRunFollowers composition law failed",
        )

proc testInSetAndInRange() =
  var all256 = default(array[256, byte])
  var allChars = newString(256)
  for i in 0 ..< 256:
    all256[i] = byte(i)
    allChars[i] = char(i)

  # Test K = 1..8 including duplicates and unsorted order
  proc checkSet[K: static[int]](
      allB: openArray[byte], allC: openArray[char], keys: array[K, byte]
  ) =
    var gotByte = default(array[256, bool])
    var gotChar = default(array[256, bool])
    for off, p in allB.activePacks(Pack[17, byte]):
      for j in p.inSet(keys).trueLanes:
        gotByte[off + j] = true
    for off, p in allC.activePacks(Pack[17, byte]):
      for j in p.inSet(keys).trueLanes:
        gotChar[off + j] = true
    for i in 0 ..< 256:
      var want = false
      for k in keys:
        if byte(i) == k:
          want = true
      must(gotByte[i] == want and gotChar[i] == want, "inSet mismatch for K=" & $K)

  checkSet(all256, allChars, [0x22'u8])
  checkSet(all256, allChars, [0x22'u8, 0x5C'u8])
  checkSet(all256, allChars, [0x20'u8, 0x09'u8, 0x0A'u8])
  checkSet(all256, allChars, [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8])
  checkSet(all256, allChars, [0x00'u8, 0x00'u8, 0x7F'u8, 0x80'u8, 0xFF'u8])
  checkSet(
    all256, allChars, [byte('{'), byte('}'), byte('['), byte(']'), byte(','), byte(':')]
  )
  checkSet(all256, allChars, [1'u8, 2, 3, 4, 5, 6, 7])
  checkSet(all256, allChars, [0x00'u8, 0x12, 0x34, 0x14, 0x32, 0x7F, 0x80, 0xFF])

  # Test inRange: lo == hi, digits 0..9, 0x00..0xFF, high bytes 0x80..0xFF
  const ranges = [
    (0x30'u8, 0x39'u8),
    (0x00'u8, 0x00'u8),
    (0xFF'u8, 0xFF'u8),
    (0x00'u8, 0xFF'u8),
    (0x80'u8, 0xFE'u8),
  ]
  for r in ranges:
    let lo = r[0]
    let hi = r[1]
    var gotByte = default(array[256, bool])
    var gotChar = default(array[256, bool])
    for off, p in all256.activePacks(Pack[19, byte]):
      for j in p.inRange(lo, hi).trueLanes:
        gotByte[off + j] = true
    for off, p in allChars.activePacks(Pack[19, byte]):
      for j in p.inRange(lo, hi).trueLanes:
        gotChar[off + j] = true
    for i in 0 ..< 256:
      let want = byte(i) >= lo and byte(i) <= hi
      must(gotByte[i] == want and gotChar[i] == want, "inRange mismatch")

# --- JSON-style structural extraction vs byte-by-byte FSM oracle (§7.4, §10.4) ---

proc fsmOracle(s: string): tuple[positions: seq[int], odd: bool, inside: bool] =
  var positions: seq[int] = @[]
  var inside = false
  var odd = false
  for i in 0 ..< s.len:
    let b = byte(ord(s[i]))
    let escaped = odd and b != 0x5C'u8
    odd =
      if b == 0x5C'u8:
        not odd
      else:
        false
    if b == 0x22'u8 and not escaped:
      inside = not inside
    elif not inside and (
      b == byte('{') or b == byte('}') or b == byte('[') or b == byte(']') or
      b == byte(',') or b == byte(':')
    ):
      positions.add(i)
  (positions: positions, odd: odd, inside: inside)

proc maskExtractChunk[N: static[int]](
    chunk: openArray[char], base: int, odd, inside: var bool, outPos: var seq[int]
) =
  type V = Pack[N, byte]
  let quoteV = V.splat(0x22'u8)
  let slashV = V.splat(0x5C'u8)
  const punctKeys = [byte('{'), byte('}'), byte('['), byte(']'), byte(','), byte(':')]
  for offset, part in chunk.activePacks(V):
    let quote = part.eq(quoteV)
    let slash = part.eq(slashV)
    let punct = part.inSet(punctKeys)
    let (followers, nextOdd) = oddRunFollowers(slash, odd)
    odd = nextOdd
    let quotes = quote and (not followers)
    let (insideAfter, nextInside) = prefixXor(quotes, inside)
    inside = nextInside
    let structural = punct and (not insideAfter)
    for j in structural.trueLanes:
      outPos.add(base + offset + j)

proc maskExtractBytesChunk[N: static[int]](
    chunk: openArray[byte], base: int, odd, inside: var bool, outPos: var seq[int]
) =
  type V = Pack[N, byte]
  let quoteV = V.splat(0x22'u8)
  let slashV = V.splat(0x5C'u8)
  const punctKeys = [byte('{'), byte('}'), byte('['), byte(']'), byte(','), byte(':')]
  for offset, part in chunk.activePacks(V):
    let quote = part.eq(quoteV)
    let slash = part.eq(slashV)
    let punct = part.inSet(punctKeys)
    let (followers, nextOdd) = oddRunFollowers(slash, odd)
    odd = nextOdd
    let quotes = quote and (not followers)
    let (insideAfter, nextInside) = prefixXor(quotes, inside)
    inside = nextInside
    let structural = punct and (not insideAfter)
    for j in structural.trueLanes:
      outPos.add(base + offset + j)

proc checkWidthAllSplits[N: static[int]](
    s: string, want: tuple[positions: seq[int], odd: bool, inside: bool]
) =
  # Full slice char + byte
  var posC: seq[int] = @[]
  var oddC = false
  var insC = false
  maskExtractChunk[N](s, 0, oddC, insC, posC)
  must(
    posC == want.positions and oddC == want.odd and insC == want.inside,
    "full char mismatch",
  )

  var raw = newSeq[byte](s.len)
  for idx in 0 ..< s.len:
    raw[idx] = byte(ord(s[idx]))
  var posB: seq[int] = @[]
  var oddB = false
  var insB = false
  maskExtractBytesChunk[N](raw, 0, oddB, insB, posB)
  must(
    posB == want.positions and oddB == want.odd and insB == want.inside,
    "full byte mismatch",
  )

  # All 3-way splits 0 <= i <= j <= n including empty slices (for lengths <= 24)
  if s.len <= 24:
    for i in 0 .. s.len:
      for j in i .. s.len:
        var pos: seq[int] = @[]
        var odd = false
        var inside = false
        maskExtractChunk[N](s.toOpenArray(0, i - 1), 0, odd, inside, pos)
        maskExtractChunk[N](s.toOpenArray(i, j - 1), i, odd, inside, pos)
        maskExtractChunk[N](s.toOpenArray(j, s.len - 1), j, odd, inside, pos)
        must(
          pos == want.positions and odd == want.odd and inside == want.inside,
          "3-way split mismatch",
        )

proc testJsonComposition() =
  # Spec §7.4 exact vector
  let specInput = "{\"a\":\"x,y\",\"b\":[1,2]}"
  let specOracle = fsmOracle(specInput)
  let expectedSpec = @[0, 4, 10, 14, 15, 17, 19, 20]
  must(
    specOracle.positions == expectedSpec and not specOracle.odd and not specOracle.inside,
    "spec oracle check",
  )

  let inputs = [
    specInput, "[]", "{}", "\"\"", "", "{\"k\":\"a\\\"b,c\",\"v\":1}",
    "{\"k\":\"a\\\\\", \"v\":[1,2]}", "{\"k\":\"a\\\\\\\"b:c\",\"d\":3}",
    "{\"k\":\"a\\\\\\\\\", \"e\":4}", "[\"\\\\\\\\\\\\\",\"\\\\\\\\\\\\\\\",x\",{}]",
    "{\"u\":\"\xC3\xA9,\x00,[]\",\"n\":0}", "\"unterminated\\\\\\",
    "{\"a\":[\"\\\\\", \"\\\"\", \"\\\\\\\"\", \"\\\\\\\\\", \"\\\\\\\\\\\"\"]}",
  ]

  for s in inputs:
    let want = fsmOracle(s)
    checkWidthAllSplits[1](s, want)
    checkWidthAllSplits[3](s, want)
    checkWidthAllSplits[7](s, want)
    checkWidthAllSplits[16](s, want)
    checkWidthAllSplits[32](s, want)
    checkWidthAllSplits[64](s, want)

proc runChild(mode: string, offset: int) =
  let dyn = byte(offset)
  let data = [1'u8, 2, 3, 4]
  case mode
  of "ok":
    for _, part in data.activePacks(Pack[4, byte]):
      echo "OK:", part.inRange(2'u8 + dyn, 3'u8 + dyn).countTrue
  of "inRange-bad":
    for _, part in data.activePacks(Pack[4, byte]):
      discard part.inRange(10'u8 + dyn, 9'u8 + dyn)
    echo "REACHED"
  of "inRange-bad-empty":
    let emptyPart = default(ActivePack[16, byte])
    discard emptyPart.inRange(5'u8 + dyn, 4'u8 + dyn)
    echo "REACHED"
  else:
    failedAssertImpl("unknown mode: " & mode)

proc main() =
  when not defined(riscv64):
    if runChildIfRequested(runChild):
      return
  testExhaustiveUpTo16()
  testWide32And64()
  testCompositionLaw()
  testInSetAndInRange()
  testJsonComposition()
  when not defined(riscv64):
    checkChildFailures(
      [
        ("inRange-bad", "Simdfony: invalid-range"),
        ("inRange-bad-empty", "Simdfony: invalid-range"),
      ],
      "OK:2",
    )
  echo "byte_masks ok (T3b exhaustive 1..16, 32/64 edge+PRNG, composition law, JSON FSM splits)"

main()
