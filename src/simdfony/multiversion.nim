## Opt in to compiler-driven specialization of user-defined kernels.
import simdfony, simdfony/dispatch
import simdfony/private/[loopops, accelerate]
export simdfony, dispatch

template simdKernel*(lane, V, body: untyped) {.plugin: "private/expandkernels".}

## Lift a checked elementwise float32 loop into the same dispatch machinery.
template simdLoop*(body: untyped) {.plugin: "private/expandkernels".}
