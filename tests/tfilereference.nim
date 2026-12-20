## "This record's recorded reference": the record's trace with the vibrator reference code
## (21) as the reference of a cross-correlation and an envelope, chosen in the window,
## nothing stored in the archive. It is never chosen by itself: with no project
## reference a correlation still says "No reference is chosen" until the choice is
## made.
##
## - correlation on the baseplate trace: no reference chosen at first; with
##   `fileReference` it draws, against "This record's recorded reference";
## - envelope: its phase against the reference is the reference trace's, named so;
## - the same choice on a record without the code says why and draws nothing;
## - `hasFileReference` and `vibReferencePlace` find the trace.
##
## Seen to fail: with `chosenReferenceFor` ignoring `fileReference`, the correlation
## still said "No reference is chosen".
## With the old whole-record message, the trace 65 case failed to report the scan limit.
## Broken to see it fail: the length condition of `noFileReference` forced to "first 64" (the
## 4-trace record failed), and the option row's whyNot put back to its own sentence (the
## trace 65 record failed).

import std/[assertions, os]
import parseSEG
import viewSEG/core/[analysis, optiondocs, plotdocs, references, state]
import utils/[fixtures, vibfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc answered(st: AppState; w: int): bool =
  not st.plots[w].waiting and st.plots[w].result.gen > 0 and
    st.plots[w].result.gen == st.plots[w].asked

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
    doAssert st.plots[0].reference == "This record's recorded reference", st.plots[0].reference
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[base + 1])
    doAssert st.settle(st.answered(1))
    var q = st.plots[1].params
    q.fileReference = true
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[1].id, plotParams: q)
    doAssert st.settle(st.answered(1) and st.plots[1].reference ==
        "This record's recorded reference"),
      st.plots[1].result.problem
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
    doAssert st.settle(st.answered(0) and st.plots[0].reference.len > 0)
    doAssert st.plots[0].reference == "This record's aux reference", st.plots[0].reference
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
  echo "tfilereference: ok"

when isMainModule:
  main()
