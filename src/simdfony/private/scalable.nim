## Only ordinary pointers and counts cross this boundary. Do not construct
## even the address of element zero on a zero-length openArray.
import std/assertions

func vectorSupport(): cint {.importc: "sf_has_vectors", header: "${path}/scalable.h".}
# Keep the C integer comparison out of untyped client-side templates.
func hasVectors*(): bool {.inline.} = vectorSupport() != 0

func vectorBytes*(): int {.importc: "sf_vector_bytes", header: "${path}/scalable.h".}
func scan(p: ptr byte; n: int; k: byte; count, high: cint): int
    {.importc: "sf_scan", header: "${path}/scalable.h".}
func product(x, y: ptr float32; n: int): float32
    {.importc: "sf_dot", header: "${path}/scalable.h".}
func update(y, x: ptr float32; a: float32; n: int)
    {.importc: "sf_axpy", header: "${path}/scalable.h".}

func scalableFind*(x: openArray[byte]; k: byte): int {.inline.} =
  if x.len == 0: return -1
  scan(addr x[0], x.len, k, 0, 0)

func scalableCount*(x: openArray[byte]; k: byte): int {.inline.} =
  if x.len == 0: return 0
  scan(addr x[0], x.len, k, 1, 0)

func scalableAscii*(x: openArray[byte]): bool {.inline.} =
  if x.len == 0: return true
  scan(addr x[0], x.len, 0'u8, 0, 1) == -1

func scalableDot*(x, y: openArray[float32]): float32
    {.inline, requires: x.len == y.len.} =
  if x.len != y.len: failedAssertImpl("Simdfony: dot length mismatch")
  if x.len == 0: return 0'f32
  product(addr x[0], addr y[0], x.len)

func scalableAxpy*(y: var openArray[float32]; x: openArray[float32]; a: float32)
    {.inline, requires: x.len == y.len.} =
  if x.len != y.len: failedAssertImpl("Simdfony: axpy length mismatch")
  if x.len != 0: update(addr y[0], addr x[0], a, x.len)
