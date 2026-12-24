import simdfony
var data = [1'u8, 2'u8, 3'u8, 4'u8]
var cursor = data.toOpenArray(0, 3)
simdMap(Pack[3, byte], cursor, v):
  cursor = data.toOpenArray(1, 3)
  v + v
