## The windows that follow the plot stay on the traces selected last (`core/app/lasttraces`)
## while it goes through records: a Spectrogram, an envelope, an FFT window and the live
## Spectrum panel; an f-k keeps taking the record. Their line names a trace the record lacks
## and loses the words when it is back. A new window with nothing selected opens on them; one
## opened on a trace named writes nothing. The records are `utils/lastrecords`'.
##
## Reusing a hover from the preceding record lost the matches. Sorting the selected ids
## on open changed the first trace. Counting remembered traces for every view filled an
## empty f-k on Esc. Naming a pending pick or keeping it on close renamed the old curves.
## Without the generation limits a queued reply replaced the displayed answer.
## With the live panel taking nothing asked before its traces moved (`followLive`), "the
## live panel dropped a newer answer".
## Seen to fail: with the Spectrogram alone following (`FollowsLast`), "the envelope: wanted
## @[35]"; with an f-k following too, "the f-k left the record"; with the FFT windows and the
## live panel not reading the answer (`liveTraces`), "the FFT window: wanted @[35]"; with
## the windows not asking again when only what is looked for changed (`pickLast`), "Esc left
## the new window on the trace"; with the sentence not taken by the FFT window or the live panel,
## "the FFT window does not name the station" and "the live panel does not name the station";
## with an FFT window not asking again when only what is looked for changed
## (`spectrumMoved`), "Esc left the new FFT window on its traces"; with a new window not
## offered the traces selected last, "New plot did not open on the traces selected last" and
## "a new FFT window did not open on the traces selected last"; with a trace looked for
## among the traces its plot shows alone (`findIn`), "the auxiliary trace clicked, the live
## panel: wanted @[6]", and with that assertion skipped, "the next record has the channel,
## the Spectrogram: wanted @[13]". The same restriction lost the correlation pilot.
## Without the record pass a hidden kill left its window in the next record, and sorting
## lost the pilot. Skipping records with an empty order lost the missing channel in Aux.
## With a new FFT window taking the file's selection, or any new window that follows stamped
## as picked, "a new window" and "a new FFT"; with a new f-k taking the file's selection, or
## left unstamped, "a new f-k took a selection of another record"; with new windows taking the
## record's selection, "a new window took a trace its plot hides", and the same of an FFT
## window; with new windows left unstamped when no trace is looked for, "a new window after
## Esc does not ask for a click", and the same of an FFT window; with `keepSelected` after a
## refused select, "a refused select forgot the traces selected last". With a Spectrogram
## not asked for the traces selected last (`repick`), "a step with a trace selected last:
## wanted @[35]"; with a new one taking the plot's first trace whatever is looked for
## (`openPlot`), "a new Spectrogram took the plot's first trace".

import std/[assertions, os, strutils]
import viewSEG/core/[edits, panels, selection, state, survey]
from viewSEG/core/flows/plots import takeAnalysis
from viewSEG/core/flows/fftwindows import takeSpectrum
import viewSEG/view/spectrumview
import utils/[chosenref, fixtures, lastrecords, waiting]

proc plotOf(st: AppState; view: AnalysisView): int =
  ## The first window of `view`.
  result = -1
  for w in 0..<st.plots.len:
    if st.plots[w].view == view: return w

proc stays(st: var AppState; view: AnalysisView; want: seq[int]; why: string) =
  ## Waits until the first window of `view` is of `want`.
  let w = st.plotOf(view)
  doAssert st.settle(st.plots[w].traces == want and not st.plots[w].waiting),
    why & ": " & $st.plots[w].traces & " (" & st.plots[w].headLine & "), wanted " & $want

proc fftStays(st: var AppState; w: int; want: seq[int]; why: string) =
  ## Waits until `spectra[w]` (0: the live panel) is of `want`.
  doAssert st.settle(st.spectra[w].traces == want and not st.spectra[w].waiting),
    why & ": " & $st.spectra[w].traces & " (" & st.spectra[w].summaryText & "), wanted " & $want

