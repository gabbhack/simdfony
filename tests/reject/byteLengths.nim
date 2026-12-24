import simdfony/private/trusted/bytes
let a = default(array[16, byte])
let b = default(array[32, byte])
discard compareBytes(a, b, false)
