## Names an importer of the program state can declare of the project open cycle.

import viewSEG/core/state

proc projectFlowHidden*(): bool =
  ## The flow module is not named through the state.
  not declared(flowProject)

proc projectFlowHelpersHidden*(): bool =
  ## The open cycle's other routines are not passed on.
  not declared(openDefault) and not declared(openFailed) and not declared(holdsLeave) and
    not declared(openProject) and not declared(defaultProjectOptions) and not declared(newProject)

proc projectFlowNamesKept*(): bool =
  ## The names an importer of the state already had.
  declared(askBeforeLeaving) and declared(keepDefaultProjectIn) and
    declared(openStartupProject) and declared(openDefaultProject)
