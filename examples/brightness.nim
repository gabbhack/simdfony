## Sum an image row in a wider integer so the byte values cannot wrap.
import std/[assertions, syncio]
import simdfony/[blocks, packs]

let pixels = [250'u8, 200, 150, 100, 50, 0]
let total = foldBlocks(Pack[4, byte], pixels, 0'u32, sum, part):
  sum + reduceAddAs(uint32, part)
let mean = total div uint32(pixels.len)
assert total == 750 and mean == 125
echo "Mean brightness: ", mean
