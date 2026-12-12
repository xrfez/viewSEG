## Names an importer of the default project can declare.

import viewSEG/core/app/defaultproject

proc defaultModuleHidden*(): bool =
  ## The module the decision lives in is not passed on.
  not declared(lifecycle)

proc defaultNamesKept*(): bool =
  ## The names an importer of the default project already had.
  declared(DefaultProjectName) and declared(WaitKinds) and declared(ProjectGap) and
    declared(keepIn) and declared(dir) and declared(isDefault) and declared(failureWords) and
    declared(browseFirst) and declared(waitFor) and declared(answered) and declared(abandonOpen) and
    declared(takeReady)
