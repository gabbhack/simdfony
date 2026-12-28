## Opt-in compiler-driven vectorization for simple float32 map loops (§8).
##
## Does NOT re-export root `simdfony` (`execution`, `bytes`, `f32`, `packs`, `blocks`).
## The plugin process runs ONLY when a routine is annotated with `simdLoop` or
## `simdLoopWith`.
import simdfony/execution
import simdfony/packs
from simdfony/private/lanes import laneIndices
import simdfony/private/facts
import simdfony/private/plan
import simdfony/private/validation
import simdfony/private/trusted/[probe, loopops]
import simdfony/private/plugin/[policy, runtime]

## Annotate a void `func` or `proc` whose body is a single `for i in 0 ..< dst.len: dst[i] = expr`.
## Preserves the exact original signature on all targets (including `-d:simdfonyScalable`).
template simdLoop*(body: untyped) {.plugin: "private/plugin/expandloops".}

## Optional explicit-policy companion: generates both the exact original routine `name(...)`
## and a second distinct routine `withName(exec: Execution; ...)` (never overloads of one name).
template simdLoopWith*(withName, body: untyped) {.plugin: "private/plugin/expandloops".}
