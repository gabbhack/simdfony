## The pinned native amd64 backend always lowers Popcount to POPCNT, even
## for targets that only guarantee SSE2. Sum pairs, nibbles, then bytes.
when defined(nimNativeBackend) and defined(amd64):
  func countBits*(x: uint64): int {.inline.} =
    let pairs = x - ((x shr 1) and 0x5555555555555555'u64)
    let nibbles = (pairs and 0x3333333333333333'u64) + ((pairs shr 2) and 0x3333333333333333'u64)
    let bytes = (nibbles + (nibbles shr 4)) and 0x0f0f0f0f0f0f0f0f'u64
    int((bytes * 0x0101010101010101'u64) shr 56)
else:
  func pop(x: uint64): int32 {.intrinsic: "Popcount".}
  func countBits*(x: uint64): int {.inline.} = int(pop(x))
