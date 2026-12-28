## A window's words are those of the picture it shows: the title, the line under the
## controls, the identity line a user copies and the FFT's line read what came back with the
## answer on show (`AnalysisResult.pick`, `Spectrum.pick`). An answer that is awaited adds
## "working it out..." ("updating..." in an FFT window) and nothing else, and a pick dropped
## because its file closed leaves nothing of itself behind. The records are
## `utils/lastrecords`', the sweeps `utils/sigfiles`'.
##
## Seen to fail: with the title and the identity line reading the window's own sweep and
## file, "the title names the sweep awaited"; with the closed pick's fields left as they
## were (`dropPick` without `backTo`), "the closed sweep left its facts"; with the line
## reading the window's own reversals, "the line of two records"; with the sentence on a
## lacking trace read from the window, "the sentence of the record awaited" and "the FFT's
## sentence of the record awaited"; with a pick that differs in that sentence alone not
## asked again (`sameWords` in `repick`, in `repickSpectrum`, the comparison in
## `followLive`), "Esc left the sentence", "Esc left the FFT's sentence" and "Esc left the
## live panel's sentence"; with a window that shows no answer not named for what it asks
## (`askPlot`, `askSpectrum`), "a new window is not named for its trace" and "a new FFT
## window is not named for its trace"; with the reader not handing the pick back, "a new
## window lost its name with the answer"; with a window that says a problem itself not
## saying it again when the sentence alone changed (`blockPlot`, `blockSpectrum`), "Esc left
## an empty window's sentence" and "Esc left an empty FFT window's sentence"; with an
## agent's report reading the window's own traces, "an agent read the traces awaited" and
## "an agent read the FFT's traces awaited"; with the sweep it reports read from the
## window, "an agent read the sweep awaited".

import std/[assertions, json, strutils]
import viewSEG/core/[edits, panels, selection, state]
import viewSEG/remote/tools
import viewSEG/view/spectrumview
import utils/[fixtures, lastrecords, sigfiles, waiting]

const Working = " · working it out..."

proc sweeps() =
  ## A Vibrator window on a sweep; the plot shows the next sweep, which closes before its
  ## answer comes.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    let first = datFile(fx.dir, "a.dat")
    var later = SynthDat(samples: 12000)
    (later.trigger.hour, later.trigger.minute) = (9, 55)
    let second = datFile(fx.dir, "b.dat", later)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
    doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut)
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[st.sessions[0].base])
    template plot: untyped = st.plots[0]
    doAssert st.settle(plot.result.plots.len > 0 and not plot.waiting), plot.result.problem
    let (title, line, copy, asked) = (plot.title, plot.headLine, plot.identityCopy, plot.pickOf)
    doAssert "a.dat" in title and title.endsWith("04:05:06.789"),
      "a new window lost its name with the answer: " & title
    doAssert copy.startsWith("a.dat · 2001-02-03 04:05:06.789 UTC"), copy

    st.apply Command(kind: ckShowFile, panel: MainPanel, path: second)
    doAssert st.settle(plot.waiting and plot.file == "b.dat"), "the window did not follow"
    doAssert plot.sweep.clockOf == "09:55:06.789", plot.sweep.clockOf
    doAssert plot.title == title, "the title names the sweep awaited: " & plot.title
    doAssert plot.identityCopy == copy, "the title names the sweep awaited: " & plot.identityCopy
    doAssert plot.headLine == line & Working, plot.headLine
    let seen = parseJson(parseJson(st.stateReport(Frontend(),
      """{"parts": ["plots"]}"""))["content"][0]["text"].getStr)["plots"][0]
    doAssert seen["sweep"]["copyLine"].getStr == copy and
      "04:05:06.789" in seen["sweep"]["triggerUtc"].getStr,
      "an agent read the sweep awaited: " & $seen["sweep"]

    st.apply Command(kind: ckClose, file: st.onShow.id)
    doAssert st.settle(st.jobs.active.len == 0)
    discard st.drainInbox()
    doAssert not plot.waiting and plot.title == title and plot.headLine == line and
      plot.identityCopy == copy, "the closed sweep renamed the picture: " & plot.title
    doAssert plot.pickOf == asked, "the closed sweep left its facts: " & plot.sweep.clockOf &
      ", " & plot.file & ", " & $plot.traces

