## T3b benchmark for byte classification and mask carry operations (§7.4, §10.3, §10.4).
## Measures GB/s and ns/block for individual predicates (`inSet`, `inRange`, `prefixXor`,
## `oddRunFollowers`) and full JSON-style structural extraction across empty/sparse/dense
## patterns, long strings, offsets 0/1/7, and varying chunk sizes.
## Verifies all output positions and final carry state outside the timer against a
## byte-by-byte FSM oracle.
##
## Usage:
##   v2_byte_masks [--smoke]
import std/[assertions, cmdline, monotimes, syncio]
import simdfony/[packs, blocks]

const Seed = 0x20261225_9E3779B9'u64

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc sortInts(xs: var openArray[int64]) =
  for i in 1 ..< xs.len:
    let key = xs[i]
    var j = i - 1
    while j >= 0 and xs[j] > key:
      xs[j + 1] = xs[j]
      dec j
    xs[j + 1] = key

proc summarize(samples: var seq[int64]): tuple[med, iqr: float64] =
  sortInts(samples)
  let n = samples.len
  let med =
    if (n and 1) == 1:
      float64(samples[n div 2])
    else:
      0.5 * float64(samples[n div 2 - 1] + samples[n div 2])
  let q1 = float64(samples[n div 4])
  let q3 = float64(samples[(3 * n) div 4])
  (med: med, iqr: q3 - q1)

proc nextRng(state: var uint64): uint64 {.inline.} =
  state = state * 6364136223846793005'u64 + 1442695040888963407'u64
  state

# --- Deterministic corpus generators ---

type PatternKind = enum
  patEmpty ## Mostly ASCII letters: near-empty masks
  patSparseJson ## Typical JSON objects/arrays with quoted strings & numbers
  patDenseEsc ## Heavy backslashes, quotes, and punctuation
  patLongString ## One long quoted string with occasional escapes & commas

