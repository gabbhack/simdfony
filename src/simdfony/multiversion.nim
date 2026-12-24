## Opt in to compiler-driven specialization of user-defined kernels.
# Import directly: a second re-export through simdfony makes qualified Lane
# ambiguous for clients importing both facades on the pinned compiler.
import simdfony/[vectors, concepts, kernels, blocks, half, dispatch]
import simdfony/private/accelerate
import simdfony/private/trusted/loopops
export vectors, concepts, kernels, blocks, half, dispatch

template simdKernel*(lane, V, body: untyped) {.plugin: "private/expandkernels".}

## Use {.simdLoop.} on a func or proc, or put the declaration in a simdLoop: block.
template simdLoop*(body: untyped) {.plugin: "private/expandkernels".}
