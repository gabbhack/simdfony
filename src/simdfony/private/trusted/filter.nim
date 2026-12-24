## Typed entry point for the complete byte filter. Do not pass an address
## for an empty span or allow a requested shape to imply ISA permission.
import capabilities
import simdfony/private/policy
import std/assertions

when x86Kernels:
  func remove64(dst: ptr byte; n: csize_t; key: byte): csize_t
    {.importc: "sf_remove64", header: "${path}/filter.h".}

  func tryFilter64*(xs: var openArray[byte]; key: byte): int {.inline.} =
    ## Return -1 without mutation if no specialized kernel applies.
    if xs.len < filterBlock or filterPlan(usableFeatures(), xs.len) != packed64: return -1
    let n = remove64(addr xs[0], csize_t(xs.len), key)
    if n > csize_t(xs.len): failedAssertImpl("Simdfony: invalid filter prefix")
    int(n)
