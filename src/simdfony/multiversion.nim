## Opt in to compiler-driven specialization of user-defined kernels.
import simdfony, simdfony/dispatch
import simdfony/private/accelerate
from simdfony/private/lanes import laneIndices
import simdfony/private/trusted/loopops
export simdfony, dispatch

template simdKernel*(lane, V, body: untyped) {.plugin: "private/expandkernels".}

## Use {.simdLoop.} on a func or proc, or put the declaration in a simdLoop: block.
template simdLoop*(body: untyped) {.plugin: "private/expandkernels".}
