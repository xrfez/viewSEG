## Names an importer of the program state can declare of the project lifecycle.

import viewSEG/core/state

proc stateLifecycleHidden*(): bool =
  ## The lifecycle module is not named through the state.
  not declared(lifecycle)

proc stateLifecycleKept*(): bool =
  ## The state an importer already named is still named.
  declared(AppState)
