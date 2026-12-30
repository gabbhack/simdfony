## Collect newline offsets, including one in a short final block.
{.feature: "staticContracts".}
import std/[assertions, syncio]
import simdfony/[blocks, packs]

let text = "red\ngreen\nblue\norange\n"
let newline = U8x16.splat(byte('\n'))
var positions: seq[int] = @[]
for offset, part in text.activePacks(U8x16):
  let hits = part.eq(newline)
  if offset == 16:
    assert hits.toBitMask == 1'u64 shl 5
  for lane in hits.trueLanes:
    positions.add(offset + lane)

assert positions == @[3, 9, 14, 21]
echo positions.len, " line breaks"
