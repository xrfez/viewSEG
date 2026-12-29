## The receiver gather (`ckReceiverGather`, `core/receivergather`): one receiver station's
## trace from every seismic file the Files window lists, collected in memory; an edit of its
## trace is made in that trace's file, and a list of edits is not imported into it.
##
## Synthetic files only: shots of the map fixture's survey (an X file places channel 5 of
## each record at receiver 100/105), written here one file each.
##
## - Every gathered trace equals the source trace bit for bit, in record-time order (the
##   files' order is the reverse), and the session names the file of each trace; the traces
##   keep their own source stations.
##   Without the station extension the written headers lost the shared receiver.
## - A file with no trace at the station is counted and said, a file of another sample
##   interval is skipped and named, a longer trace is cut and a shorter one padded with
##   zeros, and the sentence says each.
## - The traces' limit stops the gather and says so; no listed file holding the station gives
##   no session and a sentence.
## - Every edit command (an import of an edit list too) is refused with a sentence, no edits
##   are kept for the gather, and its edit key is no file's.
## - A cancelled gather leaves no session; stepping the main panel to another listed file
##   while the job runs does not cancel it.
## - A trace whose start differs by whole samples is shifted onto the gather's axis, one by a
##   part of a sample is left out and named; a file whose interval is not given sets nothing.
## - The survey is the map's, with or without a project, and a survey still loading refuses
##   the command. A file listed twice is read once; a trace killed by its file's edit or a
##   project rule stays in the gather, its samples read, shown killed and drawn blank, and the
##   gather's first breaks leave it out; an edit of the file open meanwhile shows in the
##   gather, and closing the gather forgets its source files and edits; "any component" takes
##   every component.
## - A full gather opens no later file; a single trace over the byte limit is refused.
## - The gather's key reaches no file system call, a reopen is refused, and replacing it says
##   it was closed.
## - A station move (every trace, or from a time on) shows in the open gather at once, with no
##   gather job, and in a file open beside it; taking it away gives the positions and offsets
##   back, also for a gather made with the move in effect; a move made while a gather is read
##   reaches it; an offset worked out anew stays in the gather's unit. A header offset the
##   gather already converted, with no source coordinates, is not scaled again.
## The in-memory gather has no Recorded layer after a station move, and the No position filter
## and the hover note say so (they said that its positions were being read).
## - Where the survey set both ends in a length unit, the offset is their distance, not the
##   header's (another unit, a stale or a signed number), nor a distance of angles; the same
##   under both joins, and after a move and its removal as in a gather made anew. A file with
##   coordinates of its own, or whose source the survey lacks, keeps its offset, converted, and
##   its pick.
##
## - SEG-Y and SEG-D files of the vibroseis sample listed together give the traces of both
##   formats at a station, asked from a trace of either (the SEG-Y code 12 and the SEG-D
##   sensor type 2 are one sensor, and the sentence says so). Different sensors are never
##   one component (`sensorsMatch`, checked over every pair of a small set): two known kinds
##   decide alone, in one format or two (a Rev 2 vertical asked takes a Rev 3 vertical of
##   group index 3, and no Rev 3 inline of group index 2); a kind not known matches only the
##   same number in the same format (a SEG-Y survey ordinal takes no SEG-D trace), and in
##   SEG-D only with neither kind known (a group index 2 takes no Rev 2 vertical, a Rev 2
##   accelerometer no Rev 3 inline of group 6; the sentence counts those taken by number); a trace
##   that states no component is taken only for one that states none, or for "any
##   component". An ask that names no trace is refused with a number alone, and with a kind
##   takes that kind only. Each file at the station that is not taken is named with why, from
##   all its traces there.
##
## - A project survey being updated while one is loaded refuses the command with its own
##   sentence; a survey that failed to load gets the same note as one never loaded.
##
## Seen to fail: with the family taken from a code that is not 0, the survey ordinal's ask was
## of no format and took the SEG-D trace numbered 2; with the number deciding within a format
## before the kinds, the Rev 3 inline of group index 2 was taken for the Rev 2 vertical (and
## the pairs check failed); with the refusal of a number alone taken out, the ask ran; with
## only the first trace's reason kept, "d-mixed.sgd" said its traces state no component;
## with a trace that states nothing matching a known kind of its number, the pairs check
## failed; with a SEG-D number matched against one known kind, the Rev 2 accelerometer's
## gather took the Rev 3 inline of group 6 (and the pairs check failed); with no wording for
## an ask of no format, "a-group2.sgd" was said to be of another format. With a
## SEG-D group index 2 paired with a SEG-Y vertical, "sensorPairing" took the
## inline trace in; with the sensor numbers of the two formats not tied, the SEG-Y trace's gather
## held 6 SEG-Y traces and no SEG-D one ("6 files have no trace at the station"); with the
## project-survey update not told apart, "surveyUpdating" found the loading sentence; with the
## obsolete cancelled-restore expectation, the ordered job finished and never reached jsCancelled;
## with the fallback for a failed restore taken out, the gather was refused;
## with the window test taken out, "b-far.sgy" came as a trace of zeros; with the refusal in
## `editTraces` taken out, "an edit is refused" failed on the first edit; with the sort by record
## time left out, trace 0 was the first file's, not the earliest shot's; with the listed files
## back in the job's reads, "stepAway" ended with a cancelled gather; with the broad "gather"
## text match in `lastSaid`, an injected late "Opened" message displaced the station result;
## with the shift taken out, "a later start was not shifted"; with no survey given, no trace
## was found; with the look for files listed twice taken out, 3 traces came, not 2; with the
## reopen refusal taken out, "a reopen was not refused"; with the gather skipped again where
## open files take moves (either of the two places), or matched to the survey like a file (either
## place), "the gather did not take the move"; with a gather's earlier positions not remembered,
## "the move was not taken back"; with no moves queued for an arriving gather, "the move made
## during the gather is missing"; with no offset scale, or a survey distance scaled too, "the
## moved offset is in the wrong unit"; with the replaced offset not converted, or a survey
## distance converted, "the offset taken back is in the wrong unit"; with a kept offset scaled
## on a gather move (source coordinates missing), "a kept offset was scaled"; with the header's
## offset kept beside two surveyed ends, "the survey's distance is not shown"; with the one a
## move saved kept, "the offset taken back is not the gather's"; with a surveyed distance left
## out for the angles of its file, "a surveyed distance was left out";
## with every interval accepted, the first file's interval set the gather's and the run
## overflowed; with the stop flag not set, 150 files were touched; with the single-trace check
## taken out, no file said "over the memory limit"; with
## the "closed" line taken out, none was said; with the exact component only, "any component"
## found none; with the loading check taken out, the gather ran with the survey loading. With
## killed traces left out (before they were kept), "killed" found 4 traces, not 5; with the
## gathers not following their files' edits each frame, the open file's reversal did not
## reach the gather; with the gather's bindings not dropped at its close, 2 gathers were bound,
## not 1; with no refusal of an import on a gather, "an edit is refused: import edits".

## Waiting for a loose file missed the ordered restore. Dropping the held listing
## on a damaged part lost the gather's warning.
## With the GatherRunning refusal removed from startReceiverGather, "the second ask was not
## refused" (a second gather job started).
## With only length units passed through, a survey placed in degrees still said metres.
## Ignoring placement lost the unit on the join and on its layer after closing the file.
## Without the coordinate-library check, a build without PROJ timed out waiting for EPSG:4326.
## Without waiting for the reopened source check, its edits were refused in the Windows build.
## Omitting either length filter admitted degrees as a length.
## Without the length checks, Fill used 0.000488 degrees for 100 ft in both the gather
## and the record. Without the angle exclusions, Replace picked all three traces.
## Treating a derived midpoint as a derived offset discarded the feet header. Dropping
## the unit or join check rejected a length or an unjoined header. Omitting the label
## or message check showed metres or left the missing picks unexplained.
## With source Y shown to two decimals, "a gather in degrees shows 54.15 for 54.1476547".
## With the gather's revision naming a Trace table key, "29 (electric field, in-line)"
## appeared in the Rev 1 trace's numeric cell.
## With a row given the gather's start and its first sample's clock kept, `stampedDelays`
## said "[2.0, 6.0]: 1 shot time is 2026-03-01 00:00:00.004".
## Without the gather carrying its rows' own starts, `bothKindsOfStart` said "gather trace 1
## of continuous.sgd".
## Judging a Replace gather used the survey as its own evidence. Without the gather reason
## the filter gave a generic view message.

