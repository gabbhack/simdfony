## Native-only SWAR on little-endian amd64 and arm64. Ordinary unaligned
## integer loads are legal on these native targets. Never use these typed
## loads on the C backend (alignment and effective-type rules differ).
import simdfony/private/trusted/bitcount

const
  ones = 0x0101010101010101'u64
  highBits = 0x8080808080808080'u64
  lowSeven = 0x7f7f7f7f7f7f7f7f'u64

func word(x: openArray[byte]; i: int): uint64
    {.inline, requires: i >= 0 and i <= x.len - 8.} =
  cast[ptr uint64](addr x[i])[]

func matches(x, y: uint64): uint64 {.inline.} =
  # The familiar (z - ones) test can also flag a 1 next to a 0. Mask
  # off the high bits before adding so no carry can reach the next lane.
  let z = x xor y
  not (((z and lowSeven) + lowSeven) or z) and highBits

func atLeast(x, y: uint64): uint64 {.inline.} =
  # No borrow between lanes: compare the low seven bits with bit 7 set
  # in the minuend. Where the original high bits differ, x's wins.
  let lo = (x or highBits) - (y and lowSeven)
  (((x xor y) and (x xor lo)) xor lo) and highBits

func packSigns(x: uint64): uint64 {.inline.} =
  # Bit 7 of byte i becomes bit i of the high byte.
  (x * 0x0002040810204081'u64) shr 56

func compareWords*(a, b: openArray[byte]; ge: bool): uint64
    {.inline, requires: a.len == b.len and a.len <= 64.} =
  var i = 0
  result = 0'u64
  while i <= a.len - 8:
    {.invariant: i >= 0 and i <= a.len.}
    {.assert: i + 8 <= a.len.}
    let x = word(a, i)
    let y = word(b, i)
    let mask = if ge: atLeast(x, y) else: matches(x, y)
    result = result or (packSigns(mask) shl i)
    i += 8
  while i < a.len:
    let hit = if ge: a[i] >= b[i] else: a[i] == b[i]
    if hit: result = result or (1'u64 shl i)
    inc i

func wordFind*(x: openArray[byte]; key: byte): int =
  let k = uint64(key) * ones
  var i = 0
  while i <= x.len - 8:
    {.invariant: i >= 0 and i <= x.len.}
    {.assert: i + 8 <= x.len.}
    let hits = matches(word(x, i), k)
    if hits != 0: return i + (firstSet(hits) shr 3)
    i += 8
  while i < x.len:
    if x[i] == key: return i
    inc i
  return -1

func wordCount*(x: openArray[byte]; key: byte): int =
  let k = uint64(key) * ones
  result = 0
  var i = 0
  while i <= x.len - 8:
    {.invariant: i >= 0 and i <= x.len.}
    {.assert: i + 8 <= x.len.}
    let hits = matches(word(x, i), k)
    result += int(((hits shr 7) * ones) shr 56)
    i += 8
  while i < x.len:
    if x[i] == key: inc result
    inc i

func wordAscii*(x: openArray[byte]): bool =
  var i = 0
  while i <= x.len - 8:
    {.invariant: i >= 0 and i <= x.len.}
    {.assert: i + 8 <= x.len.}
    if (word(x, i) and highBits) != 0: return false
    i += 8
  while i < x.len:
    if x[i] >= 128: return false
    inc i
  return true
