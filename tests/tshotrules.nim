## A trace rule and a station move "from this record on" start at the time zero of the record
## they are made in, and hold for the same shot wherever it is shown: in its own file, in a
## receiver gather and in a CMP gather that line up traces of different start delays. The
## files are SEG-D Rev 3 with a Timestamp on each trace, which gives the time of the first
## sample: a row that is given the gather's start has another `time` than its record, and the
## same `shotTime`.
##
## Two shots 10 s apart, with delays of 2 and 6 ms and of 6 and 2 ms, and with one trace that
## starts 6 ms before its shot: by its first sample's time it is before a rule that starts at
## the shot. A kill rule and a move are made at the second shot, once from its record and once
## from its gather row, as the plot's menu sends them (`ruleFrom`, `moveFrom`: the keys'
## `shotTime`), and taken away from the other of the two. An agent starts a rule at the
## `shotTime` its tables give.
##
## Seen to fail, each with one place going by the keys' `time` again:
## - `shotTime` itself: "receiver gather [2.0, 6.0], made in the record: the rule in the
##   gather's row of shot 2", and for a rule and a move alike made in the row of [6.0, 2.0]
##   "the rule in the record of shot 2".
## - `holdsFor`, `ruleEntries` and `applyMoves`, with a trace that starts before its shot:
##   "receiver gather [2.0, -6.0], made in the record: the rule in the record of shot 2", "the
##   rule in an output of shot 2" and "the move in the record of shot 2".
## - `effectiveEdits`: "the filter is a later record's". `editsOn`: "the edits listed for the
##   gather's row of shot 2". The agent's table: "the agent's rule for shot 2".
## With `shotTime` rounding every clock to the microsecond, "toHeaderSubsec: the shot time is
## not the keys' time".

## Without the session starts, the rule and move made at segment 4 held for segment 1.

import std/[assertions, importutils, json, math, options, os, sequtils, strutils]
import parseSEG
from processSEG/stack/binning import gridBinning
import viewSEG/core/[cmpgather, edits, jobs, processing, recordtime, session, state,
  stationmoves, tracerules]
from viewSEG/core/flows/files import showReplacing
from viewSEG/core/reads/files import killedInTraces
from viewSEG/core/reads/traceedits import editsOn
from viewSEG/core/vendormaps import publishVendors
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
from viewSEG/remote/agenttables import geometryPart, Page, TableAsk
from viewSEG/core/shotlog import toPosixSeconds
import utils/[fixtures, shotclocks, waiting]

const
  Station = StationKey(line: 10, point: 2, index: 1)
  Comp = 1
  Header = (x: 110.0, y: 100.0) ## the station's position in the files
  Moved = (x: 114.0, y: 103.0)
  Gap = 10_000_000'i64          ## between the two shots, in microseconds

proc writeShots(dir: string; delays: array[2, float64]): array[2, string] =
  ## One trace of `Station` in a file for each shot, the first at midnight.
  createDir(dir)
  for i, delay in delays:
    result[i] = dir / ("shot" & $(i + 1) & ".sgd")
    var w = openSeismicWriter(result[i], SegdOutputOptions(sampleIntervalUs: 2000,
      numSamples: 16))
    var k = initTraceKeys()
    (k.record, k.channel, k.status, k.component) = (float64(i + 1), 2.0, tsLive, uint8(Comp))
    k.sensorType = 1
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 1.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (Station.line, Station.point, Station.index)
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (100.0, 100.0, Header.x, Header.y)
    (k.t0Ms, k.intervalUs) = (delay, 2000.0)
    w.writeStamped(k, MidnightUs + int64(i) * Gap, newSeq[float32](16))
    doAssert w.close().len == 0

proc keysOf(path: string): TraceKeys =
  var f = openSeismic(path, keys = true)
  defer: f.close()
  f.traceKeys(0)

proc rule(keys: TraceKeys; forget = false): Command =
  ## What the plot's menu sends for the trace with `keys`.
  Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
    ruleIndex: int(keys.rcvIndex), ruleComponent: int(keys.component), ruleKind: rkKilled,
    ruleOn: true, ruleFrom: keys.shotTime, ruleForget: forget)

proc move(keys: TraceKeys; forget = false): Command =
  ## What the menu's dialog sends with "From this trace's time on".
  Command(kind: ckStationMove, moveLine: keys.rcvLine, movePoint: keys.rcvPoint,
    moveIndex: int(keys.rcvIndex), moveX: Moved.x, moveY: Moved.y, moveFrom: keys.shotTime,
    moveHasFrom: true, moveForget: forget)

func rowOf(s: Session; path: string): int =
  ## The gather's row of the trace that came from `path`.
  result = -1
  for t in 0 ..< s.len:
    if s.gatherSource(t).extractFilename == path.extractFilename: result = t

