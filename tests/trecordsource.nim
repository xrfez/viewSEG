## A SEG-D record written from trace keys has one source, the seismic traces' own: after a
## survey is joined the auxiliary traces' keys still hold the header's (`core/recordsource`).
##
## - `withRecordSource` alone: which traces take a source, from where, and which do not;
## - the correlation job on records of Rev 1, 2.1 and 3 with one and three auxiliary traces,
##   the first marked and not; its size estimate; a file that states no unit; two sources
##   among the seismic traces, which stay refused;
## - Output built from the keys, plain and correlated, from SEG-D and from SEG-Y; a file that
##   was not joined gives the bytes the library's writer gives for its keys as they are.
##
## `tests/tcorrjoined` does the same in the program, with real joins.
##
## Seen to fail, each with that one thing taken out:
## - `writeRow` or Output handing over the keys as they are: the job, and Output with a killed
##   trace left out, failed with "SEG-D record 7 has one source"; Output's `segdOut` test:
##   SEG-Y output changed an auxiliary trace's source;
## - the size estimate taking the keys as they are: "station only: estimated 6084";
## - `SegdNoUnit`: "coordinates need a CRS in the file"; its test for coordinates: a file
##   without any got the text;
## - the Rev 1 and 2 types: "channel type 0x02 cannot be written";
## - the file's own positions, or the traces left out, not told to the search: Output refused;
## - in `recordsource`: the 0/0 station, the test that an auxiliary trace states a source or
##   that the trace is auxiliary, the record's end, the two tests of the seismic trace found,
##   `leftOut`, and the traces remembered: `checkFunc` failed (two sources among the
##   seismic traces were written for the one that the trace is auxiliary).

import std/[options, os, sequtils, strutils]
import parseSEG
import parseSEG/model/traceindex
import viewSEG/core/[correlatejobs, edits, join, jobs, outputjobs, outputrevision, recordsource,
  session]
import utils/[auxrecords, fixtures, waiting]

const Listen = Record - SweepLen

proc moveSource(f: var SeismicFile; x: float64) =
  ## What a join does: the seismic traces get another source position.
  for t in 0 ..< f.len:
    if f.traceKeys(t).isSeismic:
      (f.mindex.keys[t].srcX, f.mindex.keys[t].srcY, f.mindex.keys[t].srcZ) = (x, OriginY, 9.0)
      f.mindex.markJoined(t, {jgSourceXy})

proc finished(jobs: Jobs; id: JobId): JobState =
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the job did not finish"
  jobs.info(id).get.state

proc correlated(f: var SeismicFile; path: string; marks: seq[int] = @[]): CorrelateResult =
  let jobs = initJobs()
  try:
    var marked: seq[AuxMark]
    for t in marks: marked.add AuxMark(trace: t)
    let id = jobs.submit(JobSpec(title: "Correlate", lane: jlBackground, reads: @[path],
      cancellable: true), correlateWork(CorrelateAsk(file: addr f, path: path,
      reference: sweep(), referenceDtMs: DtMs, marked: marked), addr result))
    discard jobs.finished(id)
  finally:
    jobs.stop()

proc output(f: var SeismicFile; path, dest: string; opts: OutputOptions;
    edits = FileEdits()): string =
  ## "" when `dest` was written, else why not.
  let jobs = initJobs()
  let sink = OutputSink()
  try:
    let id = jobs.submit(outputSpec(path, dest),
      outputWork(addr f, path, dest, opts, edits, @[path], addr sink[]))
    result = if jobs.finished(id) == jsDone: "" else: "refused: " & sink.result.reason
  finally:
    jobs.stop()

# ----------------------------------------------------------------- the func --

