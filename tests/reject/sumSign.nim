# EXPECT: signed lanes require a signed accumulator
## `reduceAddAs` must reject an unsigned accumulator for signed lanes.
import simdfony/packs

discard reduceAddAs(uint32, I8x16.zero)