proc checkHeld(st: AppState; at: int; paths: array[2, string]; held: bool; label: string) =
  ## The rule and the move hold for the second shot only (`held`), or for none, in each file
  ## and in the gather `sessions[at]`.
  let s = st.sessions[at]
  for i, path in paths:
    let want = held and i == 1
    let shot = "shot " & $(i + 1)
    var f = openSeismic(path, keys = true)
    defer: f.close()
    doAssert st.traceRules.ruleHolds(f, 0, rkKilled) == want,
      label & ": the rule in the record of " & shot
    doAssert (foldedEdits(st.traceRules, f, FileEdits()).ruleKilled.len == 1) == want,
      label & ": the rule in an output of " & shot
    var keys = f.traceKeys(0)
    doAssert st.stationMoves.applyMoves(keys) == want and
      (keys.rcvX == Moved.x) == want, label & ": the move in the record of " & shot
    let row = s.rowOf(path)
    doAssert (row in st.killedInTraces(at, 0 ..< s.len)) == want,
      label & ": the rule in the gather's row of " & shot
    doAssert (s.file.index.keys[row].rcvX == Moved.x) == want,
      label & ": the move in the gather's row of " & shot
    let lines = st.editsOn(s.base + row)
    let since = "From " & utcWords(toPosixSeconds(MidnightUs + Gap)) & " on"
    doAssert lines.anyIt(it.what == "Killed" and it.since == since) == want and
      lines.anyIt(it.what.startsWith("Receiver moved") and it.since == since) == want,
      label & ": the edits listed for the gather's row of " & shot & " are " & $lines

proc checkGather(st: var AppState; at: int; paths: array[2, string]; delays: array[2, float64];
    label: string) =
  ## Makes the rule and the move at the second shot in its record and in the gather, and takes
  ## each away from the other.
  let record = keysOf(paths[1])
  let row = st.sessions[at].file.index.keys[st.sessions[at].rowOf(paths[1])]
  doAssert record.timeOrigin == toFirstSample and row.t0Ms == delays[0], label & ": the files"
  doAssert (record.time != row.time) == (delays[0] != delays[1]), label & ": the row's clock"
  for made in ["record", "gather"]:
    let (here, there) = if made == "record": (record, row) else: (row, record)
    let what = label & ", made in the " & made
    st.apply rule(here)
    st.apply move(here)
    doAssert st.settle(st.jobs.active.len == 0) and st.traceRules.len == 1 and
      st.stationMoves.len == 1, what & ": not kept"
    st.checkHeld(at, paths, true, what)
    st.apply rule(there, forget = true)
    st.apply move(there, forget = true)
    doAssert st.settle(st.jobs.active.len == 0) and st.traceRules.len == 0 and
      st.stationMoves.len == 0, what & ": not found from the other view"
    st.checkHeld(at, paths, false, what & ", taken away")
  # an agent reads the time in the table of the gather it is shown
  let table = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 10)))
  doAssert table["available"].getBool, label & ": " & $table
  let col = table["columns"].elems.find(%"shotTime")
  var asked = rule(row)
  asked.ruleFrom = table["rows"][st.sessions[at].rowOf(paths[1])][col].getFloat
  asked.origin = coAgent
  st.agentLevel = alKeep
  st.apply asked
  doAssert st.settle(st.jobs.active.len == 0) and st.traceRules.len == 1, label & ": the agent's"
  for i, path in paths:
    var f = openSeismic(path, keys = true)
    defer: f.close()
    doAssert st.traceRules.ruleHolds(f, 0, rkKilled) == (i == 1),
      label & ": the agent's rule for shot " & $(i + 1)

type Run = object
  answer: CmpGatherResult

proc receive(target: pointer; job: JobId; answer: sink CmpGatherResult) {.nimcall, gcsafe.} =
  cast[ptr Run](target).answer = answer

proc receiverGather(dir: string; delays: array[2, float64]) =
  let paths = writeShots(dir / "files", delays)
  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(dir / "config")
  st.apply Command(kind: ckBrowse, paths: @[dir / "files"])
  doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 2)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: paths[0])
  doAssert st.settle(st.sessions.len == 1)
  st.apply Command(kind: ckReceiverGather, gatherLine: Station.line, gatherPoint: Station.point,
    gatherComponent: -1)
  doAssert st.settle(st.jobs.active.len == 0 and st.sessions.anyIt(it.gathered)), "no gather"
  let at = st.sessions.mapIt(it.gathered).find(true)
  doAssert st.settle(st.panel(MainPanel).laidOut)
  st.checkGather(at, paths, delays, "receiver gather " & $delays)