proc buildCorpus(kind: PatternKind, totalLen: int, seed: uint64): string =
  result = newString(totalLen)
  var rng = seed
  case kind
  of patEmpty:
    for i in 0 ..< totalLen:
      result[i] = char(ord('a') + int((nextRng(rng) shr 56) mod 26'u64))
  of patSparseJson:
    let tmpl =
      "{\"id\":12345,\"name\":\"alpha,beta\",\"ok\":true,\"arr\":[1,2,3],\"esc\":\"x\\\"y\\\\z\"},"
    for i in 0 ..< totalLen:
      result[i] = tmpl[i mod tmpl.len]
  of patDenseEsc:
    let alpha = ['"', '\\', '{', '}', '[', ']', ',', ':', 'a', ' ', '0', '\n']
    for i in 0 ..< totalLen:
      result[i] = alpha[int((nextRng(rng) shr 56) mod uint64(alpha.len))]
  of patLongString:
    if totalLen > 0:
      result[0] = '"'
    for i in 1 ..< totalLen:
      let r = int((nextRng(rng) shr 56) mod 64'u64)
      if r == 0:
        result[i] = ','
      elif r == 1:
        result[i] = '\\'
      elif r == 2 and i > 1 and result[i - 1] == '\\':
        result[i] = '"'
      else:
        result[i] = char(ord('a') + (r mod 26))
    if totalLen > 1:
      result[totalLen - 1] = '"'

# --- Byte-by-byte FSM oracle (§10.4) ---

proc fsmOracle(
    xs: openArray[char]
): tuple[positions: seq[int], odd: bool, inside: bool] =
  var positions: seq[int] = @[]
  var odd = false
  var inside = false
  for i in 0 ..< xs.len:
    let b = byte(ord(xs[i]))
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

# --- Individual predicate benchmarks ---

proc runInSet[N: static[int]](xs: openArray[char]): int {.noinline.} =
  const keys = [byte('{'), byte('}'), byte('['), byte(']'), byte(','), byte(':')]
  result = 0
  for _, part in xs.activePacks(Pack[N, byte]):
    result += part.inSet(keys).countTrue

proc runInRange[N: static[int]](xs: openArray[char]): int {.noinline.} =
  result = 0
  for _, part in xs.activePacks(Pack[N, byte]):
    result += part.inRange(0x30'u8, 0x39'u8).countTrue

proc runPrefixXor[N: static[int]](
    xs: openArray[char]
): tuple[count: int, carry: bool] {.noinline.} =
  let q = Pack[N, byte].splat(0x22'u8)
  var carry = false
  var total = 0
  for _, part in xs.activePacks(Pack[N, byte]):
    let (bits, nextCarry) = prefixXor(part.eq(q), carry)
    carry = nextCarry
    total += bits.countTrue
  (count: total, carry: carry)

proc runOddRun[N: static[int]](
    xs: openArray[char]
): tuple[count: int, carry: bool] {.noinline.} =
  let s = Pack[N, byte].splat(0x5C'u8)
  var carry = false
  var total = 0
  for _, part in xs.activePacks(Pack[N, byte]):
    let (bits, nextCarry) = oddRunFollowers(part.eq(s), carry)
    carry = nextCarry
    total += bits.countTrue
  (count: total, carry: carry)

# --- Full JSON-style structural extraction (§7.4) ---

proc extractChunk[N: static[int]](
    chunk: openArray[char],
    base: int,
    odd, inside: var bool,
    outPos: var openArray[int],
    outLen: var int,
) {.noinline.} =
  type V = Pack[N, byte]
  const punctKeys = [byte('{'), byte('}'), byte('['), byte(']'), byte(','), byte(':')]
  let quoteV = V.splat(0x22'u8)
  let slashV = V.splat(0x5C'u8)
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
      outPos[outLen] = base + offset + j
      inc outLen

proc extractStreamed[N: static[int]](
    xs: openArray[char], chunkSize: int, outPos: var openArray[int]
): tuple[count: int, odd: bool, inside: bool] {.noinline.} =
  var odd = false
  var inside = false
  var outLen = 0
  var pos = 0
  while pos < xs.len:
    let stop = min(pos + chunkSize, xs.len)
    extractChunk[N](xs.toOpenArray(pos, stop - 1), pos, odd, inside, outPos, outLen)
    pos = stop
  (count: outLen, odd: odd, inside: inside)

# --- Scalar oracles for individual predicates ---

proc oracleInSet(xs: openArray[char]): int =
  result = 0
  for i in 0 ..< xs.len:
    let c = xs[i]
    if c == '{' or c == '}' or c == '[' or c == ']' or c == ',' or c == ':':
      inc result

proc oracleInRange(xs: openArray[char]): int =
  result = 0
  for i in 0 ..< xs.len:
    let b = byte(ord(xs[i]))
    if b >= 0x30'u8 and b <= 0x39'u8:
      inc result

proc oraclePrefixXorStream(xs: openArray[char]): tuple[count: int, carry: bool] =
  var p = false
  var total = 0
  for i in 0 ..< xs.len:
    if xs[i] == '"':
      p = not p
    if p:
      inc total
  (count: total, carry: p)

proc oracleOddRunStream(xs: openArray[char]): tuple[count: int, carry: bool] =
  var odd = false
  var total = 0
  for i in 0 ..< xs.len:
    let isSlash = xs[i] == '\\'
    if odd and not isSlash:
      inc total
    odd =
      if isSlash:
        not odd
      else:
        false
  (count: total, carry: odd)

proc reportRow(
    name: string, bytesProcessed, blockWidth, rounds: int, samples: var seq[int64]
) =
  let (medTotal, iqrTotal) = summarize(samples)
  let nsPerPass = medTotal / float64(rounds)
  let iqrPerPass = iqrTotal / float64(rounds)
  let blocks = max(1, (bytesProcessed + blockWidth - 1) div blockWidth)
  let nsPerBlock = nsPerPass / float64(blocks)
  let gbps =
    if nsPerPass > 0.0:
      float64(bytesProcessed) / nsPerPass
    else:
      0.0
  echo name,
    ",", bytesProcessed, ",", blockWidth, ",", nsPerPass, ",", iqrPerPass, ",",
    nsPerBlock, ",", gbps

proc benchPredicates[N: static[int]](xs: openArray[char], trials, rounds: int) =
  let wantSet = oracleInSet(xs)
  let wantRng = oracleInRange(xs)
  let wantPx = oraclePrefixXorStream(xs)
  let wantOd = oracleOddRunStream(xs)

  # inSet
  var s = newSeq[int64](trials)
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    var acc = 0
    for r in 0 ..< rounds:
      acc = runInSet[N](xs)
    let dt = ticks(getMonoTime()) - t0
    must(acc == wantSet, "inSet verification failed")
    if t > 0:
      s[t - 1] = dt
  reportRow("inSet_W" & $N, xs.len, N, rounds, s)

  # inRange
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    var acc = 0
    for r in 0 ..< rounds:
      acc = runInRange[N](xs)
    let dt = ticks(getMonoTime()) - t0
    must(acc == wantRng, "inRange verification failed")
    if t > 0:
      s[t - 1] = dt
  reportRow("inRange_W" & $N, xs.len, N, rounds, s)

  # prefixXor
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    var res = (count: 0, carry: false)
    for r in 0 ..< rounds:
      res = runPrefixXor[N](xs)
    let dt = ticks(getMonoTime()) - t0
    must(
      res.count == wantPx.count and res.carry == wantPx.carry,
      "prefixXor verification failed",
    )
    if t > 0:
      s[t - 1] = dt
  reportRow("prefixXor_W" & $N, xs.len, N, rounds, s)

  # oddRunFollowers
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    var res = (count: 0, carry: false)
    for r in 0 ..< rounds:
      res = runOddRun[N](xs)
    let dt = ticks(getMonoTime()) - t0
    must(
      res.count == wantOd.count and res.carry == wantOd.carry,
      "oddRunFollowers verification failed",
    )
    if t > 0:
      s[t - 1] = dt
  reportRow("oddRun_W" & $N, xs.len, N, rounds, s)

proc benchExtract[N: static[int]](
    label: string, xs: openArray[char], chunkSize, trials, rounds: int
) =
  let oracle = fsmOracle(xs)
  var outPos = newSeq[int](xs.len)
  var s = newSeq[int64](trials)
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    var res = (count: 0, odd: false, inside: false)
    for r in 0 ..< rounds:
      res = extractStreamed[N](xs, chunkSize, outPos)
    let dt = ticks(getMonoTime()) - t0
    # Verify EVERY structural position and final carry state outside the timer!
    must(
      res.count == oracle.positions.len and res.odd == oracle.odd and
        res.inside == oracle.inside,
      label & ": count/state mismatch",
    )
    for i in 0 ..< res.count:
      must(outPos[i] == oracle.positions[i], label & ": position mismatch at " & $i)
    if t > 0:
      s[t - 1] = dt
  reportRow(label, xs.len, N, rounds, s)

proc main() =
  var smoke = false
  for i in 1 .. paramCount():
    if paramStr(i) == "--smoke":
      smoke = true
  let trials = if smoke: 3 else: 9
  let rounds = if smoke: 4 else: 32
  let bufLen = if smoke: 2048 else: 16384

  echo "bench,bytes,width,ns_per_pass,iqr_ns,ns_per_block,gb_per_s"
  let sparse = buildCorpus(patSparseJson, bufLen + 8, Seed)
  benchPredicates[16](sparse.toOpenArray(0, bufLen - 1), trials, rounds)
  benchPredicates[32](sparse.toOpenArray(0, bufLen - 1), trials, rounds)
  benchPredicates[64](sparse.toOpenArray(0, bufLen - 1), trials, rounds)

  let patterns = [
    ("empty", patEmpty),
    ("sparse_json", patSparseJson),
    ("dense_esc", patDenseEsc),
    ("long_string", patLongString),
  ]
  for p in patterns:
    let corpus = buildCorpus(p[1], bufLen + 16, Seed xor uint64(ord(p[1]) + 1))
    for off in [0, 1, 7]:
      let view = corpus.toOpenArray(off, off + bufLen - 1)
      benchExtract[16](
        "json_" & p[0] & "_off" & $off & "_W16", view, bufLen, trials, rounds
      )
      benchExtract[64](
        "json_" & p[0] & "_off" & $off & "_W64", view, bufLen, trials, rounds
      )

  # Varying chunk sizes on sparse JSON (offset 1)
  let chunkSizes =
    if smoke:
      @[64, 512, bufLen]
    else:
      @[64, 1024, 4096, bufLen]
  for cs in chunkSizes:
    benchExtract[64](
      "json_chunks_" & $cs & "_W64", sparse.toOpenArray(1, bufLen), cs, trials, rounds
    )

  echo "v2_byte_masks bench ok (smoke=", smoke, " seed=", Seed, ")"

main()
