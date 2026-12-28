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
  check_reject tests/t6/reject/bareInput.nim           "simdLoop: span parameter 'src' must be indexed"
  check_reject tests/t6/reject/callInExpr.nim          "simdLoop: function calls are not supported"
  check_reject tests/t6/reject/discardIndex.nim        "simdLoop: expected a named loop index"
  check_reject tests/t6/reject/discardRead.nim         "simdLoop: discard '_' cannot be read"
  check_reject tests/t6/reject/discardDstSpan.nim      "simdLoop: expected a named span"
  check_reject tests/t6/reject/discardInputSpan.nim    "simdLoop: expected a named input span"
  check_reject tests/t6/reject/float64Lit.nim          "simdLoop: untyped float literal requires explicit 'f32 suffix"
  check_reject tests/t6/reject/suffixF64Lit.nim        "simdLoop: only float32 literals with 'f32 suffix"
  check_reject tests/t6/reject/globalRead.nim          "simdLoop: unknown identifier 'x'"
  check_reject tests/t6/reject/indexValue.nim          "simdLoop: loop index cannot be used as an expression value"
  check_reject tests/t6/reject/manyAssigns.nim         "simdLoop: expected only one assignment"
  check_reject tests/t6/reject/secondMutable.nim       "simdLoop: only the first parameter may be var openArray[float32]"
  check_reject tests/t6/reject/neighbourPlus.nim       "simdLoop: only current index access [i] is supported"
  check_reject tests/t6/reject/neighbourMinus.nim      "simdLoop: only current index access [i] is supported"
  check_reject tests/t6/reject/nonVarDst.nim           "simdLoop: first argument must be var openArray[float32]"
  check_reject tests/t6/reject/offsetStart.nim         "simdLoop: expected range 0 ..< xs.len"
  check_reject tests/t6/reject/wrongWriteIdx.nim       "simdLoop: write only to xs[i]"
  check_reject tests/t6/reject/extraPragma.nim         "simdLoop: additional routine pragmas are not supported"
  check_reject tests/t6/reject/shadowFloat.nim         "simdLoop: expected built-in float32"
  check_reject tests/t6/reject/shadowOpenArraySeq.nim  "simdLoop: expected built-in openArray[float32]"
  check_reject tests/t6/reject/shadowOpenArrayArr.nim  "simdLoop: expected built-in openArray[float32]"
  check_reject tests/t6/reject/indexShadowsParam.nim   "simdLoop: loop index cannot shadow a parameter"
  check_reject tests/t6/reject/wrongParamType.nim      "simdLoop: expected float32 or openArray[float32] input"
  check_reject tests/t6/reject/returnType.nim          "simdLoop: expected a void routine"
  check_reject tests/t6/reject/genericRoutine.nim      "simdLoop: generic routines are not supported"
  check_reject tests/t6/reject/defaultParam.nim        "simdLoop: expected plain parameters without defaults"
  check_reject tests/t6/reject/varargsParam.nim        "simdLoop: varargs parameters are not supported"
  check_reject tests/t6/reject/badOp.nim               "simdLoop: only +, -, *, / operators are supported"
  check_reject tests/t6/reject/unaryPlus.nim           "simdLoop: only unary '-' operator is supported"
  check_reject tests/t6/reject/withSameName.nim        "simdLoop: simdLoopWith name must differ from routine name"
  check_reject tests/t6/reject/withExecParam.nim       "simdLoop: parameter name 'exec' conflicts with simdLoopWith 'exec' parameter"
  check_reject tests/t6/reject/ignoreStyleIndexShadow.nim  "simdLoop: loop index cannot shadow a parameter"
  check_reject tests/t6/reject/ignoreStyleDupParam.nim     "simdLoop: duplicate parameter name 'gain_val'"
  check_reject tests/t6/reject/ignoreStyleWithSameName.nim "simdLoop: simdLoopWith name must differ from routine name"
  check_reject tests/t6/reject/strictModeStyleMismatch.nim "simdLoop: unknown identifier 'gain_val'"
  check_reject tests/t6/reject/strictModeStyleProbeSpoof.nim "simdLoop: unknown identifier 'gain_val'"
  check_reject tests/t6/reject/strictModeOpenArrayStyle.nim "simdLoop: first argument must be var openArray[float32]"
  check_reject tests/t6/reject/strictModeFloat32Style.nim "simdLoop: expected float32 or openArray[float32] input"
  check_reject tests/t6/reject/ignoreStyleFirstCharCase.nim "simdLoop: unknown identifier 'GainVal'"
  check_reject tests/t6/reject/noReexportExecution.nim "undeclared identifier: autoSelect"
  check_reject tests/t6/reject/noReexportPack.nim      "undeclared identifier: Pack"
  check_reject tests/t6/reject/nestedRoutine.nim       "simdLoop: routine must be declared at module scope"
  check_reject tests/t6/reject/nestedBlock.nim         "simdLoop: routine must be declared at module scope"
  check_reject tests/t6/reject/indexPragma.nim         "simdLoop: loop index pragmas are not supported"
  check_reject tests/t6/reject/exportedIndex.nim       "simdLoop: loop index cannot be exported"
  check_reject tests/t6/reject/exportedDst.nim         "simdLoop: parameters cannot be exported"
  check_reject tests/t6/reject/exportedParam.nim       "simdLoop: parameters cannot be exported"
  check_reject tests/t6/reject/exportedDiscard.nim     "simdLoop: parameters cannot be exported"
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
