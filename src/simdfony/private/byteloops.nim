template findLoop(t, xs, key, equals: untyped) {.untyped.} =
  ## Return the first matching zero-based index, or -1.
  let w = lanes(t)
  let needle = splat(t, key)
  var i = 0
  while i <= xs.len - w:
    let j = firstTrue(equals(load(t, xs, i), needle))
    if j >= 0: return i + j
    i += w
  while i < xs.len:
    if xs[i] == key: return i
    inc i
  return -1

template countLoop(t, xs, key, equals: untyped) {.untyped.} =
  let w = lanes(t)
  let needle = splat(t, key)
  result = 0
  var i = 0
  while i <= xs.len - w:
    result += countTrue(equals(load(t, xs, i), needle))
    i += w
  while i < xs.len:
    if xs[i] == key: inc result
    inc i

template asciiLoop(t, xs, greaterEqual: untyped) {.untyped.} =
  let w = lanes(t)
  let limit = splat(t, 128'u8)
  var i = 0
  while i <= xs.len - w:
    if any(greaterEqual(load(t, xs, i), limit)): return false
    i += w
  while i < xs.len:
    if xs[i] >= 128: return false
    inc i
  return true
