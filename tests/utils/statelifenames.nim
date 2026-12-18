## Names an importer of the program state can declare of the project lifecycle.

import viewSEG/core/state

proc stateLifecycleHidden*(): bool =
  ## The lifecycle module is not named through the state.
  not declared(lifecycle)

proc stateLifecycleKept*(): bool =
  ## The state an importer already named is still named.
  declared(AppState)

proc stateDecisionsHidden*(): bool =
  ## The lifecycle's decisions are core's own: not passed on.
  not declared(commandDisposition) and not declared(CommandDisposition) and
    not declared(closeDisposition) and not declared(CloseDisposition) and
    not declared(cmApply) and not declared(ccHere) and not declared(leaves)

proc stateShutdownDrainHidden*(): bool =
  ## The drain that arms shutdown's release of project locks is core's own; the
  ## frame's drain is still named.
  not declared(drainForShutdown) and declared(drainInto)
