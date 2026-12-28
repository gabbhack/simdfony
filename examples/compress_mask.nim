## Change the mask to 0x555A to read the digits instead of the letters.
import std/[assertions, syncio]
import simdfony/packs

const label = "S2i02m6d1f2o2n8y"
var data: array[16, byte]
for i in 0 ..< label.len:
  data[i] = byte(label[i])

let input = U8x16.load(data, 0)
let mask = U8x16.fromBitMask(0xAAA5'u64)
let output = compress(input, mask)
for i in 0 ..< mask.countTrue:
  stdout.write(char(output[i]))
echo ""

for i in mask.countTrue ..< output.len:
  assert output[i] == 0
