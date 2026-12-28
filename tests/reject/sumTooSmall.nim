# EXPECT: accumulator cannot hold the full pack sum
## `reduceAddAs` must reject an accumulator too narrow to hold the full pack sum.
import simdfony/packs

discard reduceAddAs(uint32, U32x4.zero)
