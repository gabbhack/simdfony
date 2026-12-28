# EXPECT: undeclared identifier: 'simdLoop'
## Root `simdfony` must NOT re-export `simdLoop` (must import `simdfony/loops` explicitly).
import simdfony

func scale(
    dst: var openArray[float32], a: openArray[float32], k: float32
) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * k
