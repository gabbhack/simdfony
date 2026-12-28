## T5 tests for `simdfony/blocks`: ActivePack/ActiveMask holeless prefix invariant,
## `not`, different domains, `(offset, ActivePack)` on byte & char, `fullPacks`,
## `paddedPacks`, renamed block algorithms (`mapBlocks`, `mapBlocksInto`, `keepBlocks`,
## `partitionBlocks`, `findBlocks`, `countBlocks`, `anyBlocks`, `allBlocks`, `foldBlocks`,
## `positionsOf`), hostile `len` overload, suffix observability, and child-process
## `-d:noAssertions` span/capacity validation before any callback or write.
import std/[assertions, options, syncio]
when not defined(riscv64):
  import support/child_checks
import simdfony/[packs, blocks]

# Deliberately hostile client overload: blocks.nim must never resolve to this.
func len(x: openArray[byte]): int =
  2

iterator activePacks(
    xs: openArray[byte], v: typedesc[Pack[4, byte]]
): tuple[offset: int, value: ActivePack[4, byte]] =
  for offset, part in blocks.activePacks(xs, v):
    if part.activeCount == 4:
      yield (offset, part)

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc checkActiveBytes[N: static[int]](xs: openArray[byte], V: typedesc[Pack[N, byte]]) =
  var expectedOffset = 0
  let zero = V.zero
  let one = V.splat(1'u8)
  for offset, part in xs.activePacks(V):
    must(offset == expectedOffset, "activePacks offset mismatch")
    let n = min(N, system.len(xs) - offset)
    must(part.activeCount == n, "activeCount mismatch")
    let z = part.eq(zero)
    let nz = not z
    let both = z or part.eq(one)
    var zeros = 0
    var ones = 0
    var first = -1
    var last = -1
    for i in 0 ..< n:
      if xs[offset + i] == 0'u8:
        inc zeros
        if first < 0:
          first = i
        last = i
      if xs[offset + i] == 1'u8:
        inc ones
    must(
      n > 0 and z.countTrue == zeros and nz.countTrue == n - zeros,
      "not must stay in domain",
    )
    must(z.firstTrue == first and z.lastTrue == last, "firstTrue/lastTrue")
    must(part.ne(zero).countTrue == n - zeros, "ne")
    must(part.lt(one).countTrue == zeros, "lt")
    must(part.le(one).countTrue == zeros + ones, "le")
    must(part.gt(one).countTrue == n - zeros - ones, "gt")
    must(part.ge(zero).all and part.ge(zero).countTrue == n, "ge")
    must(both.countTrue == zeros + ones, "or")
    must((z and nz).none and (z xor nz).all and (z or nz).any, "boolean identities")
    must((not (z or nz)).none and (not (not z)).countTrue == zeros, "double negation")
    var found = 0
    for j in nz.trueLanes:
      must(j < n and xs[offset + j] != 0'u8, "trueLanes")
      inc found
    must(found == n - zeros, "trueLanes count")
    inc expectedOffset, n
  must(expectedOffset == system.len(xs), "covered full slice")

proc testActiveAndDomains() =
  var data = default(array[131, byte])
  for i in 0 ..< data.len:
    data[i] = byte(i mod 3)
  for n in 0 .. data.len:
    let xs = data.toOpenArray(0, n - 1)
    checkActiveBytes(xs, Pack[1, byte])
    checkActiveBytes(xs, Pack[3, byte])
    checkActiveBytes(xs, U8x16)
    checkActiveBytes(xs, U8x64)

  # Empty default ActivePack / ActiveMask semantics (§5.2)
  let emptyMask = default(ActiveMask[16])
  must(emptyMask.none and emptyMask.all and not emptyMask.any, "empty ActiveMask")
  must((not emptyMask).none and (not emptyMask).all, "not empty ActiveMask")
  must(
    emptyMask.activeCount == 0 and emptyMask.countTrue == 0, "empty ActiveMask count"
  )
  must(
    emptyMask.firstTrue == -1 and emptyMask.lastTrue == -1,
    "empty ActiveMask first/last",
  )

  let emptyPack = default(ActivePack[4, float32])
  must(emptyPack.activeCount == 0, "empty ActivePack count")
  must(
    emptyPack.reduceAdd == 0'f32 and emptyPack.reduceAddOrdered == 0'f32,
    "empty sum == 0",
  )
  must(
    emptyPack.reduceMin.isNone and emptyPack.reduceMax.isNone, "empty min/max == none"
  )

  # Different domain intersection: firstN(k1) and firstN(k2) == firstN(min(k1, k2))
  let x = [0'f32, 0'f32, 0'f32, 0'f32, 1'f32, 1'f32]
  var cursor = x.toOpenArray(0, 5)
  var fullMask = default(ActiveMask[4])
  var count = 0
  for offset, part in cursor.activePacks(F32x4):
    let mask = part.eq(F32x4.zero)
    if count == 0:
      must(offset == 0 and mask.all and mask.activeCount == 4, "first block")
      fullMask = mask
      # Rebinding caller cursor must NOT redirect activePacks!
      cursor = x.toOpenArray(4, 5)
    else:
      must(offset == 4 and mask.none and mask.activeCount == 2, "tail block")
      let combined = mask or fullMask
      must(
        combined.activeCount == 2 and combined.countTrue == 2 and combined.all,
        "or domain min",
      )
      must(
        (fullMask xor mask).countTrue == 2 and (fullMask xor mask).activeCount == 2,
        "xor domain min",
      )
      must(
        (not (fullMask and mask)).countTrue == 2 and
          (not (fullMask and mask)).activeCount == 2,
        "not domain min",
      )
    inc count
  must(count == 2, "two blocks yielded")

  # ActivePack arithmetic & lone -0.0 preservation in reduceAddOrdered
  let negZeroArr = [-0.0'f32]
  for _, p in negZeroArr.activePacks(F32x4):
    let bits = U32x4.reinterpret(F32x4.splat(p.reduceAddOrdered))[0]
    must(bits == 0x80000000'u32, "ActivePack reduceAddOrdered preserves lone -0.0")
    must(p.reduceMin.isSome and p.reduceMax.isSome, "ActivePack min/max")

  # char activePacks matches byte activePacks (including NUL and >= 0x80)
  var str = newString(35)
  var bytes = default(array[35, byte])
  for i in 0 ..< 35:
    let b = byte((i * 19) and 255)
    bytes[i] = b
    str[i] = char(b)
  var seenStr = 0
  for off, p in str.activePacks(U8x16):
    let needle = U8x16.splat(bytes[off])
    must(p.eq(needle).firstTrue == 0, "char activePacks byte match")
    inc seenStr, p.activeCount
  must(seenStr == 35, "char activePacks full length")
  let lastByte = foldBlocks(U8x16, str, 0, acc, p):
    acc + p.eq(U8x16.splat(bytes[34])).countTrue
  must(lastByte == 1, "char foldBlocks missed the final high byte")
  var emptyCharCalls = 0
  for _, _ in "".activePacks(U8x16):
    inc emptyCharCalls
  must(emptyCharCalls == 0, "empty string yields 0 blocks")

proc tracked(xs: var openArray[byte], seen: var int): var openArray[byte] =
  inc seen
  xs

proc testBlockAlgorithms() =
  # mapBlocks, mapBlocksInto, keepBlocks, partitionBlocks, find/count/any/all/foldBlocks, positionsOf
  let source = [1'u8, 0, 3, 0, 5, 6, 7]
  let total = foldBlocks(Pack[4, byte], source, 0, acc, p):
    acc + p.activeCount
  must(total == system.len(source), "foldBlocks lost the tail to a client iterator")
  type V = Pack[3, byte]
  for n in 0 .. source.len:
    var data = source
    let xs = source.toOpenArray(0, n - 1)
    let cnt = countBlocks(V, xs, x):
      x.eq(V.zero)
    let fnd = findBlocks(V, xs, x):
      x.eq(V.zero)
    let anyZ = anyBlocks(V, xs, x):
      x.eq(V.zero)
    let allPos = allBlocks(V, xs, x):
      x.gt(V.zero)
    let folded = foldBlocks(V, xs, 0, sum, part):
      sum + part.eq(V.zero).countTrue
    must(cnt == int(n >= 2) + int(n >= 4) and cnt == folded, "count/fold mismatch")
    must(fnd == (if n < 2: -1 else: 1), "findBlocks mismatch")
    must(anyZ == (n >= 2) and allPos == (n < 2), "any/all mismatch")

    var copy = source
    let kept = keepBlocks(V, copy.toOpenArray(0, n - 1), x):
      x.ne(V.zero)
    must(kept == n - cnt, "keepBlocks count")

    # partitionBlocks: scratch suffix >= n must remain untouched!
    var scratch = default(array[10, byte])
    for i in 0 ..< scratch.len:
      scratch[i] = 0xEE'u8
    let k = partitionBlocks(V, data.toOpenArray(0, n - 1), scratch, x):
      x.ne(V.zero)
    must(k == n - cnt, "partitionBlocks count")
    var seen = 0
    for v in xs:
      if v != 0'u8:
        must(data[seen] == v, "partitionBlocks accepted stability")
        inc seen
    for i in k ..< n:
      must(data[i] == 0'u8, "partitionBlocks rejected")
    for i in n ..< scratch.len:
      must(scratch[i] == 0xEE'u8, "partitionBlocks touched scratch suffix >= x.len!")

    var outBuf = default(array[7, byte])
    for i in 0 ..< outBuf.len:
      outBuf[i] = 0xDD'u8
    mapBlocksInto(V, outBuf.toOpenArray(0, n - 1), xs, x):
      x + x
    for i in 0 ..< n:
      must(outBuf[i] == source[i] * 2'u8, "mapBlocksInto value")
    for i in n ..< outBuf.len:
      must(outBuf[i] == 0xDD'u8, "mapBlocksInto guard")

  # mapBlocks in-place & evaluate-once
  var x = default(array[36, byte])
  for n in 0 .. x.len:
    for i in 0 ..< x.len:
      x[i] = 100'u8
    var views = 0
    var blocksVisited = 0
    let one = Pack[3, byte].splat(1'u8)
    mapBlocks(Pack[3, byte], tracked(x.toOpenArray(0, n - 1), views), v):
      inc blocksVisited
      v + one
    must(views == 1 and blocksVisited == (n + 2) div 3, "mapBlocks eval-once & count")
    for i in 0 ..< x.len:
      must(x[i] == (if i < n: 101'u8 else: 100'u8), "mapBlocks value")

  # keepBlocks exact writes: suffix remains observable during subsequent predicate calls (§7.7)
  var obs = [0'u8, 1, 2, 0, 3, 4, 5, 6]
  var blockIdx = 0
  let keptObs = keepBlocks(Pack[4, byte], obs, v):
    if blockIdx == 1:
      # Block 0 kept 2 elements (1, 2) -> wrote ONLY obs[0..1]; obs[2..3] untouched!
      must(
        obs[2] == 2'u8 and obs[3] == 0'u8, "keepBlocks must write exact popcount only"
      )
    inc blockIdx
    v.ne(Pack[4, byte].zero)
  must(
    keptObs == 6 and obs[0] == 1'u8 and obs[1] == 2'u8 and obs[2] == 3'u8,
    "keepBlocks obs result",
  )

  # 48 lanes span multiple RVV chunks at VLEN=128/256. Check both stable outputs and the tail.
  type Wide = Pack[48, byte]
  var wideData = default(array[97, byte])
  var wideScratch = default(array[97, byte])
  for i in 0 ..< wideData.len:
    wideData[i] = byte((i and 1) * 128 + (i shr 1))
  let split = partitionBlocks(Wide, wideData, wideScratch, v):
    v.ge(Wide.splat(128'u8))
  must(split == 48, "wide partition count")
  for i in 0 ..< split:
    must(wideData[i] == byte(128 + i), "wide partition accepted order")
  for i in split ..< wideData.len:
    must(wideData[i] == byte(i - split), "wide partition rejected order")

  # positionsOf on byte and char
  let text = "ab,cd,ef"
  var commas = 0
  for pos in text.positionsOf(Pack[3, byte], byte(',')):
    must(pos == (if commas == 0: 2 else: 5), "positionsOf char")
    inc commas
  must(commas == 2, "positionsOf count")

  # fullPacks and paddedPacks
  var fullCount = 0
  for off, p in source.fullPacks(Pack[3, byte]):
    must(off == fullCount * 3 and p[0] == source[off], "fullPacks")
    inc fullCount
  must(fullCount == 2, "fullPacks count")
  var padCount = 0
  for off, p, act in source.paddedPacks(Pack[3, byte]):
    if padCount == 2:
      must(
        off == 6 and act.countTrue == 1 and p[0] == 7'u8 and p[1] == 0'u8,
        "paddedPacks tail",
      )
    inc padCount
  must(padCount == 3, "paddedPacks count")

proc genericClient[N: static[int]](
    V: typedesc[Pack[N, byte]], xs: var openArray[byte]
) =
  var scratch = default(array[8, byte])
  mapBlocksInto(V, scratch, xs, x):
    x + V.zero
  let n = countBlocks(V, xs, x):
    x.eq(V.zero)
  let k = keepBlocks(V, xs, x):
    x.ne(V.zero)
  must(k + n == system.len(xs), "generic keep+count")
  let split = partitionBlocks(V, scratch, xs, x):
    x.gt(V.zero)
  must(split == k, "generic partition")
  for i in 0 ..< k:
    must(scratch[i] == byte(i + 1), "generic partition order")

proc runChild(mode: string, dyn: int) =
  var a = [1'u8, 2, 3, 4, 5, 6, 7, 8]
  var b = [10'u8, 20, 30, 40, 50, 60, 70, 80]
  case mode
  of "ok":
    var calls = 0
    mapBlocksInto(
      Pack[4, byte], a.toOpenArray(0, 3 + dyn), b.toOpenArray(0, 3 + dyn), v
    ):
      inc calls
      v
    echo "CALLBACKS:", calls
  of "mapInto-len":
    mapBlocksInto(
      Pack[4, byte], a.toOpenArray(0, 3 + dyn), b.toOpenArray(0, 4 + dyn), v
    ):
      echo "CALLBACK_REACHED"
      v
  of "mapInto-identical":
    mapBlocksInto(
      Pack[4, byte], a.toOpenArray(0, 3 + dyn), a.toOpenArray(0, 3 + dyn), v
    ):
      echo "CALLBACK_REACHED"
      v
  of "mapInto-overlap":
    mapBlocksInto(
      Pack[4, byte], a.toOpenArray(1, 4 + dyn), a.toOpenArray(0, 3 + dyn), v
    ):
      echo "CALLBACK_REACHED"
      v
  of "partition-short":
    discard partitionBlocks(
      Pack[4, byte], a.toOpenArray(0, 4 + dyn), b.toOpenArray(0, 3 + dyn), v
    ):
      echo "CALLBACK_REACHED"
      v.gt(Pack[4, byte].zero)
  of "partition-overlap-prefix":
    discard partitionBlocks(
      Pack[4, byte], a.toOpenArray(0, 3 + dyn), a.toOpenArray(2, 6 + dyn), v
    ):
      echo "CALLBACK_REACHED"
      v.gt(Pack[4, byte].zero)
  of "partition-overlap-suffix":
    # data = a[0..3] (len 4), scratch = a[3..7] (len 5 >= 4, overlaps at index 3!)
    discard partitionBlocks(
      Pack[4, byte], a.toOpenArray(0, 3 + dyn), a.toOpenArray(3, 7), v
    ):
      echo "CALLBACK_REACHED"
      v.gt(Pack[4, byte].zero)
  of "partition-identical":
    discard partitionBlocks(
      Pack[4, byte], a.toOpenArray(0, 3 + dyn), a.toOpenArray(0, 3 + dyn), v
    ):
      echo "CALLBACK_REACHED"
      v.gt(Pack[4, byte].zero)
  else:
    failedAssertImpl("unknown child mode: " & mode)

proc main() =
  when not defined(riscv64):
    if runChildIfRequested(runChild):
      return
  testActiveAndDomains()
  testBlockAlgorithms()
  var input = [1'u8, 0, 2, 0, 3, 0, 4, 5]
  genericClient(Pack[3, byte], input)
  when not defined(riscv64):
    checkChildFailures(
      [
        ("mapInto-len", "Simdfony: length-mismatch"),
        ("mapInto-identical", "Simdfony: span-overlap"),
        ("mapInto-overlap", "Simdfony: span-overlap"),
        ("partition-short", "Simdfony: scratch-short"),
        ("partition-overlap-prefix", "Simdfony: span-overlap"),
        ("partition-overlap-suffix", "Simdfony: span-overlap"),
        ("partition-identical", "Simdfony: span-overlap"),
      ],
      "CALLBACKS:1",
      "CALLBACK_REACHED",
    )
  echo "t5_blocks ok (domains, char/byte activePacks, block algorithms)"

main()
