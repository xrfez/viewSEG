## Names an importer of the new-start module can declare.

import viewSEG/core/app/relaunch

proc relaunchModuleHidden*(): bool =
  ## The module the decision lives in is not passed on.
  not declared(lifecycle)

proc relaunchHelpersHidden*(): bool =
  ## The helpers that were private stay unnamed.
  not declared(placeWords) and not declared(restartWords) and not declared(RelaunchSource)

proc relaunchNamesKept*(): bool =
  ## The names an importer of the new-start module already had.
  declared(CloseProjectHelp) and declared(ProjectOption) and declared(ProjectByAgentOption) and
    declared(FullscreenOption) and declared(StartRequest) and declared(StartPath) and
    declared(StartChoice) and declared(Relaunch) and declared(CarriedOn) and
    declared(chooseStartProject) and declared(on) and declared(turn) and declared(wanted) and
    declared(dir) and declared(by) and declared(startsAgainWords) and declared(notStartedWords) and
    declared(request) and declared(makeFor) and declared(replyBeforeOpen) and declared(
        inspected) and
    declared(checkedOpen) and declared(finishOpenReply) and declared(tookMade) and declared(
        made) and
    declared(relaunchArgs)
