## Locate the value of one header without copying the input.
import std/[assertions, syncio]
import simdfony

func valueRange(line: string): tuple[first, past: int] =
  let colon = findByte(line, 0, byte(':'))
  if colon < 0:
    return (-1, -1)
  let start = skipWhileIn(line, colon + 1, [byte(' '), byte('\t')])
  let stop = findAnyByte(line, start, [byte('\r'), byte('\n')])
  return (start, if stop < 0: line.len else: stop)

let line = "Content-Type:  audio/ogg\r\n"
let (first, past) = valueRange(line)
assert first == 15 and past == 24
assert valueRange("Key:\t").first == 5
assert valueRange("missing").first == -1
for i in first ..< past:
  stdout.write(line[i])
echo ""
