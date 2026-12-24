## Opt-in byte predicate experiment. Does not change the generic collections.
import simdfony/private/filterloops
import simdfony/private/trusted/predicates

template simdFilter*(body: untyped) {.plugin: "private/expandfilter".}
