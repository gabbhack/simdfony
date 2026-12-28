# EXPECT: type mismatch
## `ActiveMask` cannot silently convert to an arbitrary raw `Mask`.
import simdfony/[packs, blocks]

let padded = default(ActiveMask[16])
let plain: Mask[16] = padded
discard plain
