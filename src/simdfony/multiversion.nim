## Opt in to compiler-driven specialization of user-defined kernels.
import simdfony/[vectors, concepts, kernels, blocks, half, dispatch]
import simdfony/private/[accelerate, loopmaps, loopplan]
from simdfony/private/lanes import laneIndices
import simdfony/private/trusted/[loopops, selection]

# Export from the defining modules: diamond re-exports make qualified
# Lane and SimdLevel ambiguous on the pinned Nimony.
export vectors, concepts, kernels, blocks, half
export dispatch.findByte, dispatch.countByte, dispatch.isAscii, dispatch.dot, dispatch.axpy
export selection.SimdLevel, selection.detectSimd, selection.supported

template simdKernel*(lane, V, body: untyped) {.plugin: "private/expandkernels".}

## Use {.simdLoop.} on a func or proc, or put the declaration in a simdLoop: block.
template simdLoop*(body: untyped) {.plugin: "private/expandkernels".}
