## Store one RGBA pixel in eight bytes.
import std/[assertions, syncio]
import simdfony/half

let rgba = [1'f32, 0.5, 0.25, 1]
var words: array[4, uint16]
toHalfBitsInto(words, rgba)
assert words == [0x3c00'u16, 0x3800, 0x3400, 0x3c00]

# These four values have exact binary16 representations.
var restored: array[4, float32]
fromHalfBitsInto(restored, words)
assert restored == rgba
echo sizeof(rgba), " bytes -> ", sizeof(words), " bytes"
