## Job calls use placed stations. An O plan unites the ranges of one receiver across
## different indices and gather numbers.
## Using the recording's receiver index loses calls. Including runs from another receiver
## sharing the gather number adds calls. Keeping a non-finite point adds an invalid source.
## Accepting a failed or channel-only match supplies calls for an unidentified shot.

import std/sets
import parseSEG
import processSEG/qc/record
import viewSEG/core/[jobs, relationcheck]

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
