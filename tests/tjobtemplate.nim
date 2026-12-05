## Job calls use placed stations. An O plan unites the ranges of one receiver across
## different indices and gather numbers.
## Using the recording's receiver index loses calls. Including runs from another receiver
## sharing the gather number adds calls. Keeping a non-finite point adds an invalid source.
## Accepting a failed or channel-only match supplies calls for an unidentified shot.
## Grouping X by record number alone mixes calls between distinct source stations.
## Combining indices when the header omits one hides the separate source templates.

import std/sets
import parseSEG
import processSEG/qc/record
import viewSEG/core/[jobs, relationcheck]
import utils/waiting

proc checkSharedX(ctx: JobContext) =
  var x = SurveyGeometry()
  var relations: seq[SpsRelation] = @[]
  for (line, point, index, channel, receiver) in [
      (1, 20, 1, 1, 100), (1, 21, 1, 2, 200),
      (1, 20, 2, 1, 300), (2, 20, 1, 1, 400)]:
    relations.add SpsRelation(recordType: 'X', fieldRecord: 7, recordIncrement: 1,
      srcLine: float64(line), srcPoint: float64(point), srcIndex: index,
      fromChannel: channel, toChannel: channel, channelIncrement: 1,
      rcvLine: 10, fromReceiver: float64(receiver), toReceiver: float64(receiver), rcvIndex: 1)
  x.addSps(SpsFile(relations: relations))
  for (line, point, index, channel, receiver) in [
      (1, 20, 1, 1, 100), (1, 21, 1, 2, 200),
      (1, 20, 2, 1, 300), (2, 20, 1, 1, 400), (1, 21, 2, 2, 200)]:
    let keys = [TraceKeys(record: 7, channel: float64(channel), srcLine: float64(line),
      srcPoint: float64(point), srcIndex: int16(index), rcvLine: 10,
      rcvPoint: float64(receiver), rcvIndex: 1, status: tsLive)]
    let counts = [0]
    let rows = rowsOf(keys, counts)
    let calls = x.jobShotCalls(rows, ctx)
    doAssert calls.record == 7 and calls.why == "" and
      calls.receivers == toHashSet([(10.0, float64(receiver))]),
      "a shared X number must only supply calls for the named source"
    let checked = x.shotCheck(rows, ctx)
    doAssert checked.why == "" and checked.c.expected == 1 and checked.c.present == 1,
      "Missing must use the same source-specific X calls"
  let either = [TraceKeys(record: 7, channel: 1, srcLine: 1, srcPoint: 20,
    rcvLine: 10, rcvPoint: 300, rcvIndex: 1, status: tsLive)]
  let resolved = x.jobShotCalls(rowsOf(either, [0]), ctx)
  doAssert resolved.record == 7 and resolved.why == "" and
    resolved.receivers == toHashSet([(10.0, 300.0)]),
    "an unspecified index must compare the separate source templates"
  let checked = x.shotCheck(rowsOf(either, [0]), ctx)
  doAssert checked.c.xpsSource.index == 2 and not checked.c.recordMismatch and
    checked.c.candidates == @[7'i64, 7], "temporary record numbers must stay internal"
  var noNumber = either
  noNumber[0].record = NaN
  let unnumbered = x.shotCheck(rowsOf(noNumber, [0]), ctx)
  doAssert unnumbered.why == "" and not unnumbered.c.recordMismatch,
    "a missing header number must not report an X number mismatch"
  var also = either[0]
  also.rcvPoint = 100
  let tied = x.jobShotCalls(rowsOf([either[0], also], [0, 0]), ctx)
  doAssert tied.why == SeveralFit and tied.receivers.len == 0,
    "two equally good source indices must leave the shot unmatched"
  let wrong = [TraceKeys(record: 7, channel: 1, srcLine: 1, srcPoint: 20, srcIndex: 3,
    rcvLine: 10, rcvPoint: 100, rcvIndex: 1, status: tsLive)]
  let rejected = x.jobShotCalls(rowsOf(wrong, [0]), ctx)
  doAssert rejected.why == indexNamesNone("source", 3, [1'i16, 2]) and rejected.receivers.len == 0,
    "a reused record must reveal both indices when the header names neither"
  let live = TraceKeys(record: 7, channel: 2, srcLine: 1, srcPoint: 21, srcIndex: 1,
    rcvLine: 10, rcvPoint: 200, rcvIndex: 1, status: tsLive)
  let counts = [0, 0]
  for unused in [TraceKeys(srcLine: 1, srcPoint: 501, srcIndex: 1, status: tsAuxiliary),
      TraceKeys(status: tsLive)]:
    let keys = [unused, live]
    let calls = x.jobShotCalls(rowsOf(keys, counts), ctx)
    doAssert calls.why == "" and calls.receivers == toHashSet([(10.0, 200.0)]),
      "only seismic rows naming a source can select its X calls"

  var extra = relations[1]
  (extra.fromChannel, extra.toChannel) = (3'i64, 3'i64)
  (extra.fromReceiver, extra.toReceiver) = (201.0, 201.0)
  x.addSps(SpsFile(relations: @[extra]))
  doAssert x.jobShotCalls(rowsOf([live], [0]), ctx).receivers ==
    toHashSet([(10.0, 200.0), (10.0, 201.0)]),
    "a source must keep all its runs with the same X number"

  var invalid = SurveyGeometry()
  for relation in relations.mitems: relation.fieldRecord = -7
  invalid.addSps(SpsFile(relations: relations))
  let invalidCalls = invalid.jobShotCalls(rowsOf([live], [0]), ctx)
  doAssert invalidCalls.why.len > 0 and invalidCalls.receivers.len == 0,
    "temporary record numbers must not make a negative X number usable"

proc main*() =
  block receiverRanges:
    var g = SurveyGeometry()
    var relations: seq[SpsRelation] = @[]
    for (record, receiver, index, first, last) in
        [(1, 90, 1, 1, 3), (2, 90, 2, 3, 5), (3, 90, 2, 8, 9), (3, 91, 1, 10, 11)]:
      let channel = if receiver == 91: 3 else: 1
      relations.add SpsRelation(recordType: 'O', fieldRecord: record, recordIncrement: 1,
        srcLine: 20, srcPoint: float64(receiver), srcIndex: index, fromChannel: channel,
        toChannel: channel + last - first, channelIncrement: 1, rcvLine: 5,
        fromReceiver: float64(first), toReceiver: float64(last), rcvIndex: index)
    g.addSps(SpsFile(relations: relations))
    var invalid = relations[0]
    invalid.fieldRecord = 4
    invalid.toChannel = 1
    invalid.fromReceiver = Inf
    invalid.toReceiver = Inf
    g.addSps(SpsFile(relations: @[invalid]))
    let expected = toHashSet([(5.0, 1.0), (5.0, 2.0), (5.0, 3.0), (5.0, 4.0),
      (5.0, 5.0), (5.0, 8.0), (5.0, 9.0)])
    for index in [1'i16, 2'i16, 0'i16]:
      doAssert g.jobReceiverSources(stationKey(20, 90, index)) == expected,
        "receiver 90 needs the union of only its O ranges at index " & $index
    doAssert g.jobReceiverSources(stationKey(20, 91, 1)) ==
      toHashSet([(5.0, 10.0), (5.0, 11.0)])
    doAssert g.jobReceiverSources(stationKey(20, 92, 0)).len == 0

  block derivedReceiverRanges:
    var x = SurveyGeometry()
    x.addSps(SpsFile(relations: @[
      SpsRelation(recordType: 'X', fieldRecord: 1, recordIncrement: 1,
        srcLine: 5, srcPoint: 1, srcIndex: 1, fromChannel: 1, toChannel: 1,
        channelIncrement: 1, rcvLine: 20, fromReceiver: 90, toReceiver: 90, rcvIndex: 1),
      SpsRelation(recordType: 'X', fieldRecord: 2, recordIncrement: 1,
        srcLine: 5, srcPoint: 3, srcIndex: 1, fromChannel: 1, toChannel: 1,
        channelIncrement: 1, rcvLine: 20, fromReceiver: 90, toReceiver: 90, rcvIndex: 2)]))
    var o = SurveyGeometry()
    o.addSps(SpsFile(relations: x.receiverRelations()))
    doAssert o.jobReceiverSources(stationKey(20, 90, 1)) == toHashSet([(5.0, 1.0), (5.0, 3.0)])

  block sharedRecordNumber:
    let jobs = initJobs()
    let id = jobs.submit(JobSpec(title: "check X calls", lane: jlBackground), checkSharedX)
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsDone

  block shotRequiresPlacedStations:
    var x = SurveyGeometry()
    x.addSps(SpsFile(relations: @[SpsRelation(recordType: 'X', fieldRecord: 7,
      recordIncrement: 1, srcLine: 1, srcPoint: 2, srcIndex: 1, fromChannel: 1,
      toChannel: 2, channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 2,
      rcvIndex: 1)]))
    var keys = [TraceKeys(record: 7, channel: 1, srcLine: 1, srcPoint: 2, srcIndex: 1,
      rcvLine: 10, rcvPoint: 1, status: tsDead),
      TraceKeys(record: 7, channel: 2, srcLine: 1, srcPoint: 2, srcIndex: 1, status: tsLive)]
    let ctx = JobContext()
    let counts = [0, 0]
    let placed = x.jobShotCalls(rowsOf(keys, counts), ctx)
    doAssert placed.record == 7 and placed.why == "" and
      placed.receivers == toHashSet([(10.0, 1.0), (10.0, 2.0)])
    keys[0].rcvLine = 0
    keys[0].rcvPoint = 0
    let channel = x.jobShotCalls(rowsOf(keys, counts), ctx)
    doAssert channel.record < 0 and channel.channelOnly and channel.why.len > 0 and
      channel.receivers.len == 0, "channel-only matches must supply no job calls: " & $channel
    for key in keys.mitems:
      key.srcLine = 0
      key.srcPoint = 0
    let unnamed = x.jobShotCalls(rowsOf(keys, counts), ctx, tmStation)
    doAssert unnamed.record < 0 and unnamed.why.len > 0 and unnamed.receivers.len == 0,
      "FFID cannot supply job calls for an unnamed source"

when isMainModule:
  main()
