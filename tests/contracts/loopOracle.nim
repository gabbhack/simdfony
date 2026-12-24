## The body of the oracle is a single scalar expression, not a loop the
## native vectorizer could transform in the same way as the unit under test.
import simdfony/multiversion, std/[assertions, syncio]

template check(expr, expected, actual: untyped) {.untyped.} =
  block:
    var x, y, z, before, after = default(array[259, float32])
    for i in 0 ..< x.len:
      x[i] = float32(i mod 9 - 4)
      y[i] = float32(1 shl (i mod 3))
      z[i] = float32(3 - i mod 7)
      before[i] = float32(1 shl ((i+1) mod 3))
    for n in 0 .. 257:
      if n > 65 and n notin 127 .. 129 and n < 255: continue
      for level in scalar .. avx512:
        for same in [false, true]:
          after = before
          var d = after.toOpenArray(1, n)
          if same: actual(d, d, d, d, 2'f32, level)
          else: actual(d, x.toOpenArray(1,n), y.toOpenArray(1,n), z.toOpenArray(1,n), 2'f32, level)
          if after[0] != before[0] or after[n+1] != before[n+1]:
            failedAssertImpl("generated loop overrun: " & expr)
          for i in 1 .. n:
            let value = if same: expected(before, before, before, before, 2'f32, i)
                        else: expected(before, x, y, z, 2'f32, i)
            if after[i] != value:
              echo "n=", n, " i=", i, " ceiling=", level, " aliased=", same, " got=", after[i], " want=", value
              failedAssertImpl("generated loop mismatch: " & expr)
