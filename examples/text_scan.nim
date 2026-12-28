## Self-contained V2 text-scanning example (§4.1, §7.1–7.4, §10.4).
## Demonstrates BOTH Simdfony V2 text-scanning approaches without external dependencies:
## 1. T3a cursor-style slice scans (`import simdfony`)
## 2. T3b block classification and carry-preserving masks (`import simdfony/packs, simdfony/blocks`)
import std/[assertions, syncio]
import simdfony
import simdfony/[packs, blocks]

proc demoCursorScans() =
  # Exact §4.1 facade example (zero extra type annotations)
  let input = "  123,abc\"tail"
  let start = skipWhileIn(input, 0, [0x20'u8, 0x09, 0x0A, 0x0D]) # 2
  let stop = skipWhileInRange(input, start, 0x30'u8, 0x39'u8) # 5
  let comma = findAnyByte(input, stop, [0x2C'u8, 0x5D]) # 5
  let run = scanUntil2OrBelow(input, 6, 0x22'u8, 0x5C'u8, 0x20'u8)
  assert start == 2
  assert stop == 5
  assert comma == 5
  assert run.stop == 9 and not run.nonAscii

  # Byte array inputs, explicit Execution policy, countByte, isAscii, and in-place keepBytes
  let line = [65'u8, 66, 13, 10]
  let cr = findByte(line, 0, 13'u8)
  let same = findByteWith(max128, line, 0, 13'u8)
  assert cr == 2 and same == 2
  assert countByte(input, 0, 0x20'u8) == 2
  assert isAscii(input, 0)
  assert isAscii(line, 0)

  # UTF-8 string scan reports nonAscii for bytes in [first, stop) without a second pass
  let utf8Sample = "\"caf\xC3\xA9\"!"
  let utf8Run = scanUntil2OrBelow(utf8Sample, 1, 0x22'u8, 0x5C'u8, 0x20'u8)
  assert utf8Run.stop == 6 and utf8Run.nonAscii
  assert not isAscii(utf8Sample, 0)

  var data = [1'u8, 255, 0, 128]
  let kept = keepBytes[byteGe](data, 128'u8)
  assert kept == 2 and data[0] == 255'u8 and data[1] == 128'u8

  echo "T3a cursor scan ok: start=",
    start, " stop=", stop, " comma=", comma, " run=(", run.stop, ", ", run.nonAscii,
    ") kept=", kept

proc extractStructuralPositions[N: static[int]](
    text: string, chunkSize: int
): seq[int] =
  ## T3b §7.4 block classification & carry mask composition across arbitrary chunks.
  result = @[]
  let vQuote = Pack[N, byte].splat(0x22'u8)
  let vSlash = Pack[N, byte].splat(0x5C'u8)
  const punctKeys = [0x7B'u8, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C] # { } [ ] : ,
  const wsKeys = [0x20'u8, 0x09, 0x0A, 0x0D]

  var odd = false
  var inside = false
  var digitCount = 0
  var wsCount = 0

  var base = 0
  while base < text.len:
    let stopAt =
      if base + chunkSize < text.len:
        base + chunkSize
      else:
        text.len
    for offset, part in text.toOpenArray(base, stopAt - 1).activePacks(Pack[N, byte]):
      let quote = part.eq(vQuote)
      let slash = part.eq(vSlash)
      let punct = part.inSet(punctKeys)
      let ws = part.inSet(wsKeys)
      let digits = part.inRange(0x30'u8, 0x39'u8)

      let (followers, nextOdd) = oddRunFollowers(slash, odd)
      odd = nextOdd
      let quotes = quote and (not followers)
      let (insideAfter, nextInside) = prefixXor(quotes, inside)
      inside = nextInside

      let structural = punct and (not insideAfter)
      for j in structural.trueLanes:
        result.add(base + offset + j)

      wsCount += (ws and (not insideAfter)).countTrue
      digitCount += (digits and (not insideAfter)).countTrue
    base = stopAt

  assert not odd and not inside
  assert digitCount >= 0 and wsCount >= 0

proc demoBlockMasks() =
  # Exact §7.4 normative sample: {"a":"x,y","b":[1,2]} -> [0,4,10,14,15,17,19,20]
  let sample = "{\"a\":\"x,y\",\"b\":[1,2]}"
  let expected = @[0, 4, 10, 14, 15, 17, 19, 20]

  let pos16 = extractStructuralPositions[16](sample, sample.len)
  let pos32 = extractStructuralPositions[32](sample, sample.len)
  let posChunked = extractStructuralPositions[16](sample, 5)
  assert pos16 == expected
  assert pos32 == expected
  assert posChunked == expected

  # Escaped quotes and odd/even backslash runs across block boundaries
  let escaped = "{\"s\":\"a\\\"b,c\\\\\",\"k\":1}"
  let escFull = extractStructuralPositions[16](escaped, escaped.len)
  let escChunk = extractStructuralPositions[16](escaped, 7)
  assert escFull == escChunk
  assert escFull == @[0, 4, 15, 19, 21]

  var formatted = "["
  for i in 0 ..< pos16.len:
    if i > 0:
      formatted.add(",")
    formatted.add($pos16[i])
  formatted.add("]")
  echo "T3b block masks ok: structural positions = ", formatted

demoCursorScans()
demoBlockMasks()
