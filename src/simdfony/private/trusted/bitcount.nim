## Bit-counting and bit-scanning primitives.
## The pinned native amd64 backend always lowers Popcount to POPCNT, even
## for targets that only guarantee SSE2. Sum pairs, nibbles, then bytes.
when defined(nimNativeBackend) and defined(amd64):
  func countBits*(x: uint64): int {.inline.} =
    let pairs = x - ((x shr 1) and 0x5555555555555555'u64)
    let nibbles =
      (pairs and 0x3333333333333333'u64) + ((pairs shr 2) and 0x3333333333333333'u64)
    let bytes = (nibbles + (nibbles shr 4)) and 0x0f0f0f0f0f0f0f0f'u64
    int((bytes * 0x0101010101010101'u64) shr 56)
else:
  func pop(x: uint64): int32 {.intrinsic: "Popcount".}
  func countBits*(x: uint64): int {.inline.} =
    int(pop(x))

# No zero operand ever reaches a compiler ctz/clz primitive.
func ctz(x: uint64): int32 {.intrinsic: "Ctz".}
func clz(x: uint64): int32 {.intrinsic: "Clz".}

# Use a template: an out-of-line call spills Arkham's live needle with --opt:none.
template firstSet*(x: uint64): int =
  block:
    let word = x
    if word == 0'u64:
      -1
    else:
      int(ctz(word))

func lastSet*(x: uint64): int {.inline.} =
  if x == 0'u64:
    return -1
  63 - int(clz(x))
