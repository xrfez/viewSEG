## Names an importer of the survey work module can declare of a survey leave.

import viewSEG/core/app/surveywork

proc surveyLeaveModuleHidden*(): bool =
  ## The module the leave lives in is not passed on.
  not declared(lifecycle)

proc surveyLeaveNamesKept*(): bool =
  ## The leave, and the copy inputs that stayed, as an importer already named them.
  declared(SurveyLeave) and declared(deferClose) and declared(takeClose) and declared(deferOpen) and
    declared(hasOpen) and declared(takeOpen) and declared(cancelLeave) and declared(
        SurveyImport) and
    declared(SurveyKeep)
