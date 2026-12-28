## The geometry filter "header position disagrees with the survey" and the trace table's
## computed columns (`keys.distance`, `keys.offsetError`, the position error), in `core`,
## without a window. With the vendor reload clearing retained headers, the reload case
## read the same held headers again.
##
## On SEG-Y files made here (24 traces of one record, the source at (1000, 5000), the receivers
## 100 apart east of it):
## - no survey: the position filter is not judged and says so;
## - one trace's offset header 50 off, one receiver moved 30 in its coordinates and not its
##   offset: the table's columns give the offset error and the distance of each trace;
## - coordinates in degrees: not judged, the table's columns empty.
## On `mapSps`'s survey and a SEG-Y shot of it (a receiver's header position 30 east):
## - joined in fill mode, and in replace mode: the position filter flags the moved receiver;
## - coordinates in feet against a survey in metres: not judged, with the sentence, instead of
##   flagging every trace.
## On a SEG-D file joined to a survey whose receivers sit 50 m from its headers: the position
## filter flags the 12 receivers, 50 m off, and says they share one shift; its one source,
## 25 m from the survey's, is said and marked at the source, never on the receivers' traces;
## a second join over the first compares the file's own headers again.
## On a survey of one source and a line of receivers, and a SEG-Y shot of it:
## - receivers laid 2 to 3 m from the pre-plot (30 of them, or 15): none marked at the default
##   tolerance (5 m), all at a tolerance of 1;
## - every receiver 50 m east: all marked, and the shift said with its bearing;
## - 26 receivers 50 m east and 4 at 170 m: the shift said for the 26, the 4 counted apart as
##   further off, all 30 marked and the 4 known (`furtherTraces`);
## - a record of 3 receivers whose every coordinate is in feet against a survey in metres: not
##   judged with the units sentence, never a source said millions of metres off;
## - one receiver 5.5 m off: marked, the trace table's position error says 5.5; moved to its
##   header position, not marked, and counted as moved;
## - records made in memory, at the edges of the two rules taken from processSEG: 1, 4, 5, 6
##   and 10 stations, 80 % of them scaled or shifted and one more, a shift at the tolerance and
##   just over, sources among the receivers, stations without a position, moved ones, and ones
##   moved to (0, 0), which count;
## - a corrupt header position 1e19 m off is said as a number a person reads (`1e+19 m`); the
##   int64 cast once said `-9223372036854775808 m` (`farHeaderPosition`, `wordsAndColumns`);
## - a renamed file is checked by the positions taken when it was opened;
## - the position check uses Recorded header positions even when another header read would fail;
## - the check reads no header across filter toggles and vendor map reloads;
## - the map's Recorded layer takes the header positions once, from the keys in memory: no
##   header is read for it at the open, after a join, a second join or two station moves in a
##   project, and only new stations make it again. The one case that reads them is the job
##   started at a join's end for a file left without a layer after its keys had changed;
## - on a correlated copy, SEG-D or SEG-Y, and on a view correlated on demand: the raw file's
##   answer (24 receivers 40 m off), joined before Correlate or after it, in a project or not,
##   in the filter, the summary and the Headers column; not judged, with the
##   words, once the raw file is closed or, while the old copy is still on show, is one of
##   another number of traces;
## - a signature file and a file whose layer was cancelled: the words, and no header read;
## - a record whose samples cannot be read, or whose read hangs, keeps its geometry filter.
##
## Seen to fail: with the units guard returning `judged` for degrees, every trace of the
## degrees file was flagged; with the positions compared with the keys' (the survey's) and not
## the file's own, a join over a join flagged nothing. With the tolerance back at 1 and the
## rule that a record whose stations nearly all differ is not judged, the 30 and the 15
## receivers laid 2 to 3 m off failed (not judged; all marked), and so did the line 50 m east
## (not judged); with the survey's position compared and not the move's, the moved station
## stayed marked; with a source's error put on every trace, the SEG-D record marked 24; with
## the old index-cache gate, the invalid index cache stopped the read and the renamed record's
## positions were not checked.
## With a correlated copy checked by its own keys, join and layer, the check said "a view held
## in memory has no recorded positions"; before that, with its own headers decoded, it judged
## 24 and found 0 off (SEG-D, whose headers are written from the joined keys) or judged none
## (SEG-Y). With the raw file's stations or
## positions not held for the job, "nothing keeps" them. With a view keeping a keys' revision
## of its own, "the move changed nothing": its check never ended. Without the `correlateRef`
## reset when a file is read again, "the old copy is not closed". Without the trace-count check
## of `positionSourceOf`, an IndexDefect, "index 12 not in 0 .. 11". With the job not naming the raw file in its reads, "the
## check does not hold the raw file"; with its keys' revision left out of what the check was
## asked, "changed raw keys did not ask again".
## With the words left out where there is no layer, a signature file and a cancelled layer said
## "the position check runs while the map shows its filter" with the filter on.
## With the geometry posted with the samples' result, a hung read left
## it computing. With the stations off the shift not counted, "4 more are further off" was
## missing; with the scale test only for 5 stations and more, the 3-receiver record said "The
## source 1/1001 is 1155306 m from the survey".
## With a station counted as further off only when it was also more than the shift away from
## the survey, one 50 m west of a record shifted 50 m east was not counted.
## With the disk read hook used on held bytes,
## the own headers in memory could not be read.
## Taking the northing median for both axes gave the wrong common shift.
## With 80 % counted as enough, 4 of 5 stations were said to be in feet, and to share a shift;
## with four stations given a shift, 4 receivers 50 m east had one; with a shift of just the
## tolerance taken, 6 stations 5 m off had one; with a station at just the tolerance from the
## shift left out of it, 5 of 6 shared it. With a receiver moved to (0, 0) given to processSEG
## as it is, "the moved station left out"; with the smallest number always put in its x, or
## always in its y, the shift was not exactly 0 there. With the words said whatever the unit
## check found, 3 of 4 scaled stations were not judged.
## Building Recorded from the joined keys put its receiver on the Preplot point.
## Without the wait for the layer, the position check started before it was there. Waiting
## also when no job makes it, the check never came. With the note and the No position filter not asking whether a job
## makes the layer, both said "being read" for good.
## Without the earlier layer's positions given to the job, headers were read after a join.
## Made again whatever the stations were, or when the join changed no key, the layer was
## another after a move or a second join. With the changed keys taken when there was no
## earlier layer, it had the joined positions. Without its pin, nothing kept the positions
## the job reads.
## Giving the check no Recorded positions made it fail with the header read blocked.
## Refreshing positions after a station move replaced the Recorded layer.
## With a second job making the layer after the join, "a second position job followed the
## join". Without the retry at a join's end, "unchanged join left no layer"; asked also while
## a job makes the layer, "a second job was asked for a layer being made". Without the keys'
## positions taken before the join, "the join's job made no layer from the keys"; taken also
## from changed keys, by a read, "a header read failed the join". A stop that ended the
## committed step during the build: "stop split the join". With the layer of a join that made
## none put on the map all the same, "move 1 put an empty layer on the map".
## In the copy beside a shorter raw file: without the wait for the close job, under wine
## "cannot move the output into place: Access denied"; without the waits for the new copy and
## its check, "the old copy stayed", or "the new copy" with nothing judged.
## With the closer held and each release wait removed in turn, the test reached the
## replacement of gone.sgy or half.sgy while that file was still closing.

## With the segment clocks omitted at open, geometry judged both segments against the
## receiver's old position.

import std/[algorithm, assertions, importutils, math, options, os, random, sequtils, strutils]
import parseSEG
import parseSEG/model/traceindex
import processSEG/core/rows
import processSEG/qc/geometry
import viewSEG/core/[filejobs, filesystem, geometryqc, state, stationmoves, tracetable]
from viewSEG/core/appstate import AppState
from viewSEG/core/app/surveystate import SurveyState
from viewSEG/core/jobs import JobInfo, jsQueued, reorder, setJobHook
from viewSEG/core/vendormaps import publishVendors
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import utils/[farsurvey, faultyfs, fixtures, sigfiles, steps, waiting]

func near(a, b: float64): bool =
  abs(a - b) <= 0.01

const
  Traces = 24
  Gap = 100.0
  Origin = 1000.0  ## the source's easting (a position at 0, 0 is no position)
  Northing = 5000.0
  BadOffset = 5    ## its offset header is 50 over the distance
  Moved = 9        ## its receiver is 30 east of where its offset says
  BadMidpoint = 12 ## its midpoint is 40 off

proc keysOf(i: int; planted: bool; coordinates = true; angles = false): TraceKeys =
  ## Trace `i` (0-based): the receiver `Gap` · (i + 1) east of the source.
  result = initTraceKeys()
  result.record = 7
  result.channel = float64(i + 1)
  (result.t0Ms, result.intervalUs, result.status) = (0.0, 2000.0, tsLive)
  if angles:
    # degrees east of 12.5, 55.1 north; the offsets stay lengths
    let x = 0.001 * float64(i + 1)
    (result.srcX, result.srcY, result.rcvX, result.rcvY) = (12.5, 55.1, 12.5 + x, 55.1)
    result.offset = Gap * float64(i + 1)
  elif coordinates:
    let x = Gap * float64(i + 1)
    (result.srcX, result.srcY, result.rcvX, result.rcvY) = (Origin, Northing, Origin + x,
      Northing)
    result.offset = x
    (result.cmpX, result.cmpY) = (Origin + x / 2, Northing)
    if planted:
      if i == BadOffset: result.offset += 50
      if i == Moved: result.rcvX += 30
      if i == BadMidpoint: result.cmpX += 40
  else:
    result.offset = 0

