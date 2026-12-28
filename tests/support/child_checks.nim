## Common child-process checks for tests that also run on RVV without std/posix.
when defined(linux) and defined(arm64) and defined(arm) and not defined(
  nimNativeBackend
):
  {.
    error:
      "Both arm64 and arm are defined. Name the --cc wrapper arm64-cc. A trailing -arm selects the 32-bit lseek64 binding."
  .}

import std/[assertions, cmdline, envvars, osproc, strutils]

proc runChildIfRequested*(run: proc(mode: string, dyn: int) {.nimcall.}): bool =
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

proc checkChildFailures*(
    cases: openArray[(string, string)], positive: string, forbidden = "REACHED"
) =
  if paramCount() >= 1 and paramStr(1) == "--skip-child":
    return
  let runner = getEnv("SIMDFONY_TEST_RUNNER")
  let exe =
    if runner.len > 0:
      runner & " " & quoteShell(paramStr(0))
    else:
      quoteShell(paramStr(0))
  let (okOut, okCode) = runCmd(exe & " --child ok")
  if okCode == 126 and runner.len == 0:
    failedAssertImpl(
      "child exited 126. Under QEMU, set SIMDFONY_TEST_RUNNER to the emulator command " &
        "or pass --skip-child. Output: " & okOut
    )
  if okCode != 0 or positive notin okOut:
    failedAssertImpl("positive child failed: code=" & $okCode & " out=" & okOut)
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    if code != 1:
      failedAssertImpl(mode & ": expected exit 1, got " & $code & " out=" & outp)
    if expected notin outp:
      failedAssertImpl(mode & ": expected '" & expected & "' in: " & outp)
    if forbidden in outp:
      failedAssertImpl(mode & ": reached " & forbidden & " before failure")
