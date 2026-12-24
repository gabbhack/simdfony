import simdfony
var data = default(array[64, byte])
simdMap(U8x16, data, v): splat(U8x32, 5'u8)
