## Strip punctuation from a phone number in place.
import std/[assertions, syncio]
import simdfony/[blocks, packs]

const number = "+1 (202) 555-0148"
var buf: array[number.len, byte]
for i in 0 ..< number.len:
  buf[i] = byte(number[i])

let n = keepBlocks(U8x16, buf, x):
  x.ge(U8x16.splat(byte('0'))) and x.le(U8x16.splat(byte('9')))
assert n == 11
for i in 0 ..< n:
  assert char(buf[i]) == "12025550148"[i]
  stdout.write(char(buf[i]))
echo ""
