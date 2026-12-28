## Remove carriage returns from a buffer of CRLF lines.
import std/[assertions, syncio]
import simdfony

var data = [byte('a'), 13, 10, byte('b'), 13, 10]
let used = removeByte(data, 13'u8)
assert used == 4
assert data[0] == byte('a') and data[1] == 10
assert data[2] == byte('b') and data[3] == 10

# Only the first `used` bytes belong to the result.
echo countByte(data.toOpenArray(0, used - 1), 0, 10'u8), " lines"
