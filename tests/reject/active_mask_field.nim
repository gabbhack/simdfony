# EXPECT: undeclared field
## `ActiveMask` fields are closed to preserve the holeless-prefix domain invariant.
import simdfony/blocks

let m = default(ActiveMask[16])
discard m.hits
