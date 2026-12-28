## Byte classification and exact bit-parallel mask carry operations (T3b, §7.4).
## Pure logical operations on Pack[N, byte] and canonical holeless-prefix bitmasks;
## zero runtime CPU probing.
import simdfony/packs
from simdfony/private/lanes import laneIndices

func inSetMask*[N: static[int], K: static[int]](
    v: Pack[N, byte], keys: array[K, byte]
): Mask[N] {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony byte set requires 1..8 keys".}
  else:
    result = v.eq(Pack[N, byte].splat(keys[0]))
    for j in laneIndices(1, K):
      result = result or v.eq(Pack[N, byte].splat(keys[j]))

func inRangeMask*[N: static[int]](v: Pack[N, byte], lo, hi: byte): Mask[N] {.inline.} =
  ## Caller must validate `lo <= hi` before calling.
  v.ge(Pack[N, byte].splat(lo)) and v.le(Pack[N, byte].splat(hi))

func prefixXorBits*[N: static[int]](
    hits, domain: uint64, carryIn: bool
): tuple[bits: uint64, carryOut: bool] {.inline.} =
  ## `domain` MUST be a holeless prefix `firstN(k)` with `hits subseteq domain`.
  ## Empty domain (k == 0) returns (0, carryIn).
  if domain == 0'u64:
    return (bits: 0'u64, carryOut: carryIn)
  var p = hits
  if carryIn:
    p = p xor 1'u64
  when N > 1:
    p = p xor (p shl 1)
  when N > 2:
    p = p xor (p shl 2)
  when N > 4:
    p = p xor (p shl 4)
  when N > 8:
    p = p xor (p shl 8)
  when N > 16:
    p = p xor (p shl 16)
  when N > 32:
    p = p xor (p shl 32)
  let outBits = p and domain
  # For any non-empty holeless prefix domain = (1 << k) - 1 (1 <= k <= 64),
  # `domain xor (domain shr 1)` is exactly bit `k - 1` without shifting by 64.
  let topBit = domain xor (domain shr 1)
  (bits: outBits, carryOut: (outBits and topBit) != 0'u64)

func oddRunFollowersBits*[N: static[int]](
    hits, domain: uint64, carryIn: bool
): tuple[bits: uint64, carryOut: bool] {.inline.} =
  ## Marks only the first 0-bit immediately following an odd-length run of 1s.
  ## `domain` MUST be a holeless prefix `firstN(k)` with `hits subseteq domain`.
  ## Empty domain (k == 0) returns (0, carryIn).
  if domain == 0'u64:
    return (bits: 0'u64, carryOut: carryIn)
  const
    evenMask = 0x5555555555555555'u64
    oddMask = 0xAAAAAAAAAAAAAAAA'u64
  let x = hits and domain
  let starts = x and (not (x shl 1))
  let flipBit0 = if carryIn and ((x and 1'u64) != 0'u64): 1'u64 else: 0'u64
  let evenStarts = (starts and evenMask) xor flipBit0
  let oddStarts = (starts and oddMask) or flipBit0
  let evenSum = x + evenStarts
  let oddSum = x + oddStarts
  let evenFollowers = (evenSum and (not x)) and oddMask
  let oddFollowers = (oddSum and (not x)) and evenMask
  let carryBit0 = if carryIn and ((x and 1'u64) == 0'u64): 1'u64 else: 0'u64
  let allFollowers = evenFollowers or oddFollowers or carryBit0
  let carryOut =
    if domain == high(uint64):
      # When k == 64, bit 64 is even, so an odd run ending at bit 63 overflows
      # `x + oddStarts` iff the effective run ending at bit 63 has odd length.
      oddSum < x
    else:
      # When 1 <= k <= 63, domain + 1 is exactly 1'u64 shl k, and x[k] == 0.
      (allFollowers and (domain + 1'u64)) != 0'u64
  (bits: allFollowers and domain, carryOut: carryOut)
