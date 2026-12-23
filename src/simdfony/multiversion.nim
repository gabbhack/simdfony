## Opt in to compiler-driven specialization of user-defined kernels.
import simdfony, simdfony/dispatch
export simdfony, dispatch

template simdKernel*(lane, V, body: untyped) {.plugin: "private/expandkernels".}