proc checkFunc() =
  ## Two records: 7 of traces 0 .. 4, 8 of traces 5 and 6.
  var list: seq[TraceKeys]
  for i in 0 .. 6:
    var k = keysFor(i + 1, aux = i in [0, 1, 4, 5])
    if i > 4: k.record = 8
    if k.isSeismic: k.srcX = 100.0 * float64(i)
    list.add k
  (list[2].srcLine, list[2].srcPoint, list[2].srcX) = (NaN, NaN, NaN) # states no source
  var asked = 0
  proc at(t: int): TraceKeys =
    inc asked
    list[t]
  var sources = initRecordSources(list.len, at)
  proc got(t: int): TraceKeys = sources.withRecordSource(t, list[t])

  doAssert got(0).source == list[3].source, "the first seismic trace that states a source gives it"
  let first = asked
  doAssert got(1).source == list[3].source
  doAssert asked == first, "the second auxiliary trace searched the record again"
  doAssert got(4).source == list[3].source, "an auxiliary trace after the seismic ones"
  doAssert got(5).source == list[6].source, "the source of another record was taken"
  doAssert got(3).source == list[3].source and got(2).source == list[2].source,
    "a seismic trace was changed"
  var rest = got(0)
  (rest.srcX, rest.srcY, rest.srcZ) = (list[0].srcX, list[0].srcY, list[0].srcZ)
  doAssert $rest == $list[0], "more than the source was changed"

  list[1] = keysFor(2, aux = true)
  (list[1].srcLine, list[1].srcPoint, list[1].srcX, list[1].srcY) = (0.0, 0.0, NaN, NaN)
  doAssert got(1).source == list[1].source, "an auxiliary trace that states no source got one"

  var killed = initRecordSources(list.len, at, proc (t: int): bool = t == 3)
  doAssert killed.withRecordSource(0, list[0]).source == list[0].source,
    "a trace that is not written gave its source"

# -------------------------------------------------------------------- the jobs --

proc checkJob(dir: string) =
  for kind in Kind:
    for aux in [1, 3]:
      for marks in [@[], @[0]]:
        let what = $kind & ", " & $aux & " auxiliary, marked " & $marks
        let path = dir / "job.sgd"
        path.writeRecord(kind, aux)
        var f = openSeismic(path, keys = true)
        f.moveSource(OriginX)
        let before = $f.index.keys
        let got = f.correlated(path, marks)
        doAssert got.ok, what & ": " & got.failure
        got.opened.filePtr[].oneSource(f.traceKeys(aux), what)
        doAssert $f.index.keys == before, what & ": the open file's keys changed"
        # samples: an auxiliary trace is cut raw, or correlated when it is marked
        let x = got.opened.filePtr[].readTraces(0 .. 0)
        doAssert x.shape[1] == Listen
        doAssert (x[0, 1] == sweep()[1]) == (marks.len == 0), what & ": the auxiliary samples"
        # the estimate counts the headers the copy has, and a time block a trace
        let size = int64(got.opened.filePtr[].mappedSize)
        let estimate = correlatedBytesEstimate(addr f, SweepLen)
        doAssert estimate >= size and estimate <= size + int64(f.len * SegdBlockSize),
          what & ": estimated " & $estimate & " bytes, written " & $size
        discard got.opened.close()
        f.close()
        removeFile(path)

proc checkUnit(dir: string) =
  ## A Rev 2.1 file with coordinates and no unit: the copy is made and states none.
  let path = dir / "unit.sgd"
  path.writeRecord(rev21, 1)
  var f = openSeismic(path, keys = true)
  let plain = f.correlated(path)
  doAssert plain.ok, plain.failure
  doAssert plain.opened.crs.text.len == 0, "a file without coordinates got a text about units"
  discard plain.opened.close()
  for t in 0 ..< f.len: (f.mindex.keys[t].srcX, f.mindex.keys[t].srcY) = (HeaderX, OriginY)
  let got = f.correlated(path)
  doAssert got.ok, "no unit: " & got.failure
  let crs = got.opened.crs
  doAssert crs.units == cuUnknown and headerUnitOf(crs) == suNotGiven and crs.epsg == 0,
    "the copy states a unit the file does not: " & $crs.units & " " & crs.lengthUnit
  doAssert "states no coordinate unit" in crs.text, crs.text
  doAssert got.opened.facts.problems.len == 0, $got.opened.facts.problems
  discard got.opened.close()
  f.close()

