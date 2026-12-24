import simdfony

# A counting-only backend cannot answer a first-match query.
type
  Reader = distinct byte
  Frequency = distinct bool
func lanes(_: typedesc[Reader]): int = 1
func load(_: typedesc[Reader]; xs: openArray[byte]; i: int): Reader = Reader(xs[i])
func splat(_: typedesc[Reader]; k: byte): Reader = Reader(k)
func eq(a, b: Reader): Frequency = Frequency(byte(a) == byte(b))
func countTrue(m: Frequency): int = int(bool(m))

discard Reader.findByte([1'u8, 2'u8], 2'u8)
