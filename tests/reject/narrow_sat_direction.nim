# EXPECT: narrowSat requires smaller destination lanes
## `narrowSat` must reject widening to a larger lane type.
import simdfony/packs

discard narrowSat(U16x8, Pack[8, byte].zero)
