## Typed boundaries: no caller supplies a byte count, a pointer or a dynamic width.
import std/assertions
import simdfony/private/lanes

template checkWidth(n: untyped) {.untyped.} =
  when n < 1 or n > 64: {.error: "storage requires 1..64 lanes".}

func readArray*[N: static[int]; T: Lane](dst: var array[N, T]; xs: openArray[T]; i: int)
    {.inline, requires: i >= 0 and i <= xs.len - N.} =
  checkWidth(N)
  if i < 0 or i > xs.len - N: failedAssertImpl("Simdfony: short read")
  var fresh = default(array[N, T])
  copyMem(addr fresh[0], addr xs[i], sizeof(T) * N)
  dst = fresh

func writeArray*[N: static[int]; T: Lane](xs: var openArray[T]; i: int; data: array[N, T])
    {.inline, requires: i >= 0 and i <= xs.len - N.} =
  checkWidth(N)
  if i < 0 or i > xs.len - N: failedAssertImpl("Simdfony: short write")
  let snapshot = data
  copyMem(addr xs[i], addr snapshot[0], sizeof(T) * N)

func bitCopy*[N, M: static[int]; T, U: Lane](dst: var array[M, U]; x: array[N, T]) {.inline.} =
  checkWidth(M)
  checkWidth(N)
  when N * sizeof(T) != M * sizeof(U): {.error: "reinterpret requires equal byte sizes".}
  var fresh = default(array[M, U])
  copyMem(addr fresh[0], addr x[0], N * sizeof(T))
  dst = fresh
