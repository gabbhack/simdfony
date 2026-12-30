## Exhaustive T3a + T4b-byte test suite (§4.1, §4.3, §5.1, §7.1–7.3, §10.1, §10.4).
##
## Run without args: runs all correctness, edge-case, multi-Execution, trace-plan,
## and child-process `-d:noAssertions` failure-contract tests.
import std/[assertions, syncio]
when not defined(riscv64):
  import support/child_checks
import simdfony/[execution, bytes]
import simdfony/private/[facts, plan]
when hasMultiX86:
  import simdfony/private/trusted/bytescan
when flagTracePlan:
  import simdfony/private/[bytes_impl, scan_impl]

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

# --- Completely independent scalar oracle functions (never call library impls) ---

func oracleScanUntil(x: openArray[byte], first: int, a, b, below: byte): ByteRun =
  var i = first
  var nonAscii = false
  while i < x.len:
    let u = x[i]
    if u == a or u == b or u < below:
      return (stop: i, nonAscii: nonAscii)
    if u >= 128'u8:
      nonAscii = true
    inc i
  (stop: x.len, nonAscii: nonAscii)

func oracleFindAny[K: static[int]](
    x: openArray[byte], first: int, keys: array[K, byte]
): int =
  for i in first ..< x.len:
    for j in 0 ..< K:
      if x[i] == keys[j]:
        return i
  -1

func oracleSkipIn[K: static[int]](
    x: openArray[byte], first: int, keys: array[K, byte]
): int =
  for i in first ..< x.len:
    var ok = false
    for j in 0 ..< K:
      if x[i] == keys[j]:
        ok = true
        break
    if not ok:
      return i
  x.len

func oracleSkipRange(x: openArray[byte], first: int, lo, hi: byte): int =
  for i in first ..< x.len:
    if x[i] < lo or x[i] > hi:
      return i
  x.len

func oracleFindByte(x: openArray[byte], first: int, k: byte): int =
  for i in first ..< x.len:
    if x[i] == k:
      return i
  -1

func oracleCountByte(x: openArray[byte], first: int, k: byte): int =
  result = 0
  for i in first ..< x.len:
    if x[i] == k:
      inc result

func oracleIsAscii(x: openArray[byte], first: int): bool =
  for i in first ..< x.len:
    if x[i] >= 128'u8:
      return false
  true

proc bytesToString(x: openArray[byte]): string =
  result = newString(x.len)
  for i in 0 ..< x.len:
    result[i] = chr(int(x[i]))

const allExecs = [autoSelect, reference, max128, max256, max512]

