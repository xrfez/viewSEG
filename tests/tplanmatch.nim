## The two percentages a failed plan match says (`percentsSaid`): one decimal each, and more
## decimals while they would read the same though they are not equal.
##
## Seen to fail: with the extra decimals left out (the loop condition `digits < 4` made
## `digits < 1`), 1.0491 against a limit of 1 read "1 % ... limit 1 %".

import std/assertions
import viewSEG/core/vibanalysis/planmatch

proc main*() =
  block differentAtOneDecimal:
    doAssert percentsSaid(4.1, 1.0) == ("4.1", "1")
  block sameAtOneDecimalGetsMore:
    let (a, b) = percentsSaid(1.0491, 1.0)
    doAssert a == "1.05" and b == "1", a & " / " & b
  block equalStaysShort:
    doAssert percentsSaid(1.0, 1.0) == ("1", "1")

  echo "tplanmatch: ok"

when isMainModule:
  main()
