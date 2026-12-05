## Missing and job call resolution agree on the distinct receivers in a shot's X record.
## Skipping the station-mode byPoint recount in shotCheckInGeometry counted the same
## receiver twice when the X record listed it at two indices.

import parseSEG
import processSEG/qc/record
import viewSEG/core/[jobs, relationcheck]

proc main*() =
  var g = SurveyGeometry()
  g.addSps(SpsFile(relations: @[
    SpsRelation(recordType: 'X', fieldRecord: 9, recordIncrement: 1, srcLine: 1,
      srcPoint: 2, srcIndex: 1, fromChannel: 1, toChannel: 2, channelIncrement: 1,
      rcvLine: 10, fromReceiver: 1, toReceiver: 2, rcvIndex: 1),
    SpsRelation(recordType: 'X', fieldRecord: 9, recordIncrement: 1, srcLine: 1,
      srcPoint: 2, srcIndex: 1, fromChannel: 3, toChannel: 3, channelIncrement: 1,
      rcvLine: 10, fromReceiver: 1, toReceiver: 1, rcvIndex: 2)]))
  let keys = [TraceKeys(record: 3, channel: 1, srcLine: 1, srcPoint: 2, srcIndex: 1,
    rcvLine: 10, rcvPoint: 1, rcvIndex: 2, status: tsDead),
    TraceKeys(record: 3, channel: 2, srcLine: 1, srcPoint: 2, srcIndex: 1,
      rcvLine: 10, rcvPoint: 3, rcvIndex: 1, status: tsLive)]
  let counts = [0, 0]
  let rows = rowsOf(keys, counts)
  let missing = g.shotCheck(rows, JobContext())
  let calls = g.jobShotCalls(rows, JobContext())
  doAssert missing.why == ""
  doAssert missing.c.expected == 2,
    "a receiver called at two indices must count as one station"
  doAssert missing.c.missing == 1
  doAssert calls.record == missing.c.xpsRecord and calls.receivers.lists(10, 1) and
    calls.receivers.lists(10, 2) and not calls.receivers.lists(10, 3)

when isMainModule:
  main()
