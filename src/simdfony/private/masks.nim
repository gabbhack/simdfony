func ctz(x: uint64): int32 {.intrinsic: "Ctz".}
func clz(x: uint64): int32 {.intrinsic: "Clz".}

func lowBits(n: int): uint64 {.inline.} =
  if n <= 0: return 0'u64
  if n >= 64: return high(uint64)
  return (1'u64 shl (n and 63)) - 1'u64

func lanes*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]): int {.inline.} =
  N

func firstN*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]]; n: int): Mask[N] {.inline.} =
  ## Clamp n to the lane count; negative n enables no lanes.
  Mask[N](bits: lowBits(min(n, lanes(t))))

func fromBitMask*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]]; bits: uint64): Mask[N] {.inline.} =
  Mask[N](bits: bits and lowBits(lanes(t)))

func toBitMask*[N: static[int]](m: Mask[N]): uint64 {.inline.} = m.bits
func any*[N: static[int]](m: Mask[N]): bool {.inline.} = m.bits != 0
func all*[N: static[int]](m: Mask[N]): bool {.inline.} = m.bits == lowBits(N)
func none*[N: static[int]](m: Mask[N]): bool {.inline.} = m.bits == 0
func countTrue*[N: static[int]](m: Mask[N]): int {.inline.} = countBits(m.bits)
func firstTrue*[N: static[int]](m: Mask[N]): int {.inline.} =
  if m.bits == 0: return -1
  int(ctz(m.bits))
func lastTrue*[N: static[int]](m: Mask[N]): int {.inline.} =
  if m.bits == 0: return -1
  63 - int(clz(m.bits))
func `[]`*[N: static[int]](m: Mask[N]; i: int): bool {.inline, requires: i >= 0 and i < N.} =
  (m.bits and (1'u64 shl i)) != 0
func `and`*[N: static[int]](a, b: Mask[N]): Mask[N] {.inline.} = Mask[N](bits: a.bits and b.bits)
func `or`*[N: static[int]](a, b: Mask[N]): Mask[N] {.inline.} = Mask[N](bits: a.bits or b.bits)
func `xor`*[N: static[int]](a, b: Mask[N]): Mask[N] {.inline.} = Mask[N](bits: a.bits xor b.bits)
func `not`*[N: static[int]](a: Mask[N]): Mask[N] {.inline.} = Mask[N](bits: lowBits(N) xor a.bits)

iterator trueLanes*[N: static[int]](m: Mask[N]): int =
  ## Yield the indices of set lanes, lowest first. Never call ctz on zero.
  var remaining = m.bits
  while remaining != 0:
    yield int(ctz(remaining))
    remaining = remaining and (remaining - 1'u64)
