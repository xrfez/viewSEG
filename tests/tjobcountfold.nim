## Job fold uses the same survey midpoint for a shot gather and a sliced receiver gather.
## Seen to fail with the survey layer's receivers joined without their point codes (`geometryOf`
## by station alone: both sensors of a G1/H1 station in one bin), with station-key lookups,
## with an unplaced copy claiming the identity, with the copy added first deciding between two
## in-grid records (instead of the record listed first), and with either the effective trace-kill check
## or the workspace limit removed, and with the spill in an unnamed SQLite temporary (no file
## in the scratch folder; also with ":memory:").
## The spill file's size is read through a handle (`getFileInfo`): Windows' directory entry
## (`getFileSize`) keeps a file's old size while another handle writes it.

import std/[assertions, importutils, os, tables, times]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[filekinds, foldjobs, jobs, relationcheck, survey]
import viewSEG/core/records/jobcountfold
import viewSEG/core/store/db
import utils/fixtures

proc surveyGeometry(coded = false): SurveyGeometry =
  ## The survey as the map's layer holds it, joined as a count joins it. `coded`: station 2/1
  ## is given twice, a geophone (G1) record at X=30 and a hydrophone (H1) one at X=70.
  var builder = initSurveyFileBuilder("fold.sps", fkSps, 0, Time())
  builder.addPoint(prSource, 1, 1, 1, 10, 10, NaN)
  let code = if coded: "G1" else: ""
  for (point, x) in [(1.0, 30.0), (2.0, 50.0), (3.0, 70.0), (5.0, 1000.0), (6.0, 90.0)]:
    builder.addPoint(prReceiver, 2, point, 1, x, 30, NaN, code)
    if coded and point == 1: builder.addPoint(prReceiver, 2, 1, 1, 70, 30, NaN, "H1")
  var sps = SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 7,
    recordIncrement: 1, srcLine: 1, srcPoint: 1, srcIndex: 1, fromChannel: 1,
    toChannel: 5, channelIncrement: 1, rcvLine: 2, fromReceiver: 1, toReceiver: 5,
    rcvIndex: 1)])
  builder.addRelations(sps)
  var survey = Survey()
  discard survey.add(builder.finish())
  let (relations, stations) = survey.surveyStations()
  result = geometryOf(addr relations[], stations)

proc header(receiver: float64; shift = 0.0): TraceKeys =
  TraceKeys(record: 7, channel: receiver, srcLine: 1, srcPoint: 1, srcIndex: 1,
    rcvLine: 2, rcvPoint: receiver, rcvIndex: 1, status: tsLive,
    cmpX: 60 + shift, cmpY: 40, srcX: 70 + shift, srcY: 50, rcvX: 90 + shift, rcvY: 30)

proc surveyPositions(k: TraceKeys; survey: SurveyGeometry): TraceKeys =
  result = k
  (result.srcX, result.srcY, result.rcvX, result.rcvY) = (NaN, NaN, NaN, NaN)
  discard result.applySurvey(survey)

func observation(joined: TraceKeys; called = true): JobFoldObservation =
  JobFoldObservation(shot: 101, receiver: stationKey(joined.rcvLine, joined.rcvPoint,
      joined.rcvIndex),
    sourcePosition: Coordinates(x: joined.srcX, y: joined.srcY),
    receiverPosition: Coordinates(x: joined.rcvX, y: joined.rcvY), component: 1,
    status: joined.status, called: called, valid: true)

