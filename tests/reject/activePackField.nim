# EXPECT: undeclared field
## `ActivePack` fields are closed to preserve the holeless-prefix invariant.
import simdfony/[packs, blocks]

let x = default(ActivePack[16, byte])
discard x.value
