## T4b child-process `-d:noAssertions` failure tests for `simdfony/f32` (§5.1, §10.1).
## Separated from `tests/t4b_f32.nim` so `t4b_f32.nim` has zero `std/osproc`/`std/posix`
## dependency and compiles natively on `--cpu:riscv64` as well as x86-64 and arm64.
##
## Verifies exit code 1 + `[Assertion Failure] Simdfony: <code>` with zero post-call
## markers across A2 partial-overlap (all 5 Execution policies + reversed + wide 64)
## and `length-mismatch` (including priority over overlap) even under `-d:noAssertions`.
import std/[assertions, cmdline, envvars, osproc, strutils, syncio]
import simdfony/[execution, f32]

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc runChild(mode: string) =
  var buf = default(array[80, float32])
  var other = default(array[80, float32])
  for i in 0 ..< buf.len:
    buf[i] = float32(i + 1)
    other[i] = float32(100 + i)
  let dynOffset = if paramCount() > 99: 1 else: 0
  let n5 = 5 + dynOffset
  let n64 = 64 + dynOffset

  case mode
  of "ok":
    axpy(buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 1), 2.0'f32)
    let d = dotFast(buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 1))
    echo "AFTER_CALL_MARKER ", d
  # A2 partial overlap reproducer across axpy + all 5 Execution modes
  of "a2-auto":
    axpy(buf.toOpenArray(1, n5), buf.toOpenArray(0, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-with-auto":
    axpyWith(autoSelect, buf.toOpenArray(1, n5), buf.toOpenArray(0, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-with-ref":
    axpyWith(reference, buf.toOpenArray(1, n5), buf.toOpenArray(0, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-with-128":
    axpyWith(max128, buf.toOpenArray(1, n5), buf.toOpenArray(0, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-with-256":
    axpyWith(max256, buf.toOpenArray(1, n5), buf.toOpenArray(0, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-with-512":
    axpyWith(max512, buf.toOpenArray(1, n5), buf.toOpenArray(0, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-reversed":
    axpyWith(autoSelect, buf.toOpenArray(0, n5 - 1), buf.toOpenArray(1, n5), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "a2-wide-64":
    axpyWith(
      max512, buf.toOpenArray(7, 7 + n64 - 1), buf.toOpenArray(0, n64 - 1), 1.0'f32
    )
    echo "AFTER_CALL_MARKER"
  # Length mismatch across all f32 panicking entry points
  of "len-axpy":
    axpy(buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 2), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "len-axpy-overlap-priority":
    # Both unequal length AND partial overlap -> MUST report length-mismatch
    axpyWith(autoSelect, buf.toOpenArray(0, n5), buf.toOpenArray(1, n5 - 1), 1.0'f32)
    echo "AFTER_CALL_MARKER"
  of "len-dotfast":
    discard dotFast(buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 2))
    echo "AFTER_CALL_MARKER"
  of "len-dotfast-ref":
    discard
      dotFastWith(reference, buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 2))
    echo "AFTER_CALL_MARKER"
  of "len-dotfast-512":
    discard
      dotFastWith(max512, buf.toOpenArray(0, n64 - 1), other.toOpenArray(0, n64 - 2))
    echo "AFTER_CALL_MARKER"
  of "len-dotordered":
    discard dotOrdered(buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 2))
    echo "AFTER_CALL_MARKER"
  of "len-dotwide":
    discard dotWide(buf.toOpenArray(0, n5 - 1), other.toOpenArray(0, n5 - 2))
    echo "AFTER_CALL_MARKER"
  else:
    failedAssertImpl("unknown child mode: " & mode)

proc runCmd(cmd: string): (string, int) =
  try:
    result = execCmdEx(cmd)
  except:
    failedAssertImpl("execCmdEx raised unexpectedly for: " & cmd)

proc testChildFailures(runnerPrefix: string) =
  let baseExe = quoteShell(paramStr(0))
  let exe =
    if runnerPrefix.len > 0:
      runnerPrefix & " " & baseExe
    else:
      baseExe

  let (okOut, okCode) = runCmd(exe & " --child ok")
  must(okCode == 0, "positive control failed: " & okOut)
  must("AFTER_CALL_MARKER" in okOut, "positive control missing marker: " & okOut)

  const cases = [
    ("a2-auto", "Simdfony: span-overlap"),
    ("a2-with-auto", "Simdfony: span-overlap"),
    ("a2-with-ref", "Simdfony: span-overlap"),
    ("a2-with-128", "Simdfony: span-overlap"),
    ("a2-with-256", "Simdfony: span-overlap"),
    ("a2-with-512", "Simdfony: span-overlap"),
    ("a2-reversed", "Simdfony: span-overlap"),
    ("a2-wide-64", "Simdfony: span-overlap"),
    ("len-axpy", "Simdfony: length-mismatch"),
    ("len-axpy-overlap-priority", "Simdfony: length-mismatch"),
    ("len-dotfast", "Simdfony: length-mismatch"),
    ("len-dotfast-ref", "Simdfony: length-mismatch"),
    ("len-dotfast-512", "Simdfony: length-mismatch"),
    ("len-dotordered", "Simdfony: length-mismatch"),
    ("len-dotwide", "Simdfony: length-mismatch"),
  ]
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    must(code == 1, "mode " & mode & ": expected exit 1, got " & $code & " out=" & outp)
    must(expected in outp, "mode " & mode & ": expected '" & expected & "' in: " & outp)
    must(
      "AFTER_CALL_MARKER" notin outp, "mode " & mode & ": reached code after failure"
    )

if paramCount() >= 2 and paramStr(1) == "--child":
  runChild(paramStr(2))
else:
  let runnerPrefix =
    if paramCount() >= 2 and paramStr(1) == "--runner":
      paramStr(2)
    else:
      getEnv("SIMDFONY_TEST_RUNNER")
  testChildFailures(runnerPrefix)
  echo "t4b_f32_child ok (positive control + 15 A2/length-mismatch child-process failure checks)"
