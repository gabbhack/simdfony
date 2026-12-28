## Reuse the same pixel indices with two palettes.
import std/[assertions, options, syncio]
import simdfony/packs

let indices = prepareGather([2, 0, 1, 2]).get
let light = [255'u8, 192, 32]
let dark = [0'u8, 64, 224]
let a = light.gather(indices)
let b = dark.gather(indices)
assert a[0] == 32 and a[1] == 255 and b[0] == 224 and b[1] == 0

# The indices are valid only if the palette has at least three entries.
let shortPalette = [0'u8, 255]
assert shortPalette.tryGather(indices).isNone
echo "First pixel: ", a[0], " or ", b[0]
