## Copy requests wait here until the previous copy and its restore have supplied their results.
## Each worker starts from the copies that the project has accepted by then.

import std/[deques, options]
import ../[command, filesystem, inbox, jobs, join, project]

type
  SurveyImport* = object
    ## Survey settings to take when an import's copy starts.
    options*: JoinOptions ## how the survey is read and matched
    units*: JoinUnits     ## the units provided by the import
    notes*: seq[string]   ## header notes from the imported files

  SurveyKeep* = object
    ## A request to keep files, replay an interrupted copy, or rebuild the store.
    files*: seq[JoinFile]             ## the files supplied by this request
    resume*: seq[ImportFile]          ## the originals of an interrupted copy
    before*: seq[SurveyCopy]          ## copies before pruning unused entries
    importData*: Option[SurveyImport] ## present for an explicit import
    madePath*: string                 ## the generated O to keep
    sources*: seq[string]             ## the X paths that supplied the generated O
    mapOnly*: bool                    ## restore the map without collecting database rows
    update*: bool                     ## copy changed originals over their accepted copies

  SurveyQueue* = object
    ## Copy requests, deferred Clear and Close commands, and outstanding removals.
    requests: Deque[SurveyKeep]
    boundaries: Deque[Command]
    removals: seq[JobId]
    opening: Option[Msg]

proc add*(queue: var SurveyQueue; request: sink SurveyKeep) =
  ## Appends a request in submission order.
  queue.requests.addLast request

func hasCopies*(queue: SurveyQueue): bool =
  ## Whether there are requests that have not started yet.
  queue.requests.len > 0

proc pendingO*(queue: SurveyQueue): seq[string] =
  ## Generated files that later copy requests will need from the staging directory.
  for request in queue.requests:
    if request.madePath.len > 0: result.add request.madePath

proc take*(queue: var SurveyQueue): Option[SurveyKeep] =
  ## Takes the earliest request, if any.
  if queue.requests.len > 0: some(queue.requests.popFirst()) else: none(SurveyKeep)

proc discardCopies*(queue: var SurveyQueue) =
  ## Discards requests that have yet to start after Clear or Close.
  queue.requests.clear()

func hasBoundaries*(queue: SurveyQueue): bool =
  ## Whether a deferred Clear or Close has to run before the next copy.
  queue.boundaries.len > 0

proc deferBoundary*(queue: var SurveyQueue; cmd: Command) =
  ## Defers an operation until an already committing copy is accepted.
  queue.boundaries.addLast cmd

proc takeBoundary*(queue: var SurveyQueue; importing: bool): Option[Command] =
  ## Takes the oldest deferred operation once its reader can start.
  if queue.hasBoundaries and not (importing and queue.boundaries.peekFirst.kind == ckJoin):
    result = some(queue.boundaries.popFirst())

proc removing*(queue: var SurveyQueue; job: JobId) =
  ## Tracks a Clear job so Close can wait for its removal.
  queue.removals.add job

proc endRemoval*(queue: var SurveyQueue; job: JobId) =
  ## Stops tracking a Clear job that has finished.
  let i = queue.removals.find(job)
  if i >= 0: queue.removals.del(i)

func hasRemovals*(queue: SurveyQueue): bool =
  ## Whether a Clear still needs the project open.
  queue.removals.len > 0

proc deferOpen*(queue: var SurveyQueue; message: sink Msg) =
  ## Keeps a project open result until the current project's survey can be left.
  queue.opening = some(message)

func hasOpen*(queue: SurveyQueue): bool =
  ## Whether a project open result is waiting for the current project to close.
  queue.opening.isSome

proc takeOpen*(queue: var SurveyQueue): Option[Msg] =
  ## Takes a project open result for adoption or release of its lock.
  result = move queue.opening
  queue.opening = none(Msg)

proc closeSurvey*(queue: var SurveyQueue) =
  ## Forgets the old project's queued survey work, keeping any pending open result.
  queue.requests.clear()
  queue.boundaries.clear()
  queue.removals.setLen 0

proc releaseOpen*(queue: var SurveyQueue) =
  ## Releases the lock of an open result that quit will not adopt.
  if queue.opening.isSome:
    var m = queue.takeOpen().get
    fs.unlock(m.news.lock)

func importWaits*(queue: SurveyQueue): bool =
  ## Whether an import needs to wait behind a deferred Clear or earlier import.
  for command in queue.boundaries:
    if command.kind in {ckClearSurvey, ckJoin}: return true