proc reversedTrace() =
  ## An envelope of a reversed trace; the plot shows the next record, whose trace is not
  ## reversed, and the file closes before the answer comes.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: pilotRecordsSegy(fx.dir))
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == PilotSeismic)
    let trace = st.at(0, 2)
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, on: true, edited: @[trace])
    st.apply Command(kind: ckSelect, traces: @[trace], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
    st.apply Command(kind: ckSpectrum)
    template plot: untyped = st.plots[0]
    template fft: untyped = st.spectra[1]
    doAssert "trace 3 · FFID 1" in plot.title, "a new window is not named for its trace: " &
      plot.title
    doAssert "trace 3 · FFID 1" in fft.title, "a new FFT window is not named for its trace: " &
      fft.title
    doAssert st.settle(plot.result.plots.len > 0 and not plot.waiting and not fft.waiting)
    let (title, line, fftTitle) = (plot.title, plot.headLine, fft.title)
    doAssert "trace 3 · FFID 1" in title and "trace 3 · FFID 1" in fftTitle,
      "a new window lost its name with the answer: " & title & ", " & fftTitle
    doAssert "Trace 3: reversed" in line, line

    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert plot.waiting and plot.traces == @[st.at(1, 2)] and plot.reversed.len == 0
    doAssert plot.headLine == line & Working, "the line of two records: " & plot.headLine
    doAssert plot.title == title and fft.title == fftTitle, plot.title & ", " & fft.title
    block: # an agent reads the same: the traces, file, record and filters of the numbers
      let seen = parseJson(parseJson(st.stateReport(Frontend(),
        """{"parts": ["plots", "spectra"]}"""))["content"][0]["text"].getStr)
      doAssert seen["plots"][0]["waiting"].getBool and seen["spectra"][1]["waiting"].getBool
      doAssert seen["plots"][0]["traces"] == %[trace],
        "an agent read the traces awaited: " & $seen["plots"][0]["traces"]
      doAssert seen["spectra"][1]["traces"] == %[trace] and
        seen["spectra"][1]["traceCount"].getInt == 1 and
        seen["spectra"][1]["record"].getStr in fftTitle,
        "an agent read the FFT's traces awaited: " & $seen["spectra"][1]["traces"] & ", " &
          seen["spectra"][1]["record"].getStr

    st.apply Command(kind: ckClose, file: st.onShow.id)
    doAssert st.settle(st.jobs.active.len == 0)
    discard st.drainInbox()
    doAssert not plot.waiting and plot.headLine == line, "the closed record renamed the " &
      "curves: " & plot.headLine
    doAssert plot.traces == @[trace] and plot.reversed == @[2],
      "the closed record left its facts: " & $plot.traces & ", " & $plot.reversed

proc lackingTrace() =
  ## The sentence on a trace the record lacks is said of the picture it was asked with.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == Channels)
    st.giveStations()
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 0)], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram)
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    st.apply Command(kind: ckSpectrumPanel, onScreen: true)
    template plot: untyped = st.plots[0]
    template fft: untyped = st.spectra[1]
    template live: untyped = st.spectra[0]
    template idle: untyped = not (plot.waiting or fft.waiting or live.waiting)

    # station 101, which the third record lacks
    st.goesTo(2)
    doAssert st.settle(idle and NotHere in plot.headLine and NotHere in fft.summaryText and
      NotHere in live.summaryText), plot.headLine & "; " & fft.summaryText
    let (line, fftLine, fftTitle) = (plot.headLine, fft.summaryText, fft.title)
    # back to the record that has it: until its answer comes each line is the old picture's
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 0)
    doAssert plot.waiting and fft.waiting and plot.missingSelection.len == 0 and
      fft.missingSelection.len == 0
    doAssert plot.headLine == line & Working,
      "the sentence of the record awaited: " & plot.headLine
    doAssert fft.summaryText == fftLine & " · updating..." and fft.title == fftTitle,
      "the FFT's sentence of the record awaited: " & fft.summaryText & ", " & fft.title
    doAssert st.settle(idle and NotHere notin plot.headLine & fft.summaryText &
      live.summaryText), "the sentence stayed: " & plot.headLine

    # Esc where the record lacks the trace: the traces stay, the sentence goes
    st.goesTo(2)
    doAssert st.settle(idle and NotHere in plot.headLine and NotHere in fft.summaryText and
      NotHere in live.summaryText)
    let (traces, fftTraces) = (plot.traces, fft.traces)
    st.apply Command(kind: ckClearSelection)
    doAssert st.settle(idle)
    doAssert plot.traces == traces and fft.traces == fftTraces
    doAssert NotHere notin plot.headLine, "Esc left the sentence: " & plot.headLine
    doAssert NotHere notin fft.summaryText, "Esc left the FFT's sentence: " & fft.summaryText
    doAssert NotHere notin live.summaryText,
      "Esc left the live panel's sentence: " & live.summaryText

proc emptyPlot() =
  ## Windows of an Aux plot that shows no trace say so, with the sentence on the auxiliary
  ## channel its record lacks; Esc takes the sentence and leaves the rest.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: pilotRecordsSegy(fx.dir))
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == PilotSeismic)
    st.apply Command(kind: ckAuxWindow, onScreen: true)
    let k = st.auxIndex
    doAssert st.settle(st.panels[k].shown == @[5, 6])
    let panel = st.panels[k].id
    let pilot = @[st.at(0, 6)]
    st.apply Command(kind: ckSelect, traces: pilot, mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotOf: panel, plotTraces: pilot)
    st.apply Command(kind: ckSpectrum, spectrumOf: panel, spectrumTraces: pilot)
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 3)
    doAssert st.settle(st.panels[k].laidOut and st.panels[k].shown.len == 0)
    doAssert NotHere in st.plots[0].headLine and NotHere in st.spectra[1].summaryText
    let (problem, fftProblem) = (st.plots[0].result.problem, st.spectra[1].spectrum.problem)
    st.apply Command(kind: ckClearSelection)
    doAssert st.plots[0].result.problem == problem and
      st.spectra[1].spectrum.problem == fftProblem and problem.len > 0 and fftProblem.len > 0
    doAssert NotHere notin st.plots[0].headLine,
      "Esc left an empty window's sentence: " & st.plots[0].headLine
    doAssert NotHere notin st.spectra[1].summaryText,
      "Esc left an empty FFT window's sentence: " & st.spectra[1].summaryText

proc main*() =
  ## Check that every line names the picture on show, also while another is awaited and
  ## after its file closed.
  sweeps()
  reversedTrace()
  lackingTrace()
  emptyPlot()

when isMainModule: main()