proc allStay(st: var AppState; want: seq[int]; why: string) =
  st.stays(avSpectrogram, want, why & ", the Spectrogram")
  st.stays(avEnvelope, want, why & ", the envelope")
  st.fftStays(1, want, why & ", the FFT window")
  st.fftStays(0, want, why & ", the live panel")

proc windowsStay() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    let path = fx.surveySegy()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == Channels)
    st.giveStations()

    # station 112 of the first record, and the windows of it
    let clicked = st.at(0, 11)
    st.apply Command(kind: ckSelect, traces: @[clicked], mode: smReplace)
    for view in [avSpectrogram, avEnvelope, avFk]:
      st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: view)
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    st.apply Command(kind: ckSpectrumPanel, onScreen: true)
    doAssert st.plots.len == 3 and st.spectra.len == 2
    st.allStay(@[clicked], "the trace clicked")
    st.stays(avFk, st.wholeRecord(0), "an f-k of one trace takes the record")

    st.goesTo(1)
    st.allStay(@[st.at(1, 11)], "no stations: the same channel")
    st.stays(avFk, st.wholeRecord(1), "the f-k left the record")
    doAssert NotHere notin st.plots[st.plotOf(avSpectrogram)].headLine
    doAssert st.selection.selectedCount == 1 and clicked in st.selection.selected,
      "a record shown changed the selection"
    st.goesTo(2)
    st.allStay(@[st.at(2, 10)], "the station became its channel")
    st.goesTo(0)
    st.allStay(@[clicked], "back in its own record")

    # station 101, which the third record lacks: each window says so and shows what it
    # shows with nothing selected
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 0)], mode: smReplace)
    st.allStay(@[st.at(0, 0)], "the new click")
    st.goesTo(2)
    const Lacks = "station 1 101 " & NotHere & ": "
    st.stays(avSpectrogram, @[st.at(2, 0)], "a record without the station shows its first trace")
    st.stays(avEnvelope, @[st.at(2, 0)], "an envelope of the first trace")
    doAssert st.plots[st.plotOf(avSpectrogram)].headLine.startsWith(Lacks & "trace "),
      st.plots[st.plotOf(avSpectrogram)].headLine
    doAssert st.plots[st.plotOf(avEnvelope)].headLine.startsWith(Lacks),
      st.plots[st.plotOf(avEnvelope)].headLine
    doAssert NotHere notin st.plots[st.plotOf(avFk)].headLine, "the f-k names a trace it never took"
    doAssert st.settle(st.spectra[1].traces.len == Channels and not st.spectra[1].waiting and
      st.spectra[0].traces.len == Channels and not st.spectra[0].waiting),
      "the spectra of a record without the station are of the traces in view"
    doAssert st.spectra[1].summaryText.startsWith(Lacks),
      "the FFT window does not name the station: " & st.spectra[1].summaryText
    doAssert st.spectra[0].summaryText.startsWith(Lacks),
      "the live panel does not name the station: " & st.spectra[0].summaryText
    # windows opened here do as the older ones: not the record left, and the sentence
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram)
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    doAssert st.settle(st.plots[^1].traces == @[st.at(2, 0)] and
      st.plots[^1].headLine.startsWith(Lacks)), "a new window: " & st.plots[^1].headLine
    doAssert st.settle(st.spectra[^1].traces.len == Channels and
      st.spectra[^1].summaryText.startsWith(Lacks)), "a new FFT: " & st.spectra[^1].summaryText
    # an f-k or a Vibrator window does not follow those traces: it asks for a click
    for view in [avFk, avVibrator]:
      st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: view)
      doAssert st.plots[^1].view == view and st.plots[^1].traces.len == 0 and
        st.plots[^1].result.problem == awaitingWords(view),
        "a new " & $view & " took a selection of another record: " & $st.plots[^1].traces
    st.goesTo(1)
    st.allStay(@[st.at(1, 0)], "the record after a miss has it again")
    doAssert NotHere notin st.plots[st.plotOf(avSpectrogram)].headLine & st.spectra[1].summaryText &
      st.spectra[0].summaryText, "the sentence of the record left stayed"

    # Esc: nothing is looked for
    st.apply Command(kind: ckClearSelection)
    st.goesTo(2)
    st.stays(avSpectrogram, @[st.at(2, 0)], "Esc left the window on the trace")
    doAssert NotHere notin st.plots[st.plotOf(avSpectrogram)].headLine, "Esc left the sentence"
    doAssert st.settle(st.spectra[1].traces.len == Channels), "Esc left the FFT window on the trace"
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avEnvelope)
    doAssert st.plots[^1].traces.len == 0 and
      st.plots[^1].result.problem == awaitingWords(avEnvelope),
      "a new window after Esc does not ask for a click: " & $st.plots[^1].traces
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    doAssert st.spectra[^1].traces.len == 0 and st.spectra[^1].chosen == soNothing,
      "a new FFT window after Esc does not ask for a click: " & $st.spectra[^1].traces

