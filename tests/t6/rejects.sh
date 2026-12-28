# Sourced by tools/test.sh for PIN check and NEXT check --fullCheck.
check_reject() {
  local file=$1 expect=$2
  shift 2
  local log="$V2_LOG"
  if v2_run_check "$V2_CACHE" "$file" "$@" >"$log" 2>&1 ||
     ! grep -Fq -- "$expect" "$log"; then
    echo "FAIL: $file $* expected rejection with '$expect'" >&2
    cat "$log" >&2
    exit 1
  fi
}

check_loop_rejects() {
  v2_artifact_paths check host native reject simdLoop
  rm -rf "$V2_CACHE" "$V2_LOG"
  check_reject tests/t6/reject/bare_input.nim                    "simdLoop: span parameter 'src' must be indexed"
  check_reject tests/t6/reject/call_in_expr.nim                  "simdLoop: function calls are not supported"
  check_reject tests/t6/reject/discard_index.nim                 "simdLoop: expected a named loop index"
  check_reject tests/t6/reject/discard_read.nim                  "simdLoop: discard '_' cannot be read"
  check_reject tests/t6/reject/discard_dst_span.nim              "simdLoop: expected a named span"
  check_reject tests/t6/reject/discard_input_span.nim            "simdLoop: expected a named input span"
  check_reject tests/t6/reject/float64_lit.nim                   "simdLoop: untyped float literal requires explicit 'f32 suffix"
  check_reject tests/t6/reject/suffix_f64_lit.nim                "simdLoop: only float32 literals with 'f32 suffix"
  check_reject tests/t6/reject/global_read.nim                   "simdLoop: unknown identifier 'x'"
  check_reject tests/t6/reject/index_value.nim                   "simdLoop: loop index cannot be used as an expression value"
  check_reject tests/t6/reject/many_assigns.nim                  "simdLoop: expected only one assignment"
  check_reject tests/t6/reject/second_mutable.nim                "simdLoop: only the first parameter may be var openArray[float32]"
  check_reject tests/t6/reject/neighbour_plus.nim                "simdLoop: only current index access [i] is supported"
  check_reject tests/t6/reject/neighbour_minus.nim               "simdLoop: only current index access [i] is supported"
  check_reject tests/t6/reject/non_var_dst.nim                   "simdLoop: first argument must be var openArray[float32]"
  check_reject tests/t6/reject/offset_start.nim                  "simdLoop: expected range 0 ..< xs.len"
  check_reject tests/t6/reject/wrong_write_idx.nim               "simdLoop: write only to xs[i]"
  check_reject tests/t6/reject/extra_pragma.nim                  "simdLoop: additional routine pragmas are not supported"
  check_reject tests/t6/reject/shadow_float.nim                  "simdLoop: expected built-in float32"
  check_reject tests/t6/reject/shadow_open_array_seq.nim         "simdLoop: expected built-in openArray[float32]"
  check_reject tests/t6/reject/shadow_open_array_arr.nim         "simdLoop: expected built-in openArray[float32]"
  check_reject tests/t6/reject/index_shadows_param.nim           "simdLoop: loop index cannot shadow a parameter"
  check_reject tests/t6/reject/wrong_param_type.nim              "simdLoop: expected float32 or openArray[float32] input"
  check_reject tests/t6/reject/return_type.nim                   "simdLoop: expected a void routine"
  check_reject tests/t6/reject/generic_routine.nim               "simdLoop: generic routines are not supported"
  check_reject tests/t6/reject/default_param.nim                 "simdLoop: expected plain parameters without defaults"
  check_reject tests/t6/reject/varargs_param.nim                 "simdLoop: varargs parameters are not supported"
  check_reject tests/t6/reject/bad_op.nim                        "simdLoop: only +, -, *, / operators are supported"
  check_reject tests/t6/reject/unary_plus.nim                    "simdLoop: only unary '-' operator is supported"
  check_reject tests/t6/reject/with_same_name.nim                "simdLoop: simdLoopWith name must differ from routine name"
  check_reject tests/t6/reject/with_exec_param.nim               "simdLoop: parameter name 'exec' conflicts with simdLoopWith 'exec' parameter"
  check_reject tests/t6/reject/ignore_style_index_shadow.nim     "simdLoop: loop index cannot shadow a parameter"
  check_reject tests/t6/reject/ignore_style_dup_param.nim        "simdLoop: duplicate parameter name 'gain_val'"
  check_reject tests/t6/reject/ignore_style_with_same_name.nim   "simdLoop: simdLoopWith name must differ from routine name"
  check_reject tests/t6/reject/strict_mode_style_mismatch.nim    "simdLoop: unknown identifier 'gain_val'"
  check_reject tests/t6/reject/strict_mode_style_probe_spoof.nim "simdLoop: unknown identifier 'gain_val'"
  check_reject tests/t6/reject/strict_mode_open_array_style.nim  "simdLoop: first argument must be var openArray[float32]"
  check_reject tests/t6/reject/strict_mode_float32_style.nim     "simdLoop: expected float32 or openArray[float32] input"
  check_reject tests/t6/reject/ignore_style_first_char_case.nim  "simdLoop: unknown identifier 'GainVal'"
  check_reject tests/t6/reject/no_reexport_execution.nim         "undeclared identifier: autoSelect"
  check_reject tests/t6/reject/no_reexport_pack.nim              "undeclared identifier: Pack"
  check_reject tests/t6/reject/nested_routine.nim                "simdLoop: routine must be declared at module scope"
  check_reject tests/t6/reject/nested_block.nim                  "simdLoop: routine must be declared at module scope"
  check_reject tests/t6/reject/index_pragma.nim                  "simdLoop: loop index pragmas are not supported"
  check_reject tests/t6/reject/exported_index.nim                "simdLoop: loop index cannot be exported"
  check_reject tests/t6/reject/exported_dst.nim                  "simdLoop: parameters cannot be exported"
  check_reject tests/t6/reject/exported_param.nim                "simdLoop: parameters cannot be exported"
  check_reject tests/t6/reject/exported_discard.nim              "simdLoop: parameters cannot be exported"
  echo "PASS [$V2_PROFILE] all loop rejection diagnostics"

  local flag
  for flag in Scalable LoopArray LoopFixed LoopScalable; do
    v2_artifact_paths check host native reject "scalar-$flag"
    rm -rf "$V2_CACHE" "$V2_LOG"
    check_reject tests/t6/loops_plans.nim "simdfonyScalar conflicts with" \
      -d:simdfonyScalar "-d:simdfony$flag"
  done
  v2_artifact_paths check arm64 native reject macosx-scalable
  rm -rf "$V2_CACHE" "$V2_LOG"
  check_reject tests/t6/loops_plans.nim "simdfonyScalable requires Linux on arm64" \
    --cpu:arm64 --os:macosx -d:simdfonyScalable
  echo "PASS [$V2_PROFILE] incompatible scalar and scalable targets rejected"
}
