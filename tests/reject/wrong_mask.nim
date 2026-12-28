# EXPECT: Type mismatch at [position]
## Mask width must match Pack width.
import simdfony/packs

discard masked(firstN(U8x16, 3), zero(U8x32))
