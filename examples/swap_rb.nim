## Convert four pixels from RGBA to BGRA without moving the alpha bytes.
import std/[assertions, syncio]
import simdfony/packs

let pixels = [255'u8, 32, 0, 255, 0, 0, 192, 128, 1, 2, 3, 4, 5, 6, 7, 8]
let rgba = U8x16.load(pixels, 0)
let bgra = rgba.swizzle([2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15])

var result: array[16, byte]
result.store(0, bgra)
assert result == [0'u8, 32, 255, 255, 192, 0, 0, 128, 3, 2, 1, 4, 7, 6, 5, 8]
echo "Blue in the first pixel: ", result[0]
