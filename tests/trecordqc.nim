## The map's filters "not in the template" and "recorded twice" on a record's
## traces against its relation records (`core/recordqc.placeTraces`), from
## keys made here, without a file:
##
## - a receiver gather against its O record: a source recorded twice is
##   counted once (one source), its two traces marked; a source the O record
##   does not list is counted and marked; the planned sources the gather
##   lacks are listed;
## - a station decoded from a binary fraction (SEG-D: 101.1 read as
##   101.09999...) is the relation file's 101.1, as parseSEG keys stations:
##   not "not in the template", and its trace and one of 101.1 itself are
##   the same station recorded twice;
## - two receivers' O records that share a number: each gather is checked against its
##   own receiver's sources only (D446).
##
## Seen to fail: with the receiver gather's duplicates counted as before
## (`dup.len div 2` of the first traces), "recorded twice" counted 0 sources;
## with the headers' stations taken as they are (not keyed to 1/100), the
## binary fraction was "not in the template".
## Omitting low SNR from the record QC filters failed "record QC needs a low SNR filter".
## Skipping first breaks for low SNR or including a value equal to the limit failed
## "low SNR must flag exactly the three measured traces below the limit". Removing the
## limit check tried to read a missing limit.

import std/[algorithm, options, sets]
import parseSEG
from processSEG/qc/record import tmAuto
from viewSEG/core/filejobs import openSession
import viewSEG/core/[firstbreaks, inbox, jobs, mapkinds, recordqc, relationcheck, session]
import utils/[fixtures, noisefiles, waiting]

