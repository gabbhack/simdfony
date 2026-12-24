# Keep each loop inside the selected target, not in an out-of-line
# instantiation compiled for the baseline ISA.
template axpyLoop(t, y, x, a: untyped) {.untyped.} =
  let w = positiveWidth(lanes(t))
  let scale = splat(t, a)
  var i = 0
  while i <= x.len - w:
    store(y, i, load(t, y, i) + load(t, x, i) * scale)
    i += w
  while i < x.len:
    y[i] = y[i] + x[i] * a
    inc i

template dotLoop(t, x, y: untyped) {.untyped.} =
  let w = positiveWidth(lanes(t))
  var acc = splat(t, 0'f32)
  var i = 0
  while i <= x.len - w:
    acc = acc + load(t, x, i) * load(t, y, i)
    i += w
  result = reduceAdd(acc)
  while i < x.len:
    result = result + x[i] * y[i]
    inc i
