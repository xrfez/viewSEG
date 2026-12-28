## The survey's own data: the survey files on the map, the open files' positions and the shot
## logs' positions, the loads of survey files and of positions, the import under way and the
## joins it made, and the geometries jobs read in place. The application state holds one
## `SurveyState`; the flows that need other features stay in `core/state`.

import std/[sequtils, sets]
import parseSEG
import ../command, ../jobs, ../join, ../panels, ../recordqc, ../session, ../spread, ../survey
import ../threads
import joinreports, surveycount, surveywork
from shottable import ShotTableLogId
from ../records/storeprotocol import NoRequest, RequestId, `==`

type
  SurveyHolds* = ref object
    ## The geometries jobs read in place (the project's survey a batch write joins from, the
    ## relation records and the survey a window's scan reads), kept alive for each job.
    ## With them, the other objects jobs are given by address (`pins`) and the join kept
    ## for the next scan (`joined`).
    ## A ref so the windows, which hold the state read-only, can add to it.
    held*: seq[tuple[job: JobId; geometry: ref SurveyGeometry]]
      ## per running job
    left*: seq[tuple[job: JobId; geometry: ref SurveyGeometry]]
      ## those of jobs abandoned while their work still ran, until it is back
    pins*: seq[tuple[job: JobId; pin: RootRef]]
      ## the other objects jobs fill or read through their addresses (a window's sink, its
      ## note), per running job (`holdRef`)
    pinsLeft*: seq[tuple[job: JobId; pin: RootRef]]
      ## those of jobs abandoned while their work still ran, until it is back
    joined*: RootRef
      ## what the trace quality scans join, made from the survey files `joinedFrom` (`keepJoin`):
      ## the next scan of the same survey is given it again
    joinedFrom*: seq[int] ## the ids of the survey files' layers it was made from, in order

  Loading* = object
    ## A survey file being loaded, or an open file's positions being read.
    job*: JobId = NoJob ## the job that reads the file
    path*: string       ## the survey file, or the open file whose positions are read
    session*: SessionId ## positions: the open file; `NoSession` for a survey file
    order*: int         ## the serial of the ask (`loadSerial`)

  JoinStep* = enum
    ## What a join is doing.
    jpReading = "reading the survey files" ## and working out what joining them does
    jpJoining = "matching"                 ## the readers stopped, the keys changed

  Joining* = object
    ## The import (Project > Survey > Import survey) or automatic or carried match under way.
    job*: JobId = NoJob           ## the job of its step; `NoJob`: no match runs (`importing`)
    step*: JoinStep               ## `jpReading`, then `jpJoining` when keys change
    session*: SessionId
      ## the file matched to; `NoSession`: the map only
    heir: SessionId               ## see `heir` and `handOver`
    loads*: seq[JobId]
      ## its files' loads onto the map, until their layers come
    xPath: string                 ## First map load supplying X records, even if its layer was replaced.
    added: seq[SurveyLayerId]
      ## the layers they and its read gave (taken off again at a cancel or a failure)
    orders: seq[tuple[path: string; order: int]]
      ## when each file its read makes a layer of was asked (`loadSerial`); guards two
      ## interactive jobs running at once (not reachable while that lane runs one at a time)
    replaced: seq[tuple[by: SurveyLayerId; layers: seq[SurveyLayer]]]
      ## the layers each of `added` (`by`) took the place of or kept off the map: the same
      ## file's from before, and files holding a kind of record it holds (put back at a
      ## cancel or a failure)
    checkLater: bool
      ## a relation file loaded meanwhile: the file's records are checked
      ## once, when the match ends (against the survey imported, or that file)
    waits*: bool
      ## the match is over (or none): the end waits for `loads`
    outcome*: JoinOutcome
      ## how the match ended
    direct: bool ## Matches the selected open file as the last step of a project import.
    words*: seq[string]
      ## what it did, in plain words
    path*, name*: string ## path of the file matched to; name is that file's, or "the map"
    files*: seq[JoinFile] ## the survey files being imported
    options*: JoinOptions ## how those files are read and matched
    units*: JoinUnits ## the coordinate units asked for, then as the headers say
    geometry*: ref SurveyGeometry ## once read: kept alive while the join reads it
    relations*: ref SurveyGeometry
      ## its relation records, when kept apart from `geometry`
      ## (`SharedRelations`): a relation file's map layer's; nil for none
    reused*: seq[ref SurveyGeometry]
      ## the loaded layers' relations its read uses where they are: kept
      ## alive until it ends
    plan*: JoinPlan ## what joining them does, before the keys are changed
    survey*: JoinSurvey ## what the survey files gave (the project's, for an automatic match)
    joined*: bool ## the join's job said it was done (`mkJoined`)
    revision: int ## the file's keys' revision after the join (`mkJoined`)
    layer: SurveyLayer ## Replacement Recorded layer from `mkJoined`, pending the job's end.
    movesCount: int ## traces whose receiver fields those moves changed
    held: int = -1 ## the holds on the file its job found: none (-1: it never ran)
    paused*: seq[PanelId] ## the panels whose readers let go of the file for it
    auto*: bool ## a file opened in a project, matched to its survey without the window
    carried*: bool
      ## a file opened again: the match is said to start then, and kept or
      ## dropped only once it ends
    by*: CommandOrigin ## who asked for the import (the user's is kept in the project)
    leftOut: seq[string]
      ## files this import could not read: their older layers go when it ends,
      ## not when it is cancelled

  Joined* = object
    ## An open file joined with survey files: what it was joined with and how.
    session*: SessionId           ## the open file that was joined
    files*: seq[JoinFile]         ## the survey files it was joined with
    options*: JoinOptions         ## how it was joined
    units*: JoinUnits             ## the coordinate units of that join
    plan*: JoinPlan               ## what the join did, trace by trace counted
    survey*: JoinSurvey           ## what the survey files gave
    words*: seq[string]           ## `plan` in plain words
    geometry*: ref SurveyGeometry ## the stations it was joined with
    relations*: ref SurveyGeometry
      ## the relation records it was joined with, when apart from `geometry`
      ## (a relation file's map layer's); what its records are checked against

  SurveyState* = object
    ## The survey of the application state: one field of `AppState`, declared before its jobs
    ## so that it is destroyed after them (their runners stop first).
    layers*: Survey ## the survey files loaded, the open files' and the shot logs' positions
    loading*: seq[Loading] ## the jobs that fill the survey
    droppedLoads*: seq[JobId]
      ## survey file loads cancelled with what wanted them (an import cancelled or failed,
      ## the made O file dropped, the session cleared): a layer one still posts is not taken
    loadSerial: int ## the last serial given to an ask or a layer taken (`Loading.order`)
    checking*: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## the relations each record check, and each derivation of the O records from the
      ## X records, reads in place, kept alive until it ends (destroyed after `jobs`,
      ## whose runners stop first)
    leftChecks*: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## those of checks (including the map's record checks) listed
      ## cancelled while their work still ran (abandoned, `Jobs.tend`): kept
      ## until the work is back (`Jobs.workingOn`)
    joining*: Joining
      ## the join under way (its geometry, too, destroyed after `jobs`)
    joins*: seq[Joined]
      ## the open files joined with survey files
    mapUnits: JoinUnits
      ## The completed map import's units, independent of the files it matched.
    joinReports*: JoinReports ## the last join to end, and the last direct import
    batchSurvey*: SurveyHolds
      ## the geometries each job given their addresses reads (`holdSurvey`, `holdGeometry`)
      ## and the other objects it is given so (`holdRef`), until it ends; and the join kept
      ## for the next scan (`keepJoin`)
    qcHeld: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      # The map's record checks read their relations and stations in place.
    saidPositions: HashSet[string]
      ## what was said of open files' positions, once a folder: that its files carry no
      ## coordinates (or auxiliary ones only), and each list of position problems
    surveyLeave*: SurveyLeave ## a project close or open held until the survey work ends
    surveyDbJobs*: seq[JobId]
      ## Accepted survey reads and database writes still listed (the project's survey
      ## load, the records database's fill and clear, the survey's removal from the
      ## project). While one is, survey commands are refused and a project close or open
      ## waits for it (`surveyLeave`).
    heldStoreOpening: bool ## the survey check waits for the database's open status
    heldAsk: RequestId = NoRequest
      ## the open project's question to its records database: does it hold a survey file?
      ## Its survey is restored only when it does. While it is asked, survey work waits.
    surveyCount*: SurveyCount ## the X files and relations last submitted to the records database
    unread: seq[string] ## originals awaiting the result of the project's survey restore

