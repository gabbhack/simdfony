## Base trusted float32 kernel primitives (§4.2, §6.3).
## Imports ONLY `std/assertions` and `private/facts` (never `execution`, `plan`,
## `probe`, or public modules). Never constructs element addresses on empty spans.
import std/assertions
import simdfony/private/facts

when hasMultiX86:
  func rawAxpySse2(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_sse2", header: "${path}/f32ops.h".}
  func rawAxpyAvx2(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_avx2", header: "${path}/f32ops.h".}
  func rawAxpyAvx2Fma(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_avx2_fma", header: "${path}/f32ops.h".}
  func rawAxpyAvx512(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_avx512", header: "${path}/f32ops.h".}

  func rawDotSse2(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_sse2", header: "${path}/f32ops.h".}
  func rawDotAvx2(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_avx2", header: "${path}/f32ops.h".}
  func rawDotAvx2Fma(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_avx2_fma", header: "${path}/f32ops.h".}
  func rawDotAvx512(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_avx512", header: "${path}/f32ops.h".}

  func axpySse2*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpySse2(addr y[0], addr x[0], a, csize_t(n))

  func axpyAvx2*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpyAvx2(addr y[0], addr x[0], a, csize_t(n))

  func axpyAvx2Fma*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpyAvx2Fma(addr y[0], addr x[0], a, csize_t(n))

  func axpyAvx512*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpyAvx512(addr y[0], addr x[0], a, csize_t(n))

  func dotSse2*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotSse2(addr x[0], addr y[0], csize_t(n))

  func dotAvx2*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotAvx2(addr x[0], addr y[0], csize_t(n))

  func dotAvx2Fma*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotAvx2Fma(addr x[0], addr y[0], csize_t(n))

  func dotAvx512*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotAvx512(addr x[0], addr y[0], csize_t(n))

when hasCNeon:
  func rawAxpyNeon(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_neon", header: "${path}/f32ops.h".}
  func rawDotNeon(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_neon", header: "${path}/f32ops.h".}

  func axpyNeon*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpyNeon(addr y[0], addr x[0], a, csize_t(n))

  func dotNeon*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotNeon(addr x[0], addr y[0], csize_t(n))

when hasCSve:
  {.passC: "-DSF_ENABLE_SVE".}

  func rawAxpySve(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_sve", header: "${path}/f32ops.h".}
  func rawDotSve(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_sve", header: "${path}/f32ops.h".}

  func axpySve*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpySve(addr y[0], addr x[0], a, csize_t(n))

  func dotSve*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotSve(addr x[0], addr y[0], csize_t(n))

when hasCRvv:
  func rawAxpyRvv(
    y, x: ptr float32, a: float32, n: csize_t
  ) {.importc: "sf_axpy_rvv", header: "${path}/f32ops.h".}
  func rawDotRvv(
    x, y: ptr float32, n: csize_t
  ): float32 {.importc: "sf_dot_rvv", header: "${path}/f32ops.h".}

  func axpyRvv*(
      y: var openArray[float32], x: openArray[float32], a: float32
  ) {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return
    rawAxpyRvv(addr y[0], addr x[0], a, csize_t(n))

  func dotRvv*(x, y: openArray[float32]): float32 {.inline.} =
    let n = system.len(x)
    if system.`!=`(n, system.len(y)):
      failedAssertImpl("Simdfony: length-mismatch")
    if system.`==`(n, 0):
      return 0.0'f32
    rawDotRvv(addr x[0], addr y[0], csize_t(n))

when flagNativeBackend and not flagScalar and currentArch == archAmd64:
  when flagRelease:
    # Keep Float128 registers strictly local and take bases before creating them.
    type Reg {.magic: "Float128".}
    func read(p: ptr float32, off: int): Reg {.instruction: "fldrq".}
    func write(p: ptr float32, off: int, a: Reg) {.instruction: "fstrq".}
    func add(a, b: Reg, bits: int): Reg {.instruction: "vfadd".}
    func mul(a, b: Reg, bits: int): Reg {.instruction: "vfmul".}
    func dup(a: float32, bits: int): Reg {.instruction: "vdup".}
    func sum(a: Reg, bits: int): float32 {.instruction: "vaddv".}

    func axpyNative4*(y: var openArray[float32], x: openArray[float32], a: float32) =
      var i = 0
      let n = system.len(x)
      if system.`!=`(n, system.len(y)):
        failedAssertImpl("Simdfony: length-mismatch")
      if n >= 4:
        let px = cast[ptr UncheckedArray[float32]](addr x[0])
        let py = cast[ptr UncheckedArray[float32]](addr y[0])
        let scale = dup(a, 32)
        while i <= n - 4:
          let vx = read(addr px[i], 0)
          let vy = read(addr py[i], 0)
          let p = mul(vx, scale, 32)
          let z = add(vy, p, 32)
          write(addr py[i], 0, z)
          i += 4
      while i < n:
        let xi = x[i]
        let yi = y[i]
        y[i] = yi + a * xi
        inc i

    func dotNative4*(x, y: openArray[float32]): float32 =
      var i = 0
      let n = system.len(x)
      if system.`!=`(n, system.len(y)):
        failedAssertImpl("Simdfony: length-mismatch")
      if n >= 4:
        let px = cast[ptr UncheckedArray[float32]](addr x[0])
        let py = cast[ptr UncheckedArray[float32]](addr y[0])
        var acc = dup(0.0'f32, 32)
        while i <= n - 4:
          let vx = read(addr px[i], 0)
          let vy = read(addr py[i], 0)
          let p = mul(vx, vy, 32)
          acc = add(acc, p, 32)
          i += 4
        result = sum(acc, 32)
      else:
        result = 0.0'f32
      while i < n:
        result = result + x[i] * y[i]
        inc i
  else:
    func axpyNative4*(y: var openArray[float32], x: openArray[float32], a: float32) =
      let n = system.len(x)
      if system.`!=`(n, system.len(y)):
        failedAssertImpl("Simdfony: length-mismatch")
      var i = 0
      while i < n:
        let xi = x[i]
        let yi = y[i]
        y[i] = yi + a * xi
        inc i

    func dotNative4*(x, y: openArray[float32]): float32 =
      let n = system.len(x)
      if system.`!=`(n, system.len(y)):
        failedAssertImpl("Simdfony: length-mismatch")
      result = 0.0'f32
      var i = 0
      while i < n:
        result = result + x[i] * y[i]
        inc i
