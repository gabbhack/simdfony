# Nimony may check dependencies even for a conditional import. Keep the
# machine declarations themselves unavailable to stock nimsem.
import simdfony/private/accelerate
when arkhamSse2:
  ## AMD64 native only, on the optional compiler patch. Never let a register
  ## cross a Nimony call boundary: Float128 is an internal IR carrier here.
  import simdfony/private/trusted/bitcount

  type Reg {.magic: "Float128".}
  func read(p: ptr byte; off: int): Reg {.instruction: "fldrq".}
  func same(a, b: Reg): Reg {.instruction: "pcmpeqb".}
  func highest(a, b: Reg): Reg {.instruction: "pmaxub".}
  func signs(a: Reg): int32 {.instruction: "pmovmskb".}

  func compareRegisters*(a, b: openArray[byte]; ge: bool): uint64
      {.requires: a.len == b.len and a.len <= 64.} =
    var i = 0
    result = 0'u64
    while i <= a.len - 16:
      {.invariant: i >= 0 and i <= a.len.}
      {.assert: i + 16 <= a.len.}
      # Finish both bounds checks before either register becomes live.
      let p = addr a[i]
      let q = addr b[i]
      let x = read(p, 0)
      let y = read(q, 0)
      if ge:
        let m = highest(x, y)
        let eq = same(m, x)
        let bits = signs(eq)
        result = result or (uint64(bits) shl i)
      else:
        let eq = same(x, y)
        let bits = signs(eq)
        result = result or (uint64(bits) shl i)
      i += 16
    while i < a.len:
      let hit = if ge: a[i] >= b[i] else: a[i] == b[i]
      if hit: result = result or (1'u64 shl i)
      inc i

  template search(name, count: untyped) {.untyped.} =
    func name*(x: openArray[byte]; key: byte): int =
      when count: result = 0
      else: result = -1
      let k = uint64(key) * 0x0101010101010101'u64
      let copy = [k, k]
      when defined(release) and not count:
        let needle = read(cast[ptr byte](addr copy[0]), 0)
      var i = 0
      while i <= x.len - 16:
        {.invariant: i >= 0 and i <= x.len.}
        {.assert: i + 16 <= x.len.}
        let blockBytes = read(addr x[i], 0)
        when defined(release) and not count:
          let equal = same(blockBytes, needle)
          let hits = signs(equal)
        else:
          # countBits may be out of line even in release with --opt:none. Do not retain a vector over calls.
          let localKey = read(cast[ptr byte](addr copy[0]), 0)
          let selected = same(blockBytes, localKey)
          let hits = signs(selected)
        when count:
          result += countBits(uint64(hits))
        else:
          if hits != 0: return i + firstSet(uint64(hits))
        i += 16
      while i < x.len:
        if x[i] == key:
          when count: inc result
          else: return i
        inc i

  search(registerFind, false)
  search(registerCount, true)

  func registerAscii*(x: openArray[byte]): bool =
    var i = 0
    while i <= x.len - 16:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 16 <= x.len.}
      let blockBytes = read(addr x[i], 0)
      let highBits = signs(blockBytes)
      if highBits != 0: return false
      i += 16
    while i < x.len:
      if x[i] >= 128: return false
      inc i
    return true
