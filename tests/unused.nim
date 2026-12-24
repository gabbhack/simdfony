# No live calls to CPU detection: attributes must still include their header.
import simdfony/multiversion, std/syncio

simdKernel(byte, V):
  func unused*(): int = lanes(V)

func unusedLoop*(x: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< x.len: x[i] = -x[i]

echo "unused kernels ok"
