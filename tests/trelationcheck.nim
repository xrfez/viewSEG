## Missing and job call resolution agree on the distinct receivers in a shot's X record.
## Skipping the station-mode byPoint recount in shotCheckInGeometry counted the same
## receiver twice when the X record listed it at two indices.
##
## A source point listed with several spreads keeps every receiver listed for it where
## there is no recorded data to compare (the O records derived from the X records, the
## stored template count), and a record number two sources share lends neither the other's.
##
## Seen to fail: with only the spread of a source's lowest record number kept, "a listed
## spread of source 11 is lost: @[(101.0, 11.0), (102.0, 11.0)]" and "source 11.0 stored 2
## receivers, not 4". With a shared number read as the library alone reads it
## (`receiverRelations`, not one record for each source), "a shared X7" without source
## 22's 111 and 112. With the later source's runs of channels 1-3 left out of
## sourceGeometry, "two sources on channels 1-3: @[(1.0, 11.0), (2.0, 11.0), (3.0, 11.0)]".
## With templateStations keeping only the first receiver of a repeated channel,
## "channel 3 lost receiver 30".
##
## Seen to fail under -d:addressSanitizer: with `shot` returning a view of its own local keys,
## "heap-use-after-free" in `checkShot`.

import std/algorithm
import parseSEG
import processSEG/qc/record
import processSEG/survey/relwalk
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

  block everyListedSpread:
    # Source 11 record 1 calls 101-102, record 2 calls 201-202. No shot to compare: the
    # source keeps every receiver listed for it. A shared X7 gives source 22 its own
    # receivers only, and source 11 keeps the spread of its other record too.
    proc heard(rels: seq[SpsRelation]): seq[(float64, float64)] =
      ## Each receiver point of the O records `rels` with a source point it lists.
      for r in rels:
        for p in int(r.fromReceiver) .. int(r.toReceiver):
          result.add (r.srcPoint, float64(p))
      result.sort()
    var g = SurveyGeometry()
    g.addSps(SpsFile(relations: @[xRel(1, 11, 101), xRel(2, 11, 201)]))
    doAssert heard(g.receiverRelationsBySource()) ==
      @[(101.0, 11.0), (102.0, 11.0), (201.0, 11.0), (202.0, 11.0)],
      "a listed spread of source 11 is lost: " & $heard(g.receiverRelationsBySource())
    var shared = SurveyGeometry()
    shared.addSps(SpsFile(relations: @[xRel(7, 11, 101), xRel(7, 22, 111), xRel(8, 11, 201)]))
    doAssert heard(shared.receiverRelationsBySource()) == @[(101.0, 11.0), (102.0, 11.0),
      (111.0, 22.0), (112.0, 22.0), (201.0, 11.0), (202.0, 11.0)],
      "a shared X7: " & $heard(shared.receiverRelationsBySource())

  block shared_channels_each_source_keeps_its_receivers:
    # Record 7: source 11 calls receivers 1-3 on channels 1-3, source 22 calls
    # receivers 4-6 on the same channels. Each source keeps its own receivers
    # (6 pairs). The relation check of a shot at either source lists only that
    # source's receivers.
    # Seen to fail: with the later source's runs left out of sourceGeometry,
    # "two sources on channels 1-3: @[(1.0, 11.0), (2.0, 11.0), (3.0, 11.0)]".
    proc span(rec: int; src, first, last: float64; fromCh, toCh: int): SpsRelation =
      SpsRelation(recordType: 'X', fieldRecord: rec, recordIncrement: 1, srcLine: 1,
        srcPoint: src, srcIndex: 1, fromChannel: fromCh, toChannel: toCh,
        channelIncrement: 1, rcvLine: 10, fromReceiver: first, toReceiver: last,
        rcvIndex: 1)
    proc heard(rels: seq[SpsRelation]): seq[(float64, float64)] =
      for r in rels:
        for p in int(r.fromReceiver) .. int(r.toReceiver):
          result.add (r.srcPoint, float64(p))
      result.sort()
    proc shot(src: float64; rcvs: openArray[float64]): seq[TraceKeys] =
      result = @[]
      for i, rcv in rcvs:
        result.add TraceKeys(record: 7, channel: float64(i + 1), srcLine: 1, srcPoint: src,
          srcIndex: 1, rcvLine: 10, rcvPoint: rcv, rcvIndex: 1, status: tsLive)
    var g = SurveyGeometry()
    g.addSps(SpsFile(relations: @[span(7, 11, 1, 3, 1, 3), span(7, 22, 4, 6, 1, 3)]))
    let pairs = heard(g.receiverRelationsBySource())
    doAssert pairs == @[(1.0, 11.0), (2.0, 11.0), (3.0, 11.0), (4.0, 22.0),
      (5.0, 22.0), (6.0, 22.0)], "two sources on channels 1-3: " & $pairs
    # `rowsOf` is a view: the keys and sample counts must live as long as it does.
    let ownKeys = shot(11, [1.0, 2.0, 3.0])
    let otherKeys = shot(22, [4.0, 5.0, 6.0])
    let counts = newSeq[int](ownKeys.len)
    let own = g.jobShotCalls(rowsOf(ownKeys, counts), JobContext())
    let other = g.jobShotCalls(rowsOf(otherKeys, counts), JobContext())
    doAssert own.why.len == 0 and other.why.len == 0, own.why & " / " & other.why
    doAssert own.receivers.lists(10, 1) and own.receivers.lists(10, 3) and
      not own.receivers.lists(10, 4), "source 11 took another source's receiver"
    doAssert other.receivers.lists(10, 4) and other.receivers.lists(10, 6) and
      not other.receivers.lists(10, 1), "source 22 took another source's receiver"

  block overlapping_runs_keep_each_receiver:
    # One source, record 7: channels 1-5 call receivers 1-5, and channels 3-5 call
    # receivers 30-32. channelRelations gives channel 3 to both receivers, and
    # templateStations walks that.
    # Seen to fail: with templateStations keeping only the first receiver of a
    # repeated channel, "channel 3 lost receiver 30".
    proc span(rec: int; src, first, last: float64; fromCh, toCh: int): SpsRelation =
      SpsRelation(recordType: 'X', fieldRecord: rec, recordIncrement: 1, srcLine: 1,
        srcPoint: src, srcIndex: 1, fromChannel: fromCh, toChannel: toCh,
        channelIncrement: 1, rcvLine: 10, fromReceiver: first, toReceiver: last,
        rcvIndex: 1)
    var g = SurveyGeometry()
    g.addSps(SpsFile(relations: @[span(7, 11, 1, 5, 1, 5), span(7, 11, 30, 32, 3, 5)]))
    var got: seq[(int64, float64)] = @[]
    for (ch, rel) in g.channelRelations(7):
      if ch == 3: got.add (ch, rel.receiver.point)
    doAssert got == @[(3'i64, 3.0), (3'i64, 30.0)], "channel 3: " & $got
    var stations: seq[float64] = @[]
    for st in g.templateStations(7): stations.add st.point
    doAssert 3.0 in stations and 30.0 in stations, "channel 3 lost receiver 30: " & $stations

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
