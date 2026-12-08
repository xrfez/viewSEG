## Separate binary: the thread sanitizer. The spectrum reader, the inspector
## and the analysis reader copy a correlated view while the caller replaces
## it, and record QC reads one. The view is one immutable body behind a
## handle whose count is atomic.
##
## Seen to fail, then restored: a data race on that count (thread sanitizer:
## the inspector and the spectrum reader against the thread that drops the
## view), and a heap-use-after-free in record QC when the per-row sample
## counts die before the metadata that points at them.
##
## Command, from the clone, cache set in front:
## nim c -r --cc:clang --debugger:native -d:useMalloc -d:noSignalHandler
## --threads:on -d:release --hints:off --warnings:off
## --passC:-fsanitize=thread --passL:-fsanitize=thread tests/tcorrhandle.nim

import std/[os, times]
import parseSEG
import processSEG
import viewSEG/core/[analysis, analysisreader, correlatejobs, correlateread, edits,
  filesystem, inbox, jobs, processing, recordqc, session, spectrumreader]
import viewSEG/core/inspector

const
  DtMs = 2.0
  Record = 400
  SweepLen = 80
  Listen = 320
  RefAux = 2
  Views = 20

proc writeRaw(path: string; sweep: openArray[float32]) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1,
    format: st5, text: @["C01 shared correlated view"]))
  for i in 0 .. RefAux + 2:
    var buf = newSeq[float32](Record)
    let delay = if i == RefAux: 0 else: 8 + 4 * i
    for j in 0 ..< Record:
      let k = j - delay
      if k >= 0 and k < sweep.len: buf[j] = sweep[k]
    var keys = initTraceKeys()
    if i == RefAux:
      (keys.traceCode, keys.status) = (5'i16, tsAuxiliary)
    else:
      (keys.traceCode, keys.status) = (1'i16, tsLive)
    keys.record = 1.0
    keys.channel = float64(i + 1)
    keys.intervalUs = DtMs * 1000.0
    keys.t0Ms = 0.0
    w.writeTrace(keys, buf)
  doAssert w.close().len == 0

proc copyDrop(v: CorrelateView) =
  var c = v
  c = CorrelateView()

proc main*() =
  let dir = getTempDir() / ("tcorrhandle-" & $getCurrentProcessId())
  createDir(dir)
  defer: removeDir(dir)
  let path = dir / "raw.sgy"
  let sweep = linearSweep(8.0, 80.0, float64(SweepLen) * DtMs, DtMs).sweepSamples(float32)
  writeRaw(path, sweep)
  var rawFile = openSeismic(path, keys = true)
  let raw = newSession(path, rawFile)
  defer: discard raw.close()
  var jobs = initJobs()
  defer: jobs.stop()
  let box = initInbox()
  var spectra = newSpectrumReader(box.poster, jobs.holdRelease)
  var headersWin = newInspector(box.poster, jobs.holdRelease)
  var analysis = newAnalysisReader(box.poster, jobs.holdRelease)
  defer:
    spectra.stop()
    headersWin.stop()
    analysis.stop()

  var opened: seq[Session]
  for n in 0 ..< Views:
    let built = initCorrelateView(raw.filePtr, sweep, DtMs, marksOf([RefAux], 0.0))
    doAssert built.refusal.len == 0, built.refusal
    doAssert built.view.listenSamples == Listen
    let view = asCorrelatedView(raw, built.view)
    opened.add view
    let handle = view.correlatedView
    doAssert not handle.isNil and handle == built.view
    doAssert jobs.hold(view.path), "could not hold " & view.path
    spectra.ask SpectrumAsk(id: n, gen: uint64(n), session: n, file: view.filePtr,
      view: handle, path: view.path, size: view.size, traces: @[0, 1])
    doAssert jobs.hold(view.path)
    headersWin.ask InspectRequest(gen: uint64(n), samples: true,
      files: @[InspectFile(file: view.filePtr, path: view.path, session: view.id,
        size: view.size, view: handle)],
      traces: @[InspectTrace(id: 0, trace: 0)])
    doAssert jobs.hold(view.path)
    analysis.ask AnalysisAsk(id: n, gen: uint64(n), view: avEnvelope, file: view.filePtr,
      correlated: handle, path: view.path, size: view.size, traces: @[0, 1])
    for s in opened:
      if not s.isNil: copyDrop(s.correlatedView)
    if n > 0:
      discard opened[n - 1].close()
      opened[n - 1] = nil

  var placed: Placed
  let last = opened[^1]
  doAssert jobs.hold(last.path)
  let id = jobs.submit(JobSpec(title: "Check the view", lane: jlBackground, auto: true,
    reads: @[last.path]), recordQcWork(last.filePtr, last.path, SessionId(1), 0, 0,
    0 ..< last.len, rdSource, nil, "", tmAuto, placed, true, newSeq[FilterEntry](),
    newSeq[int](), newSeq[ShiftEntry](), NoiseWork(), box.poster, last.correlatedView))
  var gotSpectrum, gotQc = false
  var windowLen = 0
  let until = getTime() + initDuration(seconds = 30)
  while getTime() < until and not (gotSpectrum and gotQc):
    copyDrop(last.correlatedView)
    var got: seq[Msg]
    box.drainInto(got)
    for m in got:
      if m.kind == mkSpectrum and m.spectrum.windowLen == Listen:
        windowLen = m.spectrum.windowLen
        gotSpectrum = true
      elif m.kind == mkRecordQc and not m.qcGeometryOnly:
        gotQc = true
  var st = jobs.info(id)
  while getTime() < until and (st.isNone or st.get.state notin {jsDone, jsFailed, jsCancelled}):
    sleep 5
    st = jobs.info(id)
  let why = if st.isSome: st.get.error else: "no job"
  doAssert st.isSome and st.get.state == jsDone, "the record check failed: " & why
  doAssert gotSpectrum and windowLen == Listen, "no listen-time spectrum arrived"
  doAssert gotQc, "the record check did not arrive"
  discard last.close()
  echo "tcorrhandle: ok"

when isMainModule:
  main()
