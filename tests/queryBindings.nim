import simdfony, std/assertions

# Neither final comparison in the untyped query templates belongs to the caller.
func `<=`(a, b: int): bool = false
func `<`(a, b: int): bool = true
let data = [1'u8]
let hasOne = simdAnyIt(U8s, data, x): x.ne(U8s.zero)
let allZero = simdAllIt(U8s, data, x): x.eq(U8s.zero)
assert hasOne, "operator captured by simdAnyIt"
assert not allZero, "operator captured by simdAllIt"
