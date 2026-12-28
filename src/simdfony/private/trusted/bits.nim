## Scalar bit operations, not numeric conversions.
when sizeof(float32) != sizeof(uint32):
  {.error: "requires IEEE binary32 storage".}
when sizeof(float64) != sizeof(uint64):
  {.error: "requires IEEE binary64 storage".}

func floatFromBits*(word: uint32): float32 {.inline.} =
  cast[float32](word)
func floatBits*(value: float32): uint32 {.inline.} =
  cast[uint32](value)

func shiftLeftBits*[T: SomeInteger](x: T, n: int): T {.inline.} =
  cast[T](cast[uint64](x) shl (n and (sizeof(T) * 8 - 1)))

func floatWord*[T: SomeFloat](x: T): uint64 {.inline.} =
  when T is float32:
    uint64(cast[uint32](x))
  else:
    cast[uint64](x)

func fromFloatWord*[T: SomeFloat](_: typedesc[T], x: uint64): T {.inline.} =
  when T is float32:
    cast[T](uint32(x and 0xffffffff'u64))
  else:
    cast[T](x)
