## Seeded source fixtures for the deliberately small simdLoop grammar.
## Divisors are nonzero powers of two, even with exact destination aliases.
## At most five small factors keep all intermediates exactly representable.
import std/[cmdline, syncio]

func pick(state: var uint32, n: int): int =
  state = state * 1664525'u32 + 1013904223'u32
  int((state shr 16) mod uint32(n))

func expression(state: var uint32, ops: int, literals: bool): string =
  const terms = ["a[i]", "b[i]", "c[i]", "d[i]", "gain", "3.25'f32"]
  if ops == 0:
    return terms[pick(state, if literals: 6 else: 5)]
  case pick(state, 5)
  of 0:
    result = "(-" & expression(state, ops - 1, literals) & ")"
  of 1:
    let divisor = if pick(state, 2) == 0: "b[i]" else: "gain"
    result = "(" & expression(state, ops - 1, literals) & " / " & divisor & ")"
  else:
    let left = pick(state, ops)
    let op = [" + ", " - ", " * "][pick(state, 3)]
    let a = expression(state, left, literals)
    let b = expression(state, ops - 1 - left, literals)
    result = "(" & a & op & b & ")"

proc emit(id: int, rhs: string) =
  echo "func oracle",
    id,
    "(d, a, b, c: openArray[float32]; gain: float32; i: int): float32 {.noinline.} = ",
    rhs
  echo "func kernel",
    id,
    "(d: var openArray[float32]; a, b, c: openArray[float32]; gain: float32) {.simdLoop.} ="
  echo "  for i in 0 ..< d.len: d[i] = ", rhs
  echo "check(\"", rhs, "\", oracle", id, ", kernel", id, ")"

proc main() =
  var state = 0'u32
  for digit in paramStr(1):
    if digit < '0' or digit > '9':
      quit("expected a decimal LOOP_SEED", 2)
    state = state * 10'u32 + uint32(ord(digit) - ord('0'))
  # The first half stays inside the forced native array budget (5 nodes).
  for i in 0 ..< 8:
    emit(i, expression(state, 2, false))
  if paramStr(2) != "small":
    for i in 8 ..< 16:
      emit(i, expression(state, 4, true))
  echo "echo \"differential loops ok\""

main()
