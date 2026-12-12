## The missing-traces scan on small surveys laid out in many ways, each with
## the figures it must give: shot gathers of one and three components (by
## station and by channel), several records in a file, a receiver index that
## differs between records, duplicate and off-template traces, loaded and
## derived O records, a folder, a record with no source station or a wrong
## record number, files of one receiver (one trace, one station, one slice),
## sliced receivers with a record number for each slice or one for all, two X
## records at one source and two O records at one receiver, a file of one receiver and
## one source among shots (left out until its kind is set), a mix of shot and receiver
## gathers (not calculated), and the O file loaded or derived for receiver gathers.
## The kind a file is treated as (the Files window) is passed as `forced`.
##
## Seen to fail: with a file of one receiver checked as a shot,
## `one_receiver_files` rejected 100 in the template, 1 found, 99 missing; with
## the X record at a shared source picked by the record number,
## `two_x_records_at_one_source` rejected found 0, missing 4; with the O record
## of a receiver picked by the record number, `two_o_records_at_one_receiver`
## rejected found 0, missing 3 (record 5) and an unmatched receiver (record 9);
## with the kind set by the user ignored, `one_receiver_files` rejected the receiver
## figures 1 1 1 1 0 for none; with a mix counted as a side,
## `a_shot_and_a_receiver_in_one_folder_is_not_calculated` rejected the message;
## with X records at one source compared by the stations found alone,
## `two_x_records_one_inside_the_other` rejected data 1..4 as unmatched. With the
## set grown to twice the word it needs, `a_receiver_keeps_a_bit_for_each_source`
## rejected 4 088 bytes; with every file of several receivers counted,
## `receivers_merged_over_files` rejected 4 files for 3.

import std/[os, strutils, tables]
import parseSEG
import viewSEG/core/[jobs, missingjobs, missingreport, recordingkind, reportside, settings]
import utils/waiting

proc put(line: var string; at: int; text: string) =
  let i = at - 1
  for j, c in text:
    if i + j < line.len: line[i + j] = c

proc xRec(record: int; srcLine, srcPoint: string; fromCh, toCh, rcvLine, fromR,
    toR: int; rcvIndex = 1; chInc = 1): string =
  result = repeat(' ', 80)
  result[0] = 'X'
  put(result, 2, "T1")
  put(result, 8, align($record, 8))
  put(result, 16, "11")
  put(result, 18, align(srcLine, 10))
  put(result, 28, align(srcPoint, 10))
  put(result, 38, "1")
  put(result, 39, align($fromCh, 5))
  put(result, 44, align($toCh, 5))
  put(result, 49, $chInc)
  put(result, 50, align($rcvLine & ".00", 10))
  put(result, 60, align($fromR & ".00", 10))
  put(result, 70, align($toR & ".00", 10))
  put(result, 80, $rcvIndex)

proc oRec(record: int; rcvLine, rcvPoint, srcLine: string; fromS, toS: int): string =
  ## An O record: the receiver in the source columns, the sources in the receiver ones.
  result = xRec(record, rcvLine, rcvPoint, 1, toS - fromS + 1, parseInt(srcLine), fromS, toS)
  result[0] = 'O'

proc surveyMulti(lines: openArray[string]; multi: bool): ref SurveyGeometry =
  const H00 = "H00 SPS format version number   SPS 2.1;"
  var g = SurveyGeometry()
  g.multiComponent = multi
  g.addSps(parseSps(H00 & "\n" & lines.join("\n")))
  result = new SurveyGeometry
  result[] = g

proc surveyOf(lines: varargs[string]): ref SurveyGeometry = surveyMulti(lines, false)

type Tr = tuple[record: int; srcPoint: float64; rcvPoint: float64; comp: int; rcvIndex: int]

