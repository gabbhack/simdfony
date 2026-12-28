# MODE: build
# EXPECT: '=dup' is not available
## Forbidden copy of a move-only value must be rejected by Nimony (`=dup` unavailable).
## Late-pass diagnostic caught by `nimony check --fullCheck` (NEXT) and real `n`/`c` builds (PIN & NEXT).

type
  MoveOnlyBytes = object
    lane: byte

proc `=copy`(dest: var MoveOnlyBytes; src: MoveOnlyBytes) {.error.}

proc main() =
  let original = MoveOnlyBytes(lane: 1'u8)
  let other = original
  discard other.lane
  discard original.lane

main()
