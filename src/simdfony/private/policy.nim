## Pure, operation-specific choices. No caller-supplied feature set can grant
## permission to execute a target: the trusted entry points supply it.
import trusted/capabilities

const filterBlock* = 64

type FilterPlan* = enum linear, packed64

func filterPlan*(cpu: CpuFeatures; length: int): FilterPlan {.inline.} =
  if length >= filterBlock and avx512vbmi2 in cpu: packed64
  else: linear

func fixedBytes*(cpu: CpuFeatures): int {.inline.} =
  if avx512bw in cpu: 64
  elif avx2Support in cpu: 32
  else: 16