proc traceFile(path: string; traces: openArray[Tr]; noSrcStation = false) =
  ## Traces at source line 1 and receiver line 10, a channel count for each record.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1, time: 1_700_000_000.0))
  var ch = 0
  var last = -1
  for t in traces:
    if t.record != last:
      ch = 0
      last = t.record
    inc ch
    var k = initTraceKeys()
    k.record = float64(t.record)
    k.channel = float64(ch)
    k.component = uint8(t.comp)
    if not noSrcStation:
      k.srcLine = 1
      k.srcPoint = t.srcPoint
      k.srcIndex = 1
    k.rcvLine = 10
    k.rcvPoint = t.rcvPoint
    k.rcvIndex = int16(t.rcvIndex)
    k.intervalUs = 2000
    k.status = tsLive
    w.writeTrace(k, @[0'f32])
  doAssert w.close().len == 0, "not written: " & path

proc receiverFile(path: string; record: int; receiver: float64;
    sources: openArray[float64]) =
  ## One receiver gather of one record: a trace from each source.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1, time: 1_700_000_000.0, receiverGather: true))
  for i, src in sources:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(i + 1)
    k.srcLine = 1
    k.srcPoint = src
    k.srcIndex = 1
    k.rcvLine = 10
    k.rcvPoint = receiver
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.status = tsLive
    w.writeTrace(k, @[0'f32])
  doAssert w.close().len == 0, "not written: " & path

proc slicedFile(path: string; receiver: float64; sources: openArray[float64];
    recordPerSlice: bool) =
  ## One receiver cut in shot slices a minute apart, a record number for each
  ## slice or the same one for all.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 10, time: 1_700_000_000.0, receiverGather: true))
  for i, src in sources:
    var k = initTraceKeys()
    k.record = if recordPerSlice: float64(100 + i) else: 1.0
    k.channel = float64(i + 1)
    k.srcLine = 1
    k.srcPoint = src
    k.srcIndex = 1
    k.rcvLine = 10
    k.rcvPoint = receiver
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.status = tsLive
    k.time = 1_700_000_000.0 + 60.0 * float64(i)
    w.writeTrace(k, newSeq[float32](10))
  doAssert w.close().len == 0, "not written: " & path

proc sliceTraces(path: string; slices: openArray[tuple[rcv, src: float64; srcIndex: int]];
    timedByShot = false) =
  ## Shot slices a minute apart (or, `timedByShot`, at a minute times the source
  ## point), each its own record, at receiver line 10.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 10, time: 1_700_000_000.0, receiverGather: true))
  for i, sl in slices:
    var k = initTraceKeys()
    k.record = float64(100 + i)
    k.channel = float64(i + 1)
    k.srcLine = 1
    k.srcPoint = sl.src
    k.srcIndex = int16(sl.srcIndex)
    k.rcvLine = 10
    k.rcvPoint = sl.rcv
    k.rcvIndex = 1
    k.intervalUs = 2000
    k.status = tsLive
    k.time = 1_700_000_000.0 + 60.0 * (if timedByShot: sl.src else: float64(i))
    w.writeTrace(k, newSeq[float32](10))
  doAssert w.close().len == 0, "not written: " & path

proc state(jobs: Jobs; id: JobId): JobState = jobs.info(id).get.state

proc forcing(paths: openArray[string]; kind: RecordingKind): Table[string, RecordingKind] =
  ## The kind the user set in the Files window for each of `paths`.
  for p in paths: result[p.normalizedPath] = kind

proc run(folder: string; paths: seq[string]; relations: ref SurveyGeometry;
    forced = initTable[string, RecordingKind](); receivers: ref SurveyGeometry = nil;
    untold = ukNotChecked; folderRun = false): MissingJobResult =
  let jobs = initJobs()
  let sink = MissingSink()
  let id = jobs.submit(missingSpec(folder, paths),
    scanMissing(folder, paths, addr relations[], addr sink[], "", forced,
      (if receivers.isNil: nil else: addr receivers[]), false, untold, folderRun))
  doAssert waitUntil(jobs.state(id) in {jsDone, jsFailed, jsCancelled}), "the scan did not end"
  doAssert jobs.state(id) == jsDone, jobs.info(id).get.error
  sink.result

proc figures(r: StationReport): string =
  ## "files records inTemplate found missing | expected present missing", then the
  ## rows as line/point x missing.
  let s = r.stats
  result = $s.files & " " & $s.records & " " & $s.inTemplate & " " & $s.found & " " &
    $s.missing & " | " & $s.expectedInRecords & " " & $s.presentInRecords & " " &
    $s.missingInRecords
  for row in r.rows: result.add " " & $int(row.line) & "/" & $int(row.point) & "x" & $row.missing

proc expect(got, want: string) =
  doAssert got == want, "got " & got & ", want " & want

proc main*() =
  let dir = getTempDir() / ("viewseg-missing-cases-" & $getCurrentProcessId())
  createDir(dir)

  block one_component_shot:
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 6, 10, 1, 6))
    let p = dir / "a.sgd"
    traceFile(p, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1), (1, 1.0, 4.0, 1, 1),
      (1, 1.0, 5.0, 1, 1)])
    expect(run(dir, @[p], sv).shot.figures, "1 1 6 4 2 | 6 4 2 10/3x1 10/6x1")

  block three_component_shot_by_station_and_by_channel:
    ## Station 2 lacks component 3, station 5 is absent.
    let sv = surveyMulti([xRec(1, "1.00", "1.00", 1, 18, 10, 1, 6, 1, 3)], true)
    var trs: seq[Tr] = @[]
    for p in 1 .. 6:
      if p != 5:
        for c in 1 .. 3:
          if not (p == 2 and c == 3): trs.add (1, 1.0, float64(p), c, 1)
    let p = dir / "b.sgd"
    traceFile(p, trs)
    expect(run(dir, @[p], sv).shot.figures, "1 1 6 5 1 | 6 5 1 10/5x1")
    let p2 = dir / "b2.sgd"
    var w = openSeismicWriter(p2, SegdOutputOptions(sampleIntervalUs: 2000,
      numSamples: 1, time: 1_700_000_000.0))
    for t in trs:
      var k = initTraceKeys()
      k.record = 1
      k.channel = float64(3 * (int(t.rcvPoint) - 1) + t.comp)
      k.component = uint8(t.comp)
      k.srcLine = 1
      k.srcPoint = 1
      k.srcIndex = 1
      k.intervalUs = 2000
      k.status = tsLive
      w.writeTrace(k, @[0'f32])
    doAssert w.close().len == 0
    expect(run(dir, @[p2], sv).shot.figures, "1 1 6 5 1 | 6 5 1 10/5x1")

  block two_records_in_a_file:
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 4, 10, 1, 4),
      xRec(2, "1.00", "2.00", 1, 4, 10, 1, 4))
    let p = dir / "c.sgd"
    traceFile(p, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1), (1, 1.0, 3.0, 1, 1),
      (1, 1.0, 4.0, 1, 1), (2, 2.0, 1.0, 1, 1), (2, 2.0, 2.0, 1, 1), (2, 2.0, 4.0, 1, 1)])
    expect(run(dir, @[p], sv).shot.figures, "1 2 4 4 1 | 8 7 1 10/3x1")

  block receiver_index_differs_by_record:
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 4, 10, 1, 4, 1),
      xRec(2, "1.00", "2.00", 1, 4, 10, 1, 4, 2))
    let p = dir / "d.sgd"
    traceFile(p, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1), (1, 1.0, 3.0, 1, 1),
      (2, 2.0, 1.0, 1, 2), (2, 2.0, 2.0, 1, 2), (2, 2.0, 4.0, 1, 2)])
    expect(run(dir, @[p], sv).shot.figures, "1 2 4 4 2 | 8 6 2 10/3x1 10/4x1")
    # one record calling a point at index 1 and at index 2, the data at index 1
    let sv2 = surveyOf(xRec(1, "1.00", "1.00", 1, 2, 10, 1, 2, 1),
      xRec(1, "1.00", "1.00", 3, 4, 10, 1, 2, 2))
    let p2 = dir / "d2.sgd"
    traceFile(p2, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1)])
    expect(run(dir, @[p2], sv2).shot.figures, "1 1 2 2 0 | 2 2 0")

  block duplicates_and_stations_off_the_template:
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 4, 10, 1, 4))
    let p = dir / "e.sgd"
    traceFile(p, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 1.0, 1, 1), (1, 1.0, 1.0, 1, 1),
      (1, 1.0, 2.0, 1, 1), (1, 1.0, 99.0, 1, 1), (1, 1.0, 100.0, 1, 1)])
    expect(run(dir, @[p], sv).shot.figures, "1 1 4 2 2 | 4 2 2 10/3x1 10/4x1")

  block loaded_o_records_and_derived_ones_agree:
    let xs = [xRec(1, "1.00", "1.00", 1, 3, 10, 1, 3), xRec(2, "1.00", "2.00", 1, 3, 10, 1, 3),
      xRec(3, "1.00", "3.00", 1, 3, 10, 1, 3), xRec(4, "1.00", "4.00", 1, 2, 10, 1, 2)]
    let p = dir / "g.sgd"
    receiverFile(p, 7, 2.0, [1.0, 3.0])
    let derived = run(dir, @[p], surveyOf(xs)).receiver
    doAssert derived.stats.derived
    expect(derived.figures, "1 1 4 2 2 | 4 2 2 1/2x1 1/4x1")
    let loaded = run(dir, @[p], surveyOf(@xs & @[oRec(50, "10.00", "2.00", "1", 1, 4)])).receiver
    doAssert not loaded.stats.derived
    expect(loaded.figures, "1 1 4 2 2 | 4 2 2 1/2x1 1/4x1")
    let p3 = dir / "g3.sgd"
    receiverFile(p3, 7, 3.0, [1.0, 3.0])
    expect(run(dir, @[p3], surveyOf(xs)).receiver.figures, "1 1 3 2 1 | 3 2 1 1/2x1")

  block a_folder_adds_up:
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 4, 10, 1, 4),
      xRec(2, "1.00", "2.00", 1, 4, 10, 3, 6))
    createDir(dir / "h")
    let a = dir / "h" / "a.sgd"
    let b = dir / "h" / "b.sgd"
    traceFile(a, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1), (2, 2.0, 3.0, 1, 1),
      (2, 2.0, 5.0, 1, 1)])
    traceFile(b, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 3.0, 1, 1), (1, 1.0, 4.0, 1, 1)])
    expect(run(dir / "h", @[a, b, a], sv).shot.figures,
      "2 3 6 5 4 | 12 7 5 10/2x1 10/3x1 10/4x2 10/6x1")

  block no_source_station_or_a_wrong_record_number:
    ## The shot at source 1 with all of 1..4 and record number 2 (X2 is source 2).
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 4, 10, 1, 4),
      xRec(2, "1.00", "2.00", 1, 4, 10, 5, 8))
    let shot = [(2, 1.0, 1.0, 1, 1), (2, 1.0, 2.0, 1, 1), (2, 1.0, 3.0, 1, 1),
      (2, 1.0, 4.0, 1, 1)]
    let p = dir / "i.sgd"
    traceFile(p, shot, noSrcStation = true)
    let r = run(dir, @[p], sv)
    expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")
    doAssert r.unmatched.len == 1 and r.unmatched[0].record == 2 and
      r.unmatched[0].why.startsWith("no source station in the trace headers"), $r.unmatched
    let p2 = dir / "j.sgd"
    traceFile(p2, shot)
    expect(run(dir, @[p2], sv).shot.figures, "1 1 4 4 0 | 4 4 0")

  block one_receiver_files:
    ## One shot of receivers 1..100: one trace, or one station's three components, of
    ## receiver 7 is one receiver and one source: the kind cannot be told, so nothing is
    ## checked and the file says to set it. Set as a receiver gather it is receiver 7 (its
    ## derived O record: source 1), not a shot lacking 99 receivers. Two receivers of the
    ## shot are a shot.
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 100, 10, 1, 100))
    let p = dir / "k.sgd"
    traceFile(p, [(1, 1.0, 7.0, 1, 1)])
    var r = run(dir, @[p], sv)
    expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")
    expect(r.receiver.figures, "0 0 0 0 0 | 0 0 0")
    doAssert r.notChecked.len == 1 and r.notChecked[0].why.contains("Files window"),
      $r.notChecked
    doAssert r.sides.untold == 1 and r.mixed.len == 0
    r = run(dir, @[p], sv, @[p].forcing(rkReceiverSliced))
    expect(r.receiver.figures, "1 1 1 1 0 | 1 1 0")
    doAssert r.notChecked.len == 0 and r.sides.receivers == 1
    let p2 = dir / "k2.sgd"
    traceFile(p2, [(1, 1.0, 7.0, 1, 1), (1, 1.0, 7.0, 2, 1), (1, 1.0, 7.0, 3, 1)])
    r = run(dir, @[p2], sv, @[p2].forcing(rkReceiverSliced))
    expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")
    expect(r.receiver.figures, "1 1 1 1 0 | 1 1 0")
    let p3 = dir / "k3.sgd"
    traceFile(p3, [(1, 1.0, 7.0, 1, 1), (1, 1.0, 8.0, 1, 1)])
    r = run(dir, @[p3], sv)
    doAssert r.shot.stats.records == 1 and r.shot.stats.found == 2 and
      r.shot.stats.missing == 98, r.shot.figures
    doAssert r.receiver.stats.records == 0
    # five shots of receivers 1..100: receiver 7 lacks the other four
    var xs: seq[string] = @[]
    for s in 1 .. 5: xs.add xRec(s, "1.00", $s & ".00", 1, 100, 10, 1, 100)
    for (name, n) in [("k4", 3), ("k5", 1)]:
      let path = dir / (name & ".sgd")
      var trs: seq[Tr] = @[]
      for c in 1 .. n: trs.add (1, 1.0, 7.0, c, 1)
      traceFile(path, trs)
      r = run(dir, @[path], surveyOf(xs), @[path].forcing(rkReceiverSliced))
      expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")
      expect(r.receiver.figures, "1 1 5 1 4 | 5 1 4 1/2x1 1/3x1 1/4x1 1/5x1")

  block a_file_of_one_receiver_and_one_source_among_shots:
    ## Shots 1..5 of receivers 1..100, a file each; shot 1's file holds receiver 7 only
    ## (one trace, or its three components). One receiver and one source cannot say
    ## which it is: it is left out and the other four files are the shots (not a mix). Set
    ## as a shot gather, it is shot 1, lacking 99 receivers. Set as a receiver gather, the
    ## folder is a mix and is not calculated.
    var xs: seq[string] = @[]
    for s in 1 .. 5: xs.add xRec(s, "1.00", $s & ".00", 1, 100, 10, 1, 100)
    let sv = surveyOf(xs)
    for components in [1, 3]:
      let folder = dir / ("shots-" & $components & "c")
      createDir(folder)
      var paths: seq[string] = @[]
      for s in 1 .. 5:
        let p = folder / ("s" & $s & ".sgd")
        var trs: seq[Tr] = @[]
        if s == 1:
          for c in 1 .. components: trs.add (1, 1.0, 7.0, c, 1)
        else:
          for r in 1 .. 100: trs.add (s, float64(s), float64(r), 1, 1)
        traceFile(p, trs)
        paths.add p
      var r = run(folder, paths, sv)
      doAssert r.unmatched.len == 0 and r.mixed.len == 0, $r.unmatched
      doAssert r.notChecked.len == 1 and r.notChecked[0].path == "s1.sgd", $r.notChecked
      doAssert r.shot.stats.files == 4 and r.shot.stats.records == 4, $r.shot.stats
      r = run(folder, paths, sv, @[paths[0]].forcing(rkShotGather))
      doAssert r.unmatched.len == 0 and r.notChecked.len == 0, $r.unmatched
      let t = r.shot.stats
      doAssert t.files == 5 and t.records == 5 and t.inTemplate == 100 and t.found == 100 and
        t.missing == 99, $components & " " & $t
      doAssert t.expectedInRecords == 500 and t.presentInRecords == 401 and
        t.missingInRecords == 99, $t
      doAssert r.shot.rows.len == 99 and r.shot.rows[0].point == 1 and r.shot.rows[0].missing == 1
      expect(r.receiver.figures, "0 0 0 0 0 | 0 0 0")
      r = run(folder, paths, sv, @[paths[0]].forcing(rkReceiverSliced))
      doAssert r.mixed.len > 0 and r.sides.shots == 4 and r.sides.receivers == 1, r.mixed
      let one = run(folder, @[paths[0]], sv, @[paths[0]].forcing(rkReceiverSliced))
      expect(one.shot.figures, "0 0 0 0 0 | 0 0 0")
      expect(one.receiver.figures, "1 1 5 1 4 | 5 1 4 1/2x1 1/3x1 1/4x1 1/5x1")

  block a_shot_and_a_receiver_in_one_folder_is_not_calculated:
    ## A shot of source 1 (receivers 1..3 of 1..4) and receiver 2 cut in slices of
    ## sources 2 and 3: a mix of shot and receiver gathers. Nothing is calculated; the
    ## result counts the files of each kind. Set both as shots (or both as receiver
    ## gathers) it is calculated again.
    var xs: seq[string] = @[]
    for s in 1 .. 3: xs.add xRec(s, "1.00", $s & ".00", 1, 4, 10, 1, 4)
    let sv = surveyOf(xs)
    createDir(dir / "mix")
    let sh = dir / "mix" / "shot1.sgd"
    traceFile(sh, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1), (1, 1.0, 3.0, 1, 1)])
    let sl = dir / "mix" / "slice.sgd"
    slicedFile(sl, 2.0, [2.0, 3.0], true)
    var r = run(dir / "mix", @[sh, sl], sv)
    doAssert r.mixed.len > 0 and r.mixed.contains("1 is a shot gather") and
      r.mixed.contains("1 is a receiver gather") and r.mixed.contains("Files window"), r.mixed
    doAssert r.sides.shots == 1 and r.sides.receivers == 1 and r.sides.untold == 0
    expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")
    expect(r.receiver.figures, "0 0 0 0 0 | 0 0 0")
    r = run(dir / "mix", @[sh, sl], sv, @[sh, sl].forcing(rkShotGather))
    doAssert r.mixed.len == 0 and r.sides.shots == 2, r.mixed
    doAssert r.shot.stats.records == 3, r.shot.figures # the slice's two shots and the shot
    r = run(dir / "mix", @[sh, sl], sv, @[sh, sl].forcing(rkReceiverSliced))
    doAssert r.mixed.len == 0 and r.sides.receivers == 2, r.mixed
    doAssert r.receiver.stats.records > 0 and r.shot.stats.records == 0, r.receiver.figures

  block receiver_gathers_follow_the_o_file_loaded_else_the_derived_records:
    ## Shots 1..4 of receivers 1..3 (X records); receiver 2's file holds sources 1 and 2.
    ## The loaded O file says receiver 2 expects sources 1..3, so 1 is missing (a missing
    ## SHOT, source 3); without it the O records derived from the X records say 1..4, so 2
    ## are. The same for the File tab (one path) and the Folder tab (the folder's paths).
    var xs: seq[string] = @[]
    for s in 1 .. 4: xs.add xRec(s, "1.00", $s & ".00", 1, 3, 10, 1, 3)
    let sv = surveyOf(xs)
    let ofile = surveyOf(oRec(50, "10.00", "2.00", "1", 1, 3))
    createDir(dir / "rg")
    let p = dir / "rg" / "r2.sgd"
    receiverFile(p, 2, 2.0, [1.0, 2.0])
    let q = dir / "rg" / "r2b.sgd"
    receiverFile(q, 3, 2.0, [1.0])
    for paths in [@[p], @[p, q]]:
      let forced = paths.forcing(rkReceiverSliced)
      let withO = run(dir / "rg", paths, sv, forced, receivers = ofile)
      doAssert withO.mixed.len == 0 and withO.sides.receivers == paths.len, withO.mixed
      expect(withO.shot.figures, "0 0 0 0 0 | 0 0 0")
      expect(withO.receiver.figures, "" & $paths.len & " 1 3 2 1 | 3 2 1 1/3x1")
      doAssert not withO.receiver.stats.derived
      let derived = run(dir / "rg", paths, sv, forced)
      expect(derived.receiver.figures, "" & $paths.len & " 1 4 2 2 | 4 2 2 1/3x1 1/4x1")
      doAssert derived.receiver.stats.derived
    # told from the file (not set): the same side
    expect(run(dir / "rg", @[p], sv).receiver.figures, "1 1 4 2 2 | 4 2 2 1/3x1 1/4x1")
    # set the other way, the file is a shot gather: its report is of receivers
    let flipped = run(dir / "rg", @[p], sv, @[p].forcing(rkShotGather))
    doAssert flipped.sides.shots == 1 and flipped.receiver.stats.records == 0, $flipped.sides

  block files_that_cannot_be_told_in_a_folder:
    ## Receivers 1..100 of shots 1..5. Two shot gathers are told; two files of receiver 7
    ## and one source cannot be. Folder run: they are taken as shots (every told file is a
    ## shot) and the report says so; the File tab's one file stays not checked; with only
    ## receiver gathers told, they are receiver gathers; with both told it is a mix (not a
    ## vote); with none told they stay not checked. The folder's choice wins over what is
    ## told; a file's own kind wins over the choice. A relative path finds the kind set.
    var xs: seq[string] = @[]
    for s in 1 .. 5: xs.add xRec(s, "1.00", $s & ".00", 1, 100, 10, 1, 100)
    let sv = surveyOf(xs)
    let f = dir / "unt"
    createDir(f)
    let s1 = f / "s1.sgd"
    let s2 = f / "s2.sgd"
    traceFile(s1, [(1, 1.0, 1.0, 1, 1), (1, 1.0, 2.0, 1, 1)])
    traceFile(s2, [(2, 2.0, 1.0, 1, 1), (2, 2.0, 2.0, 1, 1)])
    let u1 = f / "u1.sgd"
    let u2 = f / "u2.sgd"
    traceFile(u1, [(3, 3.0, 7.0, 1, 1)])
    traceFile(u2, [(4, 4.0, 7.0, 1, 1)])
    let rg = f / "r.sgd"
    receiverFile(rg, 9, 8.0, [1.0, 2.0])
    var r = run(f, @[u1, u2], sv, folderRun = true)
    doAssert r.notChecked.len == 2 and r.sides.untold == 2 and r.taken.len == 0 and
      r.shot.stats.records + r.receiver.stats.records == 0
    r = run(f, @[s1, s2, u1, u2], sv, folderRun = true)
    doAssert r.notChecked.len == 0 and r.sides.shots == 4 and r.shot.stats.records == 4, $r.sides
    doAssert r.taken == "2 files of one receiver and one source are taken as shot gathers, " &
      "like the others in the folder.", r.taken
    r = run(f, @[s1, s2, u1, u2], sv)
    doAssert r.notChecked.len == 2 and r.taken.len == 0 and r.shot.stats.records == 2
    r = run(f, @[rg, u1, u2], sv, folderRun = true)
    doAssert r.sides.receivers == 3 and r.receiver.stats.records > 0 and
      r.taken.contains("taken as receiver gathers"), $r.sides
    r = run(f, @[s1, rg, u1, u2], sv, folderRun = true)
    doAssert r.mixed.len > 0 and r.sides.untold == 2, $r.sides
    r = run(f, @[s1, u1, u2], sv, untold = ukReceiver)
    doAssert r.mixed.len > 0 and r.sides.receivers == 2 and r.taken.contains("as chosen")
    r = run(f, @[u1, u2], sv, untold = ukShot)
    doAssert r.sides.shots == 2 and r.shot.stats.records == 2 and r.taken.len > 0
    r = run(f, @[u1, u2], sv, @[u1].forcing(rkReceiverSliced), untold = ukShot)
    doAssert r.mixed.len > 0 and r.sides.shots == 1 and r.sides.receivers == 1
    # (relative to the file's own folder: on Windows another drive has no relative path)
    let rel = u1.extractFilename
    let here = getCurrentDir()
    setCurrentDir(u1.parentDir)
    try:
      r = run(f, @[rel], sv, @[u1].forcing(rkReceiverSliced))
    finally:
      setCurrentDir(here)
    doAssert r.sides.receivers == 1 and r.notChecked.len == 0, $r.sides

  block a_receiver_keeps_a_bit_for_each_source:
    ## A receiver's sources are a bit each, up to the highest source number of the
    ## scan it recorded, in words of 64: 20 000 sources take 313 words, 2 504 bytes.
    var all = IdSet()
    for id in 0 ..< 20_000: all.incl id
    doAssert all.byteSize == 2_504, $all.byteSize
    var last = IdSet()
    last.incl 19_999
    doAssert last.byteSize == 2_504 and 19_999 in last and 0 notin last
    var few = IdSet()
    for id in [0, 5, 63]: few.incl id
    doAssert few.byteSize == 8 and 63 in few and 64 notin few and 4 notin few
    doAssert IdSet().byteSize == 0 and 0 notin IdSet()

  block receivers_merged_over_files:
    ## Source 1 is shot twice (X1, X2), source 2 at index 1 (X3) and index 2 (X4),
    ## source 3 once (X5), each recorded by receivers 1..3.
    proc xAt(record: int; srcPoint: string; srcIndex: int): string =
      result = xRec(record, "1.00", srcPoint, 1, 3, 10, 1, 3)
      result[37] = char(ord('0') + srcIndex)
    let sv = surveyOf(xAt(1, "1.00", 1), xAt(2, "1.00", 1), xAt(3, "2.00", 1),
      xAt(4, "2.00", 2), xAt(5, "3.00", 1))
    let folder = dir / "merged"
    createDir(folder)
    let a = folder / "a.sgd"
    let b = folder / "b.sgd"
    let c = folder / "c.sgd"
    sliceTraces(a, [(rcv: 2.0, src: 1.0, srcIndex: 1)])
    sliceTraces(b, [(rcv: 2.0, src: 2.0, srcIndex: 1)])
    sliceTraces(c, [(rcv: 2.0, src: 1.0, srcIndex: 1)])
    expect(run(folder, @[a, b, c], sv, @[a, b, c].forcing(rkReceiverSliced)).receiver.figures, "3 1 3 2 1 | 3 2 1 1/3x1")
    let b2 = folder / "b2.sgd"
    let c2 = folder / "c2.sgd"
    sliceTraces(b2, [(rcv: 2.0, src: 3.0, srcIndex: 1), (rcv: 3.0, src: 1.0, srcIndex: 1),
      (rcv: 3.0, src: 2.0, srcIndex: 2)])
    sliceTraces(c2, [(rcv: 3.0, src: 3.0, srcIndex: 1)])
    expect(run(folder, @[a, b2, c2], sv, @[a, b2, c2].forcing(rkReceiverSliced)).receiver.figures, "3 2 3 3 1 | 6 5 1 1/2x1")
    # a source written with index 0 matches the source at either index
    let e = folder / "e.sgd"
    sliceTraces(e, [(rcv: 2.0, src: 2.0, srcIndex: 0)])
    expect(run(folder, @[e], sv, @[e].forcing(rkReceiverSliced)).receiver.figures, "1 1 3 1 2 | 3 1 2 1/1x1 1/3x1")
    # two loaded O records of receiver 2 that overlap: sources 1..3 and 2..4
    let xs = [xRec(1, "1.00", "1.00", 1, 3, 10, 1, 3), xRec(2, "1.00", "2.00", 1, 3, 10, 1, 3),
      xRec(3, "1.00", "3.00", 1, 3, 10, 1, 3), xRec(4, "1.00", "4.00", 1, 3, 10, 1, 3)]
    let overlap = surveyOf(@xs & @[oRec(50, "10.00", "2.00", "1", 1, 3),
      oRec(51, "10.00", "2.00", "1", 2, 4)])
    let d = folder / "d.sgd"
    sliceTraces(d, [(rcv: 2.0, src: 1.0, srcIndex: 1), (rcv: 2.0, src: 2.0, srcIndex: 1)])
    expect(run(folder, @[d], overlap).receiver.figures, "1 1 4 2 2 | 4 2 2 1/3x1 1/4x1")
    # files count when they hold a receiver checked: receivers 98 and 99 have no O
    # record, so the file of both of them and the file of 99 alone do not count
    let none = folder / "none.sgd"
    sliceTraces(none, [(rcv: 98.0, src: 1.0, srcIndex: 1), (rcv: 98.0, src: 2.0, srcIndex: 1),
      (rcv: 99.0, src: 1.0, srcIndex: 1), (rcv: 99.0, src: 2.0, srcIndex: 1)], timedByShot = true)
    let lone = folder / "lone.sgd"
    sliceTraces(lone, [(rcv: 99.0, src: 3.0, srcIndex: 1)])
    let r = run(folder, @[a, b2, none, lone, c2], sv,
      @[a, b2, none, lone, c2].forcing(rkReceiverSliced))
    expect(r.receiver.figures, "3 2 3 3 1 | 6 5 1 1/2x1")
    doAssert r.unmatched.len == 2 and r.unmatched[0].path == "none.sgd" and
      r.unmatched[1].path == "none.sgd", $r.unmatched

  block sliced_receiver_with_a_record_number_for_each_slice_or_one:
    let xs = [xRec(1, "1.00", "1.00", 1, 3, 10, 1, 3), xRec(2, "1.00", "2.00", 1, 3, 10, 1, 3),
      xRec(3, "1.00", "3.00", 1, 3, 10, 1, 3), xRec(4, "1.00", "4.00", 1, 3, 10, 1, 3)]
    for perSlice in [false, true]:
      let p = dir / ("l" & $perSlice & ".sgd")
      slicedFile(p, 2.0, [1.0, 2.0, 4.0], perSlice)
      let r = run(dir, @[p], surveyOf(xs))
      expect(r.receiver.figures, "1 1 4 3 1 | 4 3 1 1/3x1")
      expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")

  block two_three_component_receivers_sliced:
    ## Receivers 1 and 3, three components each, sources 1 and 2 of 1..3, a record
    ## for each slice.
    let xs = [xRec(1, "1.00", "1.00", 1, 3, 10, 1, 3), xRec(2, "1.00", "2.00", 1, 3, 10, 1, 3),
      xRec(3, "1.00", "3.00", 1, 3, 10, 1, 3)]
    let p = dir / "l2.sgd"
    var w = openSeismicWriter(p, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 10,
      time: 1_700_000_000.0, receiverGather: true))
    var n = 0
    for rcv in [1.0, 3.0]:
      for src in [1.0, 2.0]:
        for comp in 1 .. 3:
          var k = initTraceKeys()
          k.record = float64(100 + n)
          k.channel = float64(comp)
          k.component = uint8(comp)
          k.srcLine = 1
          k.srcPoint = src
          k.srcIndex = 1
          k.rcvLine = 10
          k.rcvPoint = rcv
          k.rcvIndex = 1
          k.intervalUs = 2000
          k.status = tsLive
          k.time = 1_700_000_000.0 + 60.0 * src
          w.writeTrace(k, newSeq[float32](10))
        inc n
    doAssert w.close().len == 0
    let r = run(dir, @[p], surveyOf(xs))
    expect(r.receiver.figures, "1 2 3 2 1 | 6 4 2 1/3x2")
    expect(r.shot.figures, "0 0 0 0 0 | 0 0 0")

  block two_x_records_at_one_source:
    ## X1 and X2 are both source 1, receivers 1..4 and 5..8; the shot holds 1..4 and
    ## has record number 2.
    let sv = surveyOf(xRec(1, "1.00", "1.00", 1, 4, 10, 1, 4),
      xRec(2, "1.00", "1.00", 1, 4, 10, 5, 8))
    let p = dir / "m.sgd"
    traceFile(p, [(2, 1.0, 1.0, 1, 1), (2, 1.0, 2.0, 1, 1), (2, 1.0, 3.0, 1, 1),
      (2, 1.0, 4.0, 1, 1)])
    let r = run(dir, @[p], sv)
    doAssert r.unmatched.len == 0, $r.unmatched
    expect(r.shot.figures, "1 1 4 4 0 | 4 4 0")

  block two_x_records_one_inside_the_other:
    ## X10 calls receivers 1..4 and X11 receivers 1..6, both at source 1. Data 1..4
    ## shares 4 stations with each and lacks none of X10's: X10, nothing missing.
    ## Data 1..3 lacks one of X10's and three of X11's: X10, receiver 4 missing.
    ## Data 1..6 is X11. The record number (10, 11 or 99) changes nothing.
    let sv = surveyOf(xRec(10, "1.00", "1.00", 1, 4, 10, 1, 4),
      xRec(11, "1.00", "1.00", 1, 6, 10, 1, 6))
    for ffid in [10, 11, 99]:
      for (last, want) in [(4, "1 1 4 4 0 | 4 4 0"), (3, "1 1 4 3 1 | 4 3 1 10/4x1"),
          (6, "1 1 6 6 0 | 6 6 0")]:
        let p = dir / ("nested-" & $ffid & "-" & $last & ".sgd")
        var trs: seq[Tr] = @[]
        for q in 1 .. last: trs.add (ffid, 1.0, float64(q), 1, 1)
        traceFile(p, trs)
        let r = run(dir, @[p], sv)
        doAssert r.unmatched.len == 0, $ffid & " " & $last & " " & $r.unmatched
        expect(r.shot.figures, want)

  block two_o_records_at_one_receiver:
    ## Receiver 2 has O records for sources 1..3 and 4..6; its data holds 1..3.
    let xs = [xRec(1, "1.00", "1.00", 1, 3, 10, 1, 3), xRec(2, "1.00", "2.00", 1, 3, 10, 1, 3),
      xRec(3, "1.00", "3.00", 1, 3, 10, 1, 3)]
    let sv = surveyOf(@xs & @[oRec(50, "10.00", "2.00", "1", 1, 3),
      oRec(51, "10.00", "2.00", "1", 4, 6)])
    for ffid in [5, 9]:
      let p = dir / ("n" & $ffid & ".sgd")
      receiverFile(p, ffid, 2.0, [1.0, 2.0, 3.0])
      let r = run(dir, @[p], sv)
      doAssert r.unmatched.len == 0, $ffid & " " & $r.unmatched
      expect(r.receiver.figures, "1 1 6 3 3 | 6 3 3 1/4x1 1/5x1 1/6x1")

  removeDir(dir)
  echo "tmissingcases: ok"

when isMainModule:
  main()
