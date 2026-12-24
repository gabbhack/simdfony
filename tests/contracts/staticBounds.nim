# Limit the strict feature to this client: the pinned native compiler cannot
# yet prove every internal lane index in an instantiated generic load.
{.feature: "staticContracts".}
import simdfony, std/assertions

func firstPack(xs: openArray[byte]): int =
  when defined(simdfonyTestShort):
    if xs.len < 15: return -1
  else:
    if xs.len < 16: return -1
  U8x16.load(xs, 0).eq(U8x16.zero).firstTrue

let xs = default(array[16, byte])
assert firstPack(xs) == 0