proc checkStationOnly(dir: string) =
  ## The survey has the source's station only: the header's position of the auxiliary trace
  ## is in neither the copy nor its size estimate.
  let path = dir / "station.sgd"
  path.writeRecord(rev3, 1)
  var f = openSeismic(path, keys = true)
  for t in 1 ..< f.len: (f.mindex.keys[t].srcX, f.mindex.keys[t].srcY) = (NaN, NaN)
  let got = f.correlated(path)
  doAssert got.ok, got.failure
  doAssert not got.opened.filePtr[].traceKeys(0).hasSourceXY
  let (estimate, size) = (correlatedBytesEstimate(addr f, SweepLen),
    int64(got.opened.filePtr[].mappedSize))
  doAssert estimate >= size and estimate <= size + int64(f.len * SegdBlockSize),
    "station only: estimated " & $estimate & ", written " & $size
  discard got.opened.close()
  f.close()

proc checkTwoSources(dir, land: string) =
  let path = dir / "two.sgd"
  path.writeRecord(rev3, 1)
  var f = openSeismic(path, keys = true)
  f.moveSource(OriginX)
  f.mindex.keys[f.len - 1].srcX = OriginX + 50
  let got = f.correlated(path)
  doAssert not got.ok and "has one source" in got.failure,
    "two sources among the seismic traces: " & got.failure
  var edits = FileEdits()
  doAssert edits.change(teKilled, [1], true) == 1 # so the record is built from its keys
  let why = f.output(path, land / "two.sgd", OutputOptions(format: ofSegd,
    dropKilled: true), edits)
  doAssert "has one source" in why, "Output of two sources: " & why
  f.close()

# ---------------------------------------------------------------------- Output --

proc fromKeys(f: SeismicFile; dest: string; traces: openArray[int]) =
  ## `traces` of `f` with their keys as they are, by the library's writer alone.
  var w = openSeismicWriter(dest, SegdOutputOptions(sampleIntervalUs: DtMs * 1000,
    numSamples: Record, time: f.traceKeys(0).time))
  for t in traces:
    let k = f.traceKeys(t)
    let x = f.readTraces(t .. t)
    var samples = newSeq[float32](Record)
    for j in 0 ..< Record: samples[j] = x[0, j]
    w.writeTrace(k, samples, channelType = (if k.isSeismic: sctSeismic else: sctOther))
  doAssert w.close().len == 0

