# Shared by the build matrix and the rerun on a baseline virtual CPU.
# Use an explicit list: stale binaries in build/ must not become tests.
test_cases=(comparisons core laneImports arithmeticBindings laneops rounding half iteration activePacks blocks compaction collections checkedReads checkedWrites numericPolicies backendContracts moveOnlyBackend forbiddenBindings kernels runtime multiversion pluginbindings signatures unused)
test_cases+=(indexBindings loopInputs bytePredicates)
if [[ $(uname -s) == Linux ]]; then test_cases+=(guard); fi
test_cases+=(forwarded queryBindings)
