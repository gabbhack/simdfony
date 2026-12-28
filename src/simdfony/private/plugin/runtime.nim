## Client-side runtime helpers and dispatch glue bound via `bindSym` by simdLoop.
## All comparisons, arithmetic, and span operations are module-bound here so
## hostile overloads in the calling module cannot hijack loop execution.
import simdfony/execution
import simdfony/packs
import simdfony/private/facts
import simdfony/private/plan
import simdfony/private/validation
import simdfony/private/trusted/probe
import simdfony/private/plugin/policy

template requireFloat32*(lane, span: typedesc) {.untyped.} =
  when not (lane is system.float32):
    {.error: "simdLoop: expected built-in float32".}
  elif not (span is system.openArray[system.float32]):
    {.error: "simdLoop: expected built-in openArray[float32]".}

template failStyleCheck*(msg: static[string]) {.untyped.} =
  {.error: msg.}

func requireSameSpanLen*(dst, src: openArray[float32]) {.inline.} =
  requireSameLen(system.len(dst), system.len(src))

func requireSpanNoOverlap*(dst, src: openArray[float32]) {.inline.} =
  requireNoPartialOverlap(dst, src)

func isEmptySpan*(dst: openArray[float32]): bool {.inline.} =
  system.`==`(system.len(dst), 0)

# --- Unified fixed-width full-block + tail helpers ---

func hasFullBlock*[N: static[int]](
    V: typedesc[Pack[N, float32]], dst: openArray[float32], offset: int
): bool {.inline.} =
  system.`<=`(offset, system.`-`(system.len(dst), N))

func advanceBlock*[N: static[int]](
    V: typedesc[Pack[N, float32]], offset: var int
) {.inline.} =
  offset = system.`+`(offset, N)

func fullBlockLoad*[N: static[int]](
    V: typedesc[Pack[N, float32]], src: openArray[float32], offset: int
): Pack[N, float32] {.inline.} =
  V.load(src, offset)

func fullBlockStore*[N: static[int]](
    V: typedesc[Pack[N, float32]],
    dst: var openArray[float32],
    offset: int,
    val: Pack[N, float32],
) {.inline.} =
  dst.store(offset, val)

func hasTail*[N: static[int]](
    V: typedesc[Pack[N, float32]], dst: openArray[float32], offset: int
): bool {.inline.} =
  system.`<`(offset, system.len(dst))

func partBlockLoad*[N: static[int]](
    V: typedesc[Pack[N, float32]], src: openArray[float32], offset: int
): Pack[N, float32] {.inline.} =
  V.loadPart(src, offset).value

func partBlockStore*[N: static[int]](
    V: typedesc[Pack[N, float32]],
    dst: var openArray[float32],
    offset: int,
    val: Pack[N, float32],
) {.inline.} =
  dst.storePart(offset, val, system.`-`(system.len(dst), offset))

# --- Runtime map dispatch using pure plan.chooseMap + needsMapProbe ---

func resolveMapPath*(
    exec: Execution, length: int, preferIndexed: static[bool]
): MapPath {.inline.} =
  when isScalarPlan or isArrayPlan:
    mapIndexed
  elif isFixedPlan:
    if system.`==`(exec, reference) or system.`<=`(length, 0):
      return mapIndexed
    let effExec = if system.`==`(exec, autoSelect): max512 else: exec
    let cpu =
      if needsMapProbe(currentBuild, effExec, length, false):
        probeCpu()
      else:
        {}
    chooseMap(currentBuild, cpu, effExec, length, false)
  elif isScalablePlan:
    if system.`==`(exec, reference) or system.`<=`(length, 0):
      return mapIndexed
    if allowsScalable(exec):
      when hasCSve:
        if hasSve(probeCpu()):
          return mapSve
      elif hasCRvv:
        return mapRvv
    let effExec = if system.`==`(exec, autoSelect): max512 else: exec
    let cpu =
      if needsMapProbe(currentBuild, effExec, length, false):
        probeCpu()
      else:
        {}
    chooseMap(currentBuild, cpu, effExec, length, false)
  else:
    let cpu =
      if needsMapProbe(currentBuild, exec, length, preferIndexed):
        probeCpu()
      else:
        {}
    chooseMap(currentBuild, cpu, exec, length, preferIndexed)

func resolveMapPathForSpan*(
    exec: Execution, dst: openArray[float32], preferIndexed: static[bool]
): MapPath {.inline.} =
  resolveMapPath(exec, system.len(dst), preferIndexed)

template dispatchMap*(
    exec, dst, fits, oneCall, baseCall, midCall, wideCall, scalableCall: untyped
) {.untyped.} =
  case resolveMapPathForSpan(exec, dst, fits)
  of mapIndexed:
    oneCall
  of mapFixed4:
    baseCall
  of mapFixed8:
    when wideLoops: midCall else: baseCall
  of mapFixed16:
    when wideLoops: wideCall else: baseCall
  of mapSve, mapRvv:
    when scalableLoops: scalableCall else: baseCall
