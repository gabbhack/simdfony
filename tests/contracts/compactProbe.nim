# Exactly one byte shape. A second shape can legitimately exercise a
# different backend in the same process, hiding a missing specialization.
import simdfony, std/assertions
let mask = U8x64.fromBitMask(0x8000000000030002'u64)
let v = U8x64.iota.compress(mask)
assert v[0] == 1 and v[1] == 16 and v[2] == 17 and v[3] == 63 and v[4] == 0
