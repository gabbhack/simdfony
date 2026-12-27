# EXPECT: char does not match constraint
## `char` is not a supported `Pack` lane type.
import simdfony/packs

discard default(Pack[16, char])