proc oneTrace() =
  ## A Spectrogram opened with nothing selected, which takes one trace of the plot's own
  ## choice, and the traces selected last, together: selected last comes first.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == Channels)
    st.giveStations()
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram)
    st.stays(avSpectrogram, @[st.at(0, 0)], "nothing ever selected")
    template line: untyped = st.plots[0].headLine

    # a step with a trace selected last: that trace, in an old window and in a new one
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 11)], mode: smReplace)
    st.stays(avSpectrogram, @[st.at(0, 11)], "the trace clicked")
    st.goesTo(1)
    st.stays(avSpectrogram, @[st.at(1, 11)], "a step with a trace selected last")
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram)
    doAssert st.settle(st.plots[1].traces == @[st.at(1, 11)] and not st.plots[1].waiting),
      "a new Spectrogram took the plot's first trace: " & $st.plots[1].traces
    # a kill of it: found, and said to be left out; the plot's choice is not made instead
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
      edited: @[st.at(1, 11)])
    doAssert st.settle("1 left out" in line and not st.plots[0].waiting), line
    doAssert st.plots[0].traces == @[st.at(1, 11)], "a kill of the trace selected last: " & line

    # Esc: the plot's own choice again
    st.apply Command(kind: ckClearSelection)
    st.stays(avSpectrogram, @[st.at(1, 0)], "Esc with a trace selected last")

    # a step to a record without it: the plot's first trace, and the line names the one
    # lacking; a kill of that first trace makes the plot's choice again
    st.goesTo(0)
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 0)], mode: smReplace)
    st.goesTo(2)
    const Lacks = "station 1 101 " & NotHere & ": "
    st.stays(avSpectrogram, @[st.at(2, 0)], "a step to a record without the trace")
    doAssert line.startsWith(Lacks & "trace "), line
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
      edited: @[st.at(2, 0)])
    st.stays(avSpectrogram, @[st.at(2, 1)], "a kill of the plot's own choice")
    doAssert line.startsWith(Lacks & "trace "), line

