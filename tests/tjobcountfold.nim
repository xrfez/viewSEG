## Job fold uses the same survey midpoint for a shot gather and a sliced receiver gather.
## Seen to fail with the reducer leaving the bin totals empty.

import std/[assertions, tables, times]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[filekinds, foldjobs, jobs, relationcheck, survey]
import viewSEG/core/records/jobcountfold

proc surveyGeometry(): SurveyGeometry =
  var builder = initSurveyFileBuilder("fold.sps", fkSps, 0, Time())
  builder.addPoint(prSource, 1, 1, 1, 10, 10, NaN)
  for (point, x) in [(1.0, 30.0), (2.0, 50.0), (3.0, 70.0), (5.0, 1000.0), (6.0, 90.0)]:
    builder.addPoint(prReceiver, 2, point, 1, x, 30, NaN)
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

func observation(k: TraceKeys; called = true): JobFoldObservation =
  JobFoldObservation(shot: 101, source: stationKey(k.srcLine, k.srcPoint, k.srcIndex),
    receiver: stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex), component: 1,
    status: k.status, called: called, valid: true)

proc main*() =
  let survey = surveyGeometry()
  let grid = gridBinning(20, 20, 90, crosslineSpacing = 10, inlineSpacing = 10,
    inlines = 8, crosslines = 12, clockwise = false)
  let expected = {0: 1'i64}.toTable
  block eligibility:
    let trace = observation(header(1))
    var reduced = initJobFoldReducer(grid)
    var absent = trace
    absent.called = false
    reduced.add(survey.table, absent)
    doAssert reduced.foldCounts.bins.len == 0, "an uncalled trace adds no fold"
    absent = trace
    absent.valid = false
    reduced.add(survey.table, absent)
    doAssert reduced.foldCounts.bins.len == 0, "a void shot adds no fold"
    absent = trace
    absent.killed = true
    reduced.add(survey.table, absent)
    doAssert reduced.foldCounts.bins.len == 0, "an effective kill adds no fold"
    absent = trace
    absent.status = tsAuxiliary
    reduced.add(survey.table, absent)
    doAssert reduced.foldCounts.bins.len == 0, "an auxiliary trace adds no fold"
    absent.status = tsDead
    reduced.add(survey.table, absent)
    doAssert reduced.foldCounts.bins == expected, "a header-dead seismic trace can add fold"

  block gatherOrientations:
    var shot = initJobFoldReducer(grid)
    let headers = [header(1), header(1, 10), header(6), header(2), header(4), header(5)]
    for k in headers:
      doAssert grid.binOf(k) > 0
      doAssert grid.binAt((k.srcX + k.rcvX) * 0.5, (k.srcY + k.rcvY) * 0.5) > 0
    let calls = survey.jobShotCalls(rowsOf(headers, [0, 0, 0, 0, 0, 0]), JobContext())
    doAssert calls.why == "" and not calls.receivers.lists(2, 6), "shot template fixture"
    for k in headers:
      var trace = observation(k, calls.receivers.lists(k.rcvLine, k.rcvPoint))
      trace.killed = k.rcvPoint == 2
      shot.add(survey.table, trace)
    doAssert shot.foldCounts.bins.getOrDefault(0) > 0, "shot must use the survey midpoint"
    doAssert shot.foldCounts.noCoordinates == 1, "header coordinates cannot place a station"
    doAssert shot.foldCounts.outside == 1, "survey midpoint outside the grid needs a diagnostic"
    doAssert shot.foldCounts.bins == expected, "shot must count one called component once"

    var receiver = initJobFoldReducer(grid)
    var o = SurveyGeometry()
    o.addSps(SpsFile(relations: survey.receiverRelations()))
    for k in [header(1, 20), header(1, 30)]:
      let calls = o.jobReceiverSources(stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex))
      receiver.add(survey.table, observation(k, calls.lists(k.srcLine, k.srcPoint)))
    doAssert receiver.foldCounts.bins == expected, "split receiver must match the shot bin"

  block missingSource:
    var reduced = initJobFoldReducer(grid)
    var trace = observation(header(1))
    trace.source.point = 99
    reduced.add(survey.table, trace)
    doAssert reduced.foldCounts.noCoordinates == 1 and reduced.foldCounts.bins.len == 0,
      "a receiver position alone cannot place the midpoint"

  block traceIdentity:
    var reduced = initJobFoldReducer(grid)
    var trace = observation(header(1))
    reduced.add(survey.table, trace)
    trace.component = 2
    reduced.add(survey.table, trace)
    trace.shot = 102
    reduced.add(survey.table, trace)
    var stations = survey.table
    stations.addReceiver(2, 1, 2, 30, 30)
    trace.receiver.index = 2
    reduced.add(stations, trace)
    doAssert reduced.foldCounts.bins == {0: 3'i64}.toTable,
      "different components and reshoots count once each across receiver indices"

when isMainModule:
  main()
