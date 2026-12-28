# EXPECT: cannot pass xs to var/out T parameter
## `mapBlocks` requires a mutable `var openArray` output buffer.
import simdfony/[packs, blocks]

let xs = [1'u8, 2'u8, 3'u8, 4'u8]
mapBlocks(U8x16, xs, v):
  v