proc newWindows() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    let path = fx.surveySegy()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == Channels)
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 1), st.at(0, 2)], mode: smReplace)

    # a window opened on a trace named, never selected, writes nothing: the live panel and
    # the windows opened before keep what they are of
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram,
      plotTraces: @[st.at(0, 9)])
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[st.at(0, 9)])
    doAssert st.plots.len == 1 and st.spectra.len == 2 and st.lastTracesKept == 2,
      "a window opened on a trace wrote the traces selected last: " & $st.lastTracesKept

    # another file, no pointer, nothing selected in it: a new window opens on the traces
    # selected last (no stations: channels 2 and 3)
    let other = fx.dir / "other.sgy"
    copyFile(path, other)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
    doAssert st.settle(st.mainView.layers.len > 0 and st.onShow.path == other and
      st.mainView.shown.len == Channels)
    let g = st.mainView.layers[0].source.gather
    let want = @[st.at(g, 1), st.at(g, 2)]
    st.apply Command(kind: ckSelectPoints, origin: coAgent,
      points: @[PointRef(layer: SurveyLayerId(99))])
    doAssert st.lastTracesKept == 2, "a refused select forgot the traces selected last"
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avEnvelope)
    doAssert st.plots.len == 2
    doAssert st.settle(st.plots[1].traces == @[want[0]]),
      "New plot did not open on the traces selected last: " & $st.plots[1].traces
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    doAssert st.spectra.len == 3
    st.fftStays(2, want, "a new FFT window did not open on the traces selected last")
    # the windows keep those traces until the pick changes: Esc changes it, with nothing
    # selected at all (the file left took its selection along)
    doAssert st.selection.selectedCount == 0, "the file left kept its selection"
    for view in [avFk, avVibrator]:
      st.apply Command(kind: ckOpenPlot, plotView: view)
      doAssert st.plots[^1].result.awaiting
    st.apply Command(kind: ckClearSelection)
    for w in 2..3:
      doAssert st.plots[w].result.awaiting and st.plots[w].traces.len == 0,
        "Esc filled " & $st.plots[w].view
    doAssert st.settle(st.plots[1].traces == @[st.at(g, 0)]),
      "Esc left the new window on the trace: " & $st.plots[1].traces
    doAssert st.settle(st.spectra[2].traces.len == Channels and not st.spectra[2].waiting),
      "Esc left the new FFT window on its traces: " & $st.spectra[2].traces

proc openPilots(st: var AppState; dir: string) =
  let path = pilotRecordsSegy(dir)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.mainView.shown.len == PilotSeismic and not st.editsChecking(path))

proc pilotStays() =
  ## An auxiliary trace selected last and windows opened from the Seismic window, whose plot
  ## shows the seismic traces alone, the Aux window closed: a trace is looked for in the
  ## record, so they stay on the auxiliary channel and name it where a record lacks it.
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
    proc shows(st: var AppState; gather: int) =
      st.apply Command(kind: ckGather, panel: MainPanel, gather: gather)
      doAssert st.settle(st.mainView.layers[0].source.gather == gather and
        st.mainView.shown.len == PilotSeismic), "record " & $gather
    proc seismicOf(st: AppState; gather: int): seq[int] =
      result = @[]
      for c in 0..<PilotSeismic: result.add st.at(gather, c)

    # auxiliary channel 7 of the first record
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 6)], mode: smReplace)
    doAssert st.lastTracesKept == 1
    for view in [avSpectrogram, avEnvelope]:
      st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: view)
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    st.apply Command(kind: ckSpectrumPanel, onScreen: true)
    doAssert st.plots.len == 2 and st.spectra.len == 2
    st.allStay(@[st.at(0, 6)], "the auxiliary trace clicked")
    st.shows(1)
    st.allStay(@[st.at(1, 6)], "the next record has the channel")
    doAssert NotHere notin st.plots[st.plotOf(avSpectrogram)].headLine

    # a record with another auxiliary channel only, then one with no auxiliary trace: each
    # window names the channel and shows what it shows with nothing selected
    const Lacks = "auxiliary channel 7 " & NotHere & ": "
    for gather in [2, 3]:
      st.shows(gather)
      st.stays(avSpectrogram, st.seismicOf(gather)[0..0],
        "a record without the auxiliary channel")
      st.stays(avEnvelope, @[st.at(gather, 0)], "an envelope of the first trace")
      st.fftStays(1, st.seismicOf(gather), "the FFT window of a record without the channel")
      st.fftStays(0, st.seismicOf(gather), "the live panel of a record without the channel")
      for line in [st.plots[st.plotOf(avSpectrogram)].headLine,
          st.plots[st.plotOf(avEnvelope)].headLine, st.spectra[1].summaryText,
          st.spectra[0].summaryText]:
        doAssert line.startsWith(Lacks), "record " & $gather & " does not name the channel: " & line
    st.shows(1)
    st.allStay(@[st.at(1, 6)], "the record after a miss has the channel again")
    doAssert NotHere notin st.plots[st.plotOf(avSpectrogram)].headLine & st.spectra[1].summaryText &
      st.spectra[0].summaryText, "the sentence of the record left stayed"

    # a seismic and an auxiliary trace together: both are found, the plot's own first
    st.apply Command(kind: ckSelect, traces: @[st.at(1, 2), st.at(1, 6)], mode: smReplace)
    # in their own record a window is of the one its plot shows, a new one as an older one
    st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram)
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    st.allStay(@[st.at(1, 2)], "the older windows of both kinds")
    doAssert st.plots[^1].traces == @[st.at(1, 2)],
      "a new window took a trace its plot hides: " & $st.plots[^1].traces
    doAssert st.spectra[^1].traces == @[st.at(1, 2)],
      "a new FFT window took a trace its plot hides: " & $st.spectra[^1].traces
    st.shows(0)
    st.stays(avSpectrogram, @[st.at(0, 2), st.at(0, 6)], "a seismic and an auxiliary trace")
    st.fftStays(1, @[st.at(0, 2), st.at(0, 6)], "the FFT window of both kinds")
    st.shows(2)
    st.stays(avSpectrogram, @[st.at(2, 2)], "the seismic trace of the two")
    doAssert st.plots[st.plotOf(avSpectrogram)].headLine.startsWith(Lacks),
      st.plots[st.plotOf(avSpectrogram)].headLine

