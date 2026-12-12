## Names an importer of the leave question can declare.

import viewSEG/core/app/leaveask

proc leaveaskModuleHidden*(): bool =
  ## The module the decision lives in is not passed on.
  not declared(lifecycle)

proc leaveaskHelpersHidden*(): bool =
  ## The helper that was private stays unnamed.
  not declared(ruleFor)

proc leaveaskNamesKept*(): bool =
  ## The names an importer of the leave question already had.
  declared(LeaveRule) and declared(lrGo) and declared(lrAsk) and declared(lrRefuse) and
    declared(LeaveAsk) and declared(writingWork) and declared(refusalWords) and declared(turn) and
    declared(refused) and declared(consider) and declared(asking) and declared(answer)
