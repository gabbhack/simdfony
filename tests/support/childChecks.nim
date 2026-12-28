## Common child-process checks for tests that also run on RVV without std/posix.
import std/[assertions, cmdline, envvars, osproc, strutils]

proc runChildIfRequested*(run: proc(mode: string; dyn: int) {.nimcall.}): bool =
  if paramCount() >= 2 and paramStr(1) == "--child":
    # Keep failing indices and lengths dynamic even in release builds.
    run(paramStr(2), int(paramCount() > 99))
    return true
  false

proc runCmd(cmd: string): (string, int) =
  try:
    result = execCmdEx(cmd)
  except:
    failedAssertImpl("execCmdEx failed: " & cmd)

proc checkChildFailures*(cases: openArray[(string, string)]; positive = ""; forbidden = "REACHED") =
  if paramCount() >= 1 and paramStr(1) == "--skip-child": return
  let runner = getEnv("SIMDFONY_TEST_RUNNER")
  let exe = if runner.len > 0: runner & " " & quoteShell(paramStr(0)) else: quoteShell(paramStr(0))
  if positive.len > 0:
    let (outp, code) = runCmd(exe & " --child ok")
    if code != 0 or positive notin outp:
      failedAssertImpl("positive child failed: code=" & $code & " out=" & outp)
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    if code != 1: failedAssertImpl(mode & ": expected exit 1, got " & $code & " out=" & outp)
    if expected notin outp: failedAssertImpl(mode & ": expected '" & expected & "' in: " & outp)
    if forbidden in outp: failedAssertImpl(mode & ": reached " & forbidden & " before failure")
