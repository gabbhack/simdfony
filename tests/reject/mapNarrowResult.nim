import simdfony
var data = default(array[64, byte])
simdMap(U8x32, data, v): splat(U8x16, 5'u8)
