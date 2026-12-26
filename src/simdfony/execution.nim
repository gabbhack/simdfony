## Execution policy for slice operations. Zero value is `autoSelect`.
## Does not import implementations or hardware probes.

type Execution* = enum
  autoSelect  ## Choose automatically. Allows SVE/RVV when available.
  reference   ## Portable indexed reference without CPU probing or explicit ISA paths.
  max128      ## Only fixed-width paths up to 128 bits.
  max256      ## Only fixed-width paths up to 256 bits.
  max512      ## Only fixed-width paths up to 512 bits. Never selects SVE/RVV even at VL <= 512 bits.