proc sortedSelection() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
    let pilot = @[st.at(0, 6)]
    st.apply Command(kind: ckSelect, traces: pilot, mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
    st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
    st.apply Command(kind: ckSpectrumPanel, onScreen: true)
    st.apply Command(kind: ckSort, panel: MainPanel,
      order: @[SortKey(field: hfChannel, descending: true)])
    doAssert st.settle(st.mainView.shown == @[4, 3, 2, 1, 0])
    doAssert st.plots[0].traces == pilot, "sorting lost the selected pilot"
    doAssert st.spectra[1].traces == pilot, "sorting lost the FFT pilot"
    doAssert st.spectra[0].traces == pilot, "the live panel lost the selected pilot"
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
    let first = st.at(0, 3)
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 1), first], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
    doAssert st.plots[1].traces == @[first] and st.plots[2].traces == @[first],
      "envelopes disagree in descending order"

proc oldHover() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 2), st.at(0, 6)], mode: smReplace)
    st.apply Command(kind: ckHover, origin: coAgent, trace: st.at(0, 1))
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.settle(st.mainView.shown == @[7, 8, 9, 10, 11])
    st.apply Command(kind: ckOpenPlot, origin: coAgent, plotView: avSpectrogram)
    doAssert st.plots[0].traces == @[st.at(1, 2), st.at(1, 6)], "old hover won"

