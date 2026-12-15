## An importer of core/state names the reads it named before they moved, and
## not the two that stayed private to the read modules. It does not name a
## read module.
##
## Seen to fail: with `traceKilled` passed on, `declared(traceKilled)` was
## true ("a private read is named"). With `slowDrive` left off the export,
## `declared(slowDrive)` was false ("a read an importer had is gone").

import std/assertions
import viewSEG/core/state

proc main*() =
  ## Checks which read names cross the core/state door.
  doAssert declared(reversedOwnOrRule), "a read an importer had is gone"
  doAssert declared(hasVibProfileInEffect) and declared(vibProfileInEffect),
    "a read an importer had is gone"
  doAssert declared(breaksIndex) and declared(slowDrive), "a read an importer had is gone"
  doAssert declared(shownBreaks), "a read an importer had is gone"
  doAssert declared(SlowPer64) and declared(SlowChunkTraces), "a read an importer had is gone"
  doAssert not declared(traceKilled), "a private read is named"
  doAssert not declared(viewOfPanel), "a private read is named"
  doAssert not declared(readPanels) and not declared(readSurvey), "a read module is named"

when isMainModule:
  main()
