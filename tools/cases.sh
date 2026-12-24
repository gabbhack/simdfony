# Shared by the build matrix and the rerun on a baseline virtual CPU.
# Use an explicit list: stale binaries in build/ must not become tests.
test_cases=(comparisons core arithmeticBindings laneops rounding half iteration blocks backendContracts kernels runtime multiversion pluginbindings signatures unused)
test_cases+=(indexBindings)
if [[ $(uname -s) == Linux ]]; then test_cases+=(guard); fi
