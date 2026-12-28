## Move high-priority events to the front, preserving order in each group.
import std/[assertions, syncio]
import simdfony/[blocks, packs]

var events = [10'u8, 201, 202, 7, 133, 3]
var scratch: array[6, byte]
let split = partitionBlocks(Pack[4, byte], events, scratch, event):
  event.ge(Pack[4, byte].splat(128'u8))

assert split == 3
assert events == [201'u8, 202, 133, 10, 7, 3]
echo split, " priority events"
