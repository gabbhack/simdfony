import deps/forwardBase, std/assertions

func identity[T: Lane](x: T): T = x
assert identity(1'u8) == 1'u8
assert U8x16.iota[5] == 5'u8
assert width() > 0
