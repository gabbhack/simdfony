# Signatures match, results violate the backend contract.
import simdfony, std/[syncio, cmdline]
type
  External = distinct byte
  Predicate = distinct bool
func lanes(_: typedesc[External]): int =
  when defined(simdfonyCheckBackend): 1
  else: 0
func load(_: typedesc[External]; x: openArray[byte]; i: int): External = External(0)
func splat(_: typedesc[External]; k: byte): External = External(k)
func eq(a, b: External): Predicate = Predicate(false)
func countTrue(p: Predicate): int = 2
func firstTrue(p: Predicate): int = 1
if paramStr(1) == "find": echo External.findByte([1'u8], 7'u8)
else: echo External.countByte([1'u8], 7'u8)
