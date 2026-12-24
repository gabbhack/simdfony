## Temporary registers must stay simple locals on Nimony 0.6.5. Never move a
## Float128 through a distinct type or across a Nimony call boundary here.
## Even x.len and indexing can call out with --opt:none. Check both lengths
## and take the nonempty bases first; i <= n-4 then guards both raw loads.
import std/assertions
type Reg {.magic: "Float128".}
func read(p: ptr float32; off: int): Reg {.instruction: "fldrq".}
func write(p: ptr float32; off: int; a: Reg) {.instruction: "fstrq".}
func add(a, b: Reg; bits: int): Reg {.instruction: "vfadd".}
func mul(a, b: Reg; bits: int): Reg {.instruction: "vfmul".}
func dup(a: float32; bits: int): Reg {.instruction: "vdup".}
func sum(a: Reg; bits: int): float32 {.instruction: "vaddv".}

func nativeAxpy*(y: var openArray[float32]; x: openArray[float32]; a: float32)
    {.requires: x.len == y.len.} =
  var i = 0
  let n = x.len
  if n != y.len: failedAssertImpl("Simdfony: unequal spans")
  if n >= 4:
    let px = cast[ptr UncheckedArray[float32]](addr x[0])
    let py = cast[ptr UncheckedArray[float32]](addr y[0])
    let scale = dup(a, 32)
    while i <= n - 4:
      {.invariant: i >= 0 and i <= n.}
      {.assert: i + 4 <= n.}
      let vx = read(addr px[i], 0)
      let vy = read(addr py[i], 0)
      let p = mul(vx, scale, 32)
      let z = add(vy, p, 32)
      write(addr py[i], 0, z)
      i += 4
  while i < n:
    y[i] = y[i] + a * x[i]
    inc i

func nativeDot*(x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  var i = 0
  let n = x.len
  if n != y.len: failedAssertImpl("Simdfony: unequal spans")
  if n >= 4:
    let px = cast[ptr UncheckedArray[float32]](addr x[0])
    let py = cast[ptr UncheckedArray[float32]](addr y[0])
    var acc = dup(0'f32, 32)
    while i <= n - 4:
      {.invariant: i >= 0 and i <= n.}
      {.assert: i + 4 <= n.}
      let vx = read(addr px[i], 0)
      let vy = read(addr py[i], 0)
      let p = mul(vx, vy, 32)
      acc = add(acc, p, 32)
      i += 4
    result = sum(acc, 32)
  else:
    result = 0'f32
  while i < n:
    result = result + x[i] * y[i]
    inc i
