## Native-only SWAR on little-endian amd64 and arm64. Ordinary unaligned
## integer loads are legal on these native targets. Never use these typed
## loads on the C backend (alignment and effective-type rules differ).
from simdfony/private/facts import hasNativeWords

const nativeWords* = hasNativeWords

when nativeWords:
  const
    highBits = 0x8080808080808080'u64
    lowSeven = 0x7f7f7f7f7f7f7f7f'u64

  func word(
      x: openArray[byte], i: int
  ): uint64 {.inline, requires: i >= 0 and i <= x.len - 8.} =
    cast[ptr uint64](addr x[i])[]

  func matches(x, y: uint64): uint64 {.inline.} =
    let z = x xor y
    not (((z and lowSeven) + lowSeven) or z) and highBits

  func atLeast(x, y: uint64): uint64 {.inline.} =
    let lo = (x or highBits) - (y and lowSeven)
    (((x xor y) and (x xor lo)) xor lo) and highBits

  func packSigns(x: uint64): uint64 {.inline.} =
    (x * 0x0002040810204081'u64) shr 56

  func compareWords*(
      a, b: openArray[byte], ge: bool
  ): uint64 {.inline, requires: a.len == b.len and a.len <= 64.} =
    var i = 0
    result = 0'u64
    while i <= a.len - 8:
      {.invariant: i >= 0 and i <= a.len.}
      {.assert: i + 8 <= a.len.}
      let x = word(a, i)
      let y = word(b, i)
      let mask =
        if ge:
          atLeast(x, y)
        else:
          matches(x, y)
      result = result or (packSigns(mask) shl i)
      i += 8
    while i < a.len:
      let hit =
        if ge:
          a[i] >= b[i]
        else:
          a[i] == b[i]
      if hit:
        result = result or (1'u64 shl i)
      inc i