proc testDocExamplesAndTypes() =
  # §4.1 example (must compile without extra type annotations)
  let input = "  123,abc\"tail"
  must(skipWhileIn(input, 0, [0x20'u8, 0x09, 0x0A, 0x0D]) == 2, "doc skipWhileIn")
  must(skipWhileInRange(input, 2, 0x30'u8, 0x39'u8) == 5, "doc skipWhileInRange")
  must(findAnyByte(input, 5, [0x2C'u8, 0x5D]) == 5, "doc findAnyByte")
  let run = scanUntil2OrBelow(input, 6, 0x22'u8, 0x5C'u8, 0x20'u8)
  must(run.stop == 9 and not run.nonAscii, "doc scanUntil2OrBelow")

  let line = [65'u8, 66, 13, 10]
  must(findByte(line, 0, 13'u8) == 2, "doc findByte")
  must(findByteWith(max128, line, 0, 13'u8) == 2, "doc findByteWith")

  # Verify keepBytes / removeByte re-exports and wrappers work
  var data = [1'u8, 255, 0, 128]
  let n = keepBytes[byteGe](data, 128'u8)
  must(n == 2 and data[0] == 255'u8 and data[1] == 128'u8, "doc keepBytes")
  var data2 = [1'u8, 0, 2, 0, 3]
  let n2 = removeByte(data2, 0'u8)
  must(
    n2 == 3 and data2[0] == 1'u8 and data2[1] == 2'u8 and data2[2] == 3'u8,
    "doc removeByte",
  )
  var data3 = [1'u8, 0, 2, 0, 3]
  must(removeByteWith(reference, data3, 0'u8) == 3, "doc removeByteWith")
  var data4 = [1'u8, 255, 0, 128]
  must(
    keepBytesWith[byteEq](max128, data4, 0'u8) == 1 and data4[0] == 0'u8,
    "doc keepBytesWith",
  )

  # Empty typed inputs: "", array[0, char], array[0, byte], empty slices
  let emptyChars = default(array[0, char])
  let emptyBytes = default(array[0, byte])
  let nonEmptyChars = ['a', 'b']
  let nonEmptyBytes = [0x61'u8, 0x62'u8]

  for exec in allExecs:
    must(
      scanUntil2OrBelow("", 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (0, false),
      "empty str scanUntil",
    )
    must(
      scanUntil2OrBelowWith(exec, "", 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (0, false),
      "empty str scanUntilWith",
    )
    must(
      scanUntil2OrBelow(emptyChars, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (0, false),
      "empty chars scanUntil",
    )
    must(
      scanUntil2OrBelowWith(exec, emptyChars, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (
        0, false
      ),
      "empty chars scanUntilWith",
    )
    must(
      scanUntil2OrBelow(emptyBytes, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (0, false),
      "empty bytes scanUntil",
    )
    must(
      scanUntil2OrBelowWith(exec, emptyBytes, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (
        0, false
      ),
      "empty bytes scanUntilWith",
    )

    must(findAnyByte("", 0, [0x22'u8]) == -1, "empty str findAny")
    must(
      findAnyByteWith(exec, "", 0, [0x22'u8, 0x5C'u8]) == -1, "empty str findAnyWith"
    )
    must(findAnyByte(emptyChars, 0, [0x22'u8]) == -1, "empty chars findAny")
    must(
      findAnyByteWith(exec, emptyBytes, 0, [0x22'u8]) == -1, "empty bytes findAnyWith"
    )

    must(skipWhileIn("", 0, [0x20'u8]) == 0, "empty str skipIn")
    must(skipWhileInWith(exec, emptyChars, 0, [0x20'u8]) == 0, "empty chars skipInWith")
    must(skipWhileInWith(exec, emptyBytes, 0, [0x20'u8]) == 0, "empty bytes skipInWith")

    must(skipWhileInRange("", 0, 0x30'u8, 0x39'u8) == 0, "empty str skipRange")
    must(
      skipWhileInRangeWith(exec, emptyChars, 0, 0x30'u8, 0x39'u8) == 0,
      "empty chars skipRangeWith",
    )
    must(
      skipWhileInRangeWith(exec, emptyBytes, 0, 0x30'u8, 0x39'u8) == 0,
      "empty bytes skipRangeWith",
    )

    must(findByte("", 0, 0x61'u8) == -1, "empty str findByte")
    must(findByteWith(exec, emptyChars, 0, 0x61'u8) == -1, "empty chars findByteWith")
    must(findByteWith(exec, emptyBytes, 0, 0x61'u8) == -1, "empty bytes findByteWith")

    must(countByte("", 0, 0x61'u8) == 0, "empty str countByte")
    must(countByteWith(exec, emptyChars, 0, 0x61'u8) == 0, "empty chars countByteWith")
    must(countByteWith(exec, emptyBytes, 0, 0x61'u8) == 0, "empty bytes countByteWith")

    must(isAscii("", 0), "empty str isAscii")
    must(isAsciiWith(exec, emptyChars, 0), "empty chars isAsciiWith")
    must(isAsciiWith(exec, emptyBytes, 0), "empty bytes isAsciiWith")

    # Non-empty arrays with first == len
    must(
      findByteWith(exec, nonEmptyChars, 2, 0x61'u8) == -1, "first==len char findByte"
    )
    must(
      findByteWith(exec, nonEmptyBytes, 2, 0x61'u8) == -1, "first==len byte findByte"
    )
    must(
      countByteWith(exec, nonEmptyChars, 2, 0x61'u8) == 0, "first==len char countByte"
    )
    must(isAsciiWith(exec, nonEmptyBytes, 2), "first==len byte isAscii")
    must(skipWhileInWith(exec, nonEmptyBytes, 2, [0x61'u8]) == 2, "first==len skipIn")
    must(
      skipWhileInRangeWith(exec, nonEmptyBytes, 2, 0'u8, 255'u8) == 2,
      "first==len skipRange",
    )
    must(
      scanUntil2OrBelowWith(exec, nonEmptyBytes, 2, 0x22'u8, 0x5C'u8, 0x20'u8) ==
        (2, false),
      "first==len scanUntil",
    )

  # §7.2 normative table for scanUntil2OrBelow (a=0x22, b=0x5C, below=0x20)
  let t1 = [0x80'u8, 0x61, 0x22, 0xFF]
  let t2 = [0x61'u8, 0xC3, 0xA9, 0x5C, 0x22]
  let t3 = [0x00'u8, 0x80, 0x22]
  let t4 = [0x20'u8, 0x7F, 0x80]
  let t5 = [0x22'u8]
  for exec in allExecs:
    must(
      scanUntil2OrBelowWith(exec, t1, 1, 0x22'u8, 0x5C'u8, 0x20'u8) == (2, false),
      "table row 1",
    )
    must(
      scanUntil2OrBelowWith(exec, t2, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (3, true),
      "table row 2",
    )
    must(
      scanUntil2OrBelowWith(exec, t3, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (0, false),
      "table row 3",
    )
    must(
      scanUntil2OrBelowWith(exec, t4, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == (3, true),
      "table row 4",
    )
    must(
      scanUntil2OrBelowWith(exec, t5, 1, 0x22'u8, 0x5C'u8, 0x20'u8) == (1, false),
      "table row 5",
    )

proc testScanUntilExhaustive() =
  when hasMultiX86:
    # A full scan would hide a prefix that also scanned the suffix.
    let text = "\xFF0123456789abcdef\x80\""
    must(
      x86ScanUntil16(text, 1, 17, 0x22'u8, 0x5C'u8, 0x20'u8, false) == (17, false),
      "SSE2 must ignore high bytes on both sides of the prefix",
    )

  # All lengths 0..135 with stop at every position, high byte before first, in prefix,
  # before stop, AT stop (must be excluded!), and after stop (must be excluded!).
  var buf = default(array[140, byte])
  var cbuf = default(array[140, char])

  const lengths = [
    0, 1, 2, 7, 8, 9, 15, 16, 17, 23, 24, 25, 31, 32, 33, 47, 48, 49, 63, 64, 65, 79,
    80, 81, 127, 128, 129, 135,
  ]
  for n in lengths:
    for first in [0, 1, 3, 7, 8, 15, 16, n div 2, n]:
      if first > n:
        continue
      # Put 0xFF before first to ensure bytes < first never affect result!
      for i in 0 ..< first:
        buf[i] = 0xFF'u8
        cbuf[i] = chr(0xFF)
      # Test stop positions across prefix, SIMD blocks, and tail
      let stopCandidates = [
        first,
        first + 1,
        first + 7,
        first + 8,
        first + 15,
        first + 16,
        first + 17,
        first + 31,
        first + 32,
        first + 47,
        first + 48,
        first + 63,
        first + 64,
        first + 79,
        first + 80,
        n - 1,
        n,
      ]
      for stopPos in stopCandidates:
        if stopPos < first or stopPos > n:
          continue
        let highCandidates = [
          0,
          first,
          first + 1,
          first + 15,
          first + 16,
          stopPos - 1,
          stopPos,
          stopPos + 1,
          n - 1,
        ]
        for highPos in highCandidates:
          for i in first ..< n:
            buf[i] = 0x61'u8
          if highPos >= first and highPos < n:
            buf[highPos] = 0xE2'u8
          if stopPos < n:
            buf[stopPos] = 0x22'u8
          for i in 0 ..< n:
            cbuf[i] = chr(int(buf[i]))
          let bSlice = buf.toOpenArray(0, n - 1)
          let cSlice = cbuf.toOpenArray(0, n - 1)
          let expected = oracleScanUntil(bSlice, first, 0x22'u8, 0x5C'u8, 0x20'u8)
          for exec in allExecs:
            let rb =
              scanUntil2OrBelowWith(exec, bSlice, first, 0x22'u8, 0x5C'u8, 0x20'u8)
            let rc =
              scanUntil2OrBelowWith(exec, cSlice, first, 0x22'u8, 0x5C'u8, 0x20'u8)
            must(
              rb == expected,
              "scanUntil byte mismatch n=" & $n & " first=" & $first & " stop=" &
                $stopPos & " high=" & $highPos,
            )
            must(rc == expected, "scanUntil char mismatch n=" & $n & " first=" & $first)

  # Cross two AVX2 groups, then an overlapping tail. The second stop and high
  # bytes after the first stop must not affect the result.
  var group = default(array[289, byte])
  for n in [144, 145, 146, 272, 273, 274, 289]:
    for pos in 1 ..< n:
      for i in 0 ..< n:
        group[i] = 0x61'u8
      group[0] = 0xff'u8
      group[pos] = [0x22'u8, 0x5c'u8, 0x1f'u8][pos mod 3]
      if pos + 1 < n:
        group[pos + 1] = 0xff'u8
      if pos + 2 < n:
        group[pos + 2] = 0x22'u8
      var x = group.toOpenArray(0, n - 1)
      for exec in allExecs:
        must(
          scanUntil2OrBelowWith(exec, x, 1, 0x22'u8, 0x5c'u8, 0x20'u8) == (pos, false),
          "first stop in grouped scan mismatch",
        )
      if pos > 1:
        x[pos - 1] = 0x80'u8
        must(
          scanUntil2OrBelowWith(max256, x, 1, 0x22'u8, 0x5c'u8, 0x20'u8) == (pos, true),
          "high byte before grouped stop mismatch",
        )

  # High-byte delimiter (>= 128) MUST NOT set nonAscii!
  var hiDelim = newSeq[byte](160)
  for i in 0 ..< hiDelim.len:
    hiDelim[i] = 0x41'u8
  for pos in [
    0, 1, 7, 8, 15, 16, 17, 31, 32, 47, 48, 63, 64, 79, 80, 127, 128, 143, 159
  ]:
    for i in 0 ..< hiDelim.len:
      hiDelim[i] = 0x41'u8
    hiDelim[pos] = 0xC0'u8
    if pos + 1 < hiDelim.len:
      hiDelim[pos + 1] = 0xFF'u8
    let s = bytesToString(hiDelim)
    for exec in allExecs:
      let rb = scanUntil2OrBelowWith(exec, hiDelim, 0, 0xC0'u8, 0xC0'u8, 0'u8)
      let rc = scanUntil2OrBelowWith(exec, s, 0, 0xC0'u8, 0xC0'u8, 0'u8)
      must(
        rb == (stop: pos, nonAscii: false),
        "high-byte delimiter set nonAscii at " & $pos,
      )
      must(
        rc == (stop: pos, nonAscii: false),
        "high-byte delimiter str set nonAscii at " & $pos,
      )

  # All 256 byte values tested in full-block and tail positions for below = 0, 1, 32, 128, 255
  var all256 = newSeq[byte](256)
  for v in 0 .. 255:
    all256[v] = byte(v)
  let s256 = bytesToString(all256)
  for below in [0'u8, 1'u8, 32'u8, 128'u8, 255'u8]:
    for a in [0'u8, 0x22'u8, 0x7F'u8, 0x80'u8, 0xFF'u8]:
      let b = byte((int(a) + 37) and 255)
      for first in [0, 1, 15, 16, 17, 32, 64, 127, 128, 200, 255, 256]:
        let expected = oracleScanUntil(all256, first, a, b, below)
        for exec in allExecs:
          must(
            scanUntil2OrBelowWith(exec, all256, first, a, b, below) == expected,
            "all256 scanUntil byte",
          )
          must(
            scanUntil2OrBelowWith(exec, s256, first, a, b, below) == expected,
            "all256 scanUntil str",
          )

  # Every single byte value v=0..255 placed individually at positions 0, 7, 15, 16, 31, 48, 79, 80, 145
  var single = newSeq[byte](160)
  for pos in [0, 7, 15, 16, 31, 48, 79, 80, 145]:
    for v in 0 .. 255:
      for i in 0 ..< single.len:
        single[i] = 0x61'u8
      single[pos] = byte(v)
      let expected = oracleScanUntil(single, 0, 0x22'u8, 0x5C'u8, 0x20'u8)
      for exec in allExecs:
        must(
          scanUntil2OrBelowWith(exec, single, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == expected,
          "single byte pos=" & $pos & " v=" & $v,
        )

proc testFindAnyAndSkipIn() =
  # K = 1..8 across all Execution modes, byte & char, duplicates, permutations, all 256 codes
  var buf = newSeq[byte](260)
  for i in 0 ..< buf.len:
    buf[i] = byte((i * 13 + 7) and 255)
  let s = bytesToString(buf)

  let k1 = [0x2C'u8]
  let k2 = [0x2C'u8, 0x5D]
  let k3 = [0x20'u8, 0x09, 0x0A]
  let k4 = [0x20'u8, 0x09, 0x0A, 0x0D]
  let k5 = [0x7B'u8, 0x7D, 0x5B, 0x5D, 0x3A]
  let k6 = [0x7B'u8, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C]
  let k7 = [0x00'u8, 0x7F, 0x80, 0xFF, 0x22, 0x5C, 0x2C]
  let k8 = [0x00'u8, 0x01, 0x7E, 0x7F, 0x80, 0x81, 0xFE, 0xFF]
  let k4dup = [0x20'u8, 0x20, 0x09, 0x09]
  let k4perm = [0x0D'u8, 0x0A, 0x09, 0x20]

  template checkSet(keys: untyped, data: openArray[byte], str: string) =
    for first in [
      0, 1, 7, 8, 15, 16, 17, 31, 32, 48, 63, 64, 80, 128, 192, data.len - 1, data.len
    ]:
      if first > data.len:
        continue
      let expFind = oracleFindAny(data, first, keys)
      let expSkip = oracleSkipIn(data, first, keys)
      for exec in allExecs:
        must(
          findAnyByteWith(exec, data, first, keys) == expFind, "findAny byte mismatch"
        )
        must(findAnyByteWith(exec, str, first, keys) == expFind, "findAny str mismatch")
        must(
          skipWhileInWith(exec, data, first, keys) == expSkip, "skipIn byte mismatch"
        )
        must(skipWhileInWith(exec, str, first, keys) == expSkip, "skipIn str mismatch")

  checkSet(k1, buf, s)
  checkSet(k2, buf, s)
  checkSet(k3, buf, s)
  checkSet(k4, buf, s)
  checkSet(k5, buf, s)
  checkSet(k6, buf, s)
  checkSet(k7, buf, s)
  checkSet(k8, buf, s)
  checkSet(k4dup, buf, s)
  checkSet(k4perm, buf, s)

  # Verify K=1 findAnyByte agrees with findByte everywhere
  for first in 0 .. 260:
    let fb = findByte(buf, first, 0x2C'u8)
    let fa = findAnyByte(buf, first, [0x2C'u8])
    must(fb == fa, "findAnyByte(K=1) != findByte at first=" & $first)

  # All-member and stop-at-every-position tests for skipWhileIn (incl. 0x00, 0x0B, 0x0C traps!)
  var ws = newSeq[byte](180)
  for stopAt in [
    0, 1, 7, 8, 15, 16, 17, 31, 32, 33, 47, 48, 63, 64, 65, 79, 80, 128, 144, 179, 180
  ]:
    for i in 0 ..< ws.len:
      ws[i] = k4[i mod 4]
    if stopAt < ws.len:
      ws[stopAt] = 0x0B'u8 # VT is NOT JSON whitespace!
    let wsStr = bytesToString(ws)
    for exec in allExecs:
      must(
        skipWhileInWith(exec, ws, 0, k4) == stopAt, "skipIn ws byte stopAt=" & $stopAt
      )
      must(
        skipWhileInWith(exec, wsStr, 0, k4) == stopAt, "skipIn ws str stopAt=" & $stopAt
      )
      # Also test K=1 skipWhileIn (looks for first NON-match!)
      var ones = newSeq[byte](180)
      for i in 0 ..< ones.len:
        ones[i] = 0x20'u8
      if stopAt < ones.len:
        ones[stopAt] = 0x21'u8
      must(
        skipWhileInWith(exec, ones, 0, [0x20'u8]) == stopAt,
        "skipIn K=1 stopAt=" & $stopAt,
      )
      # Also test K=8 skipWhileIn and findAnyByte with no match
      var noMatch = newSeq[byte](180)
      for i in 0 ..< noMatch.len:
        noMatch[i] = 0x41'u8
      if stopAt < noMatch.len:
        noMatch[stopAt] = k8[stopAt mod 8]
      let expIdx = if stopAt < noMatch.len: stopAt else: -1
      must(
        findAnyByteWith(exec, noMatch, 0, k8) == expIdx, "findAny K=8 stopAt=" & $stopAt
      )
      var allIn8 = newSeq[byte](180)
      for i in 0 ..< allIn8.len:
        allIn8[i] = k8[i mod 8]
      if stopAt < allIn8.len:
        allIn8[stopAt] = 0x41'u8
      must(
        skipWhileInWith(exec, allIn8, 0, k8) == stopAt, "skipIn K=8 stopAt=" & $stopAt
      )

proc testSkipWhileInRange() =
  var buf = newSeq[byte](190)
  let ranges = [
    (0x30'u8, 0x39'u8), # ASCII digits
    (0x00'u8, 0x00'u8), # lo == hi == 0
    (0x7F'u8, 0x7F'u8), # lo == hi == 127
    (0x80'u8, 0x80'u8), # lo == hi == 128
    (0xFF'u8, 0xFF'u8), # lo == hi == 255
    (0x00'u8, 0xFF'u8), # full range 00..FF
    (0x7F'u8, 0x80'u8), # crosses signed char boundary!
    (0x01'u8, 0xFE'u8), # excludes 0x00 and 0xFF
  ]
  for pair in ranges:
    let lo = pair[0]
    let hi = pair[1]
    for stopAt in [
      0, 1, 7, 8, 15, 16, 17, 31, 32, 33, 47, 48, 63, 64, 65, 79, 80, 128, 189, 190
    ]:
      for i in 0 ..< buf.len:
        let span = int(hi) - int(lo) + 1
        buf[i] = byte(int(lo) + (i mod span))
      if stopAt < buf.len and not (lo == 0'u8 and hi == 255'u8):
        buf[stopAt] =
          if lo > 0'u8:
            byte(int(lo) - 1)
          else:
            byte(int(hi) + 1)
      let s = bytesToString(buf)
      let expected = oracleSkipRange(buf, 0, lo, hi)
      for exec in allExecs:
        must(
          skipWhileInRangeWith(exec, buf, 0, lo, hi) == expected,
          "skipRange byte lo=" & $lo & " hi=" & $hi & " stop=" & $stopAt,
        )
        must(
          skipWhileInRangeWith(exec, s, 0, lo, hi) == expected,
          "skipRange str lo=" & $lo & " hi=" & $hi & " stop=" & $stopAt,
        )

  # Boundary check on digits with 0x2F and 0x3A
  let digits = [0x30'u8, 0x39, 0x2F, 0x30, 0x39, 0x3A]
  for exec in allExecs:
    must(
      skipWhileInRangeWith(exec, digits, 0, 0x30'u8, 0x39'u8) == 2, "0x2F stops digits"
    )
    must(
      skipWhileInRangeWith(exec, digits, 3, 0x30'u8, 0x39'u8) == 5, "0x3A stops digits"
    )

proc testFindCountAscii() =
  # Lengths 0..257 + 521 + 1025 + offset slices 0..63
  var big = newSeq[byte](1100)
  for i in 0 ..< big.len:
    big[i] = byte(i mod 128) # pure ASCII with NULs
  let bigStr = bytesToString(big)

  for n in [
    0, 1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 255, 256, 257,
    521, 1025,
  ]:
    let bView = big.toOpenArray(0, n - 1)
    let cView = bigStr.toOpenArray(0, n - 1)
    for first in [0, 1, 7, 15, 16, 32, 64, n div 2, n]:
      if first > n:
        continue
      for k in [0'u8, 13'u8, 127'u8, 128'u8, 255'u8]:
        let expFind = oracleFindByte(bView, first, k)
        let expCount = oracleCountByte(bView, first, k)
        for exec in allExecs:
          must(findByteWith(exec, bView, first, k) == expFind, "findByte byte n=" & $n)
          must(findByteWith(exec, cView, first, k) == expFind, "findByte char n=" & $n)
          must(
            countByteWith(exec, bView, first, k) == expCount, "countByte byte n=" & $n
          )
          must(
            countByteWith(exec, cView, first, k) == expCount, "countByte char n=" & $n
          )
      let expAscii = oracleIsAscii(bView, first)
      for exec in allExecs:
        must(isAsciiWith(exec, bView, first) == expAscii, "isAscii byte n=" & $n)
        must(isAsciiWith(exec, cView, first) == expAscii, "isAscii char n=" & $n)

  # Match or non-ASCII strictly BEFORE first must NOT be seen!
  var pre = newSeq[byte](200)
  for i in 0 ..< pre.len:
    pre[i] = 0x41'u8
  pre[0] = 0x80'u8
  pre[15] = 0xFF'u8
  pre[31] = 0x00'u8
  let preStr = bytesToString(pre)
  for exec in allExecs:
    must(not isAsciiWith(exec, pre, 0), "isAscii sees 0x80 at 0")
    must(not isAsciiWith(exec, pre, 15), "isAscii sees 0xFF at 15")
    must(isAsciiWith(exec, pre, 16), "isAscii ignores bytes < 16")
    must(isAsciiWith(exec, preStr, 16), "isAscii str ignores bytes < 16")
    must(
      findByteWith(exec, pre, 32, 0x00'u8) == -1,
      "findByte ignores NUL at 31 when first=32",
    )
    must(
      countByteWith(exec, pre, 16, 0xFF'u8) == 0,
      "countByte ignores 0xFF at 15 when first=16",
    )
    must(findByteWith(exec, pre, 0, 0x00'u8) == 31, "findByte finds NUL at 31")
    must(findByteWith(exec, preStr, 0, 0x00'u8) == 31, "findByte str finds NUL at 31")

  # Offset slices 0..63 for unaligned loads
  var unaligned = newSeq[byte](320)
  for i in 0 ..< unaligned.len:
    unaligned[i] = 0x61'u8
  unaligned[250] = 0x80'u8
  unaligned[260] = 0x22'u8
  let unStr = bytesToString(unaligned)
  for off in 0 .. 63:
    let bSub = unaligned.toOpenArray(off, unaligned.len - 1)
    let cSub = unStr.toOpenArray(off, unStr.len - 1)
    let expFind = 260 - off
    let expUntil = (stop: 260 - off, nonAscii: true)
    for exec in allExecs:
      must(
        findByteWith(exec, bSub, 0, 0x22'u8) == expFind,
        "unaligned findByte byte off=" & $off,
      )
      must(
        findByteWith(exec, cSub, 0, 0x22'u8) == expFind,
        "unaligned findByte char off=" & $off,
      )
      must(not isAsciiWith(exec, bSub, 0), "unaligned isAscii byte off=" & $off)
      must(
        scanUntil2OrBelowWith(exec, bSub, 0, 0x22'u8, 0x5C'u8, 0x20'u8) == expUntil,
        "unaligned scanUntil off=" & $off,
      )

  # Large countByte (> 255 * 32 = 8160 bytes) to exercise 255-block SAD batch flushing!
  var many = newSeq[byte](9000)
  for i in 0 ..< many.len:
    many[i] = 0x5A'u8
  many[0] = 0x00'u8
  many[8999] = 0x00'u8
  for exec in allExecs:
    must(countByteWith(exec, many, 0, 0x5A'u8) == 8998, "countByte 9000 batch flush")
    must(countByteWith(exec, many, 1, 0x5A'u8) == 8998, "countByte 9000 first=1")
    must(countByteWith(exec, many, 2, 0x5A'u8) == 8997, "countByte 9000 first=2")

when flagTracePlan:
  proc testTracePlanProbes() =
    var t = default(PlanTrace)
    var longBuf = newSeq[byte](4096)
    for i in 0 ..< longBuf.len:
      longBuf[i] = 0x61'u8

    # 1. Empty suffix -> 0 probes
    t.reset()
    must(traceFindByte(t, autoSelect, longBuf, 4096, 0x22'u8) == -1, "trace empty find")
    must(
      traceScanUntil2OrBelow(t, autoSelect, longBuf, 4096, 0x22'u8, 0x5C'u8, 0x20'u8) ==
        (4096, false),
      "trace empty until",
    )
    must(
      traceCountByte(t, autoSelect, longBuf, 4096, 0x61'u8) == 0, "trace empty count"
    )
    must(traceIsAscii(t, autoSelect, longBuf, 4096), "trace empty ascii")
    must(t.probeCalls == 0, "empty suffix must do 0 probes")

    # 2. Short buffer (<= 16 bytes) -> 0 probes
    var shortBuf = newSeq[byte](16)
    for i in 0 ..< 16:
      shortBuf[i] = 0x61'u8
    t.reset()
    must(traceFindByte(t, autoSelect, shortBuf, 0, 0x22'u8) == -1, "trace short find")
    must(
      traceScanUntil2OrBelow(t, autoSelect, shortBuf, 0, 0x22'u8, 0x5C'u8, 0x20'u8) ==
        (16, false),
      "trace short until",
    )
    must(
      traceFindAnyByte(t, autoSelect, shortBuf, 0, [0x22'u8, 0x5C'u8]) == -1,
      "trace short findAny",
    )
    must(
      traceSkipWhileIn(t, autoSelect, shortBuf, 0, [0x61'u8]) == 16,
      "trace short skipIn",
    )
    must(
      traceSkipWhileInRange(t, autoSelect, shortBuf, 0, 0x60'u8, 0x70'u8) == 16,
      "trace short skipRange",
    )
    must(t.probeCalls == 0, "short buffer must do 0 probes")

    # 3. Early hit in prefix of a 4096-byte buffer -> 0 probes (§7.3)
    longBuf[2] = 0x22'u8
    t.reset()
    must(traceFindByte(t, autoSelect, longBuf, 0, 0x22'u8) == 2, "trace early find")
    must(
      traceScanUntil2OrBelow(t, autoSelect, longBuf, 0, 0x22'u8, 0x5C'u8, 0x20'u8) ==
        (2, false),
      "trace early until",
    )
    must(
      traceFindAnyByte(t, autoSelect, longBuf, 0, [0x22'u8, 0x5C'u8]) == 2,
      "trace early findAny",
    )
    must(
      traceSkipWhileIn(t, autoSelect, longBuf, 0, [0x61'u8]) == 2, "trace early skipIn"
    )
    must(
      traceSkipWhileInRange(t, autoSelect, longBuf, 0, 0x60'u8, 0x70'u8) == 2,
      "trace early skipRange",
    )
    must(t.probeCalls == 0, "early prefix hit in 4096-byte buffer must do 0 probes")

    # 4. Reference & max128 on long miss -> 0 probes
    longBuf[2] = 0x61'u8
    t.reset()
    must(traceFindByte(t, reference, longBuf, 0, 0x22'u8) == -1, "trace ref find")
    must(traceFindByte(t, max128, longBuf, 0, 0x22'u8) == -1, "trace max128 find")
    must(
      traceScanUntil2OrBelow(t, max128, longBuf, 0, 0x22'u8, 0x5C'u8, 0x20'u8) ==
        (4096, false),
      "trace max128 until",
    )
    must(traceCountByte(t, max128, longBuf, 0, 0x61'u8) == 4096, "trace max128 count")
    must(traceIsAscii(t, max128, longBuf, 0), "trace max128 ascii")
    must(t.probeCalls == 0, "reference and max128 must do 0 probes on x86/arm")

    # 5. Late hit on autoSelect -> at most 1 probe per call (1 on C amd64 non-scalar, 0 on native/scalar)
    t.reset()
    must(
      traceScanUntil2OrBelow(t, autoSelect, longBuf, 0, 0x22'u8, 0x5C'u8, 0x20'u8) ==
        (4096, false),
      "trace late until",
    )
    let expectedProbes =
      if currentBuild.canProbeX86 or currentBuild.canProbeSve: 1 else: 0
    must(
      t.probeCalls == expectedProbes,
      "expected " & $expectedProbes & " probe(s) on long autoSelect, got " &
        $t.probeCalls,
    )

# --- Child-process -d:noAssertions contract tests (§5.1, §10.1) ---

when not defined(riscv64):
  proc runChild(mode: string, dynOffset: int) =
    let buf = [0x61'u8, 0x62, 0x63, 0x64]
    let str = "abcd"
    let empty = ""
    case mode
    of "ok":
      must(findByte(buf, dynOffset, 0x62'u8) == 1, "findByte child result")
      echo "AFTER_CALL"
    of "first-neg-byte":
      discard findByte(buf, -1 - dynOffset, 0x62'u8)
      echo "AFTER_CALL"
    of "first-neg-char":
      discard scanUntil2OrBelow(str, -1 - dynOffset, 0x22'u8, 0x5C'u8, 0x20'u8)
      echo "AFTER_CALL"
    of "first-low-int":
      discard countByte(buf, low(int) + dynOffset, 0x61'u8)
      echo "AFTER_CALL"
    of "first-gt-len-byte":
      discard findAnyByte(buf, 5 + dynOffset, [0x61'u8, 0x62'u8])
      echo "AFTER_CALL"
    of "first-gt-len-char":
      discard skipWhileIn(str, 5 + dynOffset, [0x61'u8])
      echo "AFTER_CALL"
    of "first-high-int":
      discard isAscii(str, high(int) - dynOffset)
      echo "AFTER_CALL"
    of "lo-gt-hi-nonempty":
      discard skipWhileInRange(buf, 0 + dynOffset, byte(0x39 + dynOffset), 0x30'u8)
      echo "AFTER_CALL"
    of "lo-gt-hi-empty-suffix":
      # lo > hi MUST fail even when first == x.len!
      discard skipWhileInRange(buf, 4 + dynOffset, byte(0x80 + dynOffset), 0x7F'u8)
      echo "AFTER_CALL"
    of "lo-gt-hi-empty-str":
      discard
        skipWhileInRangeWith(reference, empty, 0 + dynOffset, byte(1 + dynOffset), 0'u8)
      echo "AFTER_CALL"
    else:
      failedAssertImpl("unknown child mode: " & mode)

proc main() =
  when not defined(riscv64):
    if runChildIfRequested(runChild):
      return
  testDocExamplesAndTypes()
  testScanUntilExhaustive()
  testFindAnyAndSkipIn()
  testSkipWhileInRange()
  testFindCountAscii()
  when flagTracePlan:
    testTracePlanProbes()
  when not defined(riscv64):
    const invalid = "Simdfony: invalid-range"
    checkChildFailures(
      [
        ("first-neg-byte", invalid),
        ("first-neg-char", invalid),
        ("first-low-int", invalid),
        ("first-gt-len-byte", invalid),
        ("first-gt-len-char", invalid),
        ("first-high-int", invalid),
        ("lo-gt-hi-nonempty", invalid),
        ("lo-gt-hi-empty-suffix", invalid),
        ("lo-gt-hi-empty-str", invalid),
      ],
      "AFTER_CALL",
      "AFTER_CALL",
    )
  echo "byte_scans ok"

main()
