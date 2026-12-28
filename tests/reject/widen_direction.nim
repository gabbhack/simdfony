# EXPECT: widen requires larger destination lanes
## `widen` must reject narrowing to a smaller lane type.
import simdfony/packs

discard widen(Pack[4, int16], I32x4.zero)
