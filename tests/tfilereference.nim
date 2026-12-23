## "This record's recorded reference": the record's trace with the vibrator reference code
## (21) as the reference of a cross-correlation and an envelope, chosen in the window,
## nothing stored in the archive. It is never chosen by itself: with no project
## reference a correlation still says "No reference is chosen" until the choice is
## made.
##
## - correlation on the baseplate trace: no reference chosen at first; with
##   `fileReference` it draws, against "This record's recorded reference (FFID 1,
##   auxiliary trace 1)";
## - envelope: its phase against the reference is the reference trace's, named so;
## - the same choice on a second record whose reference is auxiliary trace 2 names
##   that trace, on a cross-correlation and an envelope;
## - the same choice on a record without the code says why and draws nothing;
## - `hasFileReference` and `vibReferencePlace` find the trace.
##
## Seen to fail: with `chosenReferenceFor` ignoring `fileReference`, the correlation
## still said "No reference is chosen".
## With the old whole-record message, the trace 65 case failed to report the scan limit.
## Broken to see it fail: the length condition of `noFileReference` forced to "first 64" (the
## 4-trace record failed), and the option row's whyNot put back to its own sentence (the
## trace 65 record failed). With the bar left as the kind only, the correlation and the
## envelope still said "This record's recorded reference" and "This record's aux reference".
##
## Writing the name on request showed FFID 9 over both FFID 8 results. Keeping it on
## close left FFID 9 under the project's reference after the request was refused.

import std/[assertions, json, os, strutils]
import parseSEG
import viewSEG/core/[analysis, explain, optiondocs, plotdocs, references, state]
import utils/[fixtures, vibfiles, waiting]
from viewSEG/remote/tools import stateReport
from viewSEG/remote/toolargs import Frontend

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc answered(st: AppState; w: int): bool =
  not st.plots[w].waiting and st.plots[w].result.gen > 0 and
    st.plots[w].result.gen == st.plots[w].asked

proc shownReference(st: AppState; w: int): string =
  if st.plots[w].view == avCorrelation: st.correlationRow(st.plots[w], cwReference).value
  else: st.envelopeRow(st.plots[w], eoReference).value

proc expectOwnReference(st: AppState; w: int; full: string) =
  ## The bar and Explain name `full`, and no reader appends the record and trace again.
  doAssert st.plots[w].reference == full, st.plots[w].reference
  doAssert st.shownReference(w) == full, st.shownReference(w)
  doAssert full & " (" notin st.plots[w].reference
  let n = max(st.plots[w].result.plots.len, 1)
  var named = false
  for pane in 0..<n:
    let explained = st.explainPane(st.plots[w], pane)
    doAssert full & " (" notin explained, explained
    if "Against the reference " & full in explained: named = true
  doAssert named, st.explainWindow(st.plots[w])
  if st.plots[w].view == avCorrelation and st.plots[w].result.plots.len > 0:
    let title = st.plots[w].result.plots[0].title
    doAssert title == "How well each trace matches " & full & ", by time shift", title
    doAssert full & " (" notin title

proc agentReference(st: AppState; w: int): string =
  let read = parseJson(parseJson(st.stateReport(Frontend(),
    """{"parts":["plots"]}"""))["content"][0]["text"].getStr)
  result = read["plots"][w]["reference"].getStr

