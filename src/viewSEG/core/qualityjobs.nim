## A background job that reads the seismic files it is given, several at a time on the
## item pool (each measured into a build of its own, merged in file order), and fills a
## trace-quality report (`qualityReport`).
##
## The caller lists the paths and the per-file edits. A killed trace is
## counted as killed, not as bad, and is not measured. An auxiliary trace
## is not a note. Header-dead is that finding only. Samples are read in
## blocks of up to 512 traces from the open recording (`qualitysamples`). Each run of
## one sample interval is measured at that interval. Header-dead, killed
## and auxiliary traces are not sample-read for their statistics, even when the chunk also
## holds a live trace (the first-break pass of a record that is judged reads that
## record whole). A trace whose samples
## could not be read is not a note: it is an unread row naming the file,
## the trace and the reader's reason. A file whose walk stopped short is
## unread as cut short; its other traces still count. A file cut short while
## it is open is unread in the shared words and counts nothing. Each file is closed
## when it is measured. A path already scanned (compared
## normalised) is not scanned again and is not unread. A file that cannot
## be opened, or that is not seismic, is one unread row and the scan goes
## on. A cancel leaves the sink untouched.
##
## Weak and noisy traces are found as the map finds them (`noiseOfRecord`,
## the record's first breaks found as the map's job finds them, the user's
## exclusion area), one field record (a gather of the session) at a time: a
## record holds only its own traces' statistics until it is judged. Traces
## that were not sample-read, traces the test did not judge (ungrouped, of an
## incomplete node, unusable) and records whose test the library refuses are not
## tested: their cells stay empty. A trace inside the exclusion area is tested
## for weak, not for noisy, as the map marks it.
##
## The report keeps each path as the caller named it. Unread files are not
## a total of the report: a file that fails to read part-way adds nothing to it and is
## listed unread once.
##
## A station is a line and point. Which of a trace's two stations names it is the
## file's side (`reportside.reportSide`, the rule the missing-traces scan applies to a
## file: the kind of recording the file is treated as, the one the user set in the Files
## window or else the one told from the file): a shot gather's traces are by their
## receiver stations, a receiver gather's by their source stations, and a file's traces
## all take the one side. Quality measures a continuous receiver recording at its receiver
## stations. Files of untold kind that the scan cannot assign to a side go in `notChecked`.
## Shot gathers and receiver gathers together are not reported: the result says so
## (`mixed`). A scan keeps one report for each side (`receivers`, `sources`); a side no
## file took is empty. Nothing is computed from a trace's record number.
##
## The survey loaded on the map, the join options and the station moves are joined to each
## file's keys in memory first (`QualityJoin`, as the recorded fold joins them), so a record
## whose headers name no station finds its template by the survey's. A record whose template
## is not found is measured whole and counted by why (`Totals.unknown`): never left unsaid. In
## a record whose template is known, a trace that neither the headers nor the survey place at
## a station cannot be in it: it is left out and counted on its own (`Totals.noStation`).
## What is joined is made on the UI thread once for each survey and join (`state.qualityJoin`,
## `joinedsurvey.JoinedSurveyObj`), its geometry on the first job's thread that needs it; a
## scan asked for again copies nothing of the survey.
##
## `folderScan` lists a folder (its subfolders only when asked) and scans its files.
##
## Given job count inputs (`JobCountScan`), the same pass also reduces the files to the job's
## keyed source and receiver rows and fold (`jobcountrows`, `jobcountfold`): each file's
## gathers are turned into observations on the thread that opened and measured it, from the
## same open file and the same sample blocks, and the job's thread feeds them to one
## reduction for the whole selection in file order, so a receiver split over several files
## is one receiver. The report is the same with and without them. A file measured whole
## still gives its observations; a file that fails part-way gives none, and a scan of shot
## and receiver gathers together gives no rows (`jobCountsWhy`). When the scan finishes, the
## published result keeps what the windows show: the station tables and the job subtotal
## (`jobCounts.traces`). The rows, fold, issues and any spill file are dropped. Add counts
## each file afresh (`finishJobFileRows`) and does not read them. From that same open, before
## the survey is joined, the pass also counts missing traces (`missingjobs.missingOfSession`):
## the keys the Missing traces report would read, unjoined, so its figures are unchanged, and
## the file is not opened again for them. Nothing is written to the project's database.

import std/[algorithm, atomics, math, options, os, sets, sequtils, strutils, tables, times]
import parseSEG
import processSEG/core/pool
import processSEG/qc/amplitude
import processSEG/stack/binning
import records/[foldread, jobcountrows, jobcountwrite, queries,
  storeprotocol, storethread]
import app/[jobcountadd, jobcountcommit]
import components, cutfile, edits, filejobs, filesystem, firstbreakjobs, firstbreaks, foldactual,
  foldjobs, itempool, jobs, join, joinedsurvey, memoryjobs, noisearea, qualityreport,
      qualitysamples, recordingkind, recordqc,
  relationside, reportside, session, settings, shotfollow, shotfollowtarget, shotlog, state,
  stationmoves, surveyjobs, threads, tracerules
from missingjobs import MissingFile, MissingJobResult, MissingRun, NoSurvey, finishMissingRun,
  initMissingRun, missingOfSession, missingRel, missingUnread, noteMissing
from missingreport import StationSide
from qclimits import snrLimitOf
from reads/survey import stationMovesRevision
from relationcheck import gatherReceiver, jobShotCalls, JobShotCalls
export StationSide
export JoinedSurvey, JoinedSurveyObj, newJoinedSurvey

const
  Listing* = "Listing the folder."
  CannotList* = "The folder could not be listed."
  QcChunk = 512            ## traces read and measured at a time
  PerFile = 1000'i64       ## the job's progress is this many units for each file
  Opening = PerFile div 10 ## of which the open takes the first

type
  QualityNoteObj* = object of RootObj
    ## Set by `folderScan`: the list stopped at the file limit.
    capped*: bool
  QualityNote* = ref QualityNoteObj

  QualityJobResult* = object
    ## What the scan did. `ok` false: `reason` is a sentence, and `report`
    ## is empty. A cancel does not fill this.
    ok*: bool
    minSnrDb*: Option[float64] ## Minimum SNR applied when the scan was submitted.
    receivers*, sources*: QualityReport ## by the side of the file each trace was in
    unread*: seq[tuple[path, why: string]]
    notChecked*: seq[tuple[path, why: string]]
      ## Files of untold kind that the scan could not assign to a side.
    sides*: SideCounts ## the files of the scan that were shot gathers, receiver gathers, or untold
    taken*: string
      ## not empty when files whose kind cannot be told were taken for a side, and which
      ## (`reportside.takenNote`)
    mixed*: string
      ## not empty when the files are of both kinds: nothing is measured into a report,
      ## and this says so (`reportside.mixedNote`)
    paths*: seq[string] ## the files the scan was given, normalised (what an export must not replace)
    reason*: string
    jobCounted*: bool ## the scan was given job count inputs and reduced the files to `jobCounts`
    jobCounts*: JobCountRows
      ## the job subtotal (`traces`) after a finished scan. Rows, fold, issues and a spill
      ## file are not shown, so they are dropped; empty for a mix or a failure
    jobCountsWhy*: string ## why the selection gave no rows, in words ("" for none)
    missingCounted*: bool
      ## the scan was given job count inputs and also counted missing traces from the same open
    missing*: MissingJobResult
      ## that count, from the keys before the survey join (`missingOfSession`): empty reports
      ## and `ok` false with `NoSurvey` when the scan was given no relation records

  QualityJoin* = object
    ## What a scan joins: `survey`, read in place (nil: nothing is joined). The caller keeps it
    ## alive and unchanged until the work is back (the app's `holdRef`).
    survey*: ptr JoinedSurveyObj
    rules*: TraceRules
      ## the project's trace rules, as plain data: a trace one kills is counted as killed, as
      ## one the file's edits kill, found in the job from the keys of the file it opens

  FolderQualityInputs = object
    settings, forced, survey, project, rules: string
    join: JoinOptions
    vendorGen: int
    untold: UntoldKind
    subfolders: bool
    folder: string

  QualitySinkObj* = object of RootObj
    ## Filled when the job ends, except when it is cancelled, through its address: the work
    ## holds no `ref` of it, and whoever submits it keeps the sink alive until the work is
    ## back (`Jobs.workingOn`; the app's `holdRef`). Read the result after the job is no longer
    ## running. Nil is not filled.
    result*: QualityJobResult
    note*: QualityNote ## a preview's: whether its folder list stopped at the file limit
    folderInputs: FolderQualityInputs # set before submission, never written by the worker
    folderMoves: StationMoves
    movesSeen: int # the station-moves revision last matched against the scan
    movesSame: bool # that comparison's answer
    movesCompared: int # how many comparisons were made
  QualitySink* = ref QualitySinkObj

  JobCountInputsObj* = object of RootObj
    ## What a scan reduces job counts against, read in place by the job (`JobCountScan`):
    ## the shot table, the survey's receiver stations, the relation records that call a
    ## shot's receivers (X) and a receiver's shots (O, loaded or derived), and the fold grid
    ## with the folder its spill file goes in. `table` and `joined` are shared: a scan start
    ## does not copy a row or a station. `log` and `hasStatusColumn` are an add's: the shots
    ## it read from the records database, in place of a table. The job builds the shot index
    ## on its own thread.
    table: ref ShotTableView ## the shot table, shared: never changed in place
    joined: JoinedSurvey
    log: ShotView
    hasStatusColumn: bool
    shots, receivers: ref SurveyGeometry ## kept for `shotsAt`, `receiversAt`; nil for none
    shotsAt, receiversAt: ptr SurveyGeometry
    fold: bool
    grid: Binning
    scratchDir: string
  JobCountInputs* = ref JobCountInputsObj

  JobCountScan* = object
    ## The job count inputs a scan reads in place (nil: the scan reduces nothing). The caller
    ## keeps them alive and unchanged until the work is back (the app's `holdRef`).
    inputs*: ptr JobCountInputsObj
    receiversDerived*: bool
      ## the O records the scan is given (`receivers`) were derived from the X records: the
      ## missing count of the same open marks its receiver side so, as the Missing traces
      ## job given them does (`scanMissing`)

  JobGatherFeed = object
    ## One gather's observations, made on the item's thread, fed on the job's thread.
    shot: bool          ## a shot gather (else a sliced receiver gather)
    query: ShotQuery    ## the shot's, from its first seismic trace
    calls: JobShotCalls ## the shot's X calls
    station: StationKey ## the receiver gather's receiver
    traces: seq[JobTraceObservation]

