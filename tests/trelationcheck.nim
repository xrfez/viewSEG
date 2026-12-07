## Missing and job call resolution agree on the distinct receivers in a shot's X record.
## Skipping the station-mode byPoint recount in shotCheckInGeometry counted the same
## receiver twice when the X record listed it at two indices.
##
## Seen to fail: with every spread of a source kept, "a later spread of source 11 was
## written: @[(101.0, 11.0), (102.0, 11.0), (201.0, 11.0), (202.0, 11.0)]" and "a shared
## X7 kept a later spread" listing 201 and 202. With the stored count taken from the
## source's lowest record number alone, "source 11.0 stored 2 receivers, not 4".

import std/algorithm
import parseSEG
import processSEG/qc/record
import viewSEG/core/[jobs, jobsurvey, relationcheck]
import utils/waiting

proc xRel(rec: int; src, first: float64): SpsRelation =
  ## X record `rec`: source 1/`src` calls receivers 10/`first` and the next, channels 1-2.
  SpsRelation(recordType: 'X', fieldRecord: rec, recordIncrement: 1, srcLine: 1,
    srcPoint: src, srcIndex: 1, fromChannel: 1, toChannel: 2, channelIncrement: 1,
    rcvLine: 10, fromReceiver: first, toReceiver: first + 1, rcvIndex: 1)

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

  block firstListedSpread:
    # Source 11 record 1 calls 101-102, record 2 calls 201-202. No shot to
    # compare: only the first-listed spread (D446). A shared X7 does not keep
    # source 11's later spread, and still keeps source 22's own receivers.
    proc heard(rels: seq[SpsRelation]): seq[(float64, float64)] =
      for r in rels:
        for p in int(r.fromReceiver) .. int(r.toReceiver):
          result.add (r.srcPoint, float64(p))
    var g = SurveyGeometry()
    g.addSps(SpsFile(relations: @[xRel(1, 11, 101), xRel(2, 11, 201)]))
    doAssert heard(g.receiverRelationsBySource()).sorted ==
      @[(101.0, 11.0), (102.0, 11.0)],
      "a later spread of source 11 was written: " & $heard(g.receiverRelationsBySource())
    var shared = SurveyGeometry()
    shared.addSps(SpsFile(relations: @[xRel(7, 11, 101), xRel(7, 22, 111), xRel(8, 11, 201)]))
    doAssert heard(shared.receiverRelationsBySource()).sorted ==
      @[(101.0, 11.0), (102.0, 11.0), (111.0, 22.0), (112.0, 22.0)],
      "a shared X7 kept a later spread: " & $heard(shared.receiverRelationsBySource())

  block storedTemplateKeepsEverySpread:
    # Source 11 is listed twice (records 7 and 8: receivers 101-102, then 201-202) and
    # shares number 7 with source 22 (111-112). With no shot to compare, the stored count
    # is every receiver listed for the source (4), and never the other source's (2).
    proc check(ctx: JobContext) {.gcsafe.} =
      var g = SurveyGeometry()
      g.addSps(SpsFile(relations: @[xRel(7, 11, 101), xRel(7, 22, 111), xRel(8, 11, 201)]))
      let got = templateOf(addr g, ctx)
      doAssert got.hasTemplate and not got.stopped and got.totals.len == 2, $got
      for t in got.totals:
        let want = if t.point == 11: 4 else: 2
        doAssert t.receivers == want,
          "source " & $t.point & " stored " & $t.receivers & " receivers, not " & $want
    let jobs = initJobs()
    let id = jobs.submit(JobSpec(title: "template", lane: jlBackground), check)
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error

when isMainModule:
  main()
