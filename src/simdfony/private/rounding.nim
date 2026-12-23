## The pinned native amd64 math library assumes SSE4.1 (even round calls
## trunc). Compute integral magnitudes directly for baseline SSE2 instead.
type RoundMode = enum down, up, nearestAway

func integralBits(bits: uint64; fractionBits, bias: int; mode: RoundMode): uint64 =
  let signBit = uint64(2 * (bias + 1)) shl fractionBits
  let magnitude = bits and (signBit - 1'u64)
  let sign = bits and signBit
  let exponent = int(magnitude shr fractionBits) - bias
  # Zeros, sufficiently large finite values, infinities and NaNs.
  if magnitude == 0 or exponent >= fractionBits: return bits
  let outward = (mode == down and sign != 0) or (mode == up and sign == 0)
  if exponent < 0:
    if outward or (mode == nearestAway and exponent == -1):
      return sign or (uint64(bias) shl fractionBits)
    return sign
  # The discarded bits are exactly the fraction in units of the last place.
  let unit = 1'u64 shl (fractionBits - exponent)
  let tail = magnitude and (unit - 1'u64)
  let base = bits - tail
  if tail != 0 and (outward or (mode == nearestAway and tail >= (unit shr 1))):
    return base + unit
  base

template integralLane(name, F, U, precision, bias: untyped) {.untyped.} =
  func name(x: F; mode: RoundMode): F {.inline.} =
    var word = U(0)
    copyMem(cast[pointer](addr word), cast[pointer](addr x), sizeof(F))
    word = U(integralBits(uint64(word), precision, bias, mode))
    result = F(0)
    copyMem(cast[pointer](addr result), cast[pointer](addr word), sizeof(F))

integralLane(integral, float32, uint32, 23, 127)
integralLane(integral, float64, uint64, 52, 1023)

template integralPack(op, mode: untyped) {.untyped.} =
  func op*[N: static[int]; T: SomeFloat](a: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N: result.data[i] = integral(a.data[i], mode)

integralPack(floor, down)
integralPack(ceil, up)
integralPack(round, nearestAway)
