# EXPECT: Simdfony supports 1..64 lanes
## Pack width 65 (> 64) must be rejected at compile time.
import simdfony/packs

discard lanes(Pack[65, byte])