var derivedBuilds*: Atomic[int]
  ## How many times scans derived O records: read only by tests.

var jobRowsTap*: proc (rows: JobCountRows) {.nimcall, gcsafe.}
  ## Given, on the scan's thread, the rows each job count finishes: the preview's before it
  ## drops them (`shownCounts`), each file's of an add before they are parked. Nil but in
  ## tests, which read the in-memory tallies through it.

proc tapRows(rows: JobCountRows) =
  {.cast(gcsafe).}:
    if jobRowsTap != nil: jobRowsTap(rows)

proc newJobCountInputs*(table: ref ShotTableView; joined: JoinedSurvey;
    shots, receivers: ref SurveyGeometry; grid = none(Binning);
    scratchDir = ""): JobCountInputs =
  ## Job count inputs (`JobCountInputsObj`) that share the shot table's view `table` (nil:
  ## no shots) and `joined`, whose receiver stations the job reads on its own thread:
  ## nothing here copies a row or a station, and the caller keeps both alive until the work
  ## is back (the app's `holdRef`). `shots` holds the X records, `receivers` the O records,
  ## loaded or derived (nil: the scan can derive O records from its X records). With a
  ## `grid`, fold is counted too. A side's rows past the in-memory bound, and the fold's
  ## identities, spill to a file in `scratchDir` (the program's index cache folder, else the
  ## temp folder; never a data folder).
  JobCountInputs(table: table, joined: joined, shots: shots, receivers: receivers,
    shotsAt: (if shots.isNil: nil else: addr shots[]),
    receiversAt: (if receivers.isNil: nil else: addr receivers[]), fold: grid.isSome,
    grid: grid.get(Binning()), scratchDir: scratchDir)

proc qualitySpec*(paths: openArray[string]): JobSpec =
  ## The job that scans `paths`: background, reading each path.
  JobSpec(title: "Trace quality", lane: jlBackground, reads: @paths)

