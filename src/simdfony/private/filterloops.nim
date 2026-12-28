## Scalar byte-filter tail and reference loop (§7.6–7.7).
## Preserves the write invariant `0 <= written <= read <= xs.len`.
## Uses module-qualified `system` ops so caller-scoped overloads cannot hijack the loop.
import simdfony/byte_types

func acceptsByte*[op: static[ByteCmp]](v, k: byte): bool {.inline.} =
  when op == byteEq:
    system.`==`(v, k)
  elif op == byteNe:
    not system.`==`(v, k)
  elif op == byteLt:
    system.`<`(v, k)
  elif op == byteLe:
    system.`<=`(v, k)
  elif op == byteGt:
    system.`<`(k, v)
  else:
    system.`<=`(k, v)

func finishFilter*[op: static[ByteCmp]](
    xs: var openArray[byte], key: byte, startRead, startWrite: int
): int {.
    inline,
    requires: 0 <= startWrite and startWrite <= startRead and startRead <= xs.len
.} =
  result = startWrite
  var i = startRead
  let n = system.len(xs)
  while system.`<`(i, n):
    {.invariant: 0 <= result and result <= i and i <= n.}
    let v = xs[i]
    if acceptsByte[op](v, key):
      xs[result] = v
      inc result
    inc i
