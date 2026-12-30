## Scan a number, then read a quoted field up to an escape or closing quote.
import std/[assertions, syncio]
import simdfony
import simdfony/utf8

let row = "  123,\"caf\xC3\xA9\""
let start = skipWhileIn(row, 0, [byte(' '), byte('\t')])
let comma = skipWhileInRange(row, start, byte('0'), byte('9'))
assert start == 2 and comma == 5
assert row[comma] == ',' and row[comma + 1] == '"'

# Stop before a quote, a backslash or any ASCII control character.
let run = scanUntil2OrBelow(row, comma + 2, byte('"'), byte('\\'), 0x20'u8)
assert run.stop == 12 and run.nonAscii
if run.nonAscii:
  assert isValidUtf8(row.toOpenArray(comma + 2, run.stop - 1))
echo "Closing quote at byte ", run.stop
