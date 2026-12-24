import simdfony
let a = iota(Pack[65, byte])
discard firstTrue(eq(a, splat(Pack[65, byte], 64'u8)))