proc geometrySegy(fx: Fixtures; name: string; planted = false; coordinates = true;
    units = 0; offsetScale = 1.0; count = Traces): string =
  ## The file; `units` the coordinate units code of its trace headers (0 none, 3 degrees),
  ## `offsetScale` the factor its offsets are the distance times.
  result = fx.dir / name
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    measurementSystem: (if units > 0: 0 else: 1), # (degrees: the offsets name no unit)
    text: @["C01 viewSEG test fixture: a record with its geometry"]))
  var buf = newSeq[float32](16)
  for i in 0 ..< count:
    for j in 0 ..< buf.len: buf[j] = float32(i + 1)
    var overrides: seq[HeaderOverride] = @[]
    if units > 0:
      overrides.add HeaderOverride(name: "trace.coordinateUnits", value: toFieldValue(units))
    var k = keysOf(i, planted, coordinates, angles = units == 3)
    k.offset *= offsetScale
    w.writeTrace(k, buf, overrides)
  let log = w.close()
  doAssert log.len == 0, $log

const
  LayerStep = "reading the positions" ## Of the job that makes a file's Recorded layer.
  OpenReads = 1                       ## An open reads headers once itself, before any job of the map.

proc on(st: var AppState; filters: set[MapFilter]) =
  var s = st.settings
  s.map.filters = filters
  st.apply Command(kind: ckSettings, settings: s)

proc shown(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)

template checked(st: AppState): bool =
  st.recordQc.job == NoJob and st.recordQc.hits[mfPositionOff].state != fsComputing

proc withGeometry(st: var AppState) =
  st.on({mfPositionOff})
  doAssert st.settle(st.checked), "the geometry check did not end"

proc table(st: var AppState; view: TableView): TableAnswer =
  st.apply Command(kind: ckInspect, inspect: {ipTable}, table: view)
  doAssert st.settle(not st.inspection.waiting and st.inspection.answer.table.view == view),
    "no answer for " & $view
  st.inspection.answer.table

proc joinTo(st: var AppState; sps: SpsPaths; mode: HeaderCoordinates) =
  ## Joins the shown file to the survey `sps`, and waits for its geometry checks again.
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
    joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
      JoinFile(path: sps.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: mode),
    joinUnits: JoinUnits(survey: suMetres))
  doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob)
  doAssert st.joins.len == 1, "joined to nothing: " & $st.joinReport.words
  doAssert st.settle(st.checked and st.filterHits[mfPositionOff].state != fsComputing)

const
  LineFfid = 11
    ## the field record of `lineShot`
  LineSource = (x: OriginX + 100.0, y: OriginY + 60.0) ## `lineSurvey`'s one source

func lineReceiver(i: int): tuple[x, y: float64] =
  ## `lineSurvey`'s receiver `i` (0-based): point 101 + i of line 100, 25 m apart.
  (OriginX + GroupM * float64(i), OriginY)

proc lineSurvey(fx: Fixtures; name: string; n: int): SpsPaths =
  ## A survey of one source (line 1, point 1001) and `n` receivers of line 100 (SPS 2.1, no
  ## grid units), and the X record of field record `LineFfid` from the source to them all.
  result = (fx.dir / (name & ".s"), fx.dir / (name & ".r"), fx.dir / (name & ".x"))
  let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
  proc point(kind: SpsPointKind; line, pt, x, y: float64): SpsPoint =
    SpsPoint(kind: kind, line: line, point: pt, index: 1, code: "G1", easting: x, northing: y,
      elevation: Elevation, dayOfYear: -1, hour: -1, minute: -1, second: -1)
  var sf, rf, xf = SpsFile(headers: @[header])
  sf.points.add point(pkSource, SrcLine, FirstSrcPoint, LineSource.x, LineSource.y)
  for i in 0 ..< n:
    rf.points.add point(pkReceiver, RcvLine, FirstRcvPoint + float64(i), lineReceiver(i).x,
      lineReceiver(i).y)
  xf.relations.add SpsRelation(fieldRecord: LineFfid, recordIncrement: 1, instrumentCode: '1',
    srcLine: SrcLine, srcPoint: FirstSrcPoint, srcIndex: 1, fromChannel: 1, toChannel: n,
    channelIncrement: 1, rcvLine: RcvLine, fromReceiver: FirstRcvPoint,
    toReceiver: FirstRcvPoint + float64(n - 1), rcvIndex: 1)
  for (f, path) in [(sf, result.s), (rf, result.r), (xf, result.x)]:
    let log = writeSps(f, path)
    doAssert log.len == 0, $log

proc lineShot(fx: Fixtures; name: string; off: openArray[tuple[dx, dy: float64]];
    scale = 1.0; offsets = true; segd = false): string =
  ## The shot of `lineSurvey` with `off.len` receivers as a SEG-Y file (its headers name no
  ## station: the join finds them by the field record): receiver i's header position `off[i]`
  ## from the survey's, every coordinate `scale` times; the offsets and midpoints of the header
  ## positions, or none (0) without `offsets`. With `segd` a SEG-D file in metres, whose
  ## headers name the stations.
  result = fx.dir / name
  var buf = newSeq[float32](16)
  var w = if segd: openSeismicWriter(result, SegdOutputOptions(
            sampleIntervalUs: DtMs * 1000, numSamples: buf.len, time: 1_700_000_000.0))
          else: openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
            measurementSystem: 1, text: @["C01 viewSEG test fixture: a shot of a line"]))
  for i in 0 ..< off.len:
    var k = initTraceKeys()
    (k.record, k.channel, k.srcPoint) = (float64(LineFfid), float64(i + 1), FirstSrcPoint)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, DtMs * 1000, tsLive)
    if segd:
      (k.srcLine, k.srcIndex, k.time) = (SrcLine, 1'i16, 1_700_000_000.0)
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (RcvLine, FirstRcvPoint + float64(i), 1'i16)
    let (x, y) = (lineReceiver(i).x + off[i].dx, lineReceiver(i).y + off[i].dy)
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (LineSource.x * scale, LineSource.y * scale, x * scale,
      y * scale)
    if offsets:
      k.offset = hypot(k.rcvX - k.srcX, k.rcvY - k.srcY)
      (k.cmpX, k.cmpY) = ((k.srcX + k.rcvX) / 2, (k.srcY + k.rcvY) / 2)
    else:
      k.offset = 0
    for j in 0 ..< buf.len: buf[j] = float32(i + 1)
    w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log

func asLaid(n: int): seq[tuple[dx, dy: float64]] =
  ## `n` receivers laid 2 to 3 m from the pre-plot, each its own way.
  for i in 0 ..< n:
    let (r, a) = (2.0 + 0.5 * float64(i mod 3), 2.39996 * float64(i)) # (the golden angle)
    result.add (r * cos(a), r * sin(a))

func shifted(n: int; dx, dy: float64): seq[tuple[dx, dy: float64]] =
  for i in 0 ..< n: result.add (dx, dy)

proc tolerance(st: var AppState; t: float64) =
  var s = st.settings
  s.map.positionTolerance = t
  st.apply Command(kind: ckSettings, settings: s)
  doAssert st.settle(st.checked and st.recordQc.geometry.ready)

proc onLine(fx: Fixtures; off: openArray[tuple[dx, dy: float64]]; mode = hcReplace;
    offsets = true): AppState =
  ## The shot of `off` shown, joined to its line's survey, its geometry checked.
  let sps = fx.lineSurvey("line", off.len)
  result = initAppState(indexCache = fx.dir / "cache")
  result.shown fx.lineShot("line.sgy", off, offsets = offsets)
  result.withGeometry
  result.joinTo(sps, mode)

proc correlated(st: var AppState; limit: int64) =
  ## Shows the file on show correlated with the first 10 ms of its first trace: a copy held in
  ## memory, or a view on demand when the copy would be over `limit` bytes. The state keeps its
  ## archive somewhere (`rememberFilesIn`).
  st.setCorrelateLimit(limit)
  doAssert st.settle(st.referencesLoaded), "the archive was not read"
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
    trace: st.sessions[0].base, fromMs: 0, toMs: 10))
  doAssert st.settle(st.references.entries.anyIt(it.name == "sweep")), "no sweep was stored"
  for e in st.references.entries:
    if e.name == "sweep": st.apply Command(kind: ckSelectReference, refId: e.id)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  doAssert st.settle(st.sessions.len == 2 and st.jobs.active.len == 0 and st.checked),
    "no correlated record: " & st.log.mapIt(it.text).join(" / ")

type PlacedStation = tuple
  ## One station of a record made in memory: a header position, the survey's, and where a
  ## station move puts it.
  role: PointRole
  header, survey: tuple[x, y: float64]
  move: Option[tuple[x, y: float64]]

func placed(header, survey: tuple[x, y: float64]; role = prReceiver): PlacedStation =
  (role, header, survey, none(tuple[x, y: float64]))

func along(i: int): tuple[x, y: float64] =
  ## The survey's position of station `i` of a record made in memory.
  (Origin + Gap * float64(i), Northing)

func scaledLine(n, scaled: int; factor: float64): seq[PlacedStation] =
  ## `n` stations, the first `scaled` with header positions `factor` times the survey's, the
  ## rest where the survey has them.
  for i in 0 ..< n:
    let (x, y) = along(i)
    result.add placed((if i < scaled: (x * factor, y * factor) else: (x, y)), (x, y))

func shiftedLine(shifts: openArray[float64]): seq[PlacedStation] =
  ## A station for each of `shifts`, its header position that far east of the survey's.
  for i, dx in shifts: result.add placed((along(i).x + dx, Northing), along(i))

