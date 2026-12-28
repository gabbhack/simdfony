# EXPECT: Simdfony byte set requires 1..8 keys
## `inSet` on `ActivePack` must reject empty key sets (`K = 0`).
import simdfony/blocks

let p = default(ActivePack[16, byte])
discard p.inSet(default(array[0, byte]))