import std/[assertions, atomics, locks, math, os, sequtils, sets, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[components, crsdef, cutfile, edits, filesystem, firstbreaks, jobs, join,
  readout, receivergather, session, state, stationmoves, tracerules]
from viewSEG/core/mapkinds import mfNoPosition, mfNoisy
from viewSEG/core/reads/panels import surveyLengthUnit, surveyPositionUnit
import viewSEG/core/records/schema
import viewSEG/core/store/db
from viewSEG/core/coords import HaveCoords
from viewSEG/core/vendormaps import publishVendors
from viewSEG/core/unknownstart import readHeaderKeys
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import viewSEG/view/[displayheader, headerviews]
import utils/[fixtures, gatherpositions, shotclocks, steps, waiting, tilefixtures]

const
  Samples = 16
  Time0 = 1_700_000_000.0
  Station = (line: 100.0, point: 105.0) ## channel 5 of a record the X file lists

var gate: Gate
var cutGatherMaps: int
var reached: Atomic[bool]
var keyTouched: Atomic[bool] ## a file system call named a gather's key
var touchLock: Lock
var touched: HashSet[string] ## files the job's threads touched
var mainThread: int

proc holdOpen(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op in {foOpen, foMapped} and path.endsWith("b-shot2.sgy") and
        getThreadId() != mainThread:
      reached.store(true)
      var waited = 0
      while not gate.isOpen and waited < 60_000:
        sleep 1
        inc waited

proc watchKeys(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if "gathered" in path or '\0' in path: keyTouched.store(true)

proc countOpens(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op in {foOpen, foMapped} and getThreadId() != mainThread and path.endsWith(".sgy"):
    {.cast(gcsafe).}:
      withLock touchLock:
        touched.incl path

proc shotFile(path: string; record: int64; time: float64; intervalUs = 2000.0;
    samples = Samples; t0Ms = 0.0; rev1 = false; code = 0; system = 1'i16; source = false;
    offset = NaN) =
  ## A record of 30 channels; the sample `i` of channel `ch` is its own number.
  var opts = SegyOutputOptions(traceSorting: 1, measurementSystem: system)
  if rev1: opts.revision = SegyRevision(major: 1, minor: 0)
  var w = openSeismicWriter(path, opts)
  for ch in 1 .. 30:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    k.srcPoint = 1000.0 + float64(record) # the X record's source
    k.time = time
    if source: (k.srcX, k.srcY) = (1000.0, 2000.0)
    if not offset.isNaN: k.offset = offset
    k.t0Ms = t0Ms
    k.traceCode = int16(code)
    (k.intervalUs, k.status) = (intervalUs, tsLive)
    var buf = newSeq[float32](samples)
    for i in 0 ..< samples: buf[i] = float32(int(record) * 1000 + ch * 10) + float32(i) * 0.37'f32
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

proc breakFile(path: string; record: int; offset: float64; system: int16; source = false;
    units = 0) =
  ## Channel 5 of a record, with a first break the picker finds. `units` is the code of its
  ## coordinates' unit (2: arc seconds).
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: system))
  var k = initTraceKeys()
  (k.record, k.channel, k.time) = (float64(record), 5.0, Time0 + float64(record))
  (k.offset, k.intervalUs, k.status) = (offset, 2000.0, tsLive)
  if source: (k.srcX, k.srcY) = (1000.0, 2000.0)
  var buf = newSeq[float32](1000)
  buf.addRicker(2.0, 325, 30, 1.0)
  buf.addNoise(0.03, int64(record))
  w.writeTrace(k, buf, [HeaderOverride(name: "trace.coordinateUnits",
    value: toFieldValue(units))])
  doAssert w.close().len == 0, "break file was not written: " & path

proc sensorsFile(path: string; record: float64; specs: openArray[(int, int)]) =
  ## A SEG-D Rev 3 file at receiver 100/105 with one trace per `(group index, sensor type)`;
  ## the sample `i` of a trace is its group index times 100 plus 9000 plus `i`.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: Samples))
  for n, (group, sensor) in specs:
    var k = initTraceKeys()
    k.status = tsLive
    (k.record, k.channel, k.component) = (record, float64(n + 1), uint8(group))
    k.sensorType = uint8(sensor)
    (k.rcvLine, k.rcvPoint, k.intervalUs, k.time) = (100.0, 105.0, 2000.0, Time0 + 600)
    (k.srcLine, k.srcPoint) = (1.0, 1099.0)
    var buf = newSeq[float32](Samples)
    for i in 0 ..< Samples: buf[i] = 9000'f32 + float32(group * 100 + i)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "sensors file was not written: " & path

proc componentFile(path: string; component: int) =
  ## A SEG-D file of one trace: receiver 100/105, record 99, the given component.
  sensorsFile(path, 99.0, [(component, 0)])

proc zeroInterval(path: string) =
  ## Writes 0 into the file's sample interval fields (the writer refuses to), binary header
  ## and every trace header: a file whose interval is not given.
  var bytes = readFile(path)
  bytes[3216] = '\0'
  bytes[3217] = '\0'
  var at = 3600
  while at + 240 <= bytes.len:
    bytes[at + 116] = '\0'
    bytes[at + 117] = '\0'
    at += 240 + Samples * 4
  writeFile(path, bytes)

proc zeroCode(path: string) =
  ## Writes 0 into every trace's identification code (the writer gives a live trace 1): a
  ## SEG-Y Rev 1 file whose traces state no component.
  var bytes = readFile(path)
  var at = 3600
  while at + 240 <= bytes.len:
    bytes[at + 28] = '\0'
    bytes[at + 29] = '\0'
    at += 240 + Samples * 4
  writeFile(path, bytes)

proc sourceTrace(path: string; index: int): seq[float32] =
  ## Trace `index` of the file at `path`, as the viewer reads it.
  var f = openSeismic(path, keys = true)
  var log: DiagLog
  let n = int(f.index.entries[index].numSamples)
  let block1 = f.readTraces([index], 0 ..< n, log)
  result = newSeq[float32](n)
  for i in 0 ..< n: result[i] = block1[0, i]
  f.close()

proc fitted(x: seq[float32]; n: int): seq[float32] =
  result = x
  result.setLen n

proc gatherSamples(s: Session; trace: int): seq[float32] =
  var log: DiagLog
  let block1 = s.filePtr[].readTraces([trace], 0 ..< Samples, log)
  result = newSeq[float32](Samples)
  for i in 0 ..< Samples: result[i] = block1[0, i]

proc traceKeysOf(path: string; index: int): TraceKeys =
  ## The keys of trace `index` of the file at `path`.
  var f = openSeismic(path, keys = true)
  result = f.index.keys[index]
  f.close()

proc sensorAt(path: string; index: int): TraceSensor =
  ## The sensor of trace `index` of the file at `path`, as the trace menu asks for it.
  var f = openSeismic(path, keys = true)
  result = sensorOf(f.kind, f.index.keys[index])
  f.close()

proc sayings(st: AppState; word: string): int =
  for e in st.log:
    if e.text.contains(word): inc result

proc lastSaid(log: MessageLog): string =
  ## The newest message from the receiver gather.
  for i in countdown(log.len - 1, 0):
    if log[i].source == "receiver gather": return log[i].text

proc lastSaid(st: AppState): string {.inline.} =
  st.log.lastSaid

proc drawnKilled(st: var AppState): seq[int] =
  ## The traces the main panel draws killed (blank) in its newest tile, once it is drawn.
  let k = st.findPanel(MainPanel)
  st.apply Command(kind: ckView, panel: MainPanel,
    view: fitAll(st.panel(MainPanel).layout, 640, 480))
  doAssert st.settle(st.panel(MainPanel).laidOut and not st.panel(MainPanel).pending.isEmpty and
    st.tiles(k).len > 0 and st.tiles(k).lastTile.request == st.panel(MainPanel).pending),
    "the gather is not drawn"
  template t: untyped = st.tiles(k).lastTile
  for row in 0 ..< t.traces.len:
    if t.isKilled(row): result.add t.traces[row]

proc breaksKilled(st: var AppState): seq[int] =
  ## The traces the first breaks of the main panel's record leave out as killed, with the
  ## overlay on.
  let k = st.findPanel(MainPanel)
  var d = st.panel(MainPanel).layers[0].display
  d.firstBreaks = true
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert st.settle(st.shownBreaks(k).state != bkComputing), "no first breaks came"
  st.shownBreaks(k).key.killed

proc ask(st: var AppState; line = Station.line; point = Station.point; component = 0;
    sensor = TraceSensor(family: sfSegy)) =
  ## The trace menu's ask: by default from a SEG-Y trace that states no component.
  st.apply Command(kind: ckReceiverGather, gatherLine: line, gatherPoint: point,
    gatherComponent: component, gatherKind: sensor.kind, gatherFamily: sensor.family)

proc gatherOf(st: var AppState; dir, shown: string; component: int;
    sensor: TraceSensor; station = Station): string =
  ## Lists `dir`, shows `shown` and asks for station `Station`; the sentence the job says.
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: shown)
  doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
  let name = "receiver station " & $int(station.line) & "/" & $int(station.point)
  let said = st.sayings(name)
  st.ask(station.line, station.point, component, sensor)
  doAssert st.settle(st.jobs.active.len == 0 and st.sayings(name) > said),
    "no sentence came"
  result = st.lastSaid

proc sensorRules() =
  ## `sensorsMatch` over every pair of a small set of sensors: it is symmetric, two known
  ## and different kinds never match, a kind not known never matches across families or
  ## with a sensor not given, a SEG-D number (a group index or a sensor type) never matches
  ## with one kind known, and a trace that states nothing matches only its like.
  var all: seq[TraceSensor] = @[]
  for f in SensorFamily:
    for k in ComponentKind:
      for n in [0, 1, 2, 3, 12]:
        all.add TraceSensor(family: f, kind: k, component: n)
  for a in all:
    for b in all:
      let m = sensorsMatch(a, b)
      let pair = $a & " and " & $b
      doAssert m == sensorsMatch(b, a), "not symmetric: " & pair
      if a.kind != ckOther and b.kind != ckOther and a.kind != b.kind:
        doAssert not m, "different kinds matched: " & pair
      if (a.kind == ckOther or b.kind == ckOther) and
          (a.family != b.family or a.family == sfNotGiven):
        doAssert not m, "a kind not known matched across families: " & pair
      if a.family == sfSegd and b.family == sfSegd and (a.kind == ckOther) != (b.kind == ckOther):
        doAssert not m, "a SEG-D number matched with one kind known: " & pair
      if a.kind == ckOther and a.component == 0 and m:
        doAssert b.kind == ckOther and b.component == 0 and b.family == a.family,
          "a trace that states nothing matched " & pair
    doAssert sensorsMatch(a, a) == (a.kind != ckOther or a.family != sfNotGiven), $a

proc gatherAt(st: AppState): int =
  for i, s in st.sessions:
    if s.gathered: return i
  -1

proc receivers(s: Session): seq[(float64, float64, float64)] =
  ## Per trace: receiver x, y and the offset.
  for k in s.file.index.keys: result.add (k.rcvX, k.rcvY, k.offset)

proc moveStation(st: var AppState; x, y: float64; fromTime = NaN; forget = false;
    origin = coWindow) =
  ## What the plot's menu (or an agent) sends for the gather's station.
  st.apply Command(kind: ckStationMove, origin: origin, moveLine: Station.line,
    movePoint: Station.point,
    moveX: x, moveY: y, moveHasFrom: not fromTime.isNaN,
    moveFrom: (if fromTime.isNaN: 0.0 else: fromTime), moveForget: forget)

proc angularOffsets(fx: Fixtures; target: bool; join: HeaderCoordinates) =
  let name = "angles-" & $target & "-" & $join
  let dir = fx.dir / name
  createDir(dir)
  let feet = dir / "1-feet.sgy"
  breakFile(feet, 1, 100, 2)
  breakFile(dir / "2-metres.sgy", 2, 500, 1)
  breakFile(dir / "3-metres.sgy", 3, -20, 1)
  let stations = if target: fx.mapSps else: (fx.dir / (name & ".s"), fx.dir / (name & ".r"))
  if not target:
    let headers = @[SpsHeader(code: "00", data: "SPS 2.1;")]
    var sources = SpsFile(headers: headers)
    var receivers = SpsFile(headers: headers)
    for i in 1..3:
      sources.points.add SpsPoint(kind: pkSource, line: 1, point: 1000.0 + float64(i),
        index: 1, easting: -99.0, northing: 50.0 + float64(i) / 10,
        dayOfYear: -1, hour: -1, minute: -1, second: -1)
    receivers.points.add SpsPoint(kind: pkReceiver, line: 100, point: 105, index: 1,
      easting: -99.0, northing: 50.0, dayOfYear: -1, hour: -1, minute: -1, second: -1)
    doAssert writeSps(sources, stations[0]).len == 0
    doAssert writeSps(receivers, stations[1]).len == 0
  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(fx.dir / ("config-" & name))
  let shown = if join == hcFill: feet else: dir / "2-metres.sgy"
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: shown)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
  st.apply Command(kind: ckNewProject, projectPath: fx.dir / ("project-" & name),
    dataFolders: @[dir])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0)
  if target:
    st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:4326")
    doAssert st.settle(st.sayings("(EPSG:4326), in degrees") > 0)
  let code = if target: "EPSG:32614" else: "EPSG:4326"
  for path in [stations[0], stations[1]]:
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path, code: code, byHand: true))
    var picked = CrsDef()
    doAssert st.settle(st.crsChoices.chosenFor(path, picked))
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
    JoinFile(path: stations[0], kind: jkSps), JoinFile(path: stations[1], kind: jkSps),
    JoinFile(path: fx.mapXps, kind: jkSps)], joinOptions: JoinOptions(coordinates: join),
    joinUnits: JoinUnits(surveyFromHeaders: true, fileFromHeaders: true))
  doAssert st.settle(st.project.survey == srLoaded and st.project.surveyHeld and
    not st.importing and st.jobs.active.len == 0), $st.joinReport.words
  doAssert st.joins.len == 1, $st.joinReport.words
  let unit = st.surveyPositionUnit
  doAssert st.joins[0].units.survey == suDegrees, "join unit was " & $st.joins[0].units.survey
  doAssert unit == suDegrees, "position unit was " & $unit
  doAssert st.surveyLengthUnit == suNotGiven, "join angle accepted as length"
  let k = st.findPanel(MainPanel)
  if target:
    discard st.breaksKilled()
  else:
    var settings = st.settings
    settings.map.filters = {mfNoisy}
    st.apply Command(kind: ckSettings, settings: settings)
  doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
    st.jobs.active.len == 0), "no record picks"
  let record = st.firstBreaks[0]
  let label = st.breakOffsetUnit(k, record)
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
  st.ask()
  doAssert st.settle(st.jobs.active.len == 0 and st.gatherAt == 0), st.lastSaid
  let s = st.sessions[0]
  doAssert s.len == 3, st.lastSaid
  if target:
    # the sources lie about 60 m apart: two decimals of a degree would show one place
    let view = TableView(fields: @["keys.srcY"], scope: tsFile, rows: 0 .. 2)
    st.apply Command(kind: ckInspect, inspect: {ipTable}, table: view)
    doAssert st.settle(not st.inspection.waiting and st.inspection.answer.table.view == view)
    let table = st.inspection.answer.table
    var texts: seq[string] = @[]
    for row in 0 .. 2:
      let y = table.values[row][0]
      let text = shownNumber(y, digitsOf(view.fields[0]))
      doAssert abs(parseFloat(text) - y) <= 0.51e-7, "a gather in degrees shows " & text &
        " for " & $y
      texts.add text
    doAssert texts.deduplicate.len == 3, "a gather in degrees shows one place: " & $texts
  discard st.breaksKilled()
  let picks = st.shownBreaks(k)
  if join == hcFill:
    doAssert abs(s.receivers[0][2] - 30.48) < 1e-9, "100 ft became " & $s.receivers[0][2]
    doAssert s.receivers[1][2] == 500 and s.receivers[2][2] == -20
    doAssert offsetUnitOf(s.crs) == suMetres and picks.picked == 3, st.lastSaid
    doAssert abs(picks.offsetAbs[0] - 30.48) < 1e-9, "gather fit used " & $picks.offsetAbs
    doAssert record.offsetAbs == @[100.0], "record fit used " & $record.offsetAbs
    doAssert label == suFeet and record.source == bsFile, "header labelled " & $label
  else:
    doAssert s.gatherUnitOff == @[0, 1, 2], "angular offsets kept " & $s.gatherUnitOff
    doAssert picks.picked == 0 and picks.skipped == @[srUnit, srUnit, srUnit]
    doAssert "offsets in angles" in st.lastSaid, "no explanation for angles"
    doAssert record.offsetAbs[0].isNaN and record.skipped == @[srUnit], "picked an angle"
    doAssert record.picked == 0 and record.source == bsNone and label == suNotGiven, $label
  doAssert record.fromPositions == 0 and picks.fromPositions == 0, "counted degree distances"
  doAssert st.settle(st.joins.len == 0)
  doAssert st.surveyPositionUnit == suDegrees, "layer unit was " & $st.surveyPositionUnit
  doAssert st.surveyLengthUnit == suNotGiven, "layer angle accepted as length"

