# Canonical V2 test cases shared by CI and baseline QEMU reruns (§10.4).
# Use an explicit list: stale binaries in build/ must not become tests.
test_cases=(
  t1_spans
  t1_checks
  t2_plans
  byte_scans
  utf8_validation
  byte_masks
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

loop_cases=(
  t6/loops_positive
  t6/loops_bindings
  t6/loops_differential
  t6/loops_plans
  t6/loops_noplugin
  t6/loops_ignorestyle
)
test_cases+=("${loop_cases[@]}")
