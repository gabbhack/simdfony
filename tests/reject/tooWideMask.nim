# EXPECT: Simdfony supports 1..64 lanes
## Mask width 65 (> 64) must be rejected at compile time.
import simdfony/packs

discard default(Mask[65])
