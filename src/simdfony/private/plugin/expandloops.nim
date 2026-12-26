## Compiler plugin entrypoint for `simdLoop` and `simdLoopWith`.
## Runs on the build host; leaves all target architecture, backend, and ISA
## compilation decisions to `when` branches in the client module.
import plugins
import simdfony/execution
import simdfony/packs
from simdfony/private/lanes import laneIndices
import simdfony/private/trusted/loopops
import simdfony/private/plugin/[policy, runtime]

include mapspec
include analysis
include codegen

proc expand(n: NifCursor): NifBuilder =
  let parsed = parseMapSpec(n)
  if not parsed.ok:
    return errorTree("simdLoop: " & parsed.errMsg, parsed.errAt)
  let facts = analyzeMap(parsed.spec)
  # Pass both PIN and NEXT-amd64 form decisions to client-side `when`:
  # the plugin host never decides target arch or compiler profile (§8.2).
  let fitsPin = fitsNativeForPolicy(facts, nfpPinBudget)
  let validNextAmd64 = fitsNativeForPolicy(facts, nfpNextAmd64)
  emitLoopModule(parsed.spec, fitsPin, validNextAmd64)

saveTree expand(loadPluginInput())