proc main*() =
  let survey = surveyGeometry()
  let grid = gridBinning(20, 20, 90, crosslineSpacing = 10, inlineSpacing = 10,
    inlines = 8, crosslines = 12, clockwise = false)
  let expected = {0: 1'i64}.toTable
  let fixtures = newFixtures()
  defer: fixtures.remove()
  let scratch = fixtures.dir / "cache"
  createDir(scratch)
  proc spillFiles(): seq[string] =
    for path in walkFiles(scratch / "jobfold.*"): result.add path
  block codedReceiver:
    let coded = surveyGeometry(coded = true)
    var geophone = header(1)
    geophone.sensorType = 2
    var hydrophone = geophone
    hydrophone.sensorType = 1
    let joinedGeophone = surveyPositions(geophone, coded)
    let joinedHydrophone = surveyPositions(hydrophone, coded)
    doAssert joinedGeophone.rcvX == 30 and joinedHydrophone.rcvX == 70,
      "the layer's geometry must keep each sensor's coded record, as the SPS join does"
    var reduced = initJobFoldReducer(grid, scratch)
    reduced.add(observation(joinedGeophone))
    var pressure = observation(joinedHydrophone)
    pressure.component = 2
    reduced.add(pressure)
    doAssert reduced.foldCounts.bins == {0: 1'i64, grid.binAt(40, 20): 1'i64}.toTable,
      "each sensor must count at the receiver row selected by the join"

  block indexlessRecording:
    withFixtures fx:
      let path = fx.dir / "indexless.sgd"
      var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 4))
      var k = header(1)
      (k.srcIndex, k.rcvIndex) = (0'i16, 0'i16)
      k.intervalUs = 2000
      w.writeTrace(k, [0'f32, 0, 0, 0])
      doAssert w.close().len == 0
      var f = openSeismic(path, keys = true)
      defer: f.close()
      let raw = f.traceKeys(0)
      doAssert raw.srcIndex == 0 and raw.rcvIndex == 0, "recording must omit both indices"
      let joined = surveyPositions(raw, survey)
      doAssert joined.srcX == 10 and joined.rcvX == 30, "join must resolve both indexless stations"
      let calls = survey.jobShotCalls(rowsOf([raw], [0]), JobContext())
      doAssert calls.why == "" and calls.receivers.lists(joined.rcvLine, joined.rcvPoint),
        "indexless observation must be called"
      var reduced = initJobFoldReducer(grid, scratch)
      reduced.add(observation(joined))
      doAssert reduced.foldCounts.bins == expected, "an indexless recording must use its joined bin"

  block unplacedDuplicate:
    let placed = observation(surveyPositions(header(1), survey))
    var unplaced = placed
    unplaced.receiverPosition.x = NaN
    for copies in [[unplaced, placed], [placed, unplaced]]:
      var reduced = initJobFoldReducer(grid, scratch)
      for trace in copies: reduced.add(trace)
      doAssert reduced.foldCounts.bins == expected and reduced.foldCounts.noCoordinates == 0,
        "a placeable duplicate must count once in either order"

    var outside = placed
    outside.receiverPosition.x = 1000
    var reduced = initJobFoldReducer(grid, scratch)
    reduced.add(unplaced)
    reduced.add(unplaced)
    doAssert reduced.foldCounts.noCoordinates == 1, "unplaced duplicates get one diagnostic"
    reduced.add(outside)
    reduced.add(unplaced)
    doAssert reduced.foldCounts.outside == 1 and reduced.foldCounts.noCoordinates == 0,
      "an outside midpoint supersedes a missing-coordinate diagnostic"
    reduced.add(placed)
    doAssert reduced.foldCounts.bins == expected and reduced.foldCounts.outside == 0,
      "an in-grid copy supersedes an outside-grid diagnostic"
    var otherBin = placed
    otherBin.receiverPosition.x = 70
    reduced.add(otherBin)
    doAssert reduced.foldCounts.bins == expected, "of equal records the first copy supplies the bin"

  block firstListedRecord:
    # Receiver indices 1 (X=30) and 2 (X=70) of one line and point: one identity, two bins.
    var first = observation(surveyPositions(header(1), survey))
    var second = first
    second.receiver.index = 2
    second.receiverPosition.x = 70
    let secondBin = grid.binAt(40, 20)
    for (rows, bin) in [((0, 1), 0), ((1, 0), secondBin)]:
      (first.receiverRow, second.receiverRow) = rows
      for copies in [[first, second], [second, first]]:
        var reduced = initJobFoldReducer(grid, scratch)
        for trace in copies: reduced.add(trace)
        doAssert reduced.foldCounts.bins == {bin: 1'i64}.toTable,
          "the receiver record listed first supplies the bin, whatever the order"

  block eligibility:
    let trace = observation(surveyPositions(header(1), survey))
    var reduced = initJobFoldReducer(grid, scratch)
    var absent = trace
    absent.called = false
    reduced.add(absent)
    doAssert reduced.foldCounts.bins.len == 0, "an uncalled trace adds no fold"
    absent = trace
    absent.valid = false
    reduced.add(absent)
    doAssert reduced.foldCounts.bins.len == 0, "a void shot adds no fold"
    absent = trace
    absent.killed = true
    reduced.add(absent)
    doAssert reduced.foldCounts.bins.len == 0, "an effective kill adds no fold"
    absent = trace
    absent.status = tsAuxiliary
    reduced.add(absent)
    doAssert reduced.foldCounts.bins.len == 0, "an auxiliary trace adds no fold"
    absent.status = tsDead
    reduced.add(absent)
    doAssert reduced.foldCounts.bins == expected, "a header-dead seismic trace can add fold"

  block gatherOrientations:
    var shot = initJobFoldReducer(grid, scratch)
    let headers = [header(1), header(1, 10), header(6), header(2), header(4), header(5)]
    for k in headers:
      doAssert grid.binOf(k) > 0
      doAssert grid.binAt((k.srcX + k.rcvX) * 0.5, (k.srcY + k.rcvY) * 0.5) > 0
    let calls = survey.jobShotCalls(rowsOf(headers, [0, 0, 0, 0, 0, 0]), JobContext())
    doAssert calls.why == "" and not calls.receivers.lists(2, 6), "shot template fixture"
    for k in headers:
      var trace = observation(surveyPositions(k, survey), calls.receivers.lists(k.rcvLine, k.rcvPoint))
      trace.killed = k.rcvPoint == 2
      shot.add(trace)
    doAssert shot.foldCounts.bins.getOrDefault(0) > 0, "shot must use the survey midpoint"
    doAssert shot.foldCounts.noCoordinates == 1, "header coordinates cannot place a station"
    doAssert shot.foldCounts.outside == 1, "survey midpoint outside the grid needs a diagnostic"
    doAssert shot.foldCounts.bins == expected, "shot must count one called component once"

    var receiver = initJobFoldReducer(grid, scratch)
    var o = SurveyGeometry()
    o.addSps(SpsFile(relations: survey.receiverRelations()))
    for k in [header(1, 20), header(1, 30)]:
      let calls = o.jobReceiverSources(stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex))
      receiver.add(observation(surveyPositions(k, survey), calls.lists(k.srcLine, k.srcPoint)))
    doAssert receiver.foldCounts.bins == expected, "split receiver must match the shot bin"

  block missingSource:
    var reduced = initJobFoldReducer(grid, scratch)
    var trace = observation(surveyPositions(header(1), survey))
    trace.sourcePosition.x = NaN
    reduced.add(trace)
    doAssert reduced.foldCounts.noCoordinates == 1 and reduced.foldCounts.bins.len == 0,
      "a receiver position alone cannot place the midpoint"

  block traceIdentity:
    var reduced = initJobFoldReducer(grid, scratch)
    var trace = observation(surveyPositions(header(1), survey))
    reduced.add(trace)
    trace.component = 2
    reduced.add(trace)
    trace.shot = 102
    reduced.add(trace)
    trace.receiver.index = 2
    reduced.add(trace)
    doAssert reduced.foldCounts.bins == {0: 3'i64}.toTable,
      "different components and reshoots count once each across receiver indices"

  block spill:
    privateAccess(JobFoldReducer)
    const Limit = 16_384
    var reduced = initJobFoldReducer(grid, scratch)
    var placed = observation(surveyPositions(header(1), survey))
    var unplaced = placed
    unplaced.receiverPosition.x = NaN
    unplaced.shot = 0
    reduced.add(unplaced)
    for shot in 1 ..< Limit:
      placed.shot = shot
      reduced.add(placed)
    doAssert reduced.seen.len == Limit and not reduced.spill.isOpen,
      "the in-memory deduplication workspace must hold up to its limit"
    var outside = unplaced
    outside.receiverPosition = Coordinates(x: 1000, y: 30)
    reduced.add(outside)
    doAssert not reduced.spill.isOpen and reduced.foldCounts.outside == 1,
      "upgrading an identity at the limit needs no new storage"
    placed.shot = Limit
    reduced.add(placed)
    doAssert reduced.spill.isOpen and reduced.seen.len == 0,
      "a new identity beyond the limit must spill and release the in-memory workspace"
    # Exercise SQLite's file-backed pager with a small cache: fresh identities must reach a
    # file in the scratch folder, not memory or a folder SQLite picks itself.
    reduced.spill.exec "PRAGMA cache_size = 4"
    var fresh = placed
    for shot in Limit + 1 .. Limit + 2_000:
      fresh.shot = shot
      reduced.add(fresh)
    let files = spillFiles()
    doAssert files.len == 1 and getFileInfo(files[0]).size > 64 * 1024,
      "the spill must write its pages to a file in the scratch folder: " & $files
    reduced.add(placed)
    placed.shot = 1
    reduced.add(placed)
    placed.shot = 0
    reduced.add(placed)
    reduced.add(unplaced)
    doAssert reduced.foldCounts.bins == {0: int64(Limit + 2_001)}.toTable and
        reduced.foldCounts.outside == 0,
      "spill must retain earlier identities and allow a position to be repaired"
  doAssert spillFiles().len == 0, "the spill file must go with the reducer"

  block spillFolderMissing:
    var reduced = initJobFoldReducer(grid, scratch / "missing")
    var trace = observation(surveyPositions(header(1), survey))
    for shot in 0 .. 16_384:
      trace.shot = shot
      if shot < 16_384: reduced.add(trace)
      else: doAssertRaises(StoreError): reduced.add(trace)

when isMainModule:
  main()
