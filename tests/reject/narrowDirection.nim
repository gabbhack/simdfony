# EXPECT: narrow requires smaller destination lanes
## `narrow` must reject widening to a larger lane type.
import simdfony/packs

discard narrow(I32x4, Pack[4, int16].zero)
