## Survey copy inputs and project changes waiting for active survey work.

import std/options
import ../[command, filesystem, inbox, join, project]
from surveygrids import SurveyGrids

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

  SurveyLeave* = object
    ## Pending project changes that may proceed once survey work ends.
    closing: Option[Command]
    opening: Option[Msg]

proc deferClose*(leave: var SurveyLeave; cmd: Command) =
  ## Retains the Close request until the survey can be left.
  leave.closing = some(cmd)

proc takeClose*(leave: var SurveyLeave): Option[Command] =
  ## Consumes the pending Close request.
  result = move leave.closing
  leave.closing = none(Command)

proc deferOpen*(leave: var SurveyLeave; message: sink Msg) =
  ## Retains a project open result while the current survey finishes.
  leave.opening = some(message)

func hasOpen*(leave: SurveyLeave): bool =
  ## Whether a project open result is waiting.
  leave.opening.isSome

proc takeOpen*(leave: var SurveyLeave): Option[Msg] =
  ## Consumes the project open result.
  result = move leave.opening
  leave.opening = none(Msg)

proc cancelLeave*(leave: var SurveyLeave) =
  ## Quit supersedes pending project changes and releases the next project's lock.
  leave.closing = none(Command)
  if leave.hasOpen:
    var m = leave.takeOpen().get
    fs.unlock(m.news.lock)