proc checkStations(stations: openArray[PlacedStation]; tolerance = 5.0): GeometrySummary =
  ## The geometry check of a record with one trace for each of `stations`, whose keys name
  ## that station and no other.
  var survey = initSurveyGeometry()
  var moves = StationMoves()
  var f = SeismicFile()
  for i, s in stations:
    let point = float64(i + 1)
    var k = initTraceKeys()
    k.status = tsLive
    if s.role == prReceiver:
      survey.addReceiver(1, point, 1, s.survey.x, s.survey.y)
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (1.0, point, 1'i16)
      (k.rcvX, k.rcvY) = s.header
    else:
      survey.addSource(1, point, 1, s.survey.x, s.survey.y)
      (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, point, 1'i16)
      (k.srcX, k.srcY) = s.header
    if s.move.isSome:
      let to = s.move.get
      moves.add StationMove(station: stationKey(1, point, 1), x: to.x, y: to.y)
    f.mindex.keys.add k
  var layer = initTraceLayerBuilder("stations.sgy", fkSegy, SessionId(1), 0, stations.len, 0)
  layer.add(f.mindex.keys)
  let recorded = layer.finish().recorded
  var hits: array[MapFilter, FilterHits]
  let ask = GeometryAsk(survey: addr survey, unit: suMetres, tolerance: tolerance, moves: moves,
    file: addr f, recorded: addr recorded[])
  result = checkGeometryOf(0 ..< stations.len, 0, ask, hits)
  doAssert result.positionOff == hits[mfPositionOff].traces.len

proc notJudged(st: AppState; words: string): bool =
  ## Whether the filter, the summary and the check itself say `words` and give no count.
  let (hit, g) = (st.filterHits[mfPositionOff], st.recordQc.geometry)
  hit.state == fsNotChecked and words in hit.note and hit.traces.len == 0 and
    g.positionsJudged == 0 and g.geometryLines.anyIt(words in it) and
    g.positionDistance.allIt(it.isNaN)

proc main*() =

  block shiftMedians:
    func middle(values: seq[float64]): float64 =
      let xs = values.sorted()
      let n = xs.len
      if n mod 2 == 1: xs[n div 2] else: (xs[n div 2 - 1] + xs[n div 2]) / 2

    var rng = initRand(1024)
    for n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 1000]:
      var survey = initSurveyGeometry()
      var f = SeismicFile()
      var layer = initTraceLayerBuilder("shift.sgy", fkSegy, SessionId(1), 0, n, 0)
      var xs, ys: seq[float64] = @[]
      for i in 0..<n:
        let point = float64(i + 1)
        survey.addReceiver(1, point, 1, Origin, Northing)
        var k = initTraceKeys()
        (k.rcvLine, k.rcvPoint, k.rcvIndex, k.status) = (1.0, point, 1'i16, tsLive)
        let dx = float64(rng.rand(48..52))
        let dy = float64(rng.rand(-27 .. -23))
        if n == 7 and i == 0:
          (k.rcvX, k.rcvY) = (NaN, Northing + dy)
        else:
          (k.rcvX, k.rcvY) = (Origin + dx, Northing + dy)
          xs.add dx
          ys.add dy
        f.mindex.keys.add k
      layer.add(f.mindex.keys)
      let recorded = layer.finish().recorded
      var hits: array[MapFilter, FilterHits]
      let ask = GeometryAsk(survey: addr survey, tolerance: 6, file: addr f,
        recorded: addr recorded[])
      let g = checkGeometryOf(0..<n, 0, ask, hits)
      doAssert g.positionsJudged == xs.len
      if xs.len < 5: # too few stations for a shift
        doAssert g.shift.stations == 0
      else:
        doAssert g.shift == (xs.len, middle(xs), middle(ys)), "wrong common shift"

  block unitShare:
    # more than 80 % of the stations scaled, which is every one of fewer than five
    for (factor, words) in [(3.28084, "feet and the survey's like metres"),
        (0.3048, "metres and the survey's like feet")]:
      for (n, scaled, said) in [(1, 1, "1 of 1 station"), (4, 4, "4 of 4 stations"),
          (4, 3, ""), (5, 5, "5 of 5 stations"), (5, 4, ""), (6, 6, "6 of 6 stations"),
          (6, 5, "5 of 6 stations"), (6, 4, ""), (10, 8, ""), (10, 9, "9 of 10 stations")]:
        let g = checkStations(scaledLine(n, scaled, factor))
        let at = $scaled & " of " & $n & " times " & $factor & ": "
        if said.len > 0:
          doAssert g.positionWhy == "the header positions look like " & words & " (" & said &
            ")", at & g.positionWhy
          doAssert g.positionsJudged == 0 and g.positionOff == 0 and g.shift.stations == 0 and
            g.positionDistance.allIt(it.isNaN), at & $g
        else:
          doAssert g.positionWhy == "" and g.positionsJudged == n and g.receiversOff == scaled,
            at & $g

  block shiftShare:
    # five stations at least, and more than 80 % of them
    for (shifts, stations, dx, further) in [
        (@[50.0], 0, 0.0, 0),
        (@[50.0, 50, 50, 50], 0, 0.0, 0),
        (@[50.0, 50, 50, 50, 50], 5, 50.0, 0),
        (@[50.0, 50, 50, 50, 0], 0, 0.0, 0),
        (@[50.0, 50, 50, 50, 50, 90], 5, 50.0, 1),
        (@[48.0, 49, 50, 51, 52, 53], 6, 50.5, 0), # (the mean of the middle two)
        (@[50.0, 50, 50, 50, 50, 50, 50, 50, 90, 90], 0, 0.0, 0),
        (@[50.0, 50, 50, 50, 50, 50, 50, 50, 50, 90], 9, 50.0, 1)]:
      let g = checkStations(shiftedLine(shifts))
      doAssert g.shift == (stations, dx, 0.0) and g.furtherOff == further, $shifts & ": " & $g
      doAssert g.receiversOff == shifts.countIt(it > 5) and g.positionOff == g.receiversOff,
        $shifts & ": " & $g

  block shiftAtTheTolerance:
    # a shift is one when it is more than the tolerance; a station shares it up to the
    # tolerance, that included. Exact: whole numbers and quarters
    for (shift, stations) in [(4.75, 0), (5.0, 0), (5.25, 6)]:
      let g = checkStations(shiftedLine([shift, shift, shift, shift, shift, shift]))
      doAssert g.shift.stations == stations and g.receiversOff == stations, $shift & ": " & $g
    for (last, stations, further) in [(55.0, 6, 0), (55.25, 5, 1)]:
      let g = checkStations(shiftedLine([50.0, 50, 50, 50, 50, last]))
      doAssert g.shift == (stations, 50.0, 0.0) and g.furtherOff == further, $last & ": " & $g
    # the default in metres and in feet, and a typed one, on one shift of 10
    for (setting, unit, stations) in [(0.0, suMetres, 5), (0.0, suFeet, 0),
        (7.5, suFeet, 5), (12.0, suMetres, 0)]:
      let g = checkStations(shiftedLine([10.0, 10, 10, 10, 10]), positionTolerance(setting, unit))
      doAssert g.shift.stations == stations and g.receiversOff == stations,
        $setting & " " & $unit & ": " & $g

  block sourcesCountWithReceivers:
    # four receivers are too few for a shift; with the source, shifted alike, they are five
    var stations = shiftedLine([50.0, 50, 50, 50])
    stations.add placed((3050.0, 7000.0), (3000.0, 7000.0), prSource)
    let g = checkStations(stations)
    doAssert g.shift == (5, 50.0, 0.0) and g.receiversOff == 4 and g.sourcesOff == 1, $g
    # and in the units' share: the receivers scaled, the source not, is 80 %
    stations = scaledLine(4, 4, 3.28084)
    stations.add placed((3000.0, 7000.0), (3000.0, 7000.0), prSource)
    doAssert checkStations(stations).positionWhy == ""
    stations[^1].header = (3000.0 * 3.28084, 7000.0 * 3.28084)
    doAssert "(5 of 5 stations)" in checkStations(stations).positionWhy

  block stationsWithoutAPosition:
    # a station the survey holds at (0, 0), or a trace without coordinates, is no station of
    # the shares: 4 of the 4 left are scaled, and 4 are too few for a shift
    for missing in [placed(along(4), (0.0, 0.0)), placed((NaN, NaN), along(4)),
        placed((0.0, 0.0), along(4))]:
      let g = checkStations(scaledLine(4, 4, 0.3048) & missing)
      doAssert "(4 of 4 stations)" in g.positionWhy, $missing & ": " & $g
      let s = checkStations(shiftedLine([50.0, 50, 50, 50]) & missing)
      doAssert s.shift.stations == 0 and s.positionsJudged == 4 and s.receiversOff == 4 and
        s.notInSurvey == ord(missing.survey == (0.0, 0.0)), $missing & ": " & $s
    let none = checkStations([placed((NaN, NaN), along(0))])
    doAssert none.positionWhy.startsWith("no header position could be compared"), $none

  block movesAreCompared:
    # the position in force is the move's: a move that follows the headers takes a station out
    # of the shift, and out of the scaled ones
    var stations = shiftedLine([50.0, 50, 50, 50, 50])
    stations[4].move = some(stations[4].header)
    let g = checkStations(stations)
    doAssert g.shift.stations == 0 and g.receiversOff == 4 and g.movedAgree == 1, $g
    stations = scaledLine(5, 5, 3.28084)
    stations[4].move = some(stations[4].header)
    doAssert checkStations(stations).positionWhy == ""

  block movedToTheOrigin:
    # a station move may name (0, 0): that station counts among those compared
    let origin = some((x: 0.0, y: 0.0))
    var stations = scaledLine(5, 5, 3.28084)
    stations[4].move = origin
    let g = checkStations(stations)
    doAssert g.positionWhy == "" and g.positionsJudged == 5, "the moved station left out: " & $g
    # 8 of 10 stations share the shift, not 8 of 9
    stations = shiftedLine([50.0, 50, 50, 50, 50, 50, 50, 50, 90, 50])
    stations[9].move = origin
    let s = checkStations(stations)
    doAssert s.shift.stations == 0 and s.receiversOff == 10, "the moved station left out: " & $s
    # all of them there: the shift is the header position, a zero of it exactly 0
    for header in [(x: 0.0, y: 40.0), (x: 40.0, y: 0.0), (x: 30.0, y: 40.0)]:
      stations.setLen 0
      for i in 0 ..< 5:
        stations.add placed(header, along(i))
        stations[^1].move = origin
      let all = checkStations(stations)
      doAssert all.shift == (5, header.x, header.y), $header & ": " & $all.shift

  block datedMoveOnAStampedTrace:
    # The station moves 40 m at this trace's shot, and the headers say so. The keys give the
    # time of a first sample 6 ms before the shot: the move holds all the same.
    const ShotUs = 1_772_323_200_000_000'i64
    var survey = initSurveyGeometry()
    survey.addReceiver(1, 1, 1, Origin, Northing)
    var k = TraceKeys(rcvLine: 1, rcvPoint: 1, rcvIndex: 1, status: tsLive, t0Ms: -6,
      rcvX: Origin + 40, rcvY: Northing, time: float64(ShotUs - 6_000) / 1e6)
    k.noteRecordedTime(toFirstSample, ShotUs - 6_000)
    var f = SeismicFile()
    f.mindex.keys.add k
    var layer = initTraceLayerBuilder("moved.sgd", fkSegd, SessionId(1), 0, 1, 0)
    layer.add(f.mindex.keys)
    let recorded = layer.finish().recorded
    var moves = StationMoves()
    moves.add StationMove(station: stationKey(1, 1, 1), x: Origin + 40, y: Northing,
      fromTime: some(float64(ShotUs) / 1e6))
    var hits: array[MapFilter, FilterHits]
    let ask = GeometryAsk(survey: addr survey, tolerance: 6, moves: moves, file: addr f,
      recorded: addr recorded[])
    let g = checkGeometryOf(0 .. 0, 0, ask, hits)
    doAssert g.positionsJudged == 1 and near(g.positionDistance[0], 0),
      "judged against the position before the move: " & $g.positionDistance

  block datedMoveBetweenSegments:
    withFixtures fx:
      let path = fx.dir / "continuous.sgd"
      let starts = [clockStart(0), clockStart(1)]
      writeClockRecording(path, starts)
      publishVendors(clockRegistry(fx.dir / "maps"))
      defer: publishVendors(VendorRegistry())
      let s = openSession(path)
      defer: discard s.close()
      var survey = initSurveyGeometry()
      survey.addReceiver(100, 101, 1, Origin, Northing)
      var layer = initTraceLayerBuilder(path, fkSegd, SessionId(1), 0, 2, 0)
      var keys = s.file.traceKeys(0..1)
      for k in keys.mitems:
        k.rcvX = Origin + 40
        k.rcvY = Northing
      layer.add(keys)
      let recorded = layer.finish().recorded
      var moves = StationMoves()
      moves.add StationMove(station: stationKey(100, 101, 1), x: Origin + 40, y: Northing,
        fromTime: some(float64(gpsUsToUtcUs(starts[1])) / 1e6))
      var hits: array[MapFilter, FilterHits]
      let ask = GeometryAsk(survey: addr survey, tolerance: 6, moves: moves, file: s.filePtr,
        recorded: addr recorded[])
      let g = checkGeometryOf(0..1, 0, ask, hits)
      doAssert g.positionsJudged == 2 and near(g.positionDistance[0], 40) and
        near(g.positionDistance[1], 0), "geometry used the same move for both segments"

  block noSurvey:
    withFixtures fx:
      var st = initAppState()
      st.shown fx.geometrySegy("right.sgy")
      st.withGeometry
      let h = st.filterHits
      doAssert st.recordQc.geometry.ready
      # no survey is joined: the position filter says so, and shows no count
      doAssert h[mfPositionOff].state == fsNotChecked and
        "no survey is imported" in h[mfPositionOff].note, $h[mfPositionOff]
      doAssert st.recordQc.geometry.geometryLines ==
        @["Header positions not judged: no survey is imported."],
        $st.recordQc.geometry.geometryLines
      st.shutdown()

  block offsetErrorColumn:
    withFixtures fx:
      let path = fx.geometrySegy("planted.sgy", planted = true)
      var st = initAppState()
      st.shown path
      # the table's columns: the offset error (offset less distance) and the distance
      let a = st.table(TableView(fields: @["keys.distance", "keys.offsetError"],
        scope: tsRecord, rows: 0 ..< Traces))
      doAssert a.values.len == Traces, $a.values.len
      doAssert abs(a.values[0][0] - Gap) < 1e-6 and abs(a.values[0][1]) < 1e-6, $a.values[0]
      doAssert abs(a.values[BadOffset][1] - 50) < 1e-6, $a.values[BadOffset]
      doAssert abs(a.values[Moved][0] - (Gap * (Moved + 1) + 30)) < 1e-6 and
        abs(a.values[Moved][1] + 30) < 1e-6, $a.values[Moved]
      doAssert keyLabel("keys.offsetError").len > 0 and keyLabel("keys.distance").len > 0
      st.shutdown()

  block coordinatesInDegrees:
    withFixtures fx:
      var st = initAppState()
      st.shown fx.geometrySegy("degrees.sgy", units = 3)
      st.withGeometry
      let h = st.filterHits
      doAssert h[mfPositionOff].state == fsNotChecked and "degrees" in h[mfPositionOff].note
      doAssert st.settle(st.survey.findTraces(st.sessions[0].id) >= 0)
      let layer = st.survey.findTraces(st.sessions[0].id)
      let (x, y) = st.survey.layers[layer].recorded[].xy(prReceiver, 3)
      let k = keysOf(3, false, angles = true)
      doAssert near(x, k.rcvX) and near(y, k.rcvY), "Recorded changed the header angles"
      # the table's columns are empty, not the mismatch of every trace
      let a = st.table(TableView(fields: @["keys.distance", "keys.offsetError", "keys.offset"],
        scope: tsRecord, rows: 0 ..< Traces))
      doAssert a.values.len == Traces and a.values[3][0].isNaN and a.values[3][1].isNaN and
        a.values[3][2] == Gap * 4, $a.values[3]
      st.shutdown()

  block unitsThatDiffer:
    doAssert geometryUnits(suMetres, suMetres).judged
    doAssert geometryUnits(suNotGiven, suFeet).judged and geometryUnits(suMetres,
      suNotGiven).unit == suMetres
    doAssert geometryUnits(suFeet, suUsFeet).judged, "the two feet are one length"
    for u in [suDegrees, suArcSeconds, suDms]:
      for offsets in [suNotGiven, suMetres]:
        let g = geometryUnits(u, offsets)
        doAssert not g.judged and $u in g.why, g.why
    let g = geometryUnits(suFeet, suMetres)
    doAssert not g.judged and "metres" in g.why and "feet" in g.why, g.why

  block wordsAndColumns:
    # a length without a unit, and the bearings
    doAssert lengthWords(1, suNotGiven) == "1 unit" and lengthWords(5, suNotGiven) == "5 units"
    doAssert lengthWords(5, suMetres) == "5 m" and lengthWords(16, suFeet) == "16 ft" and
      lengthWords(5.5, suMetres) == "5.5 m" and lengthWords(49.7, suMetres) == "50 m"
    # the lengths of a corrupt header position: whole below 9.2e18, else as a float; 9.96 is
    # one decimal as it always was ("10.0 m")
    doAssert lengthWords(0.4, suMetres) == "0.4 m" and lengthWords(5, suMetres) == "5 m" and
      lengthWords(9.96, suMetres) == "10.0 m" and lengthWords(10, suMetres) == "10 m" and
      lengthWords(-5, suMetres) == "-5 m"
    doAssert lengthWords(9.0e18, suMetres) == "9000000000000000000 m" and
      lengthWords(9.2e18, suMetres) == "9.2e+18 m" and
      lengthWords(1e19, suMetres) == "1e+19 m" and lengthWords(1e30, suMetres) == "1e+30 m" and
      lengthWords(-1e19, suMetres) == "-1e+19 m" and lengthWords(Inf, suMetres) == "inf m"
    doAssert bearingWords(50, 0) == "east" and bearingWords(0, 50) == "north" and
      bearingWords(-30, -30) == "south-west" and bearingWords(-50, 1) == "west"
    doAssert positionTolerance(0, suMetres) == 5 and positionTolerance(0, suFeet) == 16 and
      positionTolerance(0, suNotGiven) == 5 and positionTolerance(2, suFeet) == 2
    # the settings keep a tolerance in its range, the default for one that is no number
    doAssert boundedTolerance(0) == 0 and boundedTolerance(2.5) == 2.5 and
      boundedTolerance(0.01) == MinPositionTolerance and
      boundedTolerance(5000) == MaxPositionTolerance and boundedTolerance(NaN) == 0 and
      boundedTolerance(-3) == 0 and boundedTolerance(Inf) == 0
    # where the units differ the distance is still a length; where the coordinates are angles
    # it is not
    var k = keysOf(3, false)
    doAssert near(k.keyValue("keys.distance", lengths = false), Gap * 4) and
      k.keyValue("keys.offsetError", lengths = false).isNaN
    doAssert k.keyValue("keys.distance", angles = true).isNaN and
      k.keyValue("keys.offsetError", angles = true).isNaN
    # a zero offset where the source stands on the receiver agrees with the positions
    k.offset = 0
    (k.rcvX, k.rcvY) = (k.srcX, k.srcY)
    doAssert near(k.keyValue("keys.offsetError"), 0)

  block farHeaderPosition:
    # a corrupt header position 1e19 m off, in a record made in memory: the source's distance
    # and the shift of five receivers and the source (six stations) are said as numbers a
    # person reads, not as a number cut to int64
    var stations = shiftedLine([1e19, 1e19, 1e19, 1e19, 1e19])
    stations.add placed((along(5).x + 1e19, Northing), along(5), prSource)
    let g = checkStations(stations)
    doAssert g.sourcesOff == 1 and g.sourceWords == @["The source 1/6 is 1e+19 m from the survey."],
      $g.sourceWords
    doAssert "6 stations sit about 1e+19 m east of the survey (the same shift for all of them: " &
      "check the survey file or the coordinate frame)." in g.geometryLines, $g.geometryLines

  block joinedSegy:
    # `surveySps`'s survey and a SEG-Y shot of it: channel 12's receiver position 30 east of
    # its station
    for mode in [hcFill, hcReplace]:
      withFixtures fx:
        let sps = fx.surveySps()
        let shot = fx.surveyShotSegy("shot.sgy", movedReceiver = 11)
        var st = initAppState(indexCache = fx.dir / "cache")
        st.shown shot
        st.withGeometry
        let base = st.sessions[0].base
        doAssert st.filterHits[mfPositionOff].state == fsNotChecked and
          "no survey is imported" in st.filterHits[mfPositionOff].note
        st.joinTo(sps, mode)
        let h = st.filterHits
        doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].traces == @[11 + base],
          $mode & ": " & $h[mfPositionOff]
        doAssert st.recordQc.geometry.receiversOff == 1 and
          st.recordQc.geometry.sourcesOff == 0, $st.recordQc.geometry
        doAssert "1 receiver off; 0 sources off" in h[mfPositionOff].note and
          "5 m" in h[mfPositionOff].note, h[mfPositionOff].note
        doAssert near(st.recordQc.geometry.positionDistance[11], 30.0)
        st.shutdown()

  block coordinatesInFeet:
    # every header position 3.28084 times the survey's: not 24 traces off
    withFixtures fx:
      let sps = fx.surveySps()
      var st = initAppState(indexCache = fx.dir / "cache")
      st.shown fx.surveyShotSegy("feet-shot.sgy", coordScale = 3.28084)
      st.joinTo(sps, hcFill)
      st.withGeometry
      let h = st.filterHits
      doAssert h[mfPositionOff].state == fsNotChecked and h[mfPositionOff].traces.len == 0 and
        "look like feet and the survey's like metres" in h[mfPositionOff].note,
        $h[mfPositionOff]
      doAssert st.settle(st.jobs.active.len == 0)
      let layer = st.survey.findTraces(st.sessions[0].id)
      let (x, y) = st.survey.layers[layer].recorded[].xy(prReceiver, 0)
      doAssert near(x, rcvX(1) * 3.28084) and near(y, OriginY * 3.28084),
        "Recorded changed the header lengths"
      st.shutdown()

  block recordedAfterJoinAndMove:
    withFixtures fx:
      let sps = fx.lineSurvey("recorded", 2)
      let path = fx.lineShot("recorded.sgy", [(40.0, 0.0), (0.0, 0.0)])
      var st = initAppState()
      defer: st.shutdown()
      st.shown path
      st.withGeometry
      st.joinTo(sps, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0)
      let (x, y) = lineReceiver(0)
      func recordedX(st: AppState): float64 =
        let i = st.survey.findTraces(st.sessions[0].id)
        doAssert i >= 0, "the file has no Recorded layer"
        template l: untyped = st.survey.layers[i]
        let p = l.pointOf(prReceiver, 0)
        doAssert p >= 0, "the header has a receiver position"
        l.points[prReceiver].index.x(p)
      doAssert near(st.recordedX, x + 40), "Recorded receiver lost its 40 m header shift"
      let preplot = st.survey.findFile(sps.r)
      doAssert preplot >= 0, "the receiver Preplot layer is missing"
      template receivers: untyped = st.survey.layers[preplot].points[prReceiver].index
      doAssert receivers.nearest(x, y, 0) >= 0, "Preplot must show the survey receiver"
      doAssert near(st.recordQc.geometry.positionDistance[0], 40)
      let recorded = st.survey.layers[st.survey.findTraces(st.sessions[0].id)].recorded
      st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint,
        moveIndex: 0, moveX: x + 10, moveY: y)
      doAssert st.settle(st.jobs.active.len == 0 and st.checked and
        st.recordQc.geometry.positionDistance.len == 2 and
        near(st.recordQc.geometry.positionDistance[0], 30)), "the move must change the QC distance"
      doAssert near(st.recordedX, x + 40), "a station move changed the Recorded receiver"
      doAssert st.survey.layers[st.survey.findTraces(st.sessions[0].id)].recorded == recorded,
        "a station move rebuilt the Recorded layer"
      let other = fx.lineShot("other.sgy", [(-15.0, 0.0), (0.0, 0.0)])
      st.apply Command(kind: ckOpen, paths: @[other])
      doAssert st.settle(st.sessions.len == 2 and st.jobs.active.len == 0)
      let otherLayer = st.survey.findTraces(st.sessions[1].id)
      doAssert otherLayer >= 0, "the second file has no Recorded layer"
      let (otherX, otherY) = st.survey.layers[otherLayer].recorded[].xy(prReceiver, 0)
      doAssert near(otherX, x - 15) and near(otherY, y) and near(st.recordedX, x + 40),
        "each Recorded layer must use its own file"
      st.apply Command(kind: ckClose, file: st.sessions[1].id)
      st.shown path
      st.apply Command(kind: ckClearSurvey)
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0 and
        st.survey.findTraces(st.sessions[0].id) >= 0)
      doAssert st.survey.findFile(sps.r) < 0, "the Preplot receiver layer survived Clear survey"
      doAssert near(st.recordedX, x + 40), "clearing the survey changed the Recorded receiver"

  block segdAndASecondJoin:
    withFixtures fx:
      let own = fx.twoSetSegd()
      let far = fx.surveyFarther()
      let near = fx.surveySps()
      var st = initAppState(indexCache = fx.dir / "cache")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: own)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.survey.findTraces(st.sessions[0].id) >= 0)
      proc join(st: var AppState; s, r, x: string) =
        let before = st.joinReport.serial
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
          joinFiles: @[JoinFile(path: s, kind: jkSps), JoinFile(path: r, kind: jkSps),
            JoinFile(path: x, kind: jkSps)], joinOptions: JoinOptions(),
          joinUnits: JoinUnits(survey: suMetres))
        doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob)
        doAssert st.settle(st.checked and st.filterHits[mfPositionOff].state != fsNotChecked),
          "not checked after the join: " & $st.filterHits[mfPositionOff]
      st.withGeometry
      doAssert st.filterHits[mfPositionOff].state == fsNotChecked, "no survey is imported"
      st.join(far.s, far.r, far.x)
      var h = st.filterHits
      # the 12 receivers of line 100, 50 m off, marked and said to share the shift; the one
      # source, 25 m off, said and marked at the source; line 101 is not in the survey
      doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].count == 12, $h[mfPositionOff]
      var g = st.recordQc.geometry
      doAssert g.receiversOff == 12 and g.sourcesOff == 1 and
        near(g.positionDistance[2], 50.0), $g.positionDistance
      doAssert h[mfPositionOff].sources.len == 1, $h[mfPositionOff].sources
      var lines = g.geometryLines
      doAssert "12 stations sit about 50 m west of the survey (the same shift for all of them: " &
        "check the survey file or the coordinate frame); 1 more is further off." in lines, $lines
      doAssert "The source 1/1001 is 25 m from the survey." in lines, $lines
      doAssert "12 traces' stations are not in the survey: not judged." in lines, $lines
      # a second join over the first compares the file's own headers again: none off, then
      st.join(near.s, near.r, near.x)
      # one source off: said, marked at the source, and no receiver's trace marked
      g = st.recordQc.geometry
      h = st.filterHits
      doAssert g.receiversOff == 0 and g.sourcesOff == 1 and g.positionOff == 0, $g
      doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].traces.len == 0 and
        h[mfPositionOff].count == 0 and h[mfPositionOff].sources ==
        @[stationKey(SrcLine, FirstSrcPoint, 1)], $h[mfPositionOff]
      doAssert "1 source off" in h[mfPositionOff].note and "0 receivers off" in
        h[mfPositionOff].note, h[mfPositionOff].note
      lines = g.geometryLines
      doAssert lines == @["The source 1/1001 is 25 m from the survey.",
        "12 traces' stations are not in the survey: not judged."], $lines
      st.join(far.s, far.r, far.x)
      doAssert st.recordQc.geometry.receiversOff == 12, $st.recordQc.geometry
      st.shutdown()

  block laidAsPlanned:
    # receivers laid 2 to 3 m from the pre-plot are where they should be at the default 5 m,
    # 30 of them or 15; at a tolerance of 1 every one is marked, and nothing is "not judged"
    for n in [30, 15]:
      withFixtures fx:
        var st = fx.onLine(asLaid(n))
        var h = st.filterHits
        doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].traces.len == 0,
          $n & ": " & $h[mfPositionOff]
        doAssert st.recordQc.geometry.tolerance == 5 and st.recordQc.geometry.shift.stations == 0
        st.tolerance(1)
        h = st.filterHits
        doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].traces.len == n,
          $n & " at 1: " & $h[mfPositionOff]
        doAssert st.recordQc.geometry.receiversOff == n and st.recordQc.geometry.tolerance == 1
        doAssert "more than 1 m" in h[mfPositionOff].note, h[mfPositionOff].note
        st.shutdown()

  block aLineEast:
    # every receiver 50 m east: all marked, the shift said with its bearing
    withFixtures fx:
      var st = fx.onLine(shifted(30, 50, 0))
      let h = st.filterHits
      doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].traces.len == 30,
        $h[mfPositionOff]
      let lines = st.recordQc.geometry.geometryLines
      doAssert "30 stations sit about 50 m east of the survey (the same shift for all of them: " &
        "check the survey file or the coordinate frame)." in lines, $lines
      doAssert st.recordQc.geometry.furtherOff == 0
      st.shutdown()

  block aShiftAndFurther:
    # 26 receivers 50 m east, 4 at 170 m: the shift said for the 26, the 4 counted apart;
    # all 30 marked, the 4 known
    withFixtures fx:
      const Far = [3, 10, 17, 24]
      var off = shifted(30, 50, 0)
      for i in Far: off[i] = (170.0, 0.0)
      var st = fx.onLine(off)
      let base = st.sessions[0].base
      let h = st.filterHits
      let g = st.recordQc.geometry
      doAssert h[mfPositionOff].state == fsDone and h[mfPositionOff].traces.len == 30,
        $h[mfPositionOff]
      doAssert g.shift.stations == 26 and g.furtherOff == 4, $g.shift & " " & $g.furtherOff
      var further: seq[int] = @[]
      for i in Far: further.add base + i
      doAssert g.furtherTraces == further, $g.furtherTraces
      doAssert "26 stations sit about 50 m east of the survey (the same shift for all of them: " &
        "check the survey file or the coordinate frame); 4 more are further off." in
        g.geometryLines, $g.geometryLines
      st.shutdown()

  block aShiftAndOneTheOtherWay:
    # 29 receivers 50 m east, one 50 m west: its own distance (50 m) is no more than the
    # shift's, but it is 100 m from the shift: counted as further off
    withFixtures fx:
      var off = shifted(30, 50, 0)
      off[12] = (-50.0, 0.0)
      var st = fx.onLine(off)
      let base = st.sessions[0].base
      let g = st.recordQc.geometry
      doAssert g.shift.stations == 29 and g.furtherOff == 1, $g.shift & " " & $g.furtherOff
      doAssert g.furtherTraces == @[base + 12], $g.furtherTraces
      st.shutdown()

  block aSmallRecordInFeet:
    # 3 receivers and the source, every coordinate 3.28084 times the survey's: too few for a
    # share, but each is scaled: not judged with the units, no source said far off
    withFixtures fx:
      let sps = fx.lineSurvey("small", 3)
      var st = initAppState(indexCache = fx.dir / "cache")
      st.shown fx.lineShot("small.sgy", shifted(3, 0, 0), scale = 3.28084)
      st.withGeometry
      st.joinTo(sps, hcFill)
      let h = st.filterHits
      doAssert h[mfPositionOff].state == fsNotChecked and h[mfPositionOff].sources.len == 0 and
        "look like feet and the survey's like metres (4 of 4 stations)" in
        h[mfPositionOff].note, $h[mfPositionOff]
      for line in st.recordQc.geometry.geometryLines:
        doAssert not line.startsWith("The source"), line
      st.shutdown()

  block movedToItsHeaders:
    # one receiver 5.5 m north of its station: marked, its position error in the table; moved
    # to its header position, not marked and counted as moved (a SEG-Y file, a replace join)
    withFixtures fx:
      var off = shifted(24, 0, 0)
      off[6] = (0.0, 5.5)
      var st = fx.onLine(off)
      let base = st.sessions[0].base
      doAssert st.filterHits[mfPositionOff].traces == @[base + 6], $st.filterHits[mfPositionOff]
      let a = st.table(TableView(fields: @[PositionErrorColumn], scope: tsRecord, rows: 0 ..< 24))
      doAssert a.values.len == 24 and near(a.values[6][0], 5.5) and near(a.values[5][0], 0),
        $a.values
      doAssert keyLabel(PositionErrorColumn).len > 0
      let (x, y) = (lineReceiver(6).x, lineReceiver(6).y + 5.5)
      st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint + 6,
        moveIndex: 0, moveX: x, moveY: y)
      doAssert st.settle(st.jobs.active.len == 0 and st.checked and
        st.recordQc.geometry.movedAgree == 1), "the move did not clear the station: " &
        $st.recordQc.geometry
      doAssert st.filterHits[mfPositionOff].traces.len == 0, $st.filterHits[mfPositionOff]
      let lines = st.recordQc.geometry.geometryLines
      doAssert "1 station moved to agree with the headers." in lines, $lines
      st.shutdown()

  when not defined(windows):
    block renamedRecordWithoutAnIndexCache:
      withFixtures fx:
        let path = fx.twoSetSegd()
        let survey = fx.surveyFarther()
        var st = initAppState()
        defer: st.shutdown()
        st.shown path
        st.joinTo(survey, hcReplace)
        moveFile(path, path & ".moved")
        st.withGeometry
        let hits = st.filterHits[mfPositionOff]
        doAssert hits.state == fsDone and hits.count == 12 and hits.sources.len == 1,
          "the renamed record's own positions were not checked: " & $hits
        doAssert "The source 1/1001 is 25 m from the survey." in
          st.recordQc.geometry.geometryLines

  # ---- with the file system's calls counted, and failing where asked
  install()

  block heldBytes:
    withFixtures fx:
      let path = fx.dir / "held-headers.sgy"
      let bytes = readFile(fx.fixedLengthSegy())
      var file = openSeismicBytes(@(bytes.toOpenArrayByte(0, bytes.high)), path)
      defer: file.close()
      fault(path, fkFail, {foHeaders})
      defer: release(path)
      var keys: array[1, TraceKeys]
      readOwnKeys(file, path, 0..0, keys) # (raises when it asks the drive)
      doAssert near(keys[0].rcvX, 1001.0), $keys[0].rcvX

  block usesRecordedPositions:
    withFixtures fx:
      let survey = fx.lineSurvey("line", 24)
      let path = fx.lineShot("line.sgy", shifted(24, 0, 0))
      var st = initAppState()
      defer: st.shutdown()
      st.shown path
      st.joinTo(survey, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.findTraces(st.sessions[0].id) >= 0)
      let before = calls(foHeaders, path)
      fault(path, fkFail, {foHeaders})
      defer: release(path)
      st.on({mfDead})
      doAssert st.settle(st.recordQc.job == NoJob and st.recordQc.geometry.ready)
      doAssert st.recordQc.geometry.positionsJudged == 0,
        "the position check ran with its filter off"
      st.withGeometry
      let hit = st.filterHits[mfPositionOff]
      doAssert hit.state == fsDone and st.recordQc.geometry.positionsJudged == 24,
        "the position check could not use Recorded coordinates: " & hit.note
      doAssert calls(foHeaders, path) == before, "the position check reread Recorded headers"

  block waitsForRecordedPositions:
    # held in its step, the layer's job holds up the position check and no other; once the
    # layer is there the check compares its positions
    withFixtures fx:
      let path = fx.lineShot("waiting.sgy", shifted(24, 0, 0))
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      installSteps()
      defer: setJobHook(nil)
      holdStep(LayerStep)
      defer: releaseStep(LayerStep)
      st.shown path
      doAssert st.settle(inStep(LayerStep).len == 1), "no job makes the Recorded layer"
      st.on({mfDead})
      doAssert st.recordQc.job != NoJob, "a check with position filtering off waited for Recorded"
      st.on({mfPositionOff, mfNoPosition})
      doAssert st.recordQc.job == NoJob, "the position check started before the layer was there"
      doAssert st.filterHits[mfPositionOff].state == fsComputing,
        "the position filter did not show that it was waiting"
      doAssert st.filterHits[mfNoPosition].state == fsComputing, $st.filterHits[mfNoPosition]
      releaseStep(LayerStep)
      doAssert st.settle(st.checked and st.recordQc.geometry.ready)
      doAssert st.filterHits[mfNoPosition].state == fsDone, $st.filterHits[mfNoPosition]
      doAssert calls(foHeaders, path) == OpenReads, "a header was read for the layer or the check"

  block missingLayer:
    # the first layer's job was cancelled: a join that changes the keys makes the layer in its
    # own job, from the keys as they were (no header is read: the drive fails here); a join
    # that changes nothing has the layer's job started again
    for changing in [false, true]:
      withFixtures fx:
        let survey = fx.lineSurvey("line", 24)
        let path = fx.lineShot("retry.sgy", shifted(24, 40, 0))
        var st = initAppState()
        defer: st.shutdown()
        installSteps()
        defer: setJobHook(nil)
        holdStep(LayerStep)
        defer: releaseStep(LayerStep)
        st.shown path
        let id = st.sessions[0].id
        doAssert st.settle(inStep(LayerStep).len == 1)
        st.apply Command(kind: ckCancelJob, job: inStep(LayerStep)[0])
        releaseStep(LayerStep)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.survey.findTraces(id) < 0
        if changing:
          fault(path, fkFail, {foHeaders})
          st.joinTo(survey, hcReplace)
        else:
          # No station in the headers and no relation file to name one.
          st.apply Command(kind: ckJoin, joinFile: id,
            joinFiles: @[JoinFile(path: survey.r, kind: jkSps)])
        defer: release(path)
        doAssert st.settle(st.joinUnderWay.job == NoJob and st.jobs.active.len == 0)
        doAssert st.sessions[0].keysRevision == ord(changing)
        doAssert st.joinReport.heldAtJoin == (if changing: 0 else: -1), "the join's job ran?"
        let layer = st.survey.findTraces(id)
        doAssert layer >= 0, (if changing: "the join's job made no layer from the keys"
          else: "unchanged join left no layer")
        let (x, _) = st.survey.layers[layer].recorded[].xy(prReceiver, 0)
        doAssert near(x, lineReceiver(0).x + 40)
        doAssert st.survey.layers[layer].stationOf(prReceiver, 0).known == changing
        doAssert st.jobs.list.countIt(it.spec.title.startsWith("Read the positions")) ==
          2 - ord(changing), "the jobs asked for the layer"

  block changedKeysWithoutLayer:
    # a file left without a layer after its keys changed (taken off by hand here): the join's
    # job reads no header for it, so a failing drive does not fail the join; the job started
    # at the join's end reads them, says when it cannot, and the next join's end asks again
    privateAccess(SurveyState)
    privateAccess(AppState)
    withFixtures fx:
      let survey = fx.lineSurvey("line", 24)
      let path = fx.lineShot("lost.sgy", shifted(24, 40, 0))
      var st = initAppState()
      defer: st.shutdown()
      st.shown path
      doAssert st.settle(st.jobs.active.len == 0)
      let id = st.sessions[0].id
      st.joinTo(survey, hcFill)
      doAssert st.settle(st.jobs.active.len == 0) and st.sessions[0].keysRevision == 1
      let had = st.survey.layers.findTraces(id)
      doAssert had >= 0 and st.survey.layers.remove(st.survey.layers.layers[had].id)
      proc layerJobs(st: AppState): int =
        st.jobs.list.countIt(it.spec.title.startsWith("Read the positions"))
      fault(path, fkFail, {foHeaders})
      defer: release(path)
      st.joinTo(survey, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.joinReport.outcome == joJoined and st.sessions[0].keysRevision == 2,
        "a header read failed the join: " & $st.joinReport.words
      doAssert st.survey.layers.findTraces(id) < 0, "a failed read supplied positions"
      st.withGeometry
      doAssert st.notJudged("lost.sgy were not taken"), $st.filterHits[mfPositionOff]
      doAssert st.layerJobs == 2, "the join's end asked for no layer"
      release(path)
      st.joinTo(survey, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.sessions[0].keysRevision == 2 and st.layerJobs == 3
      let layer = st.survey.layers.findTraces(id)
      doAssert layer >= 0, "the next join's end did not ask again"
      let (x, _) = st.survey.layers.layers[layer].recorded[].xy(prReceiver, 0)
      doAssert near(x, lineReceiver(0).x + 40), "the positions are not the headers'"
      doAssert st.settle(st.checked) and st.recordQc.geometry.receiversOff == 24,
        "the new layer was not checked: " & $st.filterHits[mfPositionOff]
      doAssert st.survey.layers.layers[layer].stationOf(prReceiver, 0).known

  block layerQueuedBehindAJoin:
    # the first layer's job, moved behind a join in the queue, still waits when that join ends
    # without having changed a key: no second job is asked for
    withFixtures fx:
      let survey = fx.lineSurvey("line", 24)
      let first = fx.lineShot("first.sgy", shifted(24, 0, 0))
      let path = fx.lineShot("queued.sgy", shifted(24, 40, 0))
      var st = initAppState()
      defer: st.shutdown()
      installSteps()
      defer: setJobHook(nil)
      holdStep(LayerStep)
      defer: releaseStep(LayerStep)
      # two files opened in one step: the second's layer job waits behind the first's, held
      st.apply Command(kind: ckOpen, paths: @[first, path])
      doAssert st.settle(st.sessions.len == 2 and inStep(LayerStep).len == 1)
      let id = st.sessions.filterIt(it.name == "queued.sgy")[0].id
      proc layerJobs(st: AppState): seq[JobInfo] =
        st.jobs.list.filterIt(it.spec.title == "Read the positions in queued.sgy")
      doAssert st.layerJobs.len == 1 and st.layerJobs[0].state == jsQueued
      st.apply Command(kind: ckJoin, joinFile: id,
        joinFiles: @[JoinFile(path: survey.r, kind: jkSps)])
      doAssert st.jobs.reorder(st.layerJobs[0].id, int.high), "the layer's job was not moved"
      releaseStep(LayerStep)
      doAssert st.settle(st.joinUnderWay.job == NoJob and st.jobs.active.len == 0)
      doAssert st.layerJobs.len == 1, "a second job was asked for a layer being made"
      doAssert st.survey.findTraces(id) >= 0, "the moved job made no layer"

  block signatureFileJoined:
    # a signature file has no layer: a join that changes nothing asks for none, and the
    # position check says so and reads no header
    withFixtures fx:
      let survey = fx.lineSurvey("line", 24)
      var st = initAppState()
      defer: st.shutdown()
      st.shown datFile(fx.dir, "sweep.dat")
      doAssert st.sessions[0].isSignature and st.settle(st.jobs.active.len == 0)
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: survey.r, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob and
        st.jobs.active.len == 0)
      doAssert not st.jobs.list.anyIt(it.spec.title.startsWith("Read the positions")),
        "a job was asked for the layer of a signature file"
      doAssert st.survey.findTraces(st.sessions[0].id) < 0
      let reads = calls(foHeaders)
      st.withGeometry
      doAssert st.notJudged("a signature file has no recorded positions"),
        "a signature file's positions: " & $st.filterHits[mfPositionOff]
      doAssert calls(foHeaders) == reads, "the check read a signature file's headers"

  block layerCancelled:
    # the layer's job is cancelled: that is said, the check reads no header in its place, and
    # a join's job makes the layer from the keys as they were opened, reading no header
    withFixtures fx:
      let survey = fx.lineSurvey("line", 24)
      let path = fx.lineShot("cancelled.sgy", shifted(24, 40, 0))
      var st = initAppState()
      defer: st.shutdown()
      installSteps()
      defer: setJobHook(nil)
      holdStep(LayerStep)
      defer: releaseStep(LayerStep)
      st.shown path
      doAssert st.settle(inStep(LayerStep).len == 1), "no job makes the Recorded layer"
      st.apply Command(kind: ckHover, trace: st.sessions[0].base)
      doAssert "are being read" in st.hoverNote, st.hoverNote
      st.apply Command(kind: ckCancelJob, job: inStep(LayerStep)[0])
      releaseStep(LayerStep)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.survey.findTraces(st.sessions[0].id) < 0, "a cancelled job made a layer"
      const Why = "the positions in the trace headers of cancelled.sgy were not taken; a " &
        "survey join, or opening the file again, takes them"
      doAssert Why in st.hoverNote, st.hoverNote
      st.on({mfPositionOff, mfNoPosition})
      doAssert st.settle(st.checked)
      let miss = st.filterHits[mfNoPosition]
      doAssert miss.state == fsNotChecked and miss.note == Why, $miss
      doAssert st.notJudged(Why), "a cancelled layer: " & $st.filterHits[mfPositionOff]
      doAssert calls(foHeaders, path) == OpenReads, "the check read headers without a layer"
      st.joinTo(survey, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0 and st.checked)
      doAssert st.jobs.list.countIt(it.spec.title.startsWith("Read the positions")) == 1,
        "a second position job followed the join"
      let layer = st.survey.findTraces(st.sessions[0].id)
      doAssert layer >= 0, "the join did not have the layer made"
      let (x, _) = st.survey.layers[layer].recorded[].xy(prReceiver, 0)
      doAssert near(x, lineReceiver(0).x + 40), "the layer has the joined position: " & $x
      doAssert st.survey.layers[layer].stationOf(prReceiver, 0).known, "no station links"
      doAssert near(st.recordQc.geometry.positionDistance[0], 40)

  block noHeaderReadForTheLayer:
    # opened, joined, joined again and moved twice in a project: the positions stay the
    # headers', no header is read, and the layer is made again only for changed stations
    withFixtures fx:
      let sps = fx.lineSurvey("line", 24)
      let path = fx.lineShot("moves.sgy", shifted(24, 40, 0))
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Moves")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.shown path
      doAssert st.settle(st.jobs.active.len == 0)
      template layer: untyped = st.survey.layers[st.survey.findTraces(st.sessions[0].id)]
      let opened = layer.recorded
      doAssert not layer.stationOf(prReceiver, 0).known, "the fixture's headers name a station"
      st.withGeometry
      st.joinTo(sps, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0 and st.project.survey == srLoaded)
      let joined = layer.recorded
      doAssert joined != opened and layer.stationOf(prReceiver, 0).point == FirstRcvPoint,
        "the join's stations did not reach the layer"
      st.joinTo(sps, hcReplace)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert layer.recorded == joined, "a join that changed no station made the layer again"
      let (x, y) = lineReceiver(0)
      let layers = st.survey.layers.len
      for (n, dx) in [(1, 10.0), (2, 15.0)]:
        st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint,
          moveIndex: 0, moveX: x + dx, moveY: y)
        doAssert st.settle(st.jobs.active.len == 0 and st.checked and
          near(st.sessions[0].file.index.keys[0].rcvX, x + dx) and
          near(st.recordQc.geometry.positionDistance[0], 40 - dx)), "move " & $n & " not applied"
        doAssert st.survey.layers.len == layers, "move " & $n & " put an empty layer on the map"
        doAssert layer.recorded == joined, "move " & $n & " made the layer again"
      for dx in [10.0, 0.0]:
        doAssert st.undoKeptEdit()
        doAssert st.settle(st.jobs.active.len == 0 and st.checked and
          near(st.recordQc.geometry.positionDistance[0], 40 - dx)), "undo lost the header error"
        doAssert layer.recorded == joined, "undo replaced Recorded"
      for t in 0 ..< 24:
        let (rx, ry) = layer.recorded[].xy(prReceiver, t)
        doAssert near(rx, lineReceiver(t).x + 40) and near(ry, lineReceiver(t).y),
          "trace " & $t & "'s position is not its header's: " & $(rx, ry)
      doAssert calls(foHeaders, path) == OpenReads, "headers were read " &
        $(calls(foHeaders, path) - OpenReads) & " times"

  block correlatedAsItsRawFile:
    # receivers 40 m off: a copy (SEG-D, whose headers are written from the joined keys, or
    # SEG-Y, whose own keys name no station) and a view on demand say what the raw file says,
    # joined before or after they were made, and in a project
    type Way = enum
      joinedFirst = "joined first"
      joinedAfter = "joined after"
      inProject = "in a project"
    for (segd, limit) in [(true, MaxPrepareBytes), (false, MaxPrepareBytes), (true, 1'i64),
        (false, 1'i64)]:
      for way in Way:
        withFixtures fx:
          let what = (if segd: "SEG-D " else: "SEG-Y ") & (if limit > 1: "copy" else: "view") &
            " " & $way
          let sps = fx.lineSurvey("line", 24)
          let path = fx.lineShot((if segd: "off.sgd" else: "off.sgy"), shifted(24, 40, 0),
            segd = segd)
          var st = initAppState()
          defer: st.shutdown()
          st.rememberFilesIn(fx.dir / "home")
          if way == inProject:
            st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Copies")
            doAssert st.settle(st.inProject and st.projectOpening.len == 0)
          st.shown path
          st.withGeometry
          if way != joinedAfter:
            st.joinTo(sps, hcReplace)
            doAssert st.recordQc.geometry.receiversOff == 24, "the raw file: " &
              $st.filterHits[mfPositionOff]
          let reads = calls(foHeaders, path)
          st.correlated(limit)
          if way == joinedAfter: st.joinTo(sps, hcReplace)
          let s = st.sessions[1]
          doAssert s.openKind == (if limit > 1: okCorrelatedCopy else: okCorrelatedView) and
            st.shownFile(st.findPanel(MainPanel)) == 1, what & " is not on show"
          doAssert st.settle(st.jobs.active.len == 0 and st.checked)
          let (hit, g) = (st.filterHits[mfPositionOff], st.recordQc.geometry)
          doAssert g.positionsJudged == 24 and g.receiversOff == 24 and g.shift.stations > 0,
            what & ": judged " & $g.positionsJudged & ", " & $g.receiversOff & " off: " &
            $hit.note
          doAssert not g.projectSurvey and near(g.positionDistance[23], 40), what
          doAssert hit.traces == toSeq(s.base ..< s.base + 24), what & " marks " & $hit.traces
          doAssert calls(foHeaders, path) == reads, what & ": the check read headers"
          let a = st.table(TableView(fields: @[PositionErrorColumn], scope: tsRecord,
            rows: 0 ..< 24))
          doAssert a.values.len == 24 and a.values.allIt(near(it[0], 40)), what & " column"
          st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint,
            moveIndex: 0, moveX: lineReceiver(0).x + 40, moveY: lineReceiver(0).y)
          doAssert st.settle(st.jobs.active.len == 0 and st.checked and
            st.recordQc.geometry.receiversOff == 23), what & ": the move changed nothing"

  block copyWithoutItsRawFile:
    # the check of a copy holds the raw file and follows its keys; closed, or another file of
    # another number of traces under its name, the copy is not judged; reopened under that
    # name, the old copy is closed and the new copy is not judged, with "no survey is imported"
    withFixtures fx:
      const Why = "a view held in memory has no recorded positions"
      let sps = fx.lineSurvey("line", 24)
      let path = fx.lineShot("gone.sgy", shifted(24, 40, 0))
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "home")
      st.shown path
      st.withGeometry
      st.joinTo(sps, hcReplace)
      st.correlated(MaxPrepareBytes)
      let copy = st.sessions[1].id
      doAssert st.recordQc.key.file == copy and st.recordQc.geometry.receiversOff == 24
      let asked = st.jobs.list.filterIt(it.spec.title.startsWith("Check the record shown"))
      doAssert asked[^1].spec.reads == @[st.sessions[1].path, path],
        "the check does not hold the raw file: " & $asked[^1].spec.reads
      let was = st.recordQc.revision
      st.sessions[0].setKeysRevision(st.sessions[0].keysRevision + 1)
      st.on({mfPositionOff})
      doAssert st.recordQc.revision > was, "changed raw keys did not ask again"
      privateAccess(SurveyState)
      privateAccess(AppState)
      let layer = st.survey.layers.findTraces(st.sessions[0].id)
      let recorded = st.survey.layers.layers[layer].recorded
      doAssert st.recordQc.job != NoJob and st.survey.batchSurvey.pins.anyIt(
        it.job == st.recordQc.job and it.pin == RootRef(recorded)),
        "nothing keeps the positions the check reads"
      let stations = st.survey.joins[st.joinedOf(st.sessions[0].id)].geometry
      doAssert st.survey.qcHeld.anyIt(it.job == st.recordQc.job and it.relations == stations),
        "nothing keeps the raw file's stations"
      doAssert st.settle(st.checked)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      # The closer can still hold the mapping after the close job ends.
      doAssert st.settle(st.jobs.active.len == 0 and st.checked and st.sessions.len == 1 and
        not st.isClosing(path)), "the raw file did not close"
      doAssert st.notJudged(Why), "the raw file is closed: " & $st.filterHits[mfPositionOff]
      discard fx.lineShot("gone.sgy", shifted(12, 40, 0))
      st.apply Command(kind: ckOpen, paths: @[path])
      doAssert st.settle(st.sessions.len == 2 and st.jobs.active.len == 0)
      doAssert st.sessions.allIt(it.id != copy and it.len == 12),
        "the old copy is not closed: " & $st.sessions.mapIt((it.id, it.len))
      doAssert st.settle(st.checked)
      doAssert st.recordQc.key.file == st.sessions[1].id, "the copy is not on show"
      doAssert st.notJudged(NoSurveyWhy), "the copy is judged: " & $st.filterHits[mfPositionOff]

  block copyBesideAShorterRawFile:
    # the raw file is read again with half its traces while the reference archive is read: the
    # old copy stays on show meanwhile and is not judged by the new file's keys; then the new
    # copy is judged
    const ArchiveStep = "reading the reference archive"
    privateAccess(AppState)
    withFixtures fx:
      let sps = fx.lineSurvey("line", 24)
      let path = fx.lineShot("half.sgy", shifted(24, 40, 0))
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "home")
      st.shown path
      st.withGeometry
      st.correlated(MaxPrepareBytes)
      let copy = st.sessions[1].id
      installSteps()
      defer: setJobHook(nil)
      holdStep(ArchiveStep)
      defer: releaseStep(ArchiveStep)
      st.refsLoaded = false # as another project's archive is taken into use
      st.apply Command(kind: ckListReferences)
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      # Windows refuses to replace the raw file until the closer has unmapped it.
      doAssert st.settle(st.sessions.len == 1 and inStep(ArchiveStep).len == 1 and
        not st.isClosing(path)), "the raw file is not let go"
      discard fx.lineShot("half.sgy", shifted(12, 40, 0))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 2 and st.checked)
      let raw = if st.sessions[0].id == copy: 1 else: 0
      doAssert st.sessions[raw].len == 12 and st.sessions[1 - raw].id == copy
      st.apply Command(kind: ckJoin, joinFile: st.sessions[raw].id,
        joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
        JoinFile(path: sps.x, kind: jkSps)], joinOptions: JoinOptions(coordinates: hcReplace),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(st.joins.len == 1 and st.joinUnderWay.job == NoJob and st.checked)
      doAssert st.recordQc.key.file == copy, "the old copy is not on show"
      doAssert st.notJudged("a view held in memory has no recorded positions"),
        "the old copy is judged by the new file: " & $st.filterHits[mfPositionOff]
      releaseStep(ArchiveStep)
      doAssert st.settle(st.sessions.len == 2 and
        st.sessions.allIt(it.id != copy and it.len == 12)),
        "the old copy stayed: " & $st.sessions.mapIt((it.id, it.len))
      doAssert st.settle(st.sessions.len == 2 and
        st.sessions.allIt(it.id != copy and it.len == 12) and st.jobs.active.len == 0 and
        st.checked and st.recordQc.geometry.positionsJudged == 12 and
        st.recordQc.geometry.receiversOff == 12), "the new copy: " &
        $st.recordQc.geometry.positionsJudged & " positions judged, " &
        $st.recordQc.geometry.receiversOff & " receivers off: " & $st.filterHits[mfPositionOff]

  block layerHeldWhileItIsRead:
    # the job that renews the station links reads the positions of the layer in place
    privateAccess(SurveyState)
    withFixtures fx:
      let survey = fx.lineSurvey("line", 24)
      var st = initAppState()
      defer: st.shutdown()
      st.shown fx.lineShot("held.sgy", shifted(24, 40, 0))
      doAssert st.settle(st.jobs.active.len == 0)
      let recorded = st.survey.layers[st.survey.findTraces(st.sessions[0].id)].recorded
      installSteps()
      defer: setJobHook(nil)
      holdStep(LayerStep)
      defer: releaseStep(LayerStep)
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
          JoinFile(path: survey.x, kind: jkSps)], joinOptions: JoinOptions(),
        joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep(LayerStep).len == 1), "the join did not renew the layer"
      let job = inStep(LayerStep)[0]
      privateAccess(AppState)
      doAssert st.survey.batchSurvey.pins.anyIt(it.job == job and it.pin == RootRef(recorded)),
        "nothing keeps the positions the job reads"
      doAssert st.joinUnderWay.job == job, "the layer runs outside the join"
      st.jobs.askStop()
      releaseStep(LayerStep)
      doAssert st.settle(st.jobs.active.len == 0)
      let at = st.survey.layers.findTraces(st.sessions[0].id)
      doAssert at >= 0
      doAssert st.survey.layers.layers[at].stationOf(prReceiver, 0).known, "stop split the join"
      doAssert st.survey.batchSurvey.pins.len == 0, "the positions stay held"

  block noHeadersReadByTheCheck:
    withFixtures fx:
      var st = fx.onLine(asLaid(24))
      let path = st.sessions[0].path
      let before = OpenReads # (neither the layer nor the check reads one)
      for round in 0 ..< 3:
        for filters in [{mfPositionOff}, {mfDead, mfPositionOff}]:
          st.on(filters)
          doAssert st.settle(st.checked and st.recordQc.geometry.ready)
      doAssert calls(foHeaders, path) == before, "the check read headers: " &
        $(calls(foHeaders, path) - before)
      doAssert st.filterHits[mfPositionOff].state == fsDone
      # The held file keeps its layout across a reload of the maps.
      let gen = st.vendorGen
      st.apply Command(kind: ckReloadVendors)
      doAssert st.settle(st.vendorGen > gen and st.jobs.active.len == 0)
      st.on({mfPositionOff})
      doAssert st.settle(st.checked and st.recordQc.geometry.ready)
      doAssert calls(foHeaders, path) == before, "the vendor reload reread held headers"
      doAssert st.filterHits[mfPositionOff].state == fsDone
      st.shutdown()

  block samplesUnread:
    # the samples cannot be read: the job fails, the geometry filters stand
    withFixtures fx:
      var off = shifted(24, 0, 0)
      off[3] = (0.0, 20.0)
      var st = fx.onLine(off)
      let base = st.sessions[0].base
      let path = st.sessions[0].path
      fault(path, fkFail, {foMapped})
      st.on({mfClipped, mfPositionOff})
      doAssert st.settle(st.recordQc.job == NoJob and
        st.recordQc.hits[mfClipped].state == fsNotChecked), $st.recordQc.hits[mfClipped]
      doAssert st.filterHits[mfPositionOff].state == fsDone and
        st.filterHits[mfPositionOff].traces == @[base + 3], $st.filterHits[mfPositionOff]
      # the read hangs: the geometry filters are there while it does
      fault(path, fkHang, {foMapped})
      st.on({mfClipped, mfWeak, mfPositionOff})
      doAssert st.settle(st.recordQc.job != NoJob and
        st.recordQc.hits[mfPositionOff].state == fsDone), $st.recordQc.hits[mfPositionOff]
      doAssert st.recordQc.hits[mfClipped].state == fsComputing
      release(path)
      doAssert st.settle(st.recordQc.job == NoJob)
      st.shutdown()

  echo "tgeometryqc: ok"

when isMainModule:
  main()