proc keysOf(stations: openArray[(float64, float64)]; receiver: bool): seq[TraceKeys] =
  ## A trace per station: its source (`receiver`: a receiver gather) or
  ## receiver (a shot) there.
  for (line, point) in stations:
    var k = initTraceKeys()
    k.status = tsLive
    if receiver:
      (k.srcLine, k.srcPoint, k.srcIndex) = (line, point, 1'i16)
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (500.0, 7.0, 1'i16)
    else:
      (k.rcvLine, k.rcvPoint, k.rcvIndex) = (line, point, 1'i16)
      (k.srcLine, k.srcPoint, k.srcIndex) = (10.0, 5.0, 1'i16)
    result.add k

func relation(kind: char; record: int64; fixed: (float64, float64); line, first, last: float64;
    channel: int64): SpsRelation =
  SpsRelation(recordType: kind, fieldRecord: record, srcLine: fixed[0], srcPoint: fixed[1],
    srcIndex: 1, fromChannel: channel, toChannel: channel + int64(last - first),
    channelIncrement: 1, rcvLine: line, fromReceiver: first, toReceiver: last, rcvIndex: 1)

proc main*() =
  block lowSnr:
    doAssert mfLowSnr in TraceFilters, "record QC needs a low SNR filter"
    withFixtures fx:
      let path = fx.noisyShot("measured.sgy", leadingDead = 2)
      let s = openSession(path)
      defer: discard s.close()
      let jobs = initJobs()
      defer: jobs.stop()
      let box = initInbox()
      let sid = SessionId(1)
      let placed = default(Placed)
      let shared = FirstBreaks(state: bkDone, first: 2, pickMs: newSeq[float64](6),
        snrDb: @[-4.0, -2.0, -3.0, 0.0, NaN, 2.0])
      proc check(limit: Option[float64]): FilterHits =
        let id = jobs.submit(JobSpec(title: "map", lane: jlBackground, reads: @[path]),
          recordQcWork(s.filePtr, path, sid, 100, 0, 2..7, rdSource, nil, "", tmAuto, placed,
            false, @[], @[], @[], NoiseWork(shared: shared), box.poster, minSnrDb = limit))
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
        var msgs: seq[Msg]
        box.drainInto(msgs)
        for m in msgs:
          if m.kind == mkRecordQc and m.job == id and not m.qcGeometryOnly:
            return m.qcHits[mfLowSnr]
        doAssert false, "no record check"
      let hits = check(some(0.0))
      doAssert hits.state == fsDone and hits.count == 3 and hits.traces == @[102, 103, 104],
        "low SNR must flag exactly the three measured traces below the limit: " & $hits.traces
      let cleared = check(none(float64))
      doAssert cleared.count == 0 and cleared.traces.len == 0, "unset minimum SNR flagged traces"

  block receiverGather:
    # O record 7 of receiver 500/7: sources 101 .. 110 of source line 20.
    var g = initSurveyGeometry()
    g.addSps(SpsFile(relations: @[relation('O', 7, (500.0, 7.0), 20, 101, 110, 1)]), rdReceiver)
    var stations: seq[(float64, float64)]
    for p in 101 .. 108: stations.add (20.0, float64(p)) # 109 and 110 not recorded
    stations.add (20.0, 104.0) # 104 recorded twice
    stations.add (21.0, 101.0) # not in the O record
    let keys = keysOf(stations, receiver = true)
    var hits: array[MapFilter, FilterHits]
    hits.placeTraces(keys, 1000, 0 .. keys.high, g, 7, rdReceiver, stationKey(500, 7, 1))
    doAssert hits[mfDuplicate].count == 1, "recorded twice: " & $hits[mfDuplicate].count &
      " sources"
    doAssert sorted(hits[mfDuplicate].traces) == @[1003, 1008], $hits[mfDuplicate].traces
    doAssert hits[mfUnlisted].count == 1 and hits[mfUnlisted].traces == @[1009],
      $hits[mfUnlisted]
    var missing: seq[float64]
    for st in hits[mfMissing].stations: missing.add st.point
    doAssert hits[mfMissing].count == 2 and sorted(missing) == @[109.0, 110.0], $missing

  block sharedORecordNumber:
    # O50 of receiver 201: sources 11-12; O50 of receiver 202: sources 21-22. Receiver
    # 201's gather recorded 11 and 21. Seen to fail: with the record number as the key,
    # it expected four sources and listed 21 (D446).
    let o = @[relation('O', 50, (500.0, 201.0), 20, 11, 12, 1),
      relation('O', 50, (500.0, 202.0), 20, 21, 22, 3)]
    var g = initSurveyGeometry()
    g.addSps(SpsFile(relations: o), rdReceiver)
    let rcv = stationKey(500, 201, 1)
    var keys = keysOf([(20.0, 11.0), (20.0, 21.0)], receiver = true)
    for k in keys.mitems: k.rcvPoint = 201
    var hits: array[MapFilter, FilterHits]
    hits.placeTraces(keys, 0, 0 .. keys.high, g, 50, rdReceiver, rcv)
    var missing: seq[float64]
    for st in hits[mfMissing].stations: missing.add st.point
    doAssert missing == @[12.0], $missing
    doAssert hits[mfUnlisted].traces == @[1], $hits[mfUnlisted]
    doAssert g.calledOf([50'i64], rcv).len == 2
    doAssert outsideTemplate(keys, 0 .. keys.high, g, [50'i64], rdReceiver, rcv) == @[false, true]
    # The same O records as Missing stores them (the receiver as the record's source).
    var asX = initSurveyGeometry()
    var xs = o
    for r in xs.mitems: r.recordType = 'X'
    asX.addSps(SpsFile(relations: xs), rdSource)
    var sources: seq[float64]
    for rec in asX.oRecordsAt(rcv):
      for st in rec.sources: sources.add st.point
    doAssert sources == @[11.0, 12.0], $sources

  block binaryFraction:
    # X record 3 of source 10/5: receivers 101.1 .. 105.1 of receiver line 30.
    var g = initSurveyGeometry()
    g.addSps(SpsFile(relations: @[relation('X', 3, (10.0, 5.0), 30, 101.1, 105.1, 1)]), rdSource)
    let decoded = 101.0 + float64(uint16(0.1 * 65536)) / 65536         # SEG-D's 2-byte fraction
    doAssert decoded != 101.1
    let keys = keysOf([(30.0, decoded), (30.0, 101.1), (30.0, 102.1)], receiver = false)
    var hits: array[MapFilter, FilterHits]
    hits.placeTraces(keys, 0, 0 .. keys.high, g, 3, rdSource, stationKey(10, 5, 1))
    doAssert hits[mfUnlisted].traces.len == 0, "not in the template: " & $hits[mfUnlisted].traces
    doAssert sorted(hits[mfDuplicate].traces) == @[0, 1], $hits[mfDuplicate].traces

  echo "trecordqc: ok"

when isMainModule:
  main()