func scanProgressWords*(done, total: int64): string =
  ## The progress a scan's job reports (`done` of `total`) in words: the file it is at and
  ## how much of the scan is done, "file 2 of 3, 48%". "" when `total` is not known.
  if total <= 0: return ""
  let count = max(1'i64, total div PerFile)
  let at = min(count, max(0'i64, done) div PerFile + 1)
  let percent = min(100'i64, max(0'i64, done) * 100 div total)
  "file " & $at & " of " & $count & ", " & $percent & "%"

proc fileProgress(it: ItemContext; done, total: int64) =
  ## The item's progress (of `PerFile`) when its file is `done` of `total` traces through (the
  ## open is over). A cancel raises `JobCancelledError`.
  let inside = Opening + (if total > 0: (PerFile - Opening) * min(done, total) div total
    else: 0'i64)
  if not it.progress(inside, PerFile):
    raise newException(JobCancelledError, "cancelled")

proc openKeys(path, cacheDir: string; it: ItemContext): Session =
  # The file at `path`, keys included, closed by the caller. A cancel during
  # the open is `SegCancelledError`. An unmapped read that fails raises
  # here, before the file is opened. A current index cache in `cacheDir` is
  # read instead of walking the headers; a walk saves one. A save that
  # fails is ignored: the scan still has the keys.
  fs.unmappedFail(path)
  let index = indexCacheFile(cacheDir, path)
  let cached = index.len > 0 and fs.fileExists(index)
  let progress: Progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    try: fs.mappedRead(path)
    except CatchableError: discard
    it.progress(if total > 0: Opening * done div total else: 0'i64, PerFile)
  result = openSession(path, progress, if cached: index else: "")
  if index.len == 0 or result.file.kind == skUnknown or result.file.fromCache or
      result.file.demuxPath.len > 0: return
  try:
    fs.createDir(cacheDir)
    {.cast(gcsafe).}:
      result.file.saveIndex(index)
  except ValueError, IOError, OSError:
    discard

proc killedSet(edits: Table[string, FileEdits]; path: string): HashSet[int] =
  if edits.hasKey(path):
    for t in edits[path].shown.lists[teKilled]:
      result.incl t

proc noteTrace(b: var array[StationSide, QualityBuild]; path: string; k: TraceKeys;
    sides: set[StationSide]; killed: bool; flags: set[AmplitudeFlag];
    noisyTested, weakTested: bool; snrDb: float64; minSnrDb: Option[float64]) =
  if not k.isSeismic: return
  let snrTested = minSnrDb.isSome and snrDb.classify notin {fcNan, fcInf, fcNegInf}
  var findings: set[Finding] = {}
  if not killed:
    findings = findingsOf(flags, k.status == tsDead)
  for side in sides:
    let sources = side == ssSources
    b[side].addTrace(TraceNote(file: path, line: if sources: k.srcLine else: k.rcvLine,
      point: if sources: k.srcPoint else: k.rcvPoint,
      component: componentOf(k), killed: killed, findings: findings,
      noisyTested: noisyTested, weakTested: weakTested,
      snrTested: snrTested, lowSnr: snrDb < minSnrDb.get(NaN),
      noisy: noisyTested and afNoisy in flags, weak: weakTested and afWeak in flags))

proc readWhy(trace: int; msg: string): string =
  result = "trace " & $(trace + 1) & " could not be read"
  if msg.len > 0: result.add ": " & msg

func cutShortWhy(f: SeismicFile): string =
  for d in f.log:
    if d.code == dcTruncated and d.severity == sevFatal:
      result = "it is cut short"
      if d.loc.trace >= 0: result.add " at trace " & $(d.loc.trace + 1)
      if d.msg.len > 0: result.add ": " & d.msg
      return

proc judgeRecord(f: ptr SeismicFile; path: string; traces: Slice[int];
    amps: var seq[TraceAmplitude]; unread: openArray[int]; killed: HashSet[int];
    noise: NoiseSettings; outside: openArray[bool]; noisyJudged, weakJudged: var HashSet[int];
    workers: ptr ProcessPool; tick: BreakProgress; amplitude: AmplitudeParams;
    br: var FirstBreaks): bool =
  ## The map's noisy and weak test on the record `traces`, whose statistics are `amps`
  ## (`unread`: rows left out). Sets the flags in `amps`, and puts in `noisyJudged` the
  ## traces the test judged for noisy (not those in the exclusion area, ungrouped, of an
  ## incomplete node or unusable) and in `weakJudged` those it judged for weak (the same and
  ## those in the exclusion area). The traces `outside` the record's template (none given:
  ## empty) are not judged and are not in the statistics the others are judged against, as
  ## the map's check treats them. False when there is nothing to judge or the library
  ## refuses.
  if unread.len >= traces.len: return false
  var off: seq[int] = @[]
  for t in traces:
    if t in killed: off.add t
  # Keep the record's SNR even when the noise check declines the record.
  try:
    {.cast(gcsafe).}:
      br = breaksOfRecord(f, path, traces, off, tick, shared = workers)
      if br.state == bkFailed and cutWhy(f[]).len > 0:
        raise newException(IOError, br.why)
      result = true
      let summary = noiseOfRecord(f[], traces, amps, unread, outside, br, noise, amplitude)
      for i in 0 ..< traces.len:
        if summary.state[i] == nsJudged: noisyJudged.incl traces.a + i
        if summary.state[i] in {nsJudged, nsInArea}: weakJudged.incl traces.a + i
  except ValueError:
    result = false

func anySeismic(f: ptr SeismicFile; traces: Slice[int]): bool =
  for t in traces:
    if f[].index.keys[t].isSeismic: return true

func linearRms(db: float64): Option[float64] =
  if abs(db) < Inf: some(pow(10.0, db / 20)) else: none(float64)

type
  ReceiverRows* = object
    ## The survey's receiver list indexed by station key, made once for a scan
    ## (`initReceiverRows`): a trace finds its record without walking the list.
    list: ptr FoldStations
    first: Table[StationKey, int32] ## a key's first row in the list
    next: seq[int32] ## the next row of the same key, in listing order; -1 after the last

proc initReceiverRows*(list: ptr FoldStations): ReceiverRows =
  ## The rows of `list` by station key, each key's rows in the order the files list them.
  ## The caller keeps `list` alive and unchanged while the index is read.
  result = ReceiverRows(list: list, next: newSeq[int32](list.stations.len))
  for i in countdown(list.stations.high, 0):
    let st = list.stations[i]
    let key = stationKey(st.line, st.point, st.index)
    result.next[i] = result.first.getOrDefault(key, -1)
    result.first[key] = int32(i)

proc receiverRecordRow*(rows: ReceiverRows; k: TraceKeys; code: string): int =
  ## The 0-based index in the receiver list of the record the survey join applied to `k`:
  ## the same station the geometry table takes (exact index, then 0, and index 1 when the
  ## trace's is 0), and among those the last whose coordinates are the ones applied. A
  ## point code (`receiverPointCode`) picks among several. 0 when the survey placed no
  ## receiver: a missing position loses to an in-grid bin whatever the row. Walks only the
  ## rows of those keys.
  if k.rcvLine.isNaN or k.rcvPoint.isNaN or k.rcvX.isNaN or k.rcvY.isNaN: return 0
  let list = rows.list
  let keys = [stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex),
    stationKey(k.rcvLine, k.rcvPoint, 0), stationKey(k.rcvLine, k.rcvPoint, 1)]
  for n in 0 .. (if k.rcvIndex == 0: 2 else: 1):
    var i = rows.first.getOrDefault(keys[n], -1)
    if i >= 0:
      var row = -1
      while i >= 0:
        if list.xs[i] == k.rcvX and list.ys[i] == k.rcvY:
          let id = if i < list.codes.len: list.codes[i] else: 0'u16
          let listed = if id == 0: "" else: list.codeNames[id - 1]
          if code.len == 0 or listed == code: row = i
        i = rows.next[i]
      return if row >= 0: row else: 0
  0

proc jobFeed(f: ptr SeismicFile; g: Slice[int]; held: openArray[TraceAmplitude];
    missed, killed, noisyAt, weakAt: HashSet[int]; br: FirstBreaks;
    job: ptr JobCountInputsObj; shot: bool; survey: ptr SurveyGeometry;
    receivers: ptr ReceiverRows; traceMatch: TraceMatch; it: ItemContext): JobGatherFeed =
  ## Gather `g`'s seismic traces as job observations, from the statistics in `held` (the
  ## gather's, first trace first), the tests' judgements and the SNR the record's judgement
  ## measured (`br`: a trace that carries its unit's value, `snrCarryOf`, gives its dB and
  ## whether it is a node's; the samples are not read again); a trace whose samples could not
  ## be read (`missed`) keeps its keys. The positions are the survey's alone: a header
  ## coordinate is never one. `receivers` indexes the survey's receiver list, in the order
  ## the files gave it: `receiverRow` is the record the join applied, so the one listed first
  ## decides a fold bin (nil: the row stays 0).
  result = JobGatherFeed(shot: shot)
  for t in g:
    let k = f[].index.keys[t]
    if k.isSeismic:
      let sampled = t notin missed and wantsSamples(k, t in killed)
      var o = JobTraceObservation(keys: k, shot: queryOfTrace(f[], t, k),
        killed: t in killed, decodeFailed: t in missed)
      if sampled:
        let a = held[t - g.a]
        o.flags = a.flags
        o.rms = linearRms(a.rmsDb)
        o.noisyTested = t in noisyAt
        o.noisy = afNoisy in a.flags
        o.weakTested = t in weakAt
        o.weak = afWeak in a.flags
        let carry = br.snrCarryOf(t)
        if carry != scNone:
          (o.snrDb, o.snrNode) = (some(br.snrOf(t)), carry == scNode)
      if job.fold and survey != nil:
        var joined = k
        (joined.srcX, joined.srcY, joined.rcvX, joined.rcvY) = (NaN, NaN, NaN, NaN)
        {.cast(gcsafe).}:
          discard joined.applySurvey(survey[])
        o.source = Coordinates(x: joined.srcX, y: joined.srcY)
        o.receiver = Coordinates(x: joined.rcvX, y: joined.rcvY)
        if receivers != nil:
          let code = receiverPointCode(survey[], joined, overwrite = true)
          o.receiverRow = receiverRecordRow(receivers[], joined, code)
      result.traces.add o
  if shot:
    if result.traces.len > 0: result.query = result.traces[0].shot
    if job.shotsAt != nil:
      {.cast(gcsafe).}:
        result.calls = jobShotCalls(job.shotsAt[], f[].rowsOf(g), it, traceMatch)
    else:
      result.calls = JobShotCalls(why: "no X records")
  else:
    let (named, station) = f[].index.keys.gatherReceiver(g)
    result.station = if named: station else: StationKey(line: NaN, point: NaN)

proc measure(f: ptr SeismicFile; path: string; sides: set[StationSide]; killed: HashSet[int];
    b: var array[StationSide, QualityBuild];
    unread: var seq[tuple[path, why: string]]; gathers: seq[Gather];
    noise: NoiseSettings; minSnrDb: Option[float64]; it: ItemContext; workers: ptr ProcessPool;
    relation: ptr SurveyGeometry; domain: RelationDomain; traceMatch: TraceMatch;
    templates: bool; amplitude: AmplitudeParams; job: ptr JobCountInputsObj;
    survey: ptr SurveyGeometry; receivers: ptr ReceiverRows; feeds: var seq[JobGatherFeed]) =
  ## Measures the file into `b`. With a `relation` (the relation records of `domain`) and
  ## `noise.templateOnly`, only the traces the record's template lists are measured: the
  ## others are counted as left out (`leaveOut`), as the map's check marks them, and apart
  ## from them the traces at no station, which the template cannot list. A record
  ## with a seismic trace whose template is not known is measured whole and counted as such
  ## (`measuredWhole`; a receiver gather once, `gatherWhole`), with `relation` nil too when
  ## `templates` (the scan has relation records of the other side). With `job`, each gather
  ## is also added to `feeds` (`jobFeed`; `survey` gives its positions, `receivers` the
  ## listing row the join applied).
  let n = f[].len
  var first = 0
  var held: seq[TraceAmplitude] = @[] # statistics of the traces from `heldFrom` on
  var heldFrom = 0
  var missedAll = initHashSet[int]()
  # traces of the records judged so far that the test judged for noisy, for weak
  var noisyAt = initHashSet[int]()
  var weakAt = initHashSet[int]()
  var leftAt = initHashSet[int]() # traces of the records judged so far outside the template
  var unplacedAt = initHashSet[int]() # of those, the traces at no station
  var nextGather = 0
  var noted = 0 # traces before it are in `b`
  template note(upTo: int; breaks: FirstBreaks = FirstBreaks()) =
    # Counts the traces `noted` .. `upTo` from `held`, tested where the test judged them.
    for t in noted .. upTo:
      if t in missedAll: continue
      let k = f[].index.keys[t]
      if t in leftAt:
        leftAt.excl t
        noisyAt.excl t
        weakAt.excl t
        let placed = unplacedAt.missingOrExcl t
        if k.isSeismic:
          for side in sides: b[side].leaveOut(path, noStation = not placed)
        continue
      let sampled = wantsSamples(k, t in killed)
      let flags = if sampled: held[t - heldFrom].flags else: {}
      noteTrace(b, path, k, sides, t in killed, flags, sampled and t in noisyAt,
        sampled and t in weakAt, breaks.snrOf(t), minSnrDb)
      noisyAt.excl t
      weakAt.excl t
    held = held[(upTo + 1 - heldFrom) .. ^1]
    heldFrom = upTo + 1
    noted = upTo + 1
  it.fileProgress(0, n)
  while first < n:
    it.checkCancelled()
    let last = min(n - 1, first + QcChunk - 1)
    let part = first .. last
    let measured = measureSampleBlock(f[], path, part, killed, amplitude)
    # A cut returns an error or a zero tail. Either way the file is not counted.
    let cut = cutWhy(f[])
    if cut.len > 0:
      raise newException(IOError, extractFilename(path) & ": " & cut)
    for failure in measured.failures:
      missedAll.incl failure.trace
      unread.add (path: path, why: readWhy(failure.trace, failure.message))
    held.add measured.amplitudes
    # (half of a file's share is for the reads, half for the tests)
    it.fileProgress((last + 1 + noted) div 2, n)
    while nextGather < gathers.len and gathers[nextGather].traces.b <= last:
      let g = gathers[nextGather].traces
      inc nextGather
      if g.a < noted or g.b < g.a: continue
      if g.a > noted: note(g.a - 1)
      var rec = held[g.a - heldFrom .. g.b - heldFrom]
      var skip: seq[int] = @[]
      for t in g:
        if t in missedAll or not wantsSamples(f[].index.keys[t], t in killed):
          skip.add t - g.a
      var outside: seq[bool] = @[]
      if noise.templateOnly and (relation != nil or templates) and f.anySeismic(g):
        var found = (known: false, outside: newSeq[bool](), unplaced: newSeq[bool](),
          why: tuNoRecord)
        if relation != nil:
          {.cast(gcsafe).}:
            found = leftOutOfTemplate(f[], g, relation[], domain, traceMatch, it)
        if found.known:
          # a trace at no station (the join did not place it) cannot be in the template either
          outside = move found.outside
          for i in 0 ..< outside.len:
            if found.unplaced[i]:
              outside[i] = true
              unplacedAt.incl g.a + i
            if outside[i]: leftAt.incl g.a + i
        elif domain == rdReceiver:
          # a receiver gather counts once, whatever its records (a trace each, often) and files
          let (named, rcv) = f[].index.keys.gatherReceiver(g)
          for side in sides:
            if named: b[side].gatherWhole(found.why, path, rcv.line, rcv.point)
            else: b[side].gatherWhole(found.why, path, NaN, NaN)
        else:
          for side in sides: b[side].measuredWhole(found.why)
      let tick = proc (done, total: int): bool {.closure, gcsafe.} =
        it.fileProgress((last + 1 + g.a + g.len * done div max(total, 1)) div 2, n)
        true
      var br = FirstBreaks()
      if judgeRecord(f, path, g, rec, skip, killed, noise, outside, noisyAt, weakAt, workers,
          tick, amplitude, br):
        for i in 0 ..< rec.len: held[g.a - heldFrom + i] = rec[i]
      if job != nil:
        feeds.add jobFeed(f, g, held.toOpenArray(g.a - heldFrom, g.b - heldFrom), missedAll,
          killed, noisyAt, weakAt, br, job, domain == rdSource, survey, receivers, traceMatch,
          it)
      note(g.b, br)
      it.fileProgress((last + 1 + noted) div 2, n)
    first = last + 1
  if noted < n: note(n - 1)

var itemBudget* = 256'i64 shl 20
  ## Most bytes of files in hand at once. The pool lets the first file not yet taken run
  ## whatever its size, so a file over the budget runs alone and never waits for ever. Set
  ## only by tests.

type
  QualityFile = object
    ## What the scan knows of one file before it is opened: the traces its edits killed and the
    ## kind the user set for it.
    path: string
    killed: HashSet[int]
    forced: bool
    forcedKind: RecordingKind

  QualityItems = object
    ## What every item of a batch reads, never writes. No `ref` is inside it; the relation
    ## records are reached by `ptr`.
    files: seq[QualityFile]
    cacheDir: string
    noise: NoiseSettings
    minSnrDb: Option[float64]
    amplitude: AmplitudeParams
    shotTemplate, receiverTemplate: ptr SurveyGeometry
      ## the relation records the shot gathers' X records and the receiver gathers' O records
      ## are read from (nil for none); the job keeps them alive and unchanged
    deriveFrom: ptr SurveyGeometry
      ## with no `receiverTemplate`: the X records the receiver gathers' O records are derived
      ## from, by the first receiver gather measured or reduced into the job counts
      ## (`derived`); nil for none
    derived: ptr OnceGeometry ## the O records derived, shared by the preview or Add
    traceMatch: TraceMatch
    templates: bool ## the template is asked for, and some relation records are given
    join: ptr JoinedSurveyObj ## what is joined to each file (nil: nothing)
    survey: ptr SurveyGeometry ## its geometry (nil: no survey, only the moves)
    receiverRows: ptr ReceiverRows
      ## its receiver list indexed, made once for the scan when the job counts fold (nil: none)
    rules: TraceRules ## the project's trace rules
    untold: UntoldKind
    folderRun: bool
    sizes: seq[int64] ## the file sizes: what an item can tell of what runs beside it
    budget: int64
    narrow, wide: int
      ## threads for the first-break passes of a file that runs beside others, and of one that
      ## runs alone (the only file, or too large to share the budget)
    mixed: Atomic[bool] ## `take` saw shot and receiver gathers together: nothing is measured now
    round: int ## 0: the files; 1: those whose kind cannot be told, taken as `takenAs`
    takenAs: ReportSide
    job: ptr JobCountInputsObj ## job count inputs (nil: none)
    folder: string ## the folder a missing-traces message names paths under ("" for a file list)

  QualityOne = object
    ## What one file came to, for `apply` to put with the others in file order: the file's own
    ## stations and notes, nothing kept per trace.
    seismic: bool ## it opened and is a seismic file
    why: string ## why it is unread, in words ("" for it is not)
    sided: bool ## its side was decided
    side: ReportSide
    sideWhy: string
    chose: bool ## its side is the user's choice for the files that cannot be told
    deferred: bool ## left for the second round
    measured: bool
    measureWhy: string ## the measuring failed part-way: it counts nothing
    shortWhy: string ## its walk stopped short
    unread: seq[tuple[path, why: string]] ## the traces whose samples could not be read
    build: QualityBuild ## the file's stations, at its side
    feeds: seq[JobGatherFeed] ## the file's gathers as job observations (with job inputs)
    missingDone: bool ## `missing` was read from this open, before the survey join
    missingRel: string ## the path a missing-traces message uses for this file
    missing: MissingFile ## that read (unjoined keys); noted on the job's thread in file order

  ScanState = object
    ## What the scan has taken of the files so far, in file order.
    builds: array[StationSide, QualityBuild]
    unread, notChecked, deferred: seq[tuple[path, why: string]]
    deferredAt: seq[int]
    read: seq[string]          ## the files the scan read as seismic: only these are taken by the CSV refusal
    counts: SideCounts
    taken: int
    takenAs: ReportSide
    job: ptr JobCountInputsObj ## job count inputs (nil: none)
    plan: JobCountPlan         ## built from `job` on the job's thread
    rows: JobCountBuild        ## the selection's one reduction, fed in file order
    jobWhy: string             ## the reduction failed: why, and nothing more is fed
    missingOn: bool            ## job inputs and relation records: missing traces from the same opens
    missing: MissingRun        ## those files, noted in file order

static:
  doAssert plainData(QualityOne) # (`QualityItems` holds two `ptr` to the relations, no `ref`)
  # what the works hold besides addresses: destroyed on the job's thread, so no `ref` in it
  doAssert plainData(Table[string, FileEdits]) and plainData(EditsSnapshot) and
    plainData(Table[string, RecordingKind]) and plainData(NoiseSettings) and
    plainData(JoinOptions) and plainData(StationMoves) and plainData(TraceRules) and
    plainData(array[PointRole, FoldStations])

proc qualityFile(edits: Table[string, FileEdits]; forced: Table[string, RecordingKind];
    path: string): QualityFile =
  result = QualityFile(path: path, killed: killedSet(edits, path))
  let key = forcedPath(path)
  if key in forced:
    result.forced = true
    result.forcedKind = forced[key]

proc receiverRecords[C: JobContext | ItemContext](a: ptr QualityItems;
    ctx: C): ptr SurveyGeometry =
  ## The ready O records or the derivation shared by the noise check and the job count.
  result = a.receiverTemplate
  if a.deriveFrom != nil:
    ctx.checkCancelled()
    let x = a.deriveFrom
    result = builtOnce(a.derived, ctx, proc (g: var SurveyGeometry) {.gcsafe.} =
      {.cast(gcsafe).}:
        g = derivedReceiverRecords(x[])
        discard derivedBuilds.fetchAdd(1))
    ctx.checkCancelled()

proc qualityItem(it: ItemContext; a: ptr QualityItems; i: int): QualityOne
    {.nimcall, gcsafe.} =
  ## Opens file `i`, tells its side and, when it has one, measures it into a build of its own.
  ## A cancel raises; any other failure is the file's `why`.
  let path = a.files[i].path
  var s: Session = nil
  var workers: ProcessPool # (one thread for the first-break passes of this file's records)
  try:
    s = openKeys(path, a.cacheDir, it)
    result.seismic = s.file.kind != skUnknown
    if a.job != nil and a.round == 0 and a.shotTemplate != nil and
        (a.shotTemplate[].relationCount(rdSource) > 0 or
          a.shotTemplate[].relationCount(rdReceiver) > 0):
      # missing traces from this open, before the join: its figures are the unjoined keys
      let forced = a.files[i].forced
      result.missingRel = missingRel(a.folder, path)
      result.missing = missingOfSession(s, path, result.missingRel, forced,
        a.files[i].forcedKind, a.untold, a.folderRun, 0, rsCannotTell, a.shotTemplate, it,
        false, true, false)
      result.missingDone = true
    if s.file.kind == skUnknown: result.why = "not a SEG-Y, SEG-D or SEG-2 file"
    elif s.file.len == 0: result.why = "has no trace keys"
    else:
      if a.join != nil and (a.survey != nil or a.join.moves.len > 0):
        # the survey on the map and the moves, in memory only, as the recorded fold joins them:
        # a record whose headers name no station finds its template by the survey's
        let progress = proc (done, total: int): bool {.gcsafe, raises: [].} = not it.cancelled
        {.cast(gcsafe).}:
          discard joinOwnFile(s.filePtr, a.survey, a.join.options, a.join.moves, progress)
      let isForced = a.files[i].forced
      let kind =
        if isForced: some(a.files[i].forcedKind)
        else: autoKindOf(s, path, proc () {.gcsafe.} = it.checkCancelled())
      var whole = initStations()
      for k in s.file.index.keys: whole.note(k)
      var fileSide = reportSide(kind, isForced, whole)
      if a.round == 1: fileSide = (a.takenAs, "")
      elif fileSide.side == rsCannotTell and a.untold != ukNotChecked:
        # the user's choice for the files that cannot be told
        let choice = if a.untold == ukShot: rsShot else: rsReceiver
        fileSide = (choice, "")
        result.chose = true
      (result.side, result.sideWhy) = fileSide
      result.sided = true
      if a.round == 0 and fileSide.side == rsCannotTell and a.folderRun:
        result.deferred = true
      elif fileSide.side != rsCannotTell and not a.mixed.load:
        # (a mix seen by the files before this one leaves the rest only counted)
        # (a continuous recording is measured at its receiver stations)
        let side = if fileSide.side == rsReceiver: ssSources else: ssReceivers
        var part: array[StationSide, QualityBuild] = [initQualityBuild(), initQualityBuild()]
        var partUnread: seq[tuple[path, why: string]] = @[]
        try:
          if s.gathers.len > 0:
            let alone = a.files.len == 1 or a.sizes[i] * 2 > a.budget
            workers = newProcessPool(if alone: a.wide else: a.narrow)
          let shot = fileSide.side == rsShot
          let relation = if shot: a.shotTemplate
            elif a.noise.templateOnly and s.gathers.len > 0: a.receiverRecords(it)
            else: a.receiverTemplate
          var killed = a.files[i].killed
          if a.rules.anyKill: # one pass over this file's keys, only with a rule that kills
            for t in a.rules.ruleTraces(s.filePtr[], 0 ..< s.file.len, rkKilled): killed.incl t
          let job = if fileSide.side in {rsShot, rsReceiver}: a.job else: nil
          var feeds: seq[JobGatherFeed] = @[]
          measure(s.filePtr, path, {side}, killed, part, partUnread, s.gathers,
            a.noise, a.minSnrDb, it, addr workers, relation, (if shot: rdSource else: rdReceiver),
            a.traceMatch, a.templates, a.amplitude, job, a.survey, a.receiverRows, feeds)
          result.feeds = move feeds
          result.measured = true
          result.build = part[side]
          result.unread = partUnread
          result.shortWhy = cutShortWhy(s.file)
        except SegCancelledError:
          raise newException(JobCancelledError, "cancelled")
        except JobCancelledError:
          raise
        except CatchableError as e:
          # (a file that fails part-way counts nothing)
          let cut = cutWhy(s.file)
          result.measureWhy = if cut.len > 0: extractFilename(path) & ": " & cut
                              elif e.msg.len > 0: e.msg
                              else: $e.name
  except SegCancelledError:
    raise newException(JobCancelledError, "cancelled")
  except JobCancelledError:
    raise
  except CatchableError as e:
    let cut = if s != nil: cutWhy(s.file) else: ""
    result.why = if cut.len > 0: extractFilename(path) & ": " & cut
                 elif e.msg.len > 0: e.msg
                 else: $e.name
    if a.job != nil and a.round == 0 and a.shotTemplate != nil and not result.missingDone and
        (a.shotTemplate[].relationCount(rdSource) > 0 or
          a.shotTemplate[].relationCount(rdReceiver) > 0):
      result.missingRel = missingRel(a.folder, path)
      result.missing = missingUnread(result.why)
      result.missingDone = true
  finally:
    s = nil
    clearCycleRoots()

proc feed(st: var ScanState; feeds: openArray[JobGatherFeed]; o: ptr SurveyGeometry) =
  ## Adds a file's gathers to the selection's job reduction. A failure of its workspace
  ## stops the reduction (`jobWhy`); the report goes on.
  try:
    for g in feeds:
      if g.shot:
        st.rows.addShotGather(st.plan, g.query, g.calls, g.traces)
      elif o != nil:
        st.rows.addReceiverGather(st.plan, o[], g.station, g.traces)
      else:
        st.rows.addReceiverGather(st.plan, SurveyGeometry(), g.station, g.traces)
  except CatchableError as e:
    st.jobWhy = if e.msg.len > 0: e.msg else: $e.name

proc apply(st: var ScanState; path: string; at: int; one: sink QualityOne;
    args: ptr QualityItems; ctx: JobContext) =
  ## Takes what file `path` came to, as the files before it were: the files are taken in
  ## order, so a mix seen by the files before this one leaves it only counted.
  var why = one.why
  var shortWhy = ""
  if one.missingDone and st.missingOn:
    st.missing.noteMissing(path, one.missingRel, move one.missing, args.untold)
  if args.round == 0 and one.seismic: st.read.add path
  if one.sided:
    if one.chose:
      st.takenAs = if args.untold == ukShot: rsShot else: rsReceiver
      inc st.taken
    if one.deferred:
      st.deferred.add (path: path, why: one.sideWhy)
      st.deferredAt.add at
    else:
      st.counts.note one.side
      if one.side == rsCannotTell:
        st.notChecked.add (path: path, why: one.sideWhy)
      elif not st.counts.isMixed:
        # (a mix is not reported: once both sides are seen, files are only counted)
        if one.measureWhy.len > 0:
          why = one.measureWhy
        elif one.measured:
          let side = if one.side == rsReceiver: ssSources else: ssReceivers
          st.builds[side].absorb one.build
          st.unread.add one.unread
          if st.job != nil and st.jobWhy.len == 0:
            let o = if one.side == rsReceiver and st.job.receiversAt == nil and one.feeds.len > 0:
                args.receiverRecords(ctx)
              else: st.job.receiversAt
            st.feed(one.feeds, o)
          shortWhy = one.shortWhy
  if why.len > 0: st.unread.add (path: path, why: why)
  if shortWhy.len > 0: st.unread.add (path: path, why: shortWhy)

proc runRound(ctx: JobContext; st: ptr ScanState; args: ptr QualityItems; at: seq[int]) =
  ## Measures `args.files` (file `at[k]` of the scan is `args.files[k]`) on the item pool and
  ## takes them in order.
  let count = args.files.len
  var sizes = newSeq[int64](count)
  for k, f in args.files:
    try:
      sizes[k] = max(0'i64, fs.getFileSize(f.path))
    except OSError:
      sizes[k] = 0 # the item says why it cannot be read
  args.sizes = sizes
  args.budget = itemBudget
  let threads = max(1, min(ctx.itemThreads, count))
  args.wide = defaultBreakWorkers()
  args.narrow = max(1, args.wide div threads)
  proc take(k: int; outcome: sink ItemOutcome[QualityOne]) {.closure, gcsafe.} =
    if ctx.cancelled: raise newException(JobCancelledError, "cancelled")
    if outcome.ok:
      st[].apply(args.files[k].path, at[k], outcome.value, args, ctx)
      if st.counts.isMixed: args.mixed.store(true)
    elif outcome.failure.cancelled:
      raise newException(JobCancelledError, "cancelled")
    else:
      let e = outcome.failure
      st.unread.add (path: args.files[k].path, why: if e.msg.len > 0: e.msg else: e.name)
  ctx.setPhase "measuring"
  let ran = ctx.parallelItems(count, args, qualityItem, take,
    ItemOptions(scale: PerFile, cost: sizes, budget: itemBudget))
  if ran.taken < count: raise newException(JobCancelledError, "cancelled")

proc fail(into: ptr QualitySinkObj; why: string; unread: seq[tuple[path, why: string]]) =
  if into != nil:
    into.result = QualityJobResult(ok: false, reason: why, unread: unread)
  raise newException(ValueError, why)

func addrOf[T](r: ref T): ptr T {.inline.} =
  if r.isNil: nil else: addr r[]

proc countPlan(j: ptr JobCountInputsObj): JobCountPlan {.raises: [].} =
  ## The plan the scan reduces against, on the job's thread: the shot table the inputs
  ## share, or, with none, the shots an add read (`arm`). The joined survey is read in
  ## place; the receiver roster is made here, not on the UI thread.
  var roster: seq[StationKey] = @[]
  if not j.joined.isNil:
    roster.newSeq(j.joined.stations[prReceiver].stations.len)
    for i, s in j.joined.stations[prReceiver].stations:
      roster[i] = stationKey(s.line, s.point, 0)
  if j.table.isNil:
    return initJobCountPlan(j.log, roster, j.hasStatusColumn)
  var status = false
  for shot in j.table.view.rows:
    if shot.status.len > 0:
      status = true
      break
  initJobCountPlan(j.table.view, roster, status)

proc shownCounts(rows: sink JobCountRows): JobCountRows =
  ## The preview keeps the job subtotal (`traces`). Rows, fold, issues and a spill file
  ## are not shown: they are dropped, and the spill file with them.
  JobCountRows(traces: rows.traces)

proc scanInto(ctx: JobContext; paths: seq[string]; edits: Table[string, FileEdits];
    into: ptr QualitySinkObj; cacheDir: string; noise: NoiseSettings;
    forced: Table[string, RecordingKind]; untold: UntoldKind; folderRun: bool;
    relations, receivers: ptr SurveyGeometry; traceMatch: TraceMatch; join: QualityJoin;
    amplitude: AmplitudeParams; jobCounts: JobCountScan; derived: var OnceGeometry;
    minSnrDb = none(float64);
    folder = "";
    fileOut: ptr JobFileRows = nil; fileSide: ptr ReportSide = nil) =
  ## The scan of `scanQuality`, on the job's thread, filling `into` (nil: nothing).
  ctx.checkCancelled()
  var st = ScanState(builds: [initQualityBuild(), initQualityBuild()], job: jobCounts.inputs)
  if st.job != nil and relations != nil and
      (relations[].relationCount(rdSource) > 0 or relations[].relationCount(rdReceiver) > 0):
    st.missingOn = true
    st.missing = initMissingRun()
  try:
    if st.job != nil:
      ctx.setPhase "indexing the shot log"
      let j = st.job
      st.plan = countPlan(j)
      let name = if paths.len == 1: paths[0] else: "the selection"
      try:
        st.rows = if j.fold: initJobCountBuild(name, j.grid, j.scratchDir)
          else: initJobCountBuild(name, j.scratchDir)
      except CatchableError as e:
        st.jobWhy = if e.msg.len > 0: e.msg else: $e.name
    # the survey joined, read by every item: made once for every scan of the same survey
    let survey = if join.survey != nil: joinedGeometry(join.survey, ctx) else: nil
    # its receiver list by station, once for the scan: a trace's fold row is a lookup
    var receiverRows = ReceiverRows()
    let indexed = st.job != nil and st.job.fold and survey != nil
    if indexed: receiverRows = initReceiverRows(addr join.survey.stations[prReceiver])
    ctx.checkCancelled()
    # no O records given: those of `relations`, else derived from its X records, once, by the
    # first receiver gather measured or reduced into the job counts (a scan of shot gathers
    # derives none)
    var oRecords = receivers
    var deriveFrom: ptr SurveyGeometry = nil
    if oRecords == nil and relations != nil:
      if relations[].relationCount(rdReceiver) > 0: oRecords = relations
      elif relations[].relationCount(rdSource) > 0: deriveFrom = relations
    # the files, each path once (compared normalised)
    var args = QualityItems(cacheDir: cacheDir, noise: noise, amplitude: amplitude,
      minSnrDb: minSnrDb, untold: untold, folderRun: folderRun, folder: folder,
      traceMatch: traceMatch,
      shotTemplate: relations, receiverTemplate: oRecords, deriveFrom: deriveFrom,
      derived: addr derived,
      templates: noise.templateOnly and (relations != nil or oRecords != nil),
      join: join.survey, survey: survey, rules: join.rules, job: st.job,
      receiverRows: (if indexed: addr receiverRows else: nil))
    var seen = initHashSet[string]()
    var at: seq[int] = @[]
    for path in paths:
      if not seen.containsOrIncl path.normalizedPath:
        at.add args.files.len
        args.files.add qualityFile(edits, forced, path)
    ctx.runRound(addr st, addr args, at)
    if st.deferred.len > 0:
      # the files that cannot be told: the side of those that are, when all are of one
      let one = unanimousSide(st.counts)
      if one == rsCannotTell:
        st.counts.untold += st.deferred.len
        for d in st.deferred: st.notChecked.add (path: d.path, why: d.why)
        st.deferred.setLen 0
      else:
        st.takenAs = one
        st.taken = st.deferred.len
        var again = QualityItems(cacheDir: cacheDir, noise: noise, amplitude: amplitude,
          minSnrDb: minSnrDb, untold: untold, folderRun: folderRun, folder: folder, round: 1,
          takenAs: one,
          traceMatch: traceMatch,
          shotTemplate: args.shotTemplate, receiverTemplate: args.receiverTemplate,
          deriveFrom: args.deriveFrom, derived: args.derived, templates: args.templates,
          join: args.join, survey: args.survey, rules: args.rules, job: args.job,
          receiverRows: args.receiverRows)
        for k in st.deferredAt: again.files.add args.files[k]
        st.deferred.setLen 0
        st.deferredAt.setLen 0
        ctx.runRound(addr st, addr again, newSeq[int](again.files.len))
    ctx.setPhase "reporting"
    ctx.checkCancelled()
    if into != nil:
      into.result = QualityJobResult(ok: true, minSnrDb: minSnrDb, unread: st.unread,
        notChecked: st.notChecked, sides: st.counts, paths: st.read.mapIt(it.normalizedPath),
        taken: takenNote(st.taken, st.takenAs, untold != ukNotChecked))
      if st.counts.isMixed:
        into.result.mixed = mixedNote(st.counts)
      else:
        into.result.receivers = qualityReport(st.builds[ssReceivers])
        into.result.sources = qualityReport(st.builds[ssSources])
      if st.job != nil:
        into.result.jobCounted = true
        if st.counts.isMixed: into.result.jobCountsWhy = into.result.mixed
        elif st.jobWhy.len > 0: into.result.jobCountsWhy = st.jobWhy
        else:
          try:
            var rows = finishJobCountRows(move st.rows, st.plan)
            tapRows(rows)
            into.result.jobCounts = shownCounts(move rows)
          except CatchableError as e:
            into.result.jobCountsWhy = if e.msg.len > 0: e.msg else: $e.name
        into.result.missingCounted = true
        if st.missingOn:
          into.result.missing = finishMissingRun(st.missing, relations, receivers,
            jobCounts.receiversDerived, untold, ctx)
        else:
          into.result.missing = MissingJobResult(ok: false, reason: NoSurvey)
    if fileSide != nil: fileSide[] = unanimousSide(st.counts)
    if fileOut != nil and into == nil and st.job != nil and not st.counts.isMixed and
        st.jobWhy.len == 0:
      fileOut[] = finishJobFileRows(move st.rows, st.plan,
        st.counts.unanimousSide == rsShot)
      tapRows(fileOut[].rows)
  except JobCancelledError:
    raise
  except SegCancelledError:
    raise newException(JobCancelledError, "cancelled")
  except CatchableError as e:
    fail(into, if e.msg.len > 0: e.msg else: $e.name, st.unread)

proc scanQuality*(paths: seq[string]; edits: Table[string, FileEdits]; sink: ptr QualitySinkObj;
    cacheDir = ""; noise = NoiseSettings();
    forced = initTable[string, RecordingKind](); untold = ukNotChecked;
    folderRun = false; relations: ptr SurveyGeometry = nil;
    receivers: ptr SurveyGeometry = nil; traceMatch = tmAuto; join = QualityJoin();
    amplitude = AmplitudeParams(); jobCounts = JobCountScan();
    minSnrDb = none(float64)): JobWork {.jobMaker.} =
  ## The work of a job that scans `paths` and fills `sink` (`qualitySpec`
  ## is the spec to submit it with).
  ##
  ## Each measured trace SNR is tested against `minSnrDb` when set, independently of noise.
  ## Worker-only. `edits` is keyed by the path strings in `paths`.
  ## A cancel raises `JobCancelledError` and leaves
  ## `sink` as it was. `cacheDir` is the index cache folder: "" leaves the
  ## cache alone. A nil `sink` is not filled. `noise` is the user's choice of
  ## exclusion area for the noisy test. `forced` holds the kind the user set for a file in
  ## the Files window, by the canonical path (`reportside.forcedPath`): it replaces the kind
  ## told from the file. Files whose kind cannot be told are taken for what `untold` says;
  ## with "not checked" and `folderRun`, for the side of the files that are told when all of
  ## those are of one (`takenNote` says so), else left out. Up to the item pool's threads of
  ## files are open at once, each measured into a build of its own that is merged in file
  ## order, so the report is the same on one thread and on eight; the files in hand hold at
  ## most 256 MiB together (a file larger than that runs alone). With `noise.templateOnly`
  ## (the setting's default), the traces a record's template does not list are left out: a
  ## shot's X record in `relations`, a receiver gather's O records in `receivers` (nil: the O
  ## records of `relations`, else those derived from its X records as the map derives them,
  ## `derivedReceiverRecords`, once for the job, by the first receiver gather measured or
  ## reduced into the job counts),
  ## found as the map's check finds them
  ## (`recordqc.leftOutOfTemplate`, `traceMatch` as the join's). They are not measured, not
  ## counted in a station or a total, and counted apart (`Totals.outside`); so is a trace at
  ## no station in a record whose template is known (`Totals.noStation`). Before that,
  ## `join` is joined to each file's keys in memory (a record whose headers name no station
  ## finds its template by the survey's; its geometry is made by the first scan that needs it,
  ## and read by every later one). A record whose template is not found is measured
  ## whole and counted by why (`Totals.unknown`), and so is a record of a side with no
  ## relation records when the other side has some; with `relations` and `receivers` both nil
  ## every record is measured whole and none is counted. They are read in place: the work
  ## holds their addresses, never a `ref`, and the caller keeps them alive and unchanged until
  ## the work is back (`Jobs.workingOn`; the app's `holdGeometry`). So are `join.survey` and
  ## `sink`: the work fills the sink through its address and touches no `ref` (the app's
  ## `holdRef`). With `jobCounts.inputs`, the same pass reduces the files to the job's
  ## subtotal (`QualityJobResult.jobCounts.traces`). Receiver job counts use the ready O
  ## records or derive them from X even with the noise template filter off.
  ## Rows, fold, issues and a spill file are dropped when the scan finishes. Add counts
  ## each file afresh.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    var derived = OnceGeometry()
    scanInto(ctx, paths, edits, into, cacheDir, noise, forced, untold, folderRun, relations,
      receivers, traceMatch, join, amplitude, jobCounts, derived, minSnrDb)

proc editsFor(paths: openArray[string]; snap: EditsSnapshot): Table[string, FileEdits] =
  ## `snap` keyed by each listed path, so a killed trace is found under the
  ## path the scan names. A path with no edits is left out.
  for path in paths:
    var key = ""
    let disk = diskOf(path)
    if disk in snap.alias: key = snap.alias[disk]
    elif path in snap.alias: key = snap.alias[path]
    elif disk in snap.byKey: key = disk
    elif path in snap.byKey: key = path
    else:
      let canon = canonical(path)
      if canon in snap.alias: key = snap.alias[canon]
      elif canon in snap.byKey: key = canon
    if key.len > 0 and key in snap.byKey:
      result[path] = snap.byKey[key]

proc fileScan*(path, cacheDir: string; snap: EditsSnapshot; sink: ptr QualitySinkObj;
    noise: NoiseSettings; forced = initTable[string, RecordingKind](); untold = ukNotChecked;
    relations: ptr SurveyGeometry = nil; receivers: ptr SurveyGeometry = nil;
    traceMatch = tmAuto; join = QualityJoin(); amplitude = AmplitudeParams();
    jobCounts = JobCountScan(); minSnrDb = none(float64)): JobWork {.jobMaker.} =
  ## The work of a job that scans the one file `path`, with the edits `snap` holds for it.
  ## The minimum and other scan inputs have the same meaning as in `scanQuality`.
  scanQuality(@[path], editsFor([path], snap), sink, cacheDir, noise, forced, untold,
    relations = relations, receivers = receivers, traceMatch = traceMatch, join = join,
    amplitude = amplitude, jobCounts = jobCounts, minSnrDb = minSnrDb)

proc folderScan*(folder: string; subfolders: bool; cacheDir: string; snap: EditsSnapshot;
    sink: ptr QualitySinkObj; note: ptr QualityNoteObj; noise: NoiseSettings;
    forced = initTable[string, RecordingKind](); untold = ukNotChecked;
    relations: ptr SurveyGeometry = nil; receivers: ptr SurveyGeometry = nil;
    traceMatch = tmAuto; join = QualityJoin(); amplitude = AmplitudeParams();
    jobCounts = JobCountScan(); minSnrDb = none(float64)): JobWork {.jobMaker.} =
  ## The work of a job that lists the seismic files of `folder`, its subfolders only
  ## when `subfolders`, and scans them as `scanQuality` does (`sink`, `relations`, `receivers`,
  ## `join` and `jobCounts` reached in place as it reaches them). `note.capped` says the list
  ## stopped at the file limit: it is set through its address too, and the caller keeps it
  ## alive until the work is back. The supplied minimum SNR applies throughout the scan,
  ## including deferred files.
  let into = sink
  let noted = note
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    ctx.setPhase Listing
    var capped = false
    var paths: seq[string] = @[]
    try:
      paths = listedNames(@[folder], subfolders, capped,
        proc (found: int): bool {.gcsafe, raises: [].} = ctx.progress(int64(found), 0))
    except OSError:
      raise newException(ValueError, CannotList)
    if noted != nil: noted.capped = capped
    ctx.checkCancelled()
    var derived = OnceGeometry()
    scanInto(ctx, paths, editsFor(paths, snap), into, cacheDir, noise, forced, untold, true,
      relations, receivers, traceMatch, join, amplitude, jobCounts, derived, minSnrDb, folder)

proc relationsKey(st: AppState; domain: RelationDomain): string =
  ## Names the relation records of `domain` a scan is given (`qcRelations`), or for a receiver
  ## gather with none given those it derives, by what names them and never by their address
  ## (a geometry freed and another made at its address is not the same): a loaded layer by the
  ## id its load gave it, O records derived by the X records they come from, the template made
  ## by its revision.
  let i = st.survey.listedLayer(domain)
  let made = st.spreads.relations
  if i >= 0: "layer " & $int(st.survey.layers[i].id)
  elif domain == rdReceiver and (not st.derivedReceivers.isNil or made.isNil or
      made[].relationCount(rdReceiver) == 0):
    "derived from " & st.relationsKey(rdSource)
  elif not made.isNil and made[].relationCount(domain) > 0: "template " & $st.spreads.revision
  else: "none"

proc forcedKindsKey(st: AppState): string =
  ## The kinds the user set (`forcedKinds`), sorted by path, so a change of them names a
  ## different preview. The same words the Trace quality window uses.
  var forced: seq[string] = @[]
  for path, kind in st.forcedKinds: forced.add path & "=" & $kind
  forced.sort()
  forced.join(";")

proc qualitySnrLimit*(st: AppState): Option[float64] {.inline.} =
  ## The project's optional Minimum SNR in dB for a new Trace quality scan.
  snrLimitOf(st.inProject, st.project.doc.qcLimits)

proc qualitySnrChanged*(st: AppState; scan: QualityJobResult): bool {.inline.} =
  ## Whether the current minimum differs by value from the completed scan's minimum.
  scan.minSnrDb != st.qualitySnrLimit

proc qualitySettingsKey(st: AppState): string =
  $st.noiseInEffect & "|" & $st.amplitudeInEffect & "|" & $st.settings.join.traceMatch &
    "|x " & st.relationsKey(rdSource) & "|o " & st.relationsKey(rdReceiver)

proc qualityInputsKey*(st: AppState): string =
  ## Names everything a scan's figures depend on apart from its files and their edits, cheaply
  ## enough for every frame: the SNR, noise exclusion and amplitude limits in effect (the project's
  ## when a part was set, else today's), how traces find their channels, the relation records
  ## of each side (`relationsKey`), the survey joined (`qualityJoinKey`) and the project's
  ## rules that kill. An answer whose key is not the one now is stale.
  let minimum = st.qualitySnrLimit
  result = $minimum.isSome & "|" & $cast[uint64](minimum.get(0.0)) & "|" &
    st.qualitySettingsKey & "|" &
    st.qualityJoinKey & killRulesId(st.traceRules) # (a rule that kills leaves traces out)

proc folderQualityInputs(st: AppState; folder: string; subfolders: bool;
    untold: UntoldKind): FolderQualityInputs =
  result = FolderQualityInputs(folder: folder, subfolders: subfolders, untold: untold,
    settings: st.qualitySettingsKey, forced: st.forcedKindsKey,
    survey: surveySignature(st.survey), join: st.joinOptions, vendorGen: st.vendorGen,
    project: st.project.dir, rules: killRulesId(st.traceRules))

proc movesMatch(sink: QualitySink; st: AppState): bool =
  let revision = st.stationMovesRevision
  if sink.movesSeen != revision:
    sink.movesSame = sink.folderMoves == st.stationMoves
    sink.movesSeen = revision
    inc sink.movesCompared
  result = sink.movesSame

proc qualityFolderMatches*(st: AppState; run: FolderRun): bool =
  ## Whether the latest Folder scan used the current folder and non-SNR inputs.
  ## Station moves are compared at most once per station-moves revision.
  ## Safe while the worker runs. The submitted inputs and the memo belong to the UI thread.
  let sink = QualitySink(run.sink)
  let choice = st.settings.quality
  result = sink != nil and sink.folderInputs ==
    st.folderQualityInputs(choice.folder, choice.subfolders, choice.untold) and
    sink.movesMatch(st)

proc movesCompared*(run: FolderRun): int =
  ## How many times the station moves were compared with those of the Folder scan `run`
  ## (at most once for each station-moves revision).
  let sink = QualitySink(run.sink)
  if sink != nil: result = sink.movesCompared

proc binningOf(x0, y0, azimuth, along, across, firstInline, firstCrossline: float64;
    inlines, crosslines: int): Binning =
  gridBinning(x0, y0, azimuth, crosslineSpacing = along, inlineSpacing = across,
    inlines = inlines, crosslines = crosslines, firstInline = firstInline,
    firstCrossline = firstCrossline)

proc binningOf(spec: JobGridSpec): Binning =
  binningOf(spec.x0, spec.y0, spec.azimuthDeg, spec.binAlong, spec.binAcross,
    spec.firstInline, spec.firstCrossline, spec.inlines, spec.crosslines)

proc jobFoldGrid*(st: AppState): Option[Binning] =
  ## The grid a job-count preview bins on: the one the last capture used, when this
  ## session has one, otherwise the survey fold grid with the project's bin sizes;
  ## 0 means the natural size. None when no survey grid can be laid.
  if st.jobCounts.hasHeldGrid:
    let spec = st.jobCounts.heldGrid
    if spec.on and spec.inlines > 0 and spec.crosslines > 0 and spec.binAlong > 0 and
        spec.binAcross > 0:
      return some(binningOf(spec))
  let along = if st.project.doc.foldAlong > 0: st.project.doc.foldAlong else: NaN
  let across = if st.project.doc.foldAcross > 0: st.project.doc.foldAcross else: NaN
  surveyFoldGrid(st.survey, along, across)

type HeldJob = object
  ## What a capture reads of the job tables on the worker, in one snapshot.
  read: bool            ## the store answered
  grid: Option[Binning] ## the stored fold grid; none before the first commit stores one
  generation, shotRevision: int64

proc heldJob(access: RecordsAccess): HeldJob =
  ## The project's stored fold grid, generation and shot table revision, read on the
  ## worker. `read` is false when the store did not answer.
  result = HeldJob(grid: none(Binning))
  if access.isNone: return
  let asked = access.link.ask(foldTileRequest(access.store,
    FoldTileAsk(limit: 1, countedGrid: true)), jobAskMs)
  if asked.kind != akOk: return
  result.read = true
  result.generation = asked.foldPage.generation
  result.shotRevision = asked.foldPage.revision.shots
  let g = asked.foldPage.grid
  if g.id > 0 and g.inlines > 0 and g.crosslines > 0 and g.binAlong > 0 and g.binAcross > 0:
    result.grid = some(binningOf(g.x0, g.y0, g.azimuthDeg, g.binAlong, g.binAcross,
      g.firstInline, g.firstCrossline, g.inlines, g.crosslines))

proc appJobCountInputs*(st: var AppState): tuple[inputs: JobCountInputs; key: string] =
  ## The job count inputs of what is loaded now, with the name of what they were made from:
  ## the shot table's view, shared, the survey's receiver stations, read by the job, and its
  ## relation records, and the survey fold grid (`jobFoldGrid`). A row is not copied here.
  ## Kept until the table, the survey or that grid's spacing or origin change.
  let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
  let grid = st.jobFoldGrid
  var along = st.project.doc.foldAlong
  var across = st.project.doc.foldAcross
  if st.jobCounts.hasHeldGrid:
    let spec = st.jobCounts.heldGrid
    if spec.on and spec.inlines > 0 and spec.crosslines > 0 and spec.binAlong > 0 and
        spec.binAcross > 0:
      along = spec.binAlong
      across = spec.binAcross
  var gridKey = "none"
  if grid.isSome and grid.get.inlines > 0 and grid.get.crosslines > 0:
    let g = grid.get
    let origin = g.location(0)
    gridKey = $g.inlines & "x" & $g.crosslines & "@" & $origin.x & "," & $origin.y &
      " " & $along & "x" & $across
    if g.crosslines > 1:
      let next = g.location(1)
      gridKey.add " a" & $hypot(next.x - origin.x, next.y - origin.y)
    if g.inlines > 1:
      let next = g.location(g.crosslines)
      gridKey.add " c" & $hypot(next.x - origin.x, next.y - origin.y)
  result.key = $st.shotLogsRevision & "|" & st.qualityJoinKey & "|x " &
    st.relationsKey(rdSource) & "|o " & st.relationsKey(rdReceiver) & $(not o.isNil) &
    "|fold " & gridKey
  let kept = st.jobCounts.keptInputs(result.key)
  if kept of JobCountInputs:
    result.inputs = JobCountInputs(kept)
  else:
    let table = if st.shotTableListed: st.shotTableView else: nil
    result.inputs = newJobCountInputs(table, st.qualityJoin, x, o, grid,
      scratchDir = (if st.indexCache.len > 0: st.indexCache else: getTempDir()))
    st.keepJobCountInputs(result.key, result.inputs)

proc contentIdOf(ctx: JobContext; access: RecordsAccess; path: string): ContentId =
  ## The content of `path` (`findContent`, with the hash of every byte when it is needed):
  ## confirmed, found by its hash, or made. `ContentId(0)` when it cannot be read or written.
  result = ContentId(0)
  if access.isNone: return
  try:
    let found = findContent(ctx, access, path, hashing = true)
    if found.failure.len == 0 and found.content.isSome: result = found.content.get
  except IOError, OSError:
    result = ContentId(0)

proc specOf(grid: Binning): JobGridSpec =
  ## The fold grid as a row to store. Origin, first inline and first crossline from
  ## bin 0 (the map's pre-plot fold numbers its lines the same way, so the two grids
  ## compare equal); sizes measured, else 1. `putBins` writes line numbers from them.
  if grid.inlines <= 0 or grid.crosslines <= 0: return
  let c0 = grid.location(0)
  result.on = true
  result.x0 = c0.x
  result.y0 = c0.y
  result.firstInline = c0.inline
  result.firstCrossline = c0.crossline
  result.inlines = grid.inlines
  result.crosslines = grid.crosslines
  result.madeAt = nsOf(getTime())
  var (ux, uy) = (0.0, 1.0)
  var sizeAlong = NaN
  var sizeAcross = NaN
  if result.crosslines > 1:
    let c1 = grid.location(1)
    let d = hypot(c1.x - c0.x, c1.y - c0.y)
    if d > 0:
      sizeAlong = d
      (ux, uy) = ((c1.x - c0.x) / d, (c1.y - c0.y) / d)
  if result.inlines > 1:
    let c1 = grid.location(result.crosslines)
    let d = hypot(c1.x - c0.x, c1.y - c0.y)
    if d > 0:
      sizeAcross = d
      if result.crosslines <= 1:
        let (vx, vy) = ((c1.x - c0.x) / d, (c1.y - c0.y) / d)
        (ux, uy) = (-vy, vx)
  if sizeAlong != sizeAlong or sizeAlong <= 0:
    sizeAlong = if sizeAcross != sizeAcross or sizeAcross <= 0: 1.0 else: sizeAcross
  if sizeAcross != sizeAcross or sizeAcross <= 0: sizeAcross = sizeAlong
  result.binAlong = sizeAlong
  result.binAcross = sizeAcross
  result.azimuthDeg = radToDeg(arctan2(ux, uy))
  if result.azimuthDeg != result.azimuthDeg: result.azimuthDeg = 0

proc countsFold*(inputs: JobCountInputs): tuple[fold: bool; inlines, crosslines: int] =
  ## The fold flag and grid size of `inputs`, so a test can see an add left them.
  if inputs.isNil: return
  (inputs.fold, inputs.grid.inlines, inputs.grid.crosslines)

proc countsGrid*(inputs: JobCountInputs): Option[Binning] =
  ## The fold grid `inputs` bins on. None when `inputs` is nil or counts no fold,
  ## so a test can tell two cached previews apart when they lay the same number of bins.
  if not inputs.isNil and inputs.fold:
    result = some(inputs.grid)

proc requestJobCountPreview*(st: var AppState; consumer: JobCountConsumer; inputs: JobCountInputs;
    inputsKey: string; paths: seq[string] = @[]; folder = ""; subfolders = false;
    untold = none(UntoldKind); title = "Job counts preview"; auto = false;
    fresh = false): QualitySink =
  ## A report's entry to the job counts' shared preview (`requestJobCounts`): the files `paths`,
  ## or the seismic files of `folder` (its subfolders only when `subfolders`), scanned once with
  ## the report's inputs as the Trace quality tabs scan them, and reduced against `inputs`
  ## (named by `inputsKey`, which changes with them). The key also names the trace edits
  ## (`editsRevision`), the kinds the user forced, the choice for files whose kind cannot be
  ## told (a file list applies it as a folder does), the shot log's revision and the template's
  ## (`spreads.revision`). The survey and the relation records are in `qualityInputsKey`. A
  ## change of any of them replaces the preview; a changed edit is not the scan in force. The
  ## same open counts missing traces (`QualityJobResult.missing`, unjoined keys) when relation
  ## records are loaded, its receiver side marked derived from the X records when no O file is
  ## loaded, as the Missing traces window marks it. The Missing traces report asks with `jcMissing` and reads the rows; the
  ## Trace quality report with `jcQuality`. A selection and inputs already previewed are joined,
  ## not scanned again; others are a scan of their own (`requestPreview`, with `fresh` for a
  ## run the user asked for). `untold` is the choice for files whose kind cannot be told (none:
  ## Trace quality's setting), `title` and `auto` those of the scan's job. The sink of the
  ## preview `consumer` reads, filled when its scan is done; nil for an empty selection.
  if paths.len == 0 and folder.len == 0:
    st.closeJobCounts(consumer)
    return nil
  # (a file list takes the files whose kind cannot be told as a folder does: both name the choice)
  let choice = untold.get(st.settings.quality.untold)
  let selection = (if folder.len > 0: folder & "|" & $subfolders
    else: paths.mapIt(it.normalizedPath).join(";")) & "|" & $choice
  let key = selection & "|" & st.qualityInputsKey & "|" & inputsKey & "|e " &
    $st.editsRevision & "|f " & forcedKindsKey(st) & "|logs " & $st.shotLogsRevision &
    "|grid " & $st.spreads.revision
  let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
  let joined = st.qualityJoin
  let note = QualityNote()
  let sink = QualitySink(note: note)
  if folder.len > 0:
    sink.folderInputs = st.folderQualityInputs(folder, subfolders, choice)
    sink.folderMoves = joined.moves
    sink.movesSeen = st.stationMovesRevision
    sink.movesSame = true
  let join = QualityJoin(survey: addr joined[], rules: st.traceRules)
  # (no O file loaded: the O records are derived from the X records, as the Missing window says)
  let jobCounts = JobCountScan(inputs: addr inputs[],
    receiversDerived: st.survey.listedLayer(rdReceiver) < 0)
  let (xAt, oAt) = ((if x.isNil: nil else: addr x[]), (if o.isNil: nil else: addr o[]))
  let minSnrDb = st.qualitySnrLimit
  let work = if folder.len > 0:
      folderScan(folder, subfolders, st.indexCache, st.editsSnapshot, addr sink[], addr note[],
        st.noiseInEffect, st.forcedKinds, choice, relations = xAt,
        receivers = oAt, traceMatch = st.settings.join.traceMatch, join = join,
        amplitude = st.amplitudeInEffect, jobCounts = jobCounts, minSnrDb = minSnrDb)
    else:
      scanQuality(paths, editsFor(paths, st.editsSnapshot), addr sink[], st.indexCache,
        st.noiseInEffect, st.forcedKinds, choice, relations = xAt,
        receivers = oAt, traceMatch = st.settings.join.traceMatch, join = join,
        amplitude = st.amplitudeInEffect, jobCounts = jobCounts, minSnrDb = minSnrDb)
  var spec = qualitySpec(if folder.len > 0: @[folder] else: paths)
  spec.title = title
  spec.auto = auto
  let id = st.requestJobCounts(consumer, JobCountRequest(key: key, spec: spec, work: work,
    sink: sink, fresh: fresh, paths: paths, folder: folder, subfolders: subfolders,
    inputs: inputs))
  if id != NoJob:
    # the job reads them, and fills the sink, in place: the state keeps them until its work is
    # back
    for g in [x, o]: st.holdGeometry(id, g)
    for pin in [RootRef(sink), note, joined, inputs]: st.holdRef(id, pin)
  result = QualitySink(st.jobCounts.previewSink(consumer))

proc copyForAdd(shared: JobCountInputs): JobCountInputs =
  ## The add's own inputs. The preview's fold and grid, and its shot table, are not copied.
  if shared.isNil: return JobCountInputs()
  JobCountInputs(shots: shared.shots, receivers: shared.receivers,
    shotsAt: shared.shotsAt, receiversAt: shared.receiversAt, scratchDir: shared.scratchDir,
    joined: shared.joined)

type
  AddScanObj = object of AddEnv
    mine: JobCountInputs
    snap: EditsSnapshot
    cacheDir: string
    noise: NoiseSettings
    forced: Table[string, RecordingKind]
    choice: UntoldKind
    traceMatch: TraceMatch
    amplitude: AmplitudeParams
    xAt, oAt: ptr SurveyGeometry
    join: QualityJoin
    derived: bool
    derivedO: OnceGeometry
    access: RecordsAccess
    survey: Option[Binning]
  AddScan = ref AddScanObj

proc scanOf(env: ptr AddEnv): ptr AddScanObj {.inline.} = cast[ptr AddScanObj](env)

proc countOne(env: ptr AddEnv; ctx: JobContext; path: string): tuple[rows: JobFileRows;
    read, told: bool] {.nimcall, gcsafe.} =
  let scan = scanOf(env)
  var rows: JobFileRows
  var side = rsCannotTell
  try:
    scanInto(ctx, @[path], editsFor(@[path], scan.snap), nil, scan.cacheDir, scan.noise,
      scan.forced, scan.choice, false, scan.xAt, scan.oAt, scan.traceMatch, scan.join,
      scan.amplitude, JobCountScan(inputs: addr scan.mine[], receiversDerived: scan.derived),
      scan.derivedO, fileOut = addr rows, fileSide = addr side)
    (rows, true, side in {rsShot, rsReceiver})
  except JobCancelledError:
    raise
  except CatchableError:
    (JobFileRows(), false, false)

proc contentOne(env: ptr AddEnv; ctx: JobContext; path: string): ContentId {.nimcall, gcsafe.} =
  contentIdOf(ctx, scanOf(env).access, path)

proc heldOne(env: ptr AddEnv): tuple[read: bool; generation, shotRevision: int64;
    grid: Option[Binning]] {.nimcall, gcsafe.} =
  let h = heldJob(scanOf(env).access)
  (h.read, h.generation, h.shotRevision, h.grid)

proc arm(env: ptr AddEnv; shots: sink ShotView; hasStatus: bool) {.nimcall, gcsafe.} =
  let mine = scanOf(env).mine
  mine.log = ensureMove shots
  mine.hasStatusColumn = hasStatus

proc prepare(env: ptr AddEnv; stored: Option[Binning]): tuple[spec: JobGridSpec;
    store: bool] {.nimcall, gcsafe.} =
  let scan = scanOf(env)
  let use = if stored.isSome: stored else: scan.survey
  if use.isNone: return
  scan.mine.fold = true
  scan.mine.grid = use.get
  let spec = specOf(use.get)
  (spec, stored.isNone and spec.on)

proc startJobCountAdd(st: var AppState; cmd: Command): string =
  ## Builds the add from the selection the ready preview was asked with, and starts it.
  ## With no ready preview there is nothing to add: no work is built, and the start
  ## refuses it at once (`NothingSelected`).
  ## An unconfirmed window press starts nothing and is not logged. The job's inputs are
  ## its own: the preview's are not written.
  let fromAgent = cmd.origin == coAgent
  if not st.inProject: return "no project is open"
  if st.recordsAccess.isNone: return "the records database is not open"
  let sel = st.jobCounts.readySelection(cmd.jobConsumer)
  let shared = if sel.inputs of JobCountInputs: JobCountInputs(sel.inputs) else: nil
  let mine = copyForAdd(shared)
  let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
  let joined = st.qualityJoin
  let snap = st.editsSnapshot
  let noise = st.noiseInEffect
  let amplitude = st.amplitudeInEffect
  let forced = st.forcedKinds
  let rules = st.traceRules
  let traceMatch = st.settings.join.traceMatch
  let choice = st.settings.quality.untold
  let cacheDir = if st.indexCache.len > 0: st.indexCache else: getTempDir()
  let derived = st.survey.listedLayer(rdReceiver) < 0
  let survey = st.jobFoldGrid
  let access = st.recordsAccess
  let scan = AddScan(mine: mine, snap: snap, cacheDir: cacheDir, noise: noise,
    forced: forced, choice: choice, traceMatch: traceMatch, amplitude: amplitude,
    xAt: x.addrOf, oAt: o.addrOf, join: QualityJoin(survey: joined.addrOf, rules: rules),
    derived: derived, access: access, survey: survey)
  let sink = CountSink()
  let scratchDir = if mine.scratchDir.len > 0: mine.scratchDir else: cacheDir
  let work = if not sel.found: JobWork(nil)
    else: addJob(AddBits(paths: sel.paths, folder: sel.folder, subfolders: sel.subfolders,
      access: access, scratchDir: scratchDir, choice: st.jobCounts.switchChoice), addr scan[],
          countOne, contentOne, heldOne, arm,
      prepare, addr sink[])
  result = st.startAddJobCounts(fromAgent, cmd.jobConfirmed, st.askPass, work, sink)
  if result.len > 0: return
  let id = st.jobCounts.commitJob
  for g in [x, o]: st.holdGeometry(id, g)
  st.holdRef(id, scan)
  st.holdRef(id, mine)
  st.holdRef(id, joined)

setAddJobCountsHook(startJobCountAdd)
