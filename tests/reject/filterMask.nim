import simdfony
var xs = [1'u8, 2'u8]
let n = simdKeepIf(U8x16, xs, v): U8x32.firstN(1)
