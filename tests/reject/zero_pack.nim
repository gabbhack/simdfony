# EXPECT: Simdfony supports 1..64 lanes
## Pack width 0 must be rejected at compile time.
import simdfony/packs

discard default(Pack[0, byte])
