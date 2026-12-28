## Find the first separator and resume after it.
import std/[assertions, syncio]
import simdfony

let row = "0123456789abcdefred,green,blue,!"
let comma = findByteWith(max128, row, 0, byte(','))
assert comma == 19
assert findByte(row, comma + 1, byte(',')) == 25
assert findByte(row, 31, byte(',')) == -1
echo comma
