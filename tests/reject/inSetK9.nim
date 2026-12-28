# EXPECT: Simdfony byte set requires 1..8 keys
## `inSet` on `ActivePack` must reject oversized key sets (`K = 9`).
import simdfony/blocks

let p = default(ActivePack[16, byte])
discard p.inSet([1'u8, 2, 3, 4, 5, 6, 7, 8, 9])