func askingHeld*(survey: SurveyState): bool {.inline.} =
  ## Whether the check for the project's held survey files waits for the store or its reply.
  survey.heldStoreOpening or survey.heldAsk != NoRequest

func waitingForHeldStore*(survey: SurveyState): bool {.inline.} =
  ## Whether the held-files request waits for the records database's open status.
  survey.heldStoreOpening

proc waitForHeldStore*(survey: var SurveyState) {.inline.} =
  ## Begins the survey check while the records database is still opening.
  survey.heldStoreOpening = true

proc askedHeld*(survey: var SurveyState; request: RequestId) {.inline.} =
  ## Tracks the held-files request, or ends the wait when `request` is `NoRequest`.
  survey.heldStoreOpening = false
  survey.heldAsk = request

proc tookHeld*(survey: var SurveyState; request: RequestId): bool =
  ## Whether `request` is the question asked (`askedHeld`); true once, and the question is
  ## no longer asked.
  result = request != NoRequest and request == survey.heldAsk
  if result: survey.heldAsk = NoRequest

proc dropHeldAsk*(survey: var SurveyState) {.inline.} =
  ## Cancels the project's held-files check on leave. A late answer is ignored.
  survey.askedHeld(NoRequest)

proc holdRecordQc*(survey: var SurveyState; job: JobId; geometry: ref SurveyGeometry) {.inline.} =
  ## Keeps the relations or stations read by a map check alive even if another check replaces it.
  survey.qcHeld.add (job, geometry)

