import simdfony
var pos = 0
func inspect(xs: openArray[byte]): int =
  inc pos
  xs.findByte(0'u8)
discard inspect([1'u8, 2'u8])