proc main*() =
  sensorRules()
  mainThread = getThreadId()
  initLock touchLock
  withFixtures fx:
    block stampedDelays:
      for delays in [[2.0, 6.0], [6.0, 2.0], [2.0, 2.0]]:
        let dir = fx.dir / ("stamped-" & $int(delays[0]) & "-" & $int(delays[1]))
        createDir(dir)
        for i, delay in delays:
          var w = openSeismicWriter(dir / ($i & ".sgd"),
            SegdOutputOptions(sampleIntervalUs: 2000, numSamples: Samples))
          var k = initTraceKeys()
          (k.record, k.channel, k.status) = (float64(i + 1), 1.0, tsLive)
          (k.srcLine, k.srcPoint, k.rcvLine, k.rcvPoint) = (1.0, float64(i + 1),
            Station.line, Station.point)
          (k.srcX, k.srcY, k.rcvX, k.rcvY) = (100.0, float64(100 + i), 150.0, 100.0)
          (k.t0Ms, k.intervalUs) = (delay, 2000.0)
          # With equal delays, the later shot comes first in the Files list.
          let shotUs = MidnightUs + (if delays[0] == delays[1]: int64(1 - i) * 1_000_000 else: 0)
          w.writeStamped(k, shotUs, newSeq[float32](Samples))
          doAssert w.close().len == 0
        var clocks = initAppState()
        defer: clocks.shutdown()
        clocks.rememberFilesIn(dir / "config")
        discard clocks.gatherOf(dir, dir / "0.sgd", AnyComponent, TraceSensor())
        let at = clocks.gatherAt()
        doAssert at >= 0, clocks.lastSaid
        if delays[0] == delays[1]:
          let g = clocks.sessions[at]
          doAssert g.gatherSource(0).extractFilename == "1.sgd", "equal delays changed shot order"
          clocks.checkGatherClocks(delays[0], $delays, [MidnightUs, MidnightUs + 1_000_000])
        else:
          clocks.checkGatherClocks(delays[0], $delays)
    block bothKindsOfStart:
      # One gather of a continuous record's traces and a shot's: each keeps its own word.
      let dir = fx.dir / "both-kinds"
      createDir(dir)
      writeClockRecording(dir / "continuous.sgd", [clockStart(0), clockStart(1)])
      var w = openSeismicWriter(dir / "shot.sgd",
        SegdOutputOptions(sampleIntervalUs: 2000, numSamples: Samples))
      var k = initTraceKeys()
      (k.record, k.channel, k.status, k.t0Ms, k.intervalUs) = (1.0, 1.0, tsLive, 0.0, 2000.0)
      (k.srcLine, k.srcPoint, k.rcvLine, k.rcvPoint) = (1.0, 1.0, 100.0, 101.0)
      w.writeStamped(k, MidnightUs, newSeq[float32](Samples))
      doAssert w.close().len == 0
      publishVendors(clockRegistry(fx.dir / "both-kinds-maps"))
      defer: publishVendors(VendorRegistry())
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(dir / "config")
      discard st.gatherOf(dir, dir / "continuous.sgd", AnyComponent, TraceSensor(),
        (line: 100.0, point: 101.0))
      doAssert st.gatherAt() >= 0, st.lastSaid
      let g = st.sessions[st.gatherAt()]
      var own, shots = 0
      for i in 0 ..< g.file.len:
        let continuous = g.gatherSource(i).extractFilename == "continuous.sgd"
        doAssert g.hasOwnStart(i) == continuous, "gather trace " & $i & " of " & g.gatherSource(i)
        if continuous: inc own
        else: inc shots
      doAssert own > 0 and shots > 0, "one kind only: " & $own & " and " & $shots
    block angularSurvey:
      let header = TraceKeys(srcX: 1, srcY: 1, rcvX: 4, rcvY: 5, offset: 5)
      doAssert not header.angularOffset({}, suDegrees), "rejected an unjoined header"
      doAssert not header.angularOffset({jgDerived}, suFeet), "rejected a length"
      when HaveCoords:
        for target in [true, false]:
          for join in [hcFill, hcReplace]:
            angularOffsets(fx, target, join)
    let (sps, _) = (fx.mapSps, 0)
    let xps = fx.mapXps
    let dir = fx.dir / "shots"
    createDir(dir)
    let names = ["a-shot1.sgy", "b-shot2.sgy", "c-shot3.sgy", "d-other.sgy", "e-fast.sgy",
      "f-long.sgy", "g-short.sgy"]
    let paths = names.mapIt(dir / it)
    shotFile(paths[0], 1, Time0 + 300)
    shotFile(paths[1], 2, Time0 + 200)
    shotFile(paths[2], 3, Time0 + 100)
    shotFile(paths[3], 900, Time0 + 50) # a record the X file does not list: no stations
    shotFile(paths[4], 4, Time0 + 60, intervalUs = 1000.0)
    shotFile(paths[5], 5, Time0 + 400, samples = 24)
    shotFile(paths[6], 6, Time0 + 500, samples = 8)
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job 1", dataFolders: @[dir])
    doAssert st.settle(st.inProject and st.projectOpening.len == 0)
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
      JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
      JoinFile(path: xps, kind: jkSps)])
    doAssert st.settle(st.joinReport.serial > before and not st.importing)
    # (the O file made from the X records is kept as one more survey file: a gather asked for
    # while that copy runs is refused, so wait for it)
    doAssert st.settle(st.project.survey == srLoaded and st.project.surveyHeld and
      st.project.doc.survey.len == 4 and st.jobs.active.len == 0)
    st.apply Command(kind: ckBrowse, paths: @[dir])
    doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)

    block gathered:
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), "no gather came: " & st.lastSaid
      let s = st.sessions[0]
      var log = st.log
      log.add(sevInfo, "open", "Opened a-shot1.sgy: 30 traces in 1 gather")
      let said = log.lastSaid
      doAssert s.name == "Receiver gather 100/105", s.name
      doAssert s.path notin paths and s.diskPath notin paths
      # time order c, b, a (the files' order reversed), then the late f and g
      let order = [2, 1, 0, 5, 6]
      let records = [1, 2, 3, 900, 4, 5, 6]
      doAssert s.len == order.len, $s.len & ": " & said
      var headers: array[5, TraceKeys]
      s.file.readHeaderKeys([0, 1, 2, 3, 4], headers)
      for i, f in order:
        doAssert s.gatherSource(i) == paths[f], "trace " & $i & " is from " & s.gatherSource(i)
        let want = sourceTrace(paths[f], 4).fitted(Samples)
        doAssert gatherSamples(s, i) == want, "samples of trace " & $i & " differ"
        let k = s.file.index.keys[i]
        doAssert k.srcPoint == 1000.0 + float64(records[f]) and k.rcvPoint == 105.0 and
          k.rcvLine == 100.0, "keys of trace " & $i & ": " & $k.srcPoint
        # With the station extension disabled, only the in-memory keys had the receiver.
        doAssert headers[i].rcvLine == k.rcvLine and headers[i].rcvPoint == k.rcvPoint,
          "the gather headers lost the shared receiver"
        doAssert headers[i].srcPoint == k.srcPoint, "the gather changed the row's source"
      doAssert s.gatherSource(order.len).len == 0 and s.gatherSources.len == 5
      doAssert "Gathered 5 traces" in said and "from 5 files of the 7 listed" in said, said
      doAssert "d-other.sgy" notin said and "1 file has no trace at the station" in said, said
      doAssert "e-fast.sgy (sample interval 1 ms, the gather's is 2 ms)" in said, said
      doAssert "1 shorter trace padded with zeros" in said and "1 longer trace cut" in said,
        said
      doAssert s.gathers.len == 1 and s.gathers[0].traces.len == order.len
      # the zeros the padding added
      doAssert gatherSamples(s, 4)[Samples - 1] == 0'f32

      block editKeyIsNoFiles:
        let own = st.editKeyOf(s.path)
        for p in paths: doAssert own != st.editKeyOf(p) and own != p, "the edit key is a file's"

      block editsGoToFiles:
        # a kill of the gather's first trace is made in its file, and undone there; a list of
        # edits is not imported into the gather
        let (first, t) = (s.gatherSource(0), s.gatherSourceTrace(0))
        st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base],
          on: true)
        doAssert st.settle(st.jobs.active.len == 0 and st.editsAt(first).has(teKilled, t) and
          st.editsAt(s.path).shown.lists[teKilled] == @[0] and
          st.gatherEditsWait(s.path).len == 0), "the gather's kill is not its file's"
        st.apply Command(kind: ckUndoEdit, panel: MainPanel)
        doAssert st.settle(st.jobs.active.len == 0 and not st.editsAt(first).has(teKilled, t) and
          st.editsAt(s.path).isEmpty), "the gather's undo did not reach its file"
        writeFile(fx.dir / "edits.csv", "record,channel,edit\n1,5,killed\n")
        let n = st.sayings("takes no list of edits")
        st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: fx.dir / "edits.csv")
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.sayings("takes no list of edits") == n + 1, "an import was not refused"
        doAssert st.editsAt(s.path).isEmpty, "an import was kept"
    # closing frees it
    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    doAssert st.settle(st.sessions.len == 0)

    block cap:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      gatherTraces = 2
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      gatherTraces = 20_000
      doAssert st.sessions[0].len == 2, $st.sessions[0].len
      doAssert "Stopped at the limit of 2 traces" in st.lastSaid, st.lastSaid
      gatherBytes = 2 * Samples * 4
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered)
      gatherBytes = 512'i64 shl 20
      doAssert st.sessions[0].len == 2 and "memory limit" in st.lastSaid, st.lastSaid

    block zeroMatches:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      let id = st.sessions[0].id
      st.ask(point = 999.0)
      doAssert st.settle(st.jobs.active.len == 0 and
        "No listed file holds receiver station 100/999" in st.lastSaid), st.lastSaid
      doAssert st.sessions.len == 1 and st.sessions[0].id == id, "a session was made"

    block cancel:
      gate.close()
      reached.store(false)
      setFsHook(holdOpen)
      st.ask()
      doAssert waitUntil(reached.load), "the job did not reach its file"
      doAssert st.jobs.active.len == 1
      let job = st.jobs.active[0].id
      st.apply Command(kind: ckCancelJob, job: job)
      gate.open
      doAssert st.settle(st.jobs.active.len == 0)
      setFsHook(nil)
      doAssert st.settle(st.jobs.info(job).get.state == jsCancelled)
      doAssert st.sessions.len == 1 and not st.sessions[0].gathered, "a cancel left a session"
      doAssert "was cancelled" in st.lastSaid, st.lastSaid

    block secondWhileRunning:
      # a second ask while one gather runs is refused with one saying and starts no job
      gate.close()
      reached.store(false)
      setFsHook(holdOpen)
      st.ask()
      doAssert waitUntil(reached.load), "the job did not reach its file"
      let job = st.jobs.active[0].id
      let said = st.sayings(GatherRunning)
      st.ask()
      doAssert st.sayings(GatherRunning) == said + 1, "the second ask was not refused"
      doAssert st.jobs.active.len == 1 and st.jobs.active[0].id == job, "a second job started"
      st.apply Command(kind: ckCancelJob, job: job)
      gate.open
      doAssert st.settle(st.jobs.active.len == 0)
      setFsHook(nil)

    block stepAway:
      # stepping the main panel to another listed file while the job is held closes the file
      # it showed: the gather goes on (no listed file is in the job's reads)
      gate.close()
      reached.store(false)
      setFsHook(holdOpen)
      st.ask()
      doAssert waitUntil(reached.load), "the job did not reach its file"
      let job = st.jobs.active[0].id
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[2])
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].diskPath == paths[2])
      doAssert st.jobs.info(job).get.state in {jsQueued, jsRunning}, "the gather was cancelled"
      gate.open
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      setFsHook(nil)
      doAssert st.sessions[0].len == 5

    block keyIsNoFile:
      let s = st.sessions[0]
      let keys = s.file.index.keys.mapIt($it)
      keyTouched.store(false)
      setFsHook(watchKeys)
      let said = st.sayings("no options to reopen")
      st.apply Command(kind: ckReopen, reopenPath: s.path)
      doAssert st.sayings("no options to reopen") == said + 1, "a reopen was not refused"
      doAssert st.sessions.len == 1 and st.sessions[0].gathered and not keyTouched.load,
        "the gather's key reached the file system"
      doAssert st.sayings("Matched Receiver gather") == 0
      setFsHook(nil)

    block replacedSaid:
      let said = st.sayings("The receiver gather 100/105 was closed.")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      doAssert st.sayings("The receiver gather 100/105 was closed.") == said + 1

    block limits:
      # a full gather opens no more files; a trace bigger than the memory limit is refused
      let many = fx.dir / "many"
      createDir(many)
      for i in 1 .. 150: shotFile(many / ("f" & align($i, 3, '0') & ".sgy"), 1, Time0 + float64(i))
      st.apply Command(kind: ckBrowse, paths: @[many])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == many)
      doAssert st.settle(st.jobs.active.len == 0) # (the kinds of the files are read)
      gatherTraces = 1
      touched.clear()
      setFsHook(countOpens)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      setFsHook(nil)
      gatherTraces = 20_000
      doAssert st.sessions[0].len == 1 and "Stopped at the limit of 1 trace" in st.lastSaid,
        st.lastSaid
      doAssert touched.len < 150, "every file was opened: " & $touched.len
      doAssert "later files" in st.lastSaid, st.lastSaid
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
      gatherBytes = 8
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and
        "over the memory limit" in st.lastSaid), st.lastSaid
      gatherBytes = 512'i64 shl 20
      doAssert not st.sessions[0].gathered

    block times:
      # start times: a whole number of samples is shifted, a part of a sample is left out; an
      # interval that is not given sets nothing; the components; a file listed twice
      let d2 = fx.dir / "times"
      createDir(d2)
      shotFile(d2 / "0-nointerval.sgy", 7, Time0 + 700, rev1 = true)
      zeroInterval(d2 / "0-nointerval.sgy")
      shotFile(d2 / "a.sgy", 1, Time0 + 300)
      shotFile(d2 / "b-late.sgy", 2, Time0 + 200, t0Ms = 4.0)
      shotFile(d2 / "c-frac.sgy", 3, Time0 + 100, t0Ms = 1.0)
      shotFile(d2 / "d-early.sgy", 4, Time0 + 400, t0Ms = -4.0)
      componentFile(d2 / "e-comp.sgd", 2)
      st.apply Command(kind: ckBrowse, paths: @[d2])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == d2)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      let s = st.sessions[0]
      let said = st.lastSaid
      doAssert s.len == 3, $s.len & ": " & said
      let late = sourceTrace(d2 / "b-late.sgy", 4)
      let early = sourceTrace(d2 / "d-early.sgy", 4)
      let a = sourceTrace(d2 / "a.sgy", 4)
      # record time order: b (200), a (300), d (400)
      doAssert s.gatherSource(0) == d2 / "b-late.sgy" and s.gatherSource(1) == d2 / "a.sgy"
      var want = newSeq[float32](Samples)
      for j in 2 ..< Samples: want[j] = late[j - 2]
      doAssert gatherSamples(s, 0) == want, "a later start was not shifted"
      doAssert gatherSamples(s, 1) == a
      for j in 0 ..< Samples - 2: want[j] = early[j + 2]
      want[Samples - 2] = 0
      want[Samples - 1] = 0
      doAssert gatherSamples(s, 2) == want, "an earlier start was not shifted"
      for i in 0 ..< s.len: doAssert s.file.index.keys[i].t0Ms == 0.0, "t0 of trace " & $i
      doAssert "2 traces start at another time and were shifted to the gather's" in said, said
      doAssert "c-frac.sgy (starts 1 ms from the gather's start, not a whole number of " &
        "samples)" in said, said
      doAssert "0-nointerval.sgy (sample interval not given)" in said and
        "e-comp.sgd (at the station its sensor is not stated and cannot be matched across " &
        "formats)" in said, said
      # any component takes e-comp's trace too, in file order
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: d2 / "a.sgy")
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      st.ask(component = AnyComponent)
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      doAssert st.sessions[0].len == 4 and "(any component)" in st.lastSaid, st.lastSaid
      doAssert d2 / "e-comp.sgd" in st.sessions[0].gatherSources
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: d2 / "a.sgy")
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      st.ask(component = 7)
      doAssert st.settle(st.jobs.active.len == 0 and
        "No listed file holds receiver station 100/105 (component 7)" in st.lastSaid), st.lastSaid
      doAssert "its traces state no component" in st.lastSaid, st.lastSaid

    block sensorPairing:
      # both kinds known: the kind alone decides; a number never pairs two formats
      let d4 = fx.dir / "pairing"
      createDir(d4)
      let hydro = d4 / "a-hydro.sgy"
      shotFile(hydro, 1, Time0 + 100, rev1 = true, code = 11)
      sensorsFile(d4 / "b-vertical.sgd", 2.0, [(1, 2)])
      var said = st.gatherOf(d4, hydro, 11, sensorAt(hydro, 4))
      doAssert "No listed file holds" notin said and "Gathered 1 trace of" in said, said
      doAssert "b-vertical.sgd (at the station it has vertical, not the hydrophone asked " &
        "for)" in said, "a SEG-D vertical was taken for a hydrophone: " & said
      doAssert st.sessions[0].len == 1 and st.sessions[0].gatherSource(0) == hydro, said
      # vertical 12 asked: group index 2 with sensor type 3 (inline) is not taken, group
      # index 1 with sensor type 2 (vertical) is; a trace that states none is not, for -1 it is
      let d5 = fx.dir / "pairing2"
      createDir(d5)
      let vert = d5 / "a-vert.sgy"
      shotFile(vert, 1, Time0 + 100, rev1 = true, code = 12)
      sensorsFile(d5 / "c-inline.sgd", 3.0, [(2, 3)])
      sensorsFile(d5 / "d-vert.sgd", 4.0, [(1, 2)])
      shotFile(d5 / "e-plain.sgy", 5, Time0 + 500)
      let askedVertical = sensorAt(vert, 4)
      doAssert askedVertical == TraceSensor(family: sfSegy, kind: ckVertical, component: 12),
        $askedVertical
      said = st.gatherOf(d5, vert, 12, askedVertical)
      doAssert st.sessions[0].gathered and st.sessions[0].len == 2, said
      doAssert st.sessions[0].gatherSource(0) == vert and
        st.sessions[0].gatherSource(1) == d5 / "d-vert.sgd", said
      doAssert "c-inline.sgd (at the station it has inline, not the vertical asked for)" in said,
        said
      doAssert "e-plain.sgy (at the station its traces state no component)" in said, said
      doAssert "1 trace was taken as the vertical asked for by the kind of sensor alone: its " &
        "component number is not 12." in said, said
      said = st.gatherOf(d5, vert, AnyComponent, askedVertical)
      doAssert st.sessions[0].len == 4 and "any component" in said, said
      # within a format the number is exact: of three components of one SEG-D station, one
      let d6 = fx.dir / "pairing3"
      createDir(d6)
      let four = d6 / "a-multi.sgd"
      sensorsFile(four, 6.0, [(1, 2), (2, 3), (3, 4)])
      let inline = sensorAt(four, 1)
      said = st.gatherOf(d6, four, inline.component, inline)
      doAssert st.sessions[0].gathered and st.sessions[0].len == 1, said
      doAssert gatherSamples(st.sessions[0], 0)[0] == 9200'f32, "another component came"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block traceCodesFromDifferentRevisions:
      let folder = fx.dir / "code-shots"
      createDir(folder)
      let old = folder / "a-revision1.sgy"
      let new = folder / "b-revision21.sgy"
      shotFile(old, 1, Time0 + 100, rev1 = true)
      shotFile(new, 2, Time0 + 200)
      for path in [old, new]:
        var f = openSeismic(path)
        let trace = int(f.index.entries[4].offset)
        f.close()
        var bytes = readFile(path)
        bytes[trace + 29] = char(29)
        writeFile(path, bytes)
      let said = st.gatherOf(folder, old, AnyComponent, sensorAt(old, 4))
      let s = st.sessions[0]
      doAssert s.gathered and s.len == 2, said
      for i, (path, wording) in [(old, "code 29 (optional use)"),
          (new, "electric field, in-line (29)")]:
        let keys = s.file.index.keys[i]
        doAssert s.gatherSource(i) == path
        let status = Pick(inside: true, found: true, keys: keys).text(rfTraceId)
        doAssert status == wording, path & ": " & status
        doAssert headerLabel(hfTraceId, float64(keys.traceCode), "", keys.traceCodeRev) == wording
      st.apply Command(kind: ckSelect, traces: @[s.base], mode: smReplace)
      let view = TableView(fields: @["keys.traceCode", "trace.traceIdCode"], rows: 0..1)
      st.apply Command(kind: ckInspect, inspect: {ipTraceHeaders, ipTable}, table: view)
      doAssert st.settle(not st.inspection.waiting and st.inspection.answer.table.view == view)
      let answer = st.inspection.answer
      doAssert "Trace identification code\t0 (unknown)\n" in tableText(traceTable(answer.traces))
      doAssert answer.table.traceCellText(0, 0) == "29", answer.table.traceCellText(0, 0)
      doAssert traceTableText(["Key", "Header"], answer.table) ==
        "Trace\tKey\tHeader\n1\t29\t0\n2\t29\t29\n"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block remoteAsk:
      # an ask that names no trace (an agent's): a number alone names no sensor and is refused
      # in words; with the kind named, traces of that kind are taken, and no other.
      # (A group index 0 is read as Rev 2 numbers a trace: the component is the sensor type.)
      let d7 = fx.dir / "remote"
      createDir(d7)
      let hydro = d7 / "a-hydro.sgd"
      sensorsFile(hydro, 7.0, [(0, 1)])
      sensorsFile(d7 / "b-group1.sgd", 8.0, [(1, 2)]) # Rev 3: group index 1, a vertical
      doAssert sensorAt(hydro, 0) == TraceSensor(family: sfSegd, kind: ckHydrophone,
        component: 1), $sensorAt(hydro, 0)
      st.apply Command(kind: ckBrowse, paths: @[d7])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == d7)
      doAssert st.settle(st.jobs.active.len == 0) # (the kinds of the files are read)
      let refused = st.sayings(GatherNoSensor)
      st.apply Command(kind: ckReceiverGather, gatherLine: Station.line,
        gatherPoint: Station.point, gatherComponent: 1)
      doAssert st.sayings(GatherNoSensor) == refused + 1 and st.jobs.active.len == 0,
        "a number alone was not refused: " & st.lastSaid
      let said = st.gatherOf(d7, hydro, 1, TraceSensor(kind: ckHydrophone))
      doAssert st.sessions[0].gathered and st.sessions[0].len == 1 and
        st.sessions[0].gatherSource(0) == hydro, said
      doAssert "b-group1.sgd (at the station it has vertical, not the hydrophone asked for)" in
        said, said
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block surveyOrdinal:
      # a SEG-Y trace of code 0 whose component a survey's ordinal set (2): its family is the
      # file's, and a number of a kind not known is SEG-Y's alone: no SEG-D trace is taken,
      # of a known kind or not, and each SEG-D file is named with why
      let d8 = fx.dir / "ordinal"
      createDir(d8)
      shotFile(d8 / "a-plain.sgy", 1, Time0 + 100, rev1 = true)
      zeroCode(d8 / "a-plain.sgy")
      var keys = traceKeysOf(d8 / "a-plain.sgy", 4)
      doAssert keys.traceCode == 0 and keys.component == 0, $keys.traceCode
      keys.component = 2
      let asked = sensorOf(skSegy, keys)
      doAssert asked == TraceSensor(family: sfSegy, component: 2), $asked
      sensorsFile(d8 / "b-inline2.sgd", 9.0, [(2, 3)])
      sensorsFile(d8 / "c-number2.sgd", 10.0, [(2, 0)])
      let said = st.gatherOf(d8, d8 / "a-plain.sgy", 2, asked)
      doAssert "No listed file holds receiver station 100/105 (component 2)" in said, said
      doAssert not st.sessions[0].gathered, said
      doAssert "b-inline2.sgd (at the station the asked trace's sensor is not stated and " &
        "cannot be matched across formats)" in said, said
      doAssert "c-number2.sgd (at the station its sensor is not stated and cannot be matched " &
        "across formats)" in said, said
      doAssert "a-plain.sgy (at the station its traces state no component)" in said, said

    block kindDecides:
      # two SEG-D numberings: a Rev 2 vertical (sensor type 2, component 2) asked takes no
      # Rev 3 inline of group index 2, and takes a Rev 3 vertical of group index 3; a file
      # whose first trace at the station states nothing is named by the kinds of the others
      let d9 = fx.dir / "kinds"
      createDir(d9)
      let rev2 = d9 / "a-rev2-vert.sgd"
      sensorsFile(rev2, 11.0, [(0, 2)])
      sensorsFile(d9 / "b-rev3-inline.sgd", 12.0, [(2, 3)])
      sensorsFile(d9 / "c-rev3-vert.sgd", 13.0, [(3, 2)])
      sensorsFile(d9 / "d-mixed.sgd", 14.0, [(0, 0), (2, 3), (3, 4)])
      let asked = sensorAt(rev2, 0)
      doAssert asked == TraceSensor(family: sfSegd, kind: ckVertical, component: 2), $asked
      let said = st.gatherOf(d9, rev2, 2, asked)
      doAssert st.sessions[0].gathered and st.sessions[0].len == 2, said
      doAssert d9 / "b-rev3-inline.sgd" notin st.sessions[0].gatherSources, said
      doAssert d9 / "c-rev3-vert.sgd" in st.sessions[0].gatherSources, said
      doAssert "b-rev3-inline.sgd (at the station it has inline, not the vertical asked for)" in
        said, said
      doAssert "d-mixed.sgd (at the station it has inline and crossline, not the vertical " &
        "asked for)" in said, said
      doAssert "1 trace was taken as the vertical asked for by the kind of sensor alone: its " &
        "component number is not 2." in said, said
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block outsideWindow:
      # a trace that starts so far away that none of its samples is in the gather's window is
      # left out and named; one that overlaps partly is shifted and counted as having lost
      # samples
      let d3 = fx.dir / "window"
      createDir(d3)
      shotFile(d3 / "a-first.sgy", 1, Time0 + 100)
      shotFile(d3 / "b-far.sgy", 2, Time0 + 200, t0Ms = 100.0)
      shotFile(d3 / "c-near.sgy", 3, Time0 + 300, t0Ms = -2.0)
      st.apply Command(kind: ckBrowse, paths: @[d3])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == d3)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      let said = st.lastSaid
      doAssert st.sessions[0].len == 2, $st.sessions[0].len & ": " & said
      doAssert "b-far.sgy (starts outside the gather's time window)" in said, said
      doAssert "1 trace starts at another time and was shifted to the gather's; " &
        "1 of them lost samples at an end" in said, said
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: d3 / "a-first.sgy")
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block windowBoundary:
      # the 16 sample window at 2 ms is 32 ms long: a start at 32.0 ms is outside it and is
      # named; one at 30.0 ms keeps its first sample as the window's last
      let d4 = fx.dir / "boundary"
      createDir(d4)
      shotFile(d4 / "a-first.sgy", 1, Time0 + 100)
      shotFile(d4 / "b-edge.sgy", 2, Time0 + 200, t0Ms = 32.0)
      shotFile(d4 / "c-inside.sgy", 3, Time0 + 300, t0Ms = 30.0)
      st.apply Command(kind: ckBrowse, paths: @[d4])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == d4)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      let said = st.lastSaid
      doAssert st.sessions[0].len == 2, $st.sessions[0].len & ": " & said
      doAssert "b-edge.sgy (starts outside the gather's time window)" in said, said
      doAssert "c-inside.sgy" notin said, said
      let kept = gatherSamples(st.sessions[0], 1)
      doAssert kept[15] == 3050'f32, $kept
      for j in 0 ..< 15: doAssert kept[j] == 0'f32, $kept
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: d4 / "a-first.sgy")
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block listedTwice:
      let top = fx.dir / "top"
      createDir top / "sub"
      for r in 1 .. 2: shotFile(top / "sub" / ("shot" & $r & ".sgy"), r, Time0 + float64(r))
      createSymlink(top / "sub" / "shot1.sgy", top / "link1.sgy")
      st.apply Command(kind: ckBrowse, paths: @[top])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == top)
      st.apply Command(kind: ckSubfolders, subfolders: true)
      doAssert st.settle(not st.fileList.scanning and st.fileList.recursive)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      doAssert st.sessions[0].len == 2 and "1 file listed twice was read once" in st.lastSaid,
        $st.sessions[0].len & ": " & st.lastSaid

    block segdNumbers:
      # a SEG-D component number is a group index in Rev 3 and a sensor type before: with
      # one of the two kinds known it matches nothing; with neither known it is all there is,
      # and the sentence says so
      let d10 = fx.dir / "segdnumbers"
      createDir(d10)
      let group2 = d10 / "a-group2.sgd"
      sensorsFile(group2, 15.0, [(2, 0)]) # Rev 3: group index 2, sensor not stated
      sensorsFile(d10 / "b-rev2-vert.sgd", 16.0, [(0, 2)]) # Rev 2: sensor type 2, a vertical
      sensorsFile(d10 / "c-group2.sgd", 17.0, [(2, 0)])
      let accel = d10 / "d-rev2-accel.sgd"
      sensorsFile(accel, 18.0, [(0, 6)]) # Rev 2: sensor type 6, a vertical accelerometer
      sensorsFile(d10 / "e-group6-inline.sgd", 19.0, [(6, 3)]) # Rev 3: group 6, an inline
      let asked = sensorAt(group2, 0)
      doAssert asked == TraceSensor(family: sfSegd, component: 2), $asked
      var said = st.gatherOf(d10, group2, 2, asked)
      doAssert st.sessions[0].gathered and st.sessions[0].len == 2, said
      doAssert d10 / "b-rev2-vert.sgd" notin st.sessions[0].gatherSources, said
      doAssert "b-rev2-vert.sgd (at the station the asked trace's sensor is not stated, and " &
        "a SEG-D component number alone, a group index in Rev 3" in said, said
      doAssert "2 SEG-D traces were taken by number, their sensor not stated." in said, said
      let accelerometer = sensorAt(accel, 0)
      doAssert accelerometer == TraceSensor(family: sfSegd, component: 6), $accelerometer
      said = st.gatherOf(d10, accel, 6, accelerometer)
      doAssert st.sessions[0].gathered and st.sessions[0].len == 1 and
        st.sessions[0].gatherSource(0) == accel, said
      doAssert "e-group6-inline.sgd (at the station the asked trace's sensor is not stated" in
        said, said
      doAssert "1 SEG-D trace was taken by number, its sensor not stated." in said, said
      # an agent's ask of a kind: a trace whose sensor is not stated is said to be so
      said = st.gatherOf(d10, group2, 2, TraceSensor(kind: ckVertical))
      doAssert st.sessions[0].len == 1 and st.sessions[0].gatherSource(0) == d10 /
        "b-rev2-vert.sgd", said
      doAssert "a-group2.sgd (at the station its sensor is not stated)" in said, said
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)

    block killed:
      # a trace its file's edit kills stays in the gather, killed: marked K, drawn blank
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 4], on: true)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      let g = st.sessions[0]
      # time order c, b, a, f, g: a's trace is the gather's trace 2
      doAssert g.len == 5 and g.gatherSource(2) == paths[0], st.lastSaid
      doAssert gatherSamples(g, 2) == sourceTrace(paths[0], 4).fitted(Samples),
        "the killed trace's samples were not read"
      doAssert st.editsAt(g.path).shown.lists[teKilled] == @[2], $st.editsAt(g.path).shown
      doAssert "1 trace is killed in its file or by a project rule: marked K, not drawn." in
        st.lastSaid and "left out" notin st.lastSaid and "are killed)" notin st.lastSaid,
        st.lastSaid
      doAssert st.drawnKilled() == @[2], "the killed trace is not drawn blank"
      # the first breaks of the gather leave the killed trace out, as a file's do
      doAssert st.breaksKilled() == @[2], $st.breaksKilled()
      # an edit of the open file's trace shows in the gather open meanwhile (a plot window of
      # the gather keeps it open while the Seismic window shows the file)
      st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotTraces: @[g.base + 2])
      doAssert st.plots.len == 1, st.log[st.log.len - 1].text
      let plot = st.plots[0].id
      st.apply Command(kind: ckPlotDisplay, plot: plot, plotParams: st.plots[0].params,
        plotFrozen: true)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert st.settle(st.sessions.len == 2 and not st.sessions[^1].gathered and
        st.panel(MainPanel).laidOut and not st.editsChecking(paths[0])), $st.sessions.len
      let a = st.sessions[^1]
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[a.base + 4],
        on: false)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[a.base + 4],
        on: true)
      doAssert st.settle(st.editsAt(g.path).shown.lists[teReversed] == @[2]) and
        st.editsAt(g.path).shown.lists[teKilled].len == 0, $st.editsAt(g.path).shown
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert st.settle(st.editsAt(g.path).shown.lists[teKilled] == @[2]),
        $st.editsAt(g.path).shown
      # closing the gather forgets its source files and its edits
      doAssert st.gathersBound == 1 and st.gatherSourcesOf(g).len == 5
      st.apply Command(kind: ckClosePlot, plot: plot)
      st.apply Command(kind: ckClose, file: g.id)
      st.apply Command(kind: ckClose, file: a.id)
      doAssert st.settle(st.sessions.len == 0)
      doAssert st.gathersBound == 0 and st.gatherSourcesOf(g).len == 0 and
        st.editsAt(g.path).isEmpty, "the closed gather is still bound"

    block ruleKilled:
      # a project rule's kill (from a time on) keeps the trace in the gather, killed, as the
      # file's own does, with no file open in a panel: the gather is of the files the Files
      # window lists
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered), st.lastSaid
      let keys = st.sessions[0].filePtr[].traceKeys(0)
      doAssert st.sessions[0].len == 5 # (a's trace is killed by the file's own edit above)
      st.apply Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
        ruleIndex: keys.rcvIndex, ruleComponent: int(keys.component), ruleKind: rkKilled,
        ruleOn: true, ruleFrom: Time0 + 250)
        # (the files at +400 and +500 are later; +300's is killed twice, counted once)
      st.ask()
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
        st.sessions[0].gathered and st.sessions[0].len == 5), st.lastSaid & " " &
        $st.sessions[0].len
      let g = st.sessions[0]
      doAssert st.traceRules.killedIn(g.filePtr[], st.editsAt(g.path), 0 ..< g.len) ==
        @[2, 3, 4], "the rule does not kill the gather's later traces"
      doAssert st.log.anyIt("3 traces are killed in their files or by a project rule" in
        it.text) and not st.log.anyIt("are killed)" in it.text), $st.log.mapIt(it.text)
      doAssert st.drawnKilled() == @[2, 3, 4], "the killed traces are not drawn blank"
      st.apply Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
        ruleIndex: keys.rcvIndex, ruleComponent: int(keys.component), ruleKind: rkKilled,
        ruleOn: true, ruleFrom: Time0 + 250, ruleForget: true)

    block noProject:
      # the map's survey files place the traces with no project open; a survey still being
      # loaded is no reason to gather with none
      var lone = initAppState()
      lone.rememberFilesIn(fx.dir / "config2")
      lone.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert lone.settle(lone.sessions.len == 1 and lone.panel(MainPanel).laidOut)
      lone.apply Command(kind: ckJoin, joinFile: lone.sessions[0].id, joinFiles: @[
        JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: xps, kind: jkSps)])
      lone.ask()
      doAssert lone.sayings("still loading") == 1, "a gather ran with the survey loading"
      doAssert lone.settle(not lone.importing and lone.survey.layers.len >= 3)
      lone.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert lone.settle(not lone.fileList.scanning and lone.fileList.folder == dir)
      lone.ask()
      doAssert lone.settle(lone.jobs.active.len == 0 and lone.sessions.len == 1 and
        lone.sessions[0].gathered), lone.lastSaid
      doAssert lone.sessions[0].len == 5, $lone.sessions[0].len & ": " & lone.lastSaid
      lone.shutdown()

    block gatherFollows:
      var mv = initAppState()
      mv.rememberFilesIn(fx.dir / "config-moves")
      mv.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
      doAssert mv.settle(mv.sessions.len == 1 and mv.panel(MainPanel).laidOut)
      mv.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job moves", dataFolders: @[dir])
      doAssert mv.settle(mv.inProject and mv.projectOpening.len == 0)
      let joins = mv.joinReport.serial
      mv.apply Command(kind: ckJoin, joinFile: mv.sessions[0].id, joinFiles: @[
        JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: xps, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace))
      doAssert mv.settle(mv.joinReport.serial > joins and not mv.importing)
      doAssert mv.settle(mv.project.survey == srLoaded and mv.project.surveyHeld and
        mv.project.doc.survey.len == 4 and mv.jobs.active.len == 0)
      mv.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert mv.settle(not mv.fileList.scanning and mv.fileList.folder == dir)
      mv.ask()
      doAssert mv.settle(mv.jobs.active.len == 0 and mv.sessions.len == 1 and
        mv.sessions[0].gathered), mv.lastSaid
      let s = mv.sessions[0]
      let was = s.receivers
      let times = s.file.index.keys.mapIt(it.time)
      proc at(x, y: float64): seq[(float64, float64, float64)] =
        for i, k in s.file.index.keys: result.add (x, y, hypot(x - k.srcX, y - k.srcY))
      keyTouched.store(false)
      setFsHook(watchKeys)
      let gathers = mv.sayings("Gathered ")
      mv.moveStation(1.0, 2.0)
      doAssert mv.settle(mv.jobs.active.len == 0 and s.receivers == at(1.0, 2.0)),
        "the gather did not take the move: " & $s.receivers
      doAssert mv.sessions[0] == s and mv.sayings("Gathered ") == gathers, "it was gathered again"
      doAssert mv.survey.findTraces(s.id) < 0, "a move gave the in-memory gather a Recorded layer"
      mv.moveStation(1.0, 2.0, forget = true)
      doAssert mv.settle(mv.jobs.active.len == 0 and s.receivers == was),
        "the move was not taken back: " & $s.receivers
      # from a record on: the traces from that time take it, the earlier ones keep theirs
      let moved = at(3.0, 4.0)
      var want = was
      for i, t in times:
        if t >= times[2]: want[i] = moved[i]
      doAssert want != was and want != moved
      mv.moveStation(3.0, 4.0, fromTime = times[2])
      doAssert mv.settle(mv.jobs.active.len == 0 and s.receivers == want),
        "the gather did not take the dated move: " & $s.receivers
      doAssert not keyTouched.load, "the gather's key reached the file system"
      doAssert mv.sayings("Matched Receiver gather") == 0
      setFsHook(nil)

      block agentMove:
        # (the dated move still holds from its time on)
        mv.useLiveAgentLevel(alKeep)
        var both = want
        let undated = at(9.0, 10.0)
        for i, t in times:
          if t < times[2]: both[i] = undated[i]
        doAssert both != want
        mv.moveStation(9.0, 10.0, origin = coAgent)
        doAssert mv.settle(mv.jobs.active.len == 0 and s.receivers == both),
          "the gather did not take an agent's move: " & $s.receivers
        mv.moveStation(9.0, 10.0, forget = true, origin = coAgent)
        doAssert mv.settle(mv.jobs.active.len == 0 and s.receivers == want), $s.receivers

      block gatheredWithTheMove:
        # a gather made with the move in effect gives the survey's positions back without it
        mv.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
        doAssert mv.settle(mv.sessions.len == 1 and not mv.sessions[0].gathered and
          mv.jobs.active.len == 0)
        mv.ask()
        doAssert mv.settle(mv.jobs.active.len == 0 and mv.sessions.len == 1 and
          mv.sessions[0].gathered), mv.lastSaid
        doAssert mv.sessions[0].receivers == want, $mv.sessions[0].receivers
        mv.moveStation(3.0, 4.0, fromTime = times[2], forget = true)
        doAssert mv.settle(mv.jobs.active.len == 0 and mv.sessions[0].receivers == was),
          "the move was not taken back: " & $mv.sessions[0].receivers

      block fileBeside:
        # a file open beside the gather, and the gather, follow one move
        let side = mv.addPanel()
        mv.apply Command(kind: ckShowFile, panel: side, path: paths[1])
        doAssert mv.settle(mv.sessions.len == 2 and mv.jobs.active.len == 0), mv.lastSaid
        let g = mv.gatherAt
        let f = mv.sessions[1 - g]
        mv.moveStation(5.0, 6.0)
        doAssert mv.settle(mv.jobs.active.len == 0 and f.file.index.keys[4].rcvX == 5.0 and
          mv.sessions[g].file.index.keys.allIt(it.rcvX == 5.0 and it.rcvY == 6.0)),
          "the gather did not take the move: " & $mv.sessions[g].receivers
        mv.moveStation(5.0, 6.0, forget = true)
        doAssert mv.settle(mv.jobs.active.len == 0 and mv.sessions[g].receivers == was and
          f.file.index.keys[4].rcvX != 5.0), "the move was not taken back"

      block movedWhileGathering:
        mv.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
        doAssert mv.settle(mv.jobs.active.len == 0 and mv.gatherAt < 0), mv.lastSaid
        gate.close()
        reached.store(false)
        setFsHook(holdOpen)
        # (paths[1] is open beside: the gather opens it again)
        mv.ask()
        doAssert waitUntil(reached.load), "the job did not reach its file"
        mv.moveStation(7.0, 8.0)
        gate.open
        doAssert mv.settle(mv.jobs.active.len == 0 and mv.gatherAt >= 0 and
          mv.sessions[mv.gatherAt].file.index.keys.allIt(it.rcvX == 7.0)),
          "the move made during the gather is missing"
        setFsHook(nil)
        mv.moveStation(7.0, 8.0, forget = true)
        doAssert mv.settle(mv.jobs.active.len == 0 and
          mv.sessions[mv.gatherAt].receivers == was), "the move was not taken back"
      # what the No position filter and a trace that lacks a point say of it
      mv.checkGatherPositions()
      let none = mv.filterHits[mfNoPosition]
      doAssert none.state == fsNotChecked and
        none.note == "a gather held in memory has no recorded positions", $none
      mv.apply Command(kind: ckClearSurvey)
      mv.apply Command(kind: ckHover, trace: mv.sessions[mv.gatherAt].base)
      doAssert "has no recorded positions" in mv.hoverNote, mv.hoverNote
      mv.shutdown()

    block movedOffsetUnit:
      # one file of three in feet. Sources from the headers: an offset worked out anew is
      # converted to the gather's metres, as is the one taken back. Sources from the survey (a
      # fourth file keeps its own, so the gather is in metres): the distance between the
      # survey's positions is not converted
      for fromHeaders in [true, false]:
        let headerSources = fromHeaders # (a copy the procs below can capture)
        let mixed = fx.dir / ("unit-shots-" & $headerSources)
        createDir(mixed)
        let files = [mixed / "a.sgy", mixed / "b.sgy", mixed / "c.sgy"]
        for i, p in files:
          shotFile(p, i + 1, Time0 + float64(i), system = (if i == 2: 2'i16 else: 1'i16),
            source = headerSources)
        if not headerSources:
          shotFile(mixed / "d.sgy", 4, Time0 + 3.0, source = true)
        let count = if headerSources: 3 else: 4
        var lone = initAppState()
        lone.rememberFilesIn(fx.dir / ("config-units-" & $headerSources))
        lone.apply Command(kind: ckShowFile, panel: MainPanel, path: files[0])
        doAssert lone.settle(lone.sessions.len == 1 and lone.panel(MainPanel).laidOut)
        lone.apply Command(kind: ckJoin, joinFile: lone.sessions[0].id, joinFiles: @[
          JoinFile(path: sps.r, kind: jkSps), JoinFile(path: xps, kind: jkSps)] &
          (if headerSources: @[] else: @[JoinFile(path: sps.s, kind: jkSps)]))
        doAssert lone.settle(not lone.importing and lone.jobs.active.len == 0)
        lone.apply Command(kind: ckBrowse, paths: @[mixed])
        doAssert lone.settle(not lone.fileList.scanning and lone.fileList.folder == mixed)
        proc gatherNow() =
          lone.apply Command(kind: ckShowFile, panel: MainPanel, path: files[0])
          doAssert lone.settle(lone.jobs.active.len == 0 and lone.gatherAt < 0)
          lone.ask()
          doAssert lone.settle(lone.jobs.active.len == 0 and lone.gatherAt >= 0), lone.lastSaid
        gatherNow()
        var s = lone.sessions[lone.gatherAt]
        let was = s.receivers
        var metres: array[4, float64]
        proc expect() =
          for i, k in s.file.index.keys:
            metres[i] = hypot(3000.0 - k.srcX, 4000.0 - k.srcY)
          if headerSources: metres[2] *= 0.3048 # (c.sgy's, from its own coordinates in feet)
        proc offsets(s: Session): bool =
          for i in 0 ..< s.len:
            if abs(s.file.index.keys[i].offset - metres[i]) > 1e-6: return false
          s.len == count
        lone.moveStation(3000.0, 4000.0)
        doAssert lone.settle(lone.jobs.active.len == 0 and s.file.index.keys[2].rcvX == 3000.0),
          lone.lastSaid
        expect()
        doAssert s.offsets, "the moved offset is in the wrong unit: " & $s.receivers
        gatherNow() # (gathered with the move in effect)
        s = lone.sessions[lone.gatherAt]
        doAssert s.offsets, $s.receivers
        lone.moveStation(3000.0, 4000.0, forget = true)
        doAssert lone.settle(lone.jobs.active.len == 0 and s.file.index.keys[2].rcvX != 3000.0)
        for i in 0 ..< count:
          doAssert abs(s.receivers[i][2] - was[i][2]) < 1e-6,
            "the offset taken back is in the wrong unit: " & $s.receivers & " was " & $was
        lone.shutdown()

    block keptOffset:
      # Metres gather, feet file, source X/Y missing: the header offset is already in metres.
      # A move must leave it. Seen to fail first with the scale applied to an offset
      # deriveGeometry did not write: "a kept offset was scaled".
      let mixed = fx.dir / "kept-offset"
      createDir(mixed)
      let path = mixed / "feet.sgy"
      shotFile(path, 1, Time0, system = 2'i16, offset = 100.0)
      var lone = initAppState()
      lone.rememberFilesIn(fx.dir / "config-kept-offset")
      lone.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert lone.settle(lone.sessions.len == 1 and lone.panel(MainPanel).laidOut)
      lone.apply Command(kind: ckJoin, joinFile: lone.sessions[0].id, joinFiles: @[
        JoinFile(path: sps.r, kind: jkSps), JoinFile(path: xps, kind: jkSps)],
        joinUnits: JoinUnits(survey: suMetres))
      doAssert lone.settle(not lone.importing and lone.jobs.active.len == 0)
      lone.apply Command(kind: ckBrowse, paths: @[mixed])
      doAssert lone.settle(not lone.fileList.scanning and lone.fileList.folder == mixed)
      lone.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert lone.settle(lone.jobs.active.len == 0 and lone.gatherAt < 0)
      lone.ask()
      doAssert lone.settle(lone.jobs.active.len == 0 and lone.gatherAt >= 0), lone.lastSaid
      let s = lone.sessions[lone.gatherAt]
      doAssert s.len == 1, "gathered " & $s.len & ": " & lone.lastSaid
      let k0 = s.file.index.keys[0]
      doAssert k0.srcX.isNaN and k0.srcY.isNaN, "the source was placed: " & $k0.srcX
      doAssert abs(s.gatherOffsetScale[0] - 0.3048) < 1e-6, "scale " & $s.gatherOffsetScale[0]
      doAssert abs(k0.offset - 30.48) < 1e-3, "before the move: " & $k0.offset
      lone.moveStation(3000.0, 4000.0)
      doAssert lone.settle(lone.jobs.active.len == 0 and s.file.index.keys[0].rcvX == 3000.0),
        "the position did not move: " & $s.file.index.keys[0].rcvX
      doAssert abs(s.file.index.keys[0].offset - 30.48) < 1e-3,
        "a kept offset was scaled: " & $s.file.index.keys[0].offset
      lone.shutdown()

    block surveyedOffsets:
      const Lost = 6 # the record whose source the survey has no position of
      let dir = fx.dir / "surveyed"
      createDir(dir)
      breakFile(dir / "1-feet.sgy", 1, 100, 2)
      breakFile(dir / "2-stale.sgy", 2, 500, 1)
      breakFile(dir / "3-signed.sgy", 3, -20, 1)
      breakFile(dir / "4-angles.sgy", 4, NaN, 1, units = 2)
      breakFile(dir / "5-own.sgy", 5, 500, 2, source = true)
      breakFile(dir / "6-lost.sgy", Lost, 500, 2, source = true)
      let sources = fx.dir / "surveyed.s"
      var placed = SpsFile(headers: @[SpsHeader(code: "00",
        description: "SPS format version num.", data: "SPS 2.1;"), SpsHeader(code: "20",
        description: "Description of grid units", data: "Metres;"), SpsHeader(code: "201",
        description: "Factor to metres", data: "1.0;")])
      for k in 0..<MapSrcPoints:
        if k + 1 != Lost:
          let (x, y) = mapSrc(0, k)
          placed.points.add SpsPoint(kind: pkSource, line: 1, point: 1001.0 + float64(k),
            index: 1, easting: x, northing: y, dayOfYear: -1, hour: -1, minute: -1, second: -1)
      doAssert writeSps(placed, sources).len == 0
      let station = mapRcv(0, 4)
      proc surveyed(record: int): float64 =
        let source = mapSrc(0, record - 1)
        result = hypot(station[0] - source[0], station[1] - source[1])
      for join in [hcFill, hcReplace]:
        var st = initAppState()
        st.rememberFilesIn(fx.dir / ("config-surveyed-" & $ord(join)))
        proc gatherAnew(): Session =
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: dir / "1-feet.sgy")
          doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
            not st.sessions[0].gathered)
          st.ask()
          doAssert st.settle(st.jobs.active.len == 0 and st.gatherAt == 0), st.lastSaid
          result = st.sessions[0]
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: dir / "1-feet.sgy")
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / ("Surveyed " & $ord(join)),
          dataFolders: @[dir])
        doAssert st.settle(st.inProject and st.projectOpening.len == 0)
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
          JoinFile(path: sources, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
          JoinFile(path: xps, kind: jkSps)], joinOptions: JoinOptions(coordinates: join),
          joinUnits: JoinUnits(survey: suMetres))
        doAssert st.settle(st.project.survey == srLoaded and st.project.surveyHeld and
          st.project.doc.survey.len == 4 and not st.importing and st.jobs.active.len == 0)
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
        let s = gatherAnew()
        let was = s.receivers
        doAssert s.len == 6 and offsetUnitOf(s.crs) == suMetres, st.lastSaid
        for i in 0..<4:
          doAssert was[i][2] == surveyed(i + 1), "the survey's distance is not shown: " &
            $join & ", trace " & $i & ", " & $was[i][2] & " for " & $surveyed(i + 1)
        if join == hcFill:
          for i in 4..5: # the files' own 500 ft
            doAssert abs(was[i][2] - 152.4) < 1e-9, "a file's own offset: " & $was[i][2]
        else: doAssert was[4][2] == surveyed(5), "a replaced source: " & $was[4][2]
        doAssert s.gatherUnitOff.len == 0, "a surveyed distance was left out: " &
          $s.gatherUnitOff
        doAssert st.breaksKilled.len == 0
        let breaks = st.shownBreaks(st.findPanel(MainPanel))
        for i in 0..<6:
          doAssert breaks.skipped[i] == srNone and not breaks.pickOf(i).isNaN,
            "no pick on trace " & $i & ": " & $breaks.skipped[i]

        st.moveStation(3000.0, 4000.0)
        doAssert st.settle(st.jobs.active.len == 0 and s.receivers[0][0] == 3000.0)
        let moved = s.receivers
        let anew = gatherAnew()
        doAssert anew.receivers == moved, "the moved gather differs from one made anew: " &
          $moved & ", " & $anew.receivers
        st.moveStation(3000.0, 4000.0, forget = true)
        doAssert st.settle(st.jobs.active.len == 0 and anew.receivers[0][0] != 3000.0)
        doAssert anew.receivers == was, "the offset taken back is not the gather's: " &
          $join & ", " & $anew.receivers & ", " & $was
        st.shutdown()

    block cutShortWhileRead:
      ## The gather's source is truncated after it is opened. The first sample
      ## read returns a zero tail unless the gather asks `cutShort`.
      ## Seen to fail: with that ask taken out, the file's samples were shown.
      ## Windows will not shrink a mapped file.
      when not defined(windows):
        let cutDir = fx.dir / "cut-shots"
        createDir(cutDir)
        let cutPath = cutDir / "cut-shot.sgy"
        shotFile(cutPath, 1, Time0 + 300)
        st.apply Command(kind: ckBrowse, paths: @[cutDir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.folder == cutDir)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
        doAssert st.settle(st.sessions.len == 1 and not st.sessions[0].gathered)
        cutGatherMaps = 0
        setFsHook(proc (op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
          {.cast(gcsafe).}:
            # The open maps the file three times. The next mapped read is the
            # sample read, after the file is open.
            if op != foMapped or not path.endsWith("cut-shot.sgy"): return
            inc cutGatherMaps
            if cutGatherMaps != 4: return
            try:
              let bytes = readFile(path)
              writeFile(path, bytes[0 ..< max(1, bytes.len * 3 div 5)])
            except IOError as e:
              raise newException(OSError, e.msg))
        st.ask()
        doAssert st.settle(st.jobs.active.len == 0), "the gather did not finish"
        setFsHook(nil)
        let said = st.lastSaid
        doAssert "cut-shot.sgy" in said, said
        doAssert cutWords(false) in said, said
        doAssert st.sessions.len == 1 and not st.sessions[0].gathered, said
        st.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)

    block surveyRestored:
      # An ordered restore finishes after a request to cancel its individual job.
      st.flushFiles()
      st.shutdown()
      var re = initAppState()
      re.rememberFilesIn(fx.dir / "config")
      const phase = "making the survey kept in the project"
      installSteps()
      defer: setJobHook(nil)
      holdStep(phase)
      re.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Job 1")
      doAssert re.settle(inStep(phase).len == 1), "the survey load did not start"
      let load = inStep(phase)[0]
      re.apply Command(kind: ckCancelJob, job: load)
      let ordered = not re.jobs.info(load).get.cancelRequested
      releaseStep(phase)
      doAssert ordered, "Jobs cancelled an ordered survey restore"
      doAssert re.settle(re.project.survey == srLoaded and re.jobs.info(load).get.state == jsDone),
        "the ordered survey restore did not finish"
      re.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert re.settle(not re.fileList.scanning and re.fileList.folder == dir)
      re.ask()
      doAssert re.settle(re.jobs.active.len == 0 and re.sessions.len == 1 and
        re.sessions[0].gathered), re.lastSaid
      doAssert re.sayings("still loading") == 0
      re.shutdown()

    var database = ""
    block surveyUpdating:
      # "Update survey" with the survey loaded: the gather is refused with its own sentence
      sleep 20 # a later modification time than the one stored at import
      let original = open(sps.s, fmAppend)
      original.write "\n"
      original.close()
      var up = initAppState()
      up.rememberFilesIn(fx.dir / "config")
      up.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Job 1")
      doAssert up.settle(up.inProject and up.project.survey == srLoaded and up.project.offer),
        "the project did not open with a changed original"
      up.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert up.settle(not up.fileList.scanning and up.fileList.folder == dir)
      up.apply Command(kind: ckUpdateSurvey)
      doAssert up.project.survey == srKeeping, "the update did not start"
      up.ask()
      doAssert up.sayings("is being imported into the project") == 1, "refused with another sentence"
      doAssert up.sayings("still loading") == 0
      doAssert up.settle(up.jobs.active.len == 0 and up.project.survey in {srLoaded, srFailed})
      up.flushFiles()
      database = up.recordsFile
      up.shutdown()

    block surveyFailed:
      # a survey that failed to load is not loaded: the gather runs and says so
      block:
        let db = open(database, RecordsAppId, Migrations)
        db.exec "UPDATE survey_part SET hash = ~hash"
      var bad = initAppState()
      bad.rememberFilesIn(fx.dir / "config")
      bad.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Job 1")
      doAssert bad.settle(bad.inProject and bad.project.survey == srFailed),
        "the survey did not fail: " & $bad.project.survey
      bad.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert bad.settle(not bad.fileList.scanning and bad.fileList.folder == dir)
      bad.ask()
      doAssert bad.settle(bad.jobs.active.len == 0 and
        "No listed file holds receiver station 100/105" in bad.lastSaid), bad.lastSaid
      doAssert "The project's survey is not loaded: stations come from the headers and " &
        "the survey files on the map." in bad.lastSaid, bad.lastSaid
      bad.shutdown()
    block mixedFormats:
      # SEG-Y and SEG-D files of the vibroseis sample, listed together: a station both record
      # gathers the traces of both formats, whichever format the asked trace is from
      let shots = currentSourcePath.parentDir.parentDir / "samples" / "vibroseis" / "shots"
      let survey = currentSourcePath.parentDir.parentDir / "samples" / "vibroseis" / "survey"
      let mixed = fx.dir / "mixed"
      createDir(mixed)
      for kind, p in walkDir(shots):
        if p.endsWith(".sgy") or p.endsWith(".sgd"): copyFile(p, mixed / p.extractFilename)
      var mx = initAppState()
      mx.rememberFilesIn(fx.dir / "config6")
      mx.apply Command(kind: ckShowFile, panel: MainPanel, path: mixed / "ffid_101.sgy")
      doAssert mx.settle(mx.sessions.len == 1 and mx.panel(MainPanel).laidOut)
      mx.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job 2", dataFolders: @[mixed])
      doAssert mx.settle(mx.inProject and mx.projectOpening.len == 0)
      let serial = mx.joinReport.serial
      mx.apply Command(kind: ckJoin, joinFile: mx.sessions[0].id, joinFiles: @[
        JoinFile(path: survey / "vibroseis.s", kind: jkSps),
        JoinFile(path: survey / "vibroseis.r", kind: jkSps),
        JoinFile(path: survey / "vibroseis.x", kind: jkSps)])
      doAssert mx.settle(mx.joinReport.serial > serial and not mx.importing)
      doAssert mx.settle(mx.project.survey == srLoaded and mx.project.surveyHeld and
        mx.project.doc.survey.len == 4 and mx.jobs.active.len == 0)
      mx.apply Command(kind: ckBrowse, paths: @[mixed])
      doAssert mx.settle(not mx.fileList.scanning and mx.fileList.folder == mixed)
      let shotCount = 6
      for (name, format) in [("ffid_101.sgy", "SEG-Y"), ("ffid_101.sgd", "SEG-D")]:
        let keys = traceKeysOf(mixed / name, 2)
        let sensor = sensorAt(mixed / name, 2)
        mx.apply Command(kind: ckShowFile, panel: MainPanel, path: mixed / "ffid_101.sgy")
        doAssert mx.settle(mx.sessions.len == 1 and not mx.sessions[0].gathered)
        mx.ask(line = keys.rcvLine, point = keys.rcvPoint, component = sensor.component,
          sensor = sensor)
        doAssert mx.settle(mx.jobs.active.len == 0 and mx.sessions.len == 1 and
          mx.sessions[0].gathered), mx.lastSaid
        let s = mx.sessions[0]
        var sgy, sgd = 0
        for i in 0 ..< s.len:
          if s.gatherSource(i).endsWith(".sgy"): inc sgy
          else: inc sgd
        doAssert "6 traces were taken as the vertical asked for by the kind of sensor alone" in
          mx.lastSaid, mx.lastSaid
        doAssert sgy == shotCount and sgd == shotCount,
          "asked from a " & format & " trace: " & $sgy & " SEG-Y and " & $sgd &
          " SEG-D traces: " & mx.lastSaid
      mx.shutdown()
  echo "treceivergather: done"

when isMainModule:
  main()
