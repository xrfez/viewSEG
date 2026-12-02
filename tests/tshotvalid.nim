## `shotValid` reads a shot log's status cell as valid or not, by the
## constants of `jobrows`.
##
## Seen to fail: with the stub `shotValid` returning true, `notValidWords`
## fails on "0". With "bad" also put in `ValidStatusWords`, `noOverlap` fails.
import std/[assertions, strutils]
import viewSEG/core/jobrows

proc main*() =
  block noOverlap:
    for v in ValidStatusWords:
      for n in NotValidStatusWords:
        doAssert cmpIgnoreCase(v, n) != 0, "in both lists: " & v

  block validWords:
    for w in ValidStatusWords:
      for c in [w, w.toUpperAscii, w.capitalizeAscii]:
        doAssert shotValid(c, true), "valid: '" & c & "'"

  block notValidWords:
    for w in NotValidStatusWords:
      for c in [w, w.toUpperAscii, w.capitalizeAscii]:
        doAssert not shotValid(c, true), "not valid: '" & c & "'"

  block unknownAndBlank:
    for c in ["1.0", "yes", "ok", "2", "goodx", " "]:
      doAssert shotValid(c, true) == UnknownStatusValid, "unknown: '" & c & "'"
    doAssert shotValid("", true) == BlankStatusValid

  block noStatusColumn:
    for c in ["0", "void", "bad", "yes", "", "1"]:
      doAssert shotValid(c, false), "no column: '" & c & "'"

  echo "tshotvalid ok"

when isMainModule:
  main()
