# EXPECT: undeclared field
## `GatherPlan` fields are closed so pre-validated bounds cannot be tampered with.
import simdfony/packs

var plan = default(GatherPlan[2])
plan.indices[1] = -1
