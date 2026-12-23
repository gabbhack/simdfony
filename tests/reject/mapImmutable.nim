import simdfony
let data = newSeq[byte](17)
simdMap(U8x16, data, v): v + splat(U8x16, 5'u8)
