## Place four hits in an eight-step pattern and leave the other steps silent.
import std/[assertions, syncio]
import simdfony/packs

type Steps = Pack[8, byte]
let hits = Steps.load([110'u8, 50, 90, 40, 0, 0, 0, 0], 0)
# Bit zero is the first step. Play steps 0, 3, 4 and 6.
let beats = Steps.fromBitMask(0b01011001'u64)
let pattern = expand(hits, beats)

var velocity: array[8, byte]
velocity.store(0, pattern)
assert velocity == [110'u8, 0, 0, 50, 90, 0, 40, 0]
for v in velocity:
  stdout.write(if v == 0: '.' else: 'x')
echo ""