proc cmpGather(dir: string; delays: array[2, float64]) =
  let paths = writeShots(dir / "files", delays)
  var survey = initSurveyGeometry()
  survey.addSource(1, 1, 1, 100, 100)
  survey.addReceiver(Station.line, Station.point, Station.index, Header.x, Header.y)
  for record in 1 .. 2:
    survey.addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: record,
      recordIncrement: 1, srcLine: 1, srcPoint: 1, srcIndex: 1, fromChannel: 2, toChannel: 2,
      channelIncrement: 1, rcvLine: Station.line, fromReceiver: Station.point,
      toReceiver: Station.point, rcvIndex: Station.index)]))
  let ask = CmpGatherAsk(files: paths.mapIt(CmpGatherFile(path: it, size: getFileSize(it))),
    survey: addr survey, grid: gridBinning(105, 100, 90, 20, 20, 2, 2))
  let jobs = initJobs()
  defer: jobs.stop()
  var run = Run()
  let id = jobs.submit(cmpGatherSpec(ask), cmpGatherWork(ask, addr run, receive))
  doAssert waitUntil(jobs.active.len == 0) and jobs.info(id).get.state == jsDone,
    jobs.info(id).get.error
  let s = run.answer.session
  doAssert not s.isNil and s.len == 2, run.answer.said
  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(dir / "config")
  # The finished job's session, put before the readers a window has.
  privateAccess(AppState)
  s.register(SessionId(1), 0)
  st.sessions.add s
  st.showReplacing(st.findPanel(MainPanel), s.id, 0)
  doAssert st.settle(st.panel(MainPanel).laidOut)
  st.checkGather(0, paths, delays, "CMP gather " & $delays)

proc main*() =
  withFixtures fx:
    block fromSegment:
      let path = fx.dir / "continuous.sgd"
      writeClockRecording(path, toSeq(0..<6).mapIt(clockStart(it)))
      var st = initAppState()
      defer: st.shutdown()
      publishVendors(clockRegistry(fx.dir / "maps"))
      defer: publishVendors(VendorRegistry())
      st.agentLevel = alKeep
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, origin: coAgent)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let s = st.sessions[0]
      let fourth = s.file.traceKeys(3)
      st.apply rule(fourth)
      st.apply move(fourth)
      doAssert st.settle(st.jobs.active.len == 0) and st.traceRules.len == 1 and
        st.stationMoves.len == 1
      for i in 0..<s.len:
        doAssert st.traceRules.ruleHolds(s.file, i, rkKilled) == (i >= 3),
          "the rule's start at segment " & $(i + 1)
        var k = s.file.traceKeys(i)
        doAssert st.stationMoves.applyMoves(k) == (i >= 3), "the move's start at segment " &
          $(i + 1)
      let rows = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 10)))
      let col = rows["columns"].elems.find(%"shotTime")
      doAssert rows["rows"][5][col].getFloat == toPosixSeconds(gpsUsToUtcUs(clockStart(5))),
        "the agent's table read the record clock"

    for i, delays in [[2.0, 6.0], [6.0, 2.0], [2.0, -6.0], [-6.0, 2.0]]:
      receiverGather(fx.dir / ("receiver" & $i), delays)
      cmpGather(fx.dir / ("cmp" & $i), delays)

    block theFilterOfTheRecord:
      # Two filters 3 ms apart, the first from the shot on; the first sample is 6 ms after it.
      let paths = writeShots(fx.dir / "filters", [6.0, 6.0])
      var f = openSeismic(paths[1], keys = true)
      defer: f.close()
      let start = f.traceKeys(0).shotTime
      var rules: TraceRules
      for (at, cut) in [(start, 20.0), (start + 0.003, 40.0)]:
        doAssert rules.put(TraceRule(station: Station, component: Comp, kind: rkFilter, on: true,
          fromTime: at, filter: OwnFilter(spec: Processing(band: pbHighCut, f3: cut,
          f4: cut + 10), place: fpAfter)))
      let own = rules.effectiveEdits(f, FileEdits(), 0 .. 0).own
      doAssert own.len == 1 and own[0].filter.spec.f3 == 20,
        "the filter is a later record's: " & $own

    block timesWithoutAStampAreTheirOwn:
      # A header clock, one with a fraction no float holds exactly and one of no known origin
      # (SEG-2) start a rule at the very number the keys hold, as rules kept before have it.
      for (origin, time) in [(toHeaderSeconds, 1_772_323_200.0),
          (toHeaderSubsec, 1_772_323_200.1234567), (toRecordTimeZero, 1_772_323_200.1234567),
          (toNone, 1_772_323_200.1234567)]:
        var k = initTraceKeys()
        (k.rcvLine, k.rcvPoint, k.rcvIndex) = (Station.line, Station.point, Station.index)
        (k.component, k.t0Ms, k.time) = (uint8(Comp), 6.0, time)
        if origin != toNone: k.noteRecordedTime(origin, int64(round(time * 1e6)))
        doAssert k.shotTime == time, $origin & ": the shot time is not the keys' time"
        var rules: TraceRules
        doAssert rules.put(TraceRule(station: Station, component: Comp, kind: rkKilled, on: true,
          fromTime: time)) and rules.holdsFor(k, rkKilled), $origin & ": a rule kept before"
      doAssert initTraceKeys().shotTime.isNaN, "no time became one"

when isMainModule:
  main()
