## Remove padding from a label and print just the retained bytes.
import std/[assertions, syncio]
import simdfony

const label = "S.i..m.d.f.o.n.y"
var data: array[label.len, byte]
for i in 0 ..< label.len:
  data[i] = byte(label[i])

let n = removeByte(data, byte('.'))
assert n == 8

for i in 0 ..< n:
  assert data[i] == byte("Simdfony"[i])
  stdout.write(char(data[i]))
echo ""