proc finishRecordQc*(survey: var SurveyState; job: JobInfo) =
  ## Releases this job's inputs, moving an abandoned check's holds to `leftChecks`
  ## until `Jobs.workingOn` clears.
  if job.abandoned:
    for c in survey.qcHeld:
      if c.job == job.id: survey.leftChecks.add c
  survey.qcHeld.keepItIf(it.job != job.id)

proc keepCheckInputs*(survey: SurveyState) =
  ## Keeps what the checks still running at quit read alive until the process ends.
  for c in survey.checking: GC_ref(c.relations)
  for c in survey.leftChecks: GC_ref(c.relations)
  for c in survey.qcHeld: GC_ref(c.relations)

proc holdGeometry*(survey: SurveyState; job: JobId; geometry: ref SurveyGeometry) =
  ## Keeps `geometry` alive until `job` has ended, whatever the state does with its own
  ## `ref` meanwhile (a layer unloaded, a survey cleared): a job given its address reads it in
  ## place, and so shares no `ref` with this thread. Released when the job is seen
  ## finished or cancelled, and, for one abandoned, when its work is back (`Jobs.workingOn`);
  ## at the quit, kept to the end of the process. Nil holds nothing.
  assertUiThread()
  if job != NoJob and not geometry.isNil:
    survey.batchSurvey.held.add (job, geometry)

proc holdRef*(survey: SurveyState; job: JobId; pin: RootRef) =
  ## Keeps `pin` alive until `job` has ended, as `holdGeometry` keeps a geometry: a job given
  ## its address (a window's sink, which the job fills, or its note) shares no `ref` with this
  ## thread, so the window may let go of its own meanwhile (a cancel, a new answer asked for).
  ## Released when the job is seen finished or cancelled, and, for one abandoned, when its
  ## work is back (`Jobs.workingOn`); at the quit, kept to the end of the process. Nil holds
  ## nothing.
  assertUiThread()
  if job != NoJob and not pin.isNil:
    survey.batchSurvey.pins.add (job, pin)