proc main*() =
  withFixtures fx:
    var st = initAppState()
    let path = fx.vibFourSegy()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(0))
    doAssert st.plots[0].result.problem == NoReferenceChosen, st.plots[0].result.problem
    doAssert not st.plots[0].params.fileReference, "chosen by itself"
    doAssert st.hasFileReference(0)
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem.len == 0 and
      st.plots[0].result.plots.len > 0), st.plots[0].result.problem
    const recorded = "This record's recorded reference (FFID 1, auxiliary trace 1)"
    st.expectOwnReference(0, recorded)
    doAssert st.agentReference(0) == recorded, st.agentReference(0)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(1))
    var q = st.plots[1].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1) and st.plots[1].result.problem.len == 0),
      st.plots[1].result.problem
    st.expectOwnReference(1, recorded)
    doAssert st.agentReference(1) == recorded, st.agentReference(1)
    doAssert st.plots[1].result.problem == "", st.plots[1].result.problem
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[base])
    doAssert st.settle(st.answered(2))
    doAssert st.vibReferencePlace(2) == 0
    # the file decides the name, the same for its one-trace and its four-trace window
    doAssert st.vibRefWords(st.plots[0]) == "the recorded reference"
    doAssert st.vibRefWords(st.plots[2]) == "the recorded reference"
    discard st.shutdown()

  withFixtures seismic:
    # a seismic record with an auxiliary trace of code 21: the aux reference, in a window of
    # one seismic trace and in a window of the four auxiliary traces alike. Seen to fail
    # with the name taken from the window (the four auxiliary traces read "recorded").
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: seismic.vibLongSegy())
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 4])
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
      plotTraces: @[base, base + 1, base + 2, base + 3])
    doAssert st.vibRefWords(st.plots[0]) == "the aux reference"
    doAssert st.vibRefWords(st.plots[1]) == "the aux reference"
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem.len == 0),
      st.plots[0].result.problem
    const aux = "This record's aux reference (FFID 6, auxiliary trace 1)"
    st.expectOwnReference(0, aux)
    doAssert st.agentReference(0) == aux, st.agentReference(0)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 4])
    doAssert st.settle(st.answered(2))
    var q = st.plots[2].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[2].id, plotParams: q)
    doAssert st.settle(st.answered(2) and st.plots[2].result.problem.len == 0),
      st.plots[2].result.problem
    st.expectOwnReference(2, aux)
    doAssert st.agentReference(2) == aux, st.agentReference(2)
    discard st.shutdown()

  withFixtures other:
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: other.vibPlainSegy())
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(0))
    doAssert not st.hasFileReference(0)
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem == noFileReference(4)),
      st.plots[0].result.problem
    let row = st.fileReferenceRow(AnalysisWindow(id: st.plots[0].id), "correlation", true, "")
    doAssert row.whyNot == "None of this record's traces has trace identification code 21 " &
      "(the vibrator reference).", row.whyNot
    discard st.shutdown()
  withFixtures late:
    let path = late.dir / "late-reference.sgy"
    var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
    var keys = initTraceKeys()
    (keys.record, keys.intervalUs, keys.t0Ms) = (1.0, 1000.0, 0.0)
    (keys.traceCode, keys.status) = (1'i16, tsLive)
    let samples = [1'f32, -1, 0.5, 0]
    for channel in 1..64:
      keys.channel = float64(channel)
      writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (65.0, 21'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    let log = writer.close()
    doAssert log.len == 0, $log

    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base, base + 64])
    doAssert st.settle(st.answered(0))
    doAssert st.vibReferencePlace(0) == 1
    doAssert not st.hasFileReference(0)
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem != NoReferenceChosen)
    let problem = st.plots[0].result.problem
    doAssert problem == "None of this record's first 64 traces has trace identification code 21 " &
      "(the vibrator reference).", problem
    let row = st.fileReferenceRow(AnalysisWindow(id: st.plots[0].id), "correlation", true, "")
    doAssert row.whyNot == problem, row.whyNot
    discard st.shutdown()
  withFixtures second:
    # the reference is the second auxiliary trace, so the bar cannot be a fixed "trace 1"
    let path = second.dir / "aux-trace-two.sgy"
    var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
    var keys = initTraceKeys()
    (keys.record, keys.intervalUs, keys.t0Ms) = (8.0, 2000.0, 0.0)
    let samples = [1'f32, -1, 0.5, 0]
    (keys.channel, keys.traceCode, keys.status) = (1.0, 19'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (2.0, 21'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (3.0, 1'i16, tsLive)
    writer.writeTrace(keys, samples)
    keys.record = 9
    (keys.channel, keys.traceCode, keys.status) = (1.0, 21'i16, tsAuxiliary)
    writer.writeTrace(keys, samples)
    (keys.channel, keys.traceCode, keys.status) = (2.0, 1'i16, tsLive)
    writer.writeTrace(keys, samples)
    let log = writer.close()
    doAssert log.len == 0, $log
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let base = st.sessions[0].base
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 2])
    doAssert st.settle(st.answered(0))
    var p = st.plots[0].params
    p.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert st.settle(st.answered(0) and st.plots[0].result.problem.len == 0 and
      st.plots[0].result.plots.len > 0), st.plots[0].result.problem
    const auxTwo = "This record's aux reference (FFID 8, auxiliary trace 2)"
    st.expectOwnReference(0, auxTwo)
    doAssert st.agentReference(0) == auxTwo, st.agentReference(0)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 2])
    doAssert st.settle(st.answered(1))
    var q = st.plots[1].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1) and st.plots[1].result.problem.len == 0),
      st.plots[1].result.problem
    st.expectOwnReference(1, auxTwo)
    doAssert st.agentReference(1) == auxTwo, st.agentReference(1)
    const auxOne = "This record's aux reference (FFID 9, auxiliary trace 1)"
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.plots[0].waiting and st.plots[1].waiting
    for w in 0..1:
      st.expectOwnReference(w, auxTwo)
      doAssert st.agentReference(w) == auxTwo
    doAssert st.settle(st.answered(0) and st.answered(1))
    for w in 0..1:
      st.expectOwnReference(w, auxOne)
      doAssert st.agentReference(w) == auxOne
    q.fileReference = false
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.plots[1].waiting
    st.expectOwnReference(1, auxOne)
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1))
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, plotTraces: @[base + 4],
      plotParams: p)
    doAssert st.plots[2].waiting
    doAssert st.agentReference(2) == ""
    doAssert st.shownReference(2) == ProjectReferencePrefix & "none"
    st.apply Command(kind: ckClose, file: st.sessions[0].id)
    doAssert st.settle(st.sessions.len == 0)
    p.fileReference = false
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p)
    doAssert "is not open any more, or busy: it shows what it had." in st.log[st.log.len - 1].text
    for w in 0..2:
      doAssert st.agentReference(w) == "", st.agentReference(w)
      doAssert st.plots[w].result.plots.len == 0
    doAssert st.shownReference(0) == ProjectReferencePrefix & "none"
    doAssert st.shownReference(1) == ""
    discard st.shutdown()
  echo "tfilereference: ok"

when isMainModule:
  main()
