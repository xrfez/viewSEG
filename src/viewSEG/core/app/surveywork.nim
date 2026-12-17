## Survey validation and project changes waiting for active survey work.
## This module keeps the leave operations available to the survey state and the
## project open and close paths. The leave decision belongs to `lifecycle`.

from ../project import ImportFile
import lifecycle

export SurveyLeave, deferClose, takeClose, deferOpen, hasOpen, takeOpen, cancelLeave

type
  SurveyImport* = seq[ImportFile] ## Entries of an interrupted import in document order.
  SurveyKeep* = object    ## Inputs for checking relation files before restore or Update.
    resume*: SurveyImport ## Entries checked on reopen without repeating the import.
    update*: bool         ## Check only changed originals instead of the interrupted entries.
