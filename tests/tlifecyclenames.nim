## An importer of relaunch, leaveask, defaultproject, surveywork and core/state
## names what it named before the decisions moved, and not the module they moved
## to. A scan of every identifier of src/, `when declared`, against devel, for
## each of those imports: gained none, lost none.
##
## Seen to fail: with `export lifecycle` in place of the named exports,
## `declared(lifecycle)` was true ("the lifecycle module is named"). With one
## exported name dropped, that name was not declared ("a name an importer had
## is gone").

import std/assertions
import utils/[defaultnames, leaveasknames, relaunchnames, statelifenames, surveyleavenames]

proc main*() =
  doAssert relaunchModuleHidden(), "the lifecycle module is named"
  doAssert relaunchHelpersHidden(), "a private new-start helper is named"
  doAssert relaunchNamesKept(), "a name an importer had is gone"
  doAssert leaveaskModuleHidden(), "the lifecycle module is named"
  doAssert leaveaskHelpersHidden(), "a private leave helper is named"
  doAssert leaveaskNamesKept(), "a name an importer had is gone"
  doAssert defaultModuleHidden(), "the lifecycle module is named"
  doAssert defaultNamesKept(), "a name an importer had is gone"
  doAssert surveyLeaveModuleHidden(), "the lifecycle module is named"
  doAssert surveyLeaveNamesKept(), "a name an importer had is gone"
  doAssert stateLifecycleHidden(), "the lifecycle module is named"
  doAssert stateLifecycleKept(), "a name an importer had is gone"

when isMainModule:
  main()
