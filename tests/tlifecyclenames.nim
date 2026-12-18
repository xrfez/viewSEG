## An importer of relaunch, leaveask, defaultproject and surveywork, and of
## core/state, names what it named before the decisions moved, and not the
## module they moved to. It checks a fixed list of names through each old
## module and through core/state, not every identifier of src/. The project
## open cycle is the same: the three names a window already had, not the flow
## and not the routines that stayed private to it.
##
## Seen to fail: with `export lifecycle` in place of the named exports,
## `declared(lifecycle)` was true ("the lifecycle module is named"). With one
## exported name dropped, that name was not declared ("a name an importer had
## is gone"). With `openDefault` passed on, `declared(openDefault)` was true
## ("a project-flow helper is named"). With `askBeforeLeaving` left off the
## export, that name was not declared ("a project-flow name an importer had
## is gone"). With `from app/lifecycle import` in core/state followed by
## `export commandDisposition`, it was declared ("a lifecycle decision is named");
## with `closeProject` passed on, "a project-flow helper is named". With
## `export inbox` passing everything on, `declared(drainForShutdown)` was true
## ("the shutdown drain is named").
## With the shutdown drain still exported by `inbox` but excluded by `state`,
## both qualified calls compiled ("shutdown drain visible through inbox true,
## through state.inbox true").

## Passing `switchDisposition` through the state failed the switch visibility check.

import std/assertions
import viewSEG/core/state
import utils/[defaultnames, leaveasknames, projectflownames, relaunchnames, statelifenames,
  surveyleavenames]

proc main*() =
  ## Checks the lifecycle names exposed to importers of the state and its older modules.
  doAssert not (declared(switchDisposition) or declared(SwitchDisposition) or
    declared(swStay) or declared(swLeave) or declared(swUserRecords) or declared(swFirstOpen) or
    declared(swFirstNew) or declared(swReplaceOpen) or declared(swReplaceNew)),
    "a switch decision is named"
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
  doAssert stateDecisionsHidden(), "a lifecycle decision is named"
  doAssert stateShutdownDrainHidden(), "the shutdown drain is named"
  checkQualifiedDrains()
  doAssert projectFlowHidden(), "the project flow is named"
  doAssert projectFlowHelpersHidden(), "a project-flow helper is named"
  doAssert projectFlowNamesKept(), "a project-flow name an importer had is gone"

when isMainModule:
  main()