proc closeDuringPick(freeze: bool) =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
    let click = @[st.at(0, 2)]
    st.apply Command(kind: ckSelect, traces: click, mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
    st.apply Command(kind: ckSpectrum)
    st.apply Command(kind: ckSpectrumPanel, onScreen: true)
    st.fftStays(0, click, "before close")
    st.stays(avEnvelope, click, "before close")
    st.fftStays(1, click, "before close")
    template plot: untyped = st.plots[0]
    template fft: untyped = st.spectra[1]
    let curves = plot.result.gen
    let samples = fft.spectrum.gen
    doAssert plot.result.plots.len > 0 and fft.spectrum.trace.samples.len == 200
    # Deliver a reply from a skipped record, then one posted just before the close.
    # No inbox drain between the change of record and the close.
    # The live panel takes that reply under its own name; the windows wait for their pick.
    template live: untyped = st.spectra[0]
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
    let skipped = Spectrum(id: live.id, gen: live.asked, pick: live.pickOf)
    let skippedFft = Spectrum(id: fft.id, gen: fft.asked)
    let skippedPlot = AnalysisResult(id: plot.id, view: plot.view, gen: plot.asked)
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    st.takeSpectrum(Msg(kind: mkSpectrum, spectrum: skipped))
    doAssert live.spectrum.gen == skipped.gen, "the live panel dropped a newer answer"
    doAssert live.waiting and skipped.pick.record in live.label and
      live.record notin live.label, "the live panel named the record awaited: " & live.label
    st.takeSpectrum(Msg(kind: mkSpectrum, spectrum: skippedFft))
    st.takeAnalysis(Msg(kind: mkAnalysis, analysis: skippedPlot))
    doAssert fft.spectrum.gen == samples, "FFT took the skipped record"
    doAssert plot.result.gen == curves, "plot took the skipped record"
    doAssert plot.waiting and fft.waiting
    doAssert plot.traces == @[st.at(1, 2)] and fft.traces == @[st.at(1, 2)]
    doAssert "trace 3 · FFID 1" in fft.title, "FFT named the pending pick"
    doAssert "trace 3 · FFID 1" in plot.headLine, "plot named the pending pick"
    if freeze:
      st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: plot.params,
        plotFrozen: true)
      st.apply Command(kind: ckSpectrumDisplay, spectrum: fft.id, spectrumShow: fft.display,
        frozen: true)
    doAssert plot.frozen == freeze and fft.frozen == freeze
    let late = AnalysisResult(id: plot.id, view: plot.view, gen: plot.asked)
    st.apply Command(kind: ckClose, file: st.onShow.id)
    st.takeAnalysis(Msg(kind: mkAnalysis, analysis: late))
    doAssert plot.result.gen == curves, "closed plot took a late answer"
    doAssert st.settle(st.jobs.active.len == 0)
    discard st.drainInbox()
    doAssert not fft.waiting and fft.spectrum.gen == samples and fft.traces == click and
      "trace 3 · FFID 1" in fft.title, "FFT renamed the samples"
    doAssert not plot.waiting and plot.result.gen == curves and plot.traces == click and
      "trace 3 · FFID 1" in plot.headLine, "plot renamed the curves"

proc hiddenKill() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
    var settings = st.settings
    settings.hideKilled = true
    st.apply Command(kind: ckSettings, settings: settings)
    let trace = st.at(0, 2)
    st.apply Command(kind: ckSelect, traces: @[trace], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
      edited: @[trace, st.at(1, 2)])
    for g in 0..1:
      st.apply Command(kind: ckGather, panel: MainPanel, gather: g)
      doAssert st.settle(st.mainView.shown.len == PilotSeismic - 1 and not st.plots[0].waiting)
      doAssert st.at(g, 2) - st.onShow.base notin st.mainView.shown
      doAssert st.plots[0].traces == @[st.at(g, 2)], "a hidden kill left its window"
      doAssert "1 left out" in st.plots[0].headLine and NotHere notin st.plots[0].headLine,
        st.plots[0].headLine

proc emptyAux() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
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
    let missing = "auxiliary channel 7 " & NotHere
    doAssert st.lastTracesHere(k).missing == missing, "empty Aux lost the missing channel"
    doAssert missing in st.plots[0].headLine and missing in st.spectra[1].summaryText
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 2)], mode: smReplace)
    st.stays(avSpectrogram, @[st.at(3, 2)], "a seismic trace in the empty Aux plot")

proc correlation() =
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.openPilots(fx.dir)
    discard st.chooseStored(fx.dir / "refs", st.at(0, 5))
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 6)], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation, origin: coAgent,
      plotTraces: @[st.at(0, 6)])
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.settle(st.mainView.shown.len == PilotSeismic and not st.plots[0].waiting)
    doAssert st.plots[0].traces == @[st.at(1, 6)], "correlation lost the selected pilot"
    doAssert st.plots[0].result.plots.len > 0, st.plots[0].result.problem
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 3)
    doAssert st.settle(st.mainView.shown.len == PilotSeismic and not st.plots[0].waiting)
    doAssert ("auxiliary channel 7 " & NotHere) in st.plots[0].headLine, st.plots[0].headLine

proc main*() =
  ## Check which traces new and existing windows follow, freeze and keep on close.
  closeDuringPick(false)
  closeDuringPick(true)
  oldHover()
  hiddenKill()
  windowsStay()
  oneTrace()
  newWindows()
  pilotStays()
  sortedSelection()
  emptyAux()
  correlation()

when isMainModule: main()