proc keepJoin*(survey: SurveyState; joined: RootRef) =
  ## Keeps `joined` (what the trace quality scans join, made from the survey as it is now) for
  ## the next scan, which is given it again (`keptJoin`); let go of when the survey changes.
  assertUiThread()
  survey.batchSurvey.joined = joined
  survey.batchSurvey.joinedFrom.setLen 0
  for i in 0 ..< survey.layers.layers.len:
    if survey.layers.layers[i].origin == loSurveyFile:
      survey.batchSurvey.joinedFrom.add int(survey.layers.layers[i].id)

func shotTableOnMap*(survey: SurveyState): tuple[layers, points: int] =
  ## Shot-log layers on the map, and the points of the table's own layer (0 when it
  ## is not there). One list means `layers` is 1 and `points` is that layer's.
  for l in survey.layers.layers:
    if l.origin != loShotLog: continue
    inc result.layers
    if l.shotLog == ShotTableLogId: result.points = l.points[prSource].len

func heir*(joining: Joining): SessionId {.inline.} =
  ## The open file that takes what the join writes once `session` is closed while another
  ## file still reads its keys (`joinedFor`); `NoSession` for none.
  joining.heir

proc handOver*(joining: var Joining; heir: SessionId) {.inline.} =
  ## Has open file `heir` take what the join writes.
  joining.heir = heir

func fromHeldImport*(joining: Joining): bool {.inline.} =
  ## Whether the match completes a project import for the selected open file.
  joining.direct

proc completesHeldImport*(joining: var Joining) {.inline.} =
  ## Marks this match as the last step of a project import.
  joining.direct = true

func joins*(survey: SurveyState): lent seq[Joined] {.inline.} =
  ## The open files joined with survey files, and how.
  survey.joins

func mapUnits*(survey: SurveyState): JoinUnits {.inline.} =
  ## The map survey's units as committed by its import.
  survey.mapUnits

proc setMapUnits*(survey: var SurveyState; units: JoinUnits) {.inline.} =
  ## Takes the completed map survey's unit choices, or clears them on survey removal
  ## and when a project, which keeps its own, opens.
  survey.mapUnits = units

proc dropUnusedMapUnits*(survey: var SurveyState) =
  ## Clears the map survey's unit choices once no survey file is left on the map.
  for layer in survey.layers.layers:
    if layer.origin == loSurveyFile: return
  survey.mapUnits = JoinUnits()

proc finishJoining*(survey: var SurveyState; inProject: bool) =
  ## Remembers the units of a survey imported onto the map outside a project.
  template j: untyped = survey.joining
  if not inProject and not (j.auto or j.carried) and j.files.len > 0 and
      j.outcome in {joJoined, joNothing, joMapOnly}:
    survey.mapUnits = j.units
  survey.joining = Joining()

func joinReport*(survey: SurveyState): lent JoinReport {.inline.} =
  ## How the last join ended (its `serial` goes up with each).
  survey.joinReports.latest

func joinUnderWay*(survey: SurveyState): tuple[job: JobId; step: JoinStep; session: SessionId] =
  ## The join under way: its job (`NoJob` for none), what it does, and the
  ## file it joins to.
  (survey.joining.job, survey.joining.step, survey.joining.session)

func importing*(survey: SurveyState): bool {.inline.} =
  ## Whether a survey import is under way: its match, or the loads of its
  ## files onto the map.
  survey.joining.job != NoJob or survey.joining.loads.len > 0 or survey.joining.waits

func relationLayer*(survey: SurveyState): int =
  ## The first loaded survey file with relations (X records): what the
  ## records of the open files are checked against; -1 for none.
  for i in 0 ..< survey.layers.layers.len: # indexed: a loop over the layers copies them
    template l: untyped = survey.layers.layers[i]
    if l.origin == loSurveyFile and l.xRuns > 0: return i
  -1