proc checkOutput(dir, land: string) =
  let correlation = some(OutputCorrelation(reference: sweep(), referenceDtMs: DtMs))
  for kind in Kind:
    for aux in [1, 3]:
      let what = $kind & ", " & $aux & " auxiliary"
      let path = dir / "output.sgd"
      let dest = land / "made.sgd"
      path.writeRecord(kind, aux)
      # leaving a killed trace out writes the record from its keys
      var edits = FileEdits()
      let kept = toSeq(0 ..< aux + Receivers).filterIt(it != aux)
      doAssert edits.change(teKilled, [aux], true) == 1 # the first seismic trace
      let drop = OutputOptions(format: ofSegd, dropKilled: true)
      var f = openSeismic(path, keys = true)
      let plain = f.output(path, dest, drop, edits)
      doAssert plain == "", what & ", not joined: " & plain
      f.fromKeys(dir / "library.sgd", kept)
      doAssert readFile(dest) == readFile(dir / "library.sgd"),
        what & ": the bytes of a file that was not joined changed"
      removeFile(dest)
      removeFile(dir / "library.sgd")

      f.moveSource(OriginX)
      # the trace left out has another source: it is no source of the record written
      f.mindex.keys[aux].srcX = OriginX + 50
      for opts in [drop, OutputOptions(format: ofSegd, dropKilled: true,
          correlation: correlation)]:
        let label = what & (if opts.correlation.isSome: ", correlated" else: ", plain")
        let why = f.output(path, dest, opts, edits)
        doAssert why == "", label & ": " & why
        var back = openSeismic(dest, keys = true)
        doAssert back.len == kept.len, label
        back.oneSource(f.traceKeys(aux + 1), label)
        back.close()
        removeFile(dest)
      let segy = land / "made.sgy"
      let why = f.output(path, segy, OutputOptions(format: ofSegy))
      doAssert why == "", what & ", to SEG-Y: " & why
      var back = openSeismic(segy, keys = true)
      doAssert back.traceKeys(0).hasSourceXY == f.traceKeys(0).hasSourceXY and
        (kind != rev3 or back.traceKeys(0).srcX == HeaderX),
        what & ": SEG-Y output changed an auxiliary trace's source"
      back.close()
      removeFile(segy)
      f.close()
      removeFile(path)

  block ownPositions:
    # the file's own positions: every trace, the auxiliary one too, has the headers'
    let path = dir / "own.sgd"
    let dest = land / "own.sgd"
    path.writeRecord(rev3, 1)
    var f = openSeismic(path, keys = true)
    let header = f.traceKeys(1)
    f.moveSource(OriginX)
    var edits = FileEdits()
    doAssert edits.change(teKilled, [f.len - 1], true) == 1
    let why = f.output(path, dest, OutputOptions(format: ofSegd, dropKilled: true,
      writeSessionPositions: false), edits)
    doAssert why == "", why
    var back = openSeismic(dest, keys = true)
    back.oneSource(header, "the file's own positions")
    back.close()
    f.close()

  block fromSegy:
    # SEG-Y to SEG-D is built from the keys; SEG-Y to SEG-Y keeps each trace's own source
    let path = dir / "raw.sgy"
    var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    for i in 0 .. Receivers:
      let isAux = i == Receivers
      var k = keysFor(i + 1, isAux)
      k.traceCode = if isAux: 6 else: 1
      (k.srcLine, k.srcPoint) = (NaN, NaN) # SEG-Y has no source line, SEG-D wants both
      if not isAux: k.srcX = OriginX
      w.writeTrace(k, samplesFor(i + 1, isAux))
    doAssert w.close().len == 0
    var f = openSeismic(path, keys = true)
    doAssert f.traceKeys(Receivers).srcX != f.traceKeys(0).srcX
    let segd = land / "from-segy.sgd"
    let why = f.output(path, segd, OutputOptions(format: ofSegd))
    doAssert why == "", "SEG-Y to SEG-D: " & why
    var back = openSeismic(segd, keys = true)
    doAssert back.traceKeys(Receivers).srcX == f.traceKeys(0).srcX
    back.close()
    let segy = land / "from-segy.sgy"
    let again = f.output(path, segy, OutputOptions(format: ofSegy, revision: orSegy21))
    doAssert again == "", "SEG-Y to SEG-Y: " & again
    back = openSeismic(segy, keys = true)
    doAssert back.traceKeys(Receivers).srcX == f.traceKeys(Receivers).srcX,
      "SEG-Y output changed an auxiliary trace's source"
    back.close()
    let copy = f.correlated(path)
    doAssert copy.ok, copy.failure
    doAssert copy.opened.filePtr[].traceKeys(Receivers).srcX == f.traceKeys(Receivers).srcX,
      "the correlated SEG-Y copy changed an auxiliary trace's source"
    discard copy.opened.close()
    f.close()

proc main*() =
  checkFunc()
  withFixtures fx:
    let dir = fx.dir / "jobs"
    let land = fx.dir / "written" # Output refuses a folder that holds an open file
    createDir(dir)
    createDir(land)
    checkJob(dir)
    checkUnit(dir)
    checkStationOnly(dir)
    checkTwoSources(dir, land)
    checkOutput(dir, land)
  echo "trecordsource: ok"

when isMainModule: main()
