# Import the module explicitly when forwarding it, as documented in the README.
import simdfony, simdfony/multiversion
export simdfony

func width*(): int {.simdKernel(float32, V).} = V.lanes
