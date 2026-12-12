## Survey copy inputs and project changes waiting for active survey work.
## The leave is decided in `lifecycle` and passed on here.

import std/options
import ../[join, project]
from surveygrids import SurveyGrids
import lifecycle

export SurveyLeave, deferClose, takeClose, deferOpen, hasOpen, takeOpen, cancelLeave

type
  SurveyImport* = object
    ## Survey settings to take when an import's copy starts.
    options*: JoinOptions ## how the survey is read and matched
    units*: JoinUnits     ## the units provided by the import
    notes*: seq[string]   ## header notes from the imported files

  SurveyKeep* = object
    ## The inputs for keeping files, replaying a copy, or rebuilding the store.
    files*: seq[JoinFile]             ## the files supplied by this request
    resume*: seq[ImportFile]          ## the originals of an interrupted copy
    before*: seq[SurveyCopy]          ## copies before pruning unused entries
    importData*: Option[SurveyImport] ## present for an explicit import
    grids*: Option[SurveyGrids]       ## reports to publish once the copy succeeds
    madePath*: string                 ## the generated O to keep
    sources*: seq[string]             ## the X paths that supplied the generated O
    mapOnly*: bool                    ## restore the map without collecting database rows
    update*: bool                     ## copy changed originals over their accepted copies
