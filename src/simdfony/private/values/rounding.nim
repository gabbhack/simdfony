## The pinned native amd64 math library assumes SSE4.1 (even round calls
## trunc). Compute integral magnitudes directly for baseline SSE2 instead.
type RoundMode = enum
  roundDown
  roundUp
  roundNearestAway

func integralBits(bits: uint64, fractionBits, bias: int, mode: RoundMode): uint64 =
  let signBit = uint64(2 * (bias + 1)) shl fractionBits
  let magnitude = bits and (signBit - 1'u64)
  let sign = bits and signBit
  let exponent = int(magnitude shr fractionBits) - bias
  # Zeros, sufficiently large finite values, infinities and NaNs.
  if magnitude == 0'u64 or exponent >= fractionBits:
    return bits
  let outward =
    (mode == roundDown and sign != 0'u64) or (mode == roundUp and sign == 0'u64)
  if exponent < 0:
    if outward or (mode == roundNearestAway and exponent == -1):
      return sign or (uint64(bias) shl fractionBits)
    return sign
  # The discarded bits are exactly the fraction in units of the last place.
  let unit = 1'u64 shl (fractionBits - exponent)
  let tail = magnitude and (unit - 1'u64)
  let base = bits - tail
  if tail != 0'u64 and (outward or (mode == roundNearestAway and tail >= (unit shr 1))):
    return base + unit
  base

func integral[T: SomeFloat](x: T, mode: RoundMode): T {.inline.} =
  when T is float32:
    result = fromFloatWord(T, integralBits(floatWord(x), 23, 127, mode))
  else:
    result = fromFloatWord(T, integralBits(floatWord(x), 52, 1023, mode))

template integralPack(op, mode: untyped) {.untyped.} =
  func op*[N: static[int], T: SomeFloat](a: Pack[N, T]): Pack[N, T] {.inline.} =
    result = default(Pack[N, T])
    for i in laneIndices(0, N):
      result.data[i] = integral(a.data[i], mode)

integralPack(floor, roundDown)
integralPack(ceil, roundUp)
integralPack(round, roundNearestAway)
