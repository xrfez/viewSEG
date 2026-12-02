## `shotValid` reads a shot log's status cell as valid or not.
##
## Seen to fail: with `shotValid` a stub that returns true, `invalidCells`
## fails on "0".
import std/assertions
import viewSEG/core/jobrows

proc main*() =
  block validCells:
    for c in ["1", "good", "GOOD", "Good", ""]:
      doAssert shotValid(c, true), "valid: '" & c & "'"

  block invalidCells:
    for c in ["0", "void", "VOID", "Void", "bad", "BAD", "1.0", "yes", "ok", "2", " "]:
      doAssert not shotValid(c, true), "invalid: '" & c & "'"

  block noStatusColumn:
    for c in ["0", "void", "bad", "yes", "", "1"]:
      doAssert shotValid(c, false), "no column: '" & c & "'"

  echo "tshotvalid ok"

when isMainModule:
  main()
