## Validate user backend progress once, not once per block.
func positiveWidth*(width: int): int {.inline, requires: width > 0.} = width

# Opt-in checks for backend authors. Keep these out of normal hot loops.
when defined(simdfonyCheckBackend):
  func checkedFirst*(index, width: int): int {.inline, requires: index >= -1 and index < width.} = index
  func checkedCount*(count, width: int): int {.inline, requires: count >= 0 and count <= width.} = count