func checkLayer*(survey: SurveyState): int =
  ## The loaded survey file the records of open files are checked against: the first with
  ## X records (`relationLayer`), else the first with O records alone (its receiver
  ## gathers are checked; its shots have no X records); -1 for none.
  result = survey.relationLayer
  if result < 0: result = survey.layers.listedLayer(rdReceiver)

func checkKey*(survey: SurveyState): (SurveyLayerId, SurveyLayerId) =
  ## What the records are checked against: the ids of the layer of `checkLayer` and of
  ## the layer whose O records serve the receiver gathers; compared before and after a
  ## change of the survey, to know whether to check again.
  let c = survey.checkLayer
  let o = survey.layers.listedLayer(rdReceiver)
  let cid = if c >= 0: survey.layers.layers[c].id else: NoSurveyLayer
  let oid = if o >= 0: survey.layers.layers[o].id else: NoSurveyLayer
  (cid, oid)

func surveyXSource*(survey: SurveyState): ref SurveyGeometry =
  ## What the survey's O records are derived from when no loaded file has O records: the
  ## X records of its relation file (`relationLayer`). Nil when a loaded file has O
  ## records (they serve, never derived ones), or none has X records.
  let r = survey.relationLayer
  if r >= 0 and survey.layers.listedLayer(rdReceiver) < 0: survey.layers.layers[r].relations
  else: nil

func isSurveyFile*(survey: SurveyState; g: ref SurveyGeometry): bool =
  ## Whether `g` is the relations of a loaded survey file (a join may read one's).
  for i in 0 ..< survey.layers.layers.len:
    if survey.layers.layers[i].origin == loSurveyFile and survey.layers.layers[i].relations == g:
      return true

func isJoinOwn*(survey: SurveyState; g: ref SurveyGeometry): bool =
  ## Whether `g` is a join's own geometry or relations, not a loaded survey file's.
  if survey.isSurveyFile(g): return false
  for j in 0 ..< survey.joins.len:
    if survey.joins[j].relations == g or survey.joins[j].geometry == g: return true

func shownPlace*(survey: SurveyState; s: Session; gather: int;
    domain: RelationDomain): Placed =
  ## For a record whose headers name no station of the role its relation
  ## record is found by (a shot's source, a receiver gather's receiver): the
  ## loaded survey files' station at the record's own place (`stationNear`).
  ## Not found when the headers name one, or nothing is there.
  let role = if domain == rdSource: prSource else: prReceiver
  let own = survey.layers.findTraces(s.id)
  if own < 0: return
  template l: untyped = survey.layers.layers[own]
  var placed = -1
  for t in s.gathers[gather].traces:
    if l.stationOf(role, t).known: return
    if placed < 0: placed = l.pointOf(role, t)
  if placed >= 0:
    let (found, st) = survey.layers.stationNear(role, l.points[role].index.x(placed),
      l.points[role].index.y(placed))
    result = (found, st)

func wantsShots*(survey: SurveyState): bool =
  ## Whether the listed files' shots are read: while a survey file with
  ## sources is loaded (the map has nothing to match them to otherwise).
  for i in 0 ..< survey.layers.layers.len:
    template l: untyped = survey.layers.layers[i]
    if l.origin == loSurveyFile and l.points[prSource].len > 0: return true
  false

proc releaseSurvey*(survey: SurveyState; job: JobInfo) =
  ## Lets go of the geometries `job` read (`holdGeometry`) and of what else it was given by
  ## address (`holdRef`). Those of an abandoned job, whose work still runs, are kept on
  ## (`SurveyHolds.left`, `pinsLeft`) until its work is back.
  for c in survey.batchSurvey.held:
    if c.job == job.id and job.abandoned: survey.batchSurvey.left.add c # its work still runs
  survey.batchSurvey.held.keepItIf(it.job != job.id)
  for c in survey.batchSurvey.pins:
    if c.job == job.id and job.abandoned: survey.batchSurvey.pinsLeft.add c
  survey.batchSurvey.pins.keepItIf(it.job != job.id)
