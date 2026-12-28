# EXPECT: undeclared identifier
## V1 width-guessing aliases `U8s`/`F32s` were removed in V2.
import simdfony
import simdfony/packs

discard default(U8s)
