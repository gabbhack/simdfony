# EXPECT: reinterpret requires equal byte sizes
## `reinterpret` must reject source/destination packs with unequal byte sizes.
import simdfony/packs

discard reinterpret(F32x4, zero(U8x32))
