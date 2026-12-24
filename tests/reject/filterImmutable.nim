import simdfony
let data = [1'u8, 2'u8]
let n = simdKeepIf(U8x16, data, v): v.eq(U8x16.zero)
