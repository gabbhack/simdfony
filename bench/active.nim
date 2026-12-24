# Three representations of the same active byte count. In the prefix model
# the mask is reconstructed only at the consuming comparison. Keep this local
# to the experiment: it doesn't change the public ActivePack representation.
type Prefix = object
  value: U8x16
  count: int

iterator prefixes(xs: openArray[byte]): Prefix =
  var i = 0
  while i <= xs.len - 16:
    yield Prefix(value: U8x16.load(xs, i), count: 16)
    inc i, 16
  if i < xs.len:
    let (tail, n) = U8x16.loadPart(xs, i)
    yield Prefix(value: tail, count: n)

func activeMask(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8x16.splat(key)
  result = 0
  for part in xs.activePacks(U8x16):
    inc result, part.eq(needle).countTrue

func activeCount(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8x16.splat(key)
  result = 0
  for part in xs.prefixes:
    inc result, (part.value.eq(needle) and U8x16.firstN(part.count)).countTrue

func activeSplit(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8x16.splat(key)
  result = 0
  for _, v in xs.fullPacks(U8x16): inc result, v.eq(needle).countTrue
  for i in xs.len - xs.len mod 16 ..< xs.len:
    if xs[i] == key: inc result
