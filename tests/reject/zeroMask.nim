# EXPECT: Simdfony supports 1..64 lanes
## Mask width 0 must be rejected at compile time.
import simdfony/packs

discard default(Mask[0])
