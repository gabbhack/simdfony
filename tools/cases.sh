# Canonical V2 test cases shared by CI and baseline QEMU reruns (§10.4).
# Use an explicit list: stale binaries in build/ must not become tests.
test_cases=(
  t1_spans
  t1_checks
  t2_plans
  byteScans
  byteMasks
  t4a_filter
  t4b_f32
  t4b_f32_child
  t5_packs
  t5_blocks
  t5_half
  t5_fixed
)
if [[ $(uname -s) == Linux ]]; then
  test_cases+=(guard)
fi
