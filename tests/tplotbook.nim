## Without reading the project's plots node, the FFT descriptions do not round-trip.
## Without passing over a kept display's retired phase entries, "an old kept window" has lines.
## With older `(phaseShow absolute)` still applied, "an old frozen file with absolute opened
## as Absolute". Without taking legacy signed, "legacy Signed was not written as phasePlot signed".
## Without the id, repeat, entry-count, byte and run checks, invalid descriptions are admitted.
## Without ordered FFT runs, a saved pick can repeat or move backwards through its traces.
## Without clearing the warning on unfreeze, the next unkeepable pick goes unreported.
## Without separate limits and IDs, valid analysis entries are lost beside FFTs.
## Without validating analysis picks, overlapping runs or an invalid f-k bound get through.
## Without the reference choice and the accelerometer set in an entry, both come back as built in.
## Without the force owner in the stamp, a change of owner alone is lost.
## Without writing and reading the owner, a sweep comes back with user options.
## Without clearing legacy options on read, a sweep can take the user's weighted force.
## Without saving the force's source with the window, the file and drive it was set at are lost.
## Without fitting options in the byte budget, the reader skips every window.
## Without counting the compare entry in that budget, the reader skips every window.
## Without comparing held trace ids, "a changed trace at the end of the pick was lost".

import std/[assertions, math, options, os, sequtils, strutils]
import viewSEG/core/app/plotbook
import viewSEG/core/[analysis, compare, layouts, log, processing, spectra]

proc document(plots: string): string =
  "(layout (version 1) (imgui \"arrangement\") (plots " & plots & "))"

proc notices(problems: seq[string]; message: string): int =
  for problem in problems:
    if message in problem: inc result

proc main*() =
  let path = absolutePath("shot.sgy")
  let file = "(file " & nifString(path) & ")"
  block oldKeptWindow: # an FFT window kept with the entries of the retired phase curve
    var problems: seq[string] = @[]
    let layout = readLayout(document("(fft 2 (display (scale linear) (phase false) " &
      "(phasePicture unwrapped)))"), "layout.nif", problems)
    doAssert problems.len == 0, "an old kept window: " & $problems
    var state: PlotBookState
    let windows = state.restore(layout.plots, startup = true).spectra
    doAssert windows.len == 1 and windows[0].display.scale == ssLinear

  block keptPhase:
    let frozen = "(frozen " & file & " (traces 1 1))"
    let plots = "(plot 1 (view \"envelope\") (options (phaseAgainst trace) (phaseShow absolute)) " &
      frozen & ") " &
      "(plot 2 (view \"cross-correlation\") (options (phaseShow signed))) " &
      "(plot 3 (view \"vibrator signature\") (options (phaseShow absolute))) " &
      "(plot 4 (view \"envelope\") (options (phasePlot absolute)) " & frozen & ") " &
      "(plot 5 (view \"cross-correlation\") (options (phaseShow signed)) " & frozen & ")"
    var problems: seq[string] = @[]
    let layout = readLayout(document(plots), "layout.nif", problems)
    let savedDoc = layoutDocument(layout)
    doAssert "(phaseAgainst" notin savedDoc
    doAssert "(phaseShow" notin savedDoc, "a layout still wrote phaseShow"
    doAssert "(phasePlot signed)" in savedDoc, "legacy Signed was not written as phasePlot signed"
    doAssert "(phasePlot absolute)" in savedDoc and "(phasePlot followed)" in savedDoc
    let saved = readLayout(savedDoc, "layout.nif", problems)
    var state: PlotBookState
    let windows = state.restore(saved.plots, startup = true).plots
    doAssert problems.len == 0 and windows.len == 5, $problems
    doAssert windows[0].frozen and windows[0].params.phaseShow == psFollowed,
      "an old frozen file with absolute opened as " & $windows[0].params.phaseShow
    doAssert not windows[1].frozen and windows[1].params.phaseShow == psSigned,
      "an old signed choice was not taken over"
    doAssert not windows[2].frozen and windows[2].params.phaseShow == psFollowed,
      "an old layout with absolute opened as " & $windows[2].params.phaseShow
    doAssert windows[3].frozen and windows[3].params.phaseShow == psAbsolute,
      "Absolute chosen now did not come back"
    doAssert windows[4].frozen and windows[4].params.phaseShow == psSigned,
      "an old frozen signed choice was not taken over"

  block roundTrip:
    let doc = document("(fft 2 (display (scale linear))) " &
      "(fft 7 (frozen " & file & " (record \"FFID 12\") " &
      "(traces 11 39 45 46) (ms 5.0 2000.0 -10.0) (filters (aux true) (dc mean))))")
    var problems: seq[string] = @[]
    let layout = readLayout(doc, "layout.nif", problems)
    let saved = layoutDocument(layout)
    doAssert "(fft 2" in saved and "(fft 7" in saved, "FFT descriptions did not round-trip"
    doAssert layout.imgui == "arrangement" and problems.len == 0, $problems
    let copy = readLayout(saved, "layout.nif", problems)
    doAssert copy.plots == layout.plots and problems.len == 0, $problems
    var state: PlotBookState
    let windows = state.restore(copy.plots, startup = true).spectra
    doAssert windows.len == 2 and windows[0].display.scale == ssLinear
    let frozen = windows[1]
    doAssert frozen.path == path and frozen.first == 11 and frozen.chosenCount == 31
    doAssert frozen.processing.aux and frozen.processing.dc == dcMean
    doAssert frozen.visibleMs.lo == 5 and frozen.visibleMs.hi == 2000 and frozen.axisT0Ms == -10
    doAssert copy.plots.resolveTraces(kpFft, 7, 50) == toSeq(11..39) & @[45, 46]
    doAssert copy.plots.resolveTraces(kpFft, 7, 20).len == 0, "a run passed the file's end"
    doAssert "(plots" notin layoutDocument(layout, includeWindows = false)
    let arrangement = readLayout(parseNif(saved, "named.nif"), "named.nif", problems,
      projectPlots = false)
    doAssert arrangement.plots.len == 0 and arrangement.imgui == layout.imgui,
      "a named layout read project FFT descriptions"

  block readerBounds:
    var problems: seq[string] = @[]
    let manyRuns = " 1 1".repeat(5000)
    let doc = document("(fft 0) (fft -9223372036854775808) (fft 9223372036854775807) " &
      "(fft) (fft ffid) (fft 2) (fft 2) (unknown) " &
      "(fft 7 (frozen " & file & " (traces" & manyRuns & "))) " &
      "(fft 8 (frozen " & file & " (traces 0 9223372036854775807))) " &
      "(fft 9 (frozen (file \"relative.sgy\") (traces 1 1))) " &
      "(fft 10 (frozen " & file & " (traces 0 4096))) " &
      "(fft 11 (frozen " & file & " (traces 4 -1))) " &
      "(fft 12 (frozen " & file & " (traces 0 1 2))) " &
      "(fft 13 (frozen " & file & " (traces 0 last))) " &
      "(fft 14 (frozen " & file & " (traces" & " 1 1".repeat(257) & "))) " &
      "(fft 15 (frozen " & file & " (traces " & $high(int) & " " & $high(int) & "))) " &
      "(fft 16 (frozen (file " & nifString(path & '\0') & ") (traces 1 1)))")
    let layout = readLayout(doc, "layout.nif", problems)
    var state: PlotBookState
    let windows = state.restore(layout.plots, startup = false).spectra
    doAssert windows.mapIt(it.id) == @[2, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16],
      "invalid or repeated FFT id was kept"
    doAssert windows.allIt(not it.frozen), "invalid frozen traces were kept"
    doAssert problems.notices("out of range") == 3 and problems.notices("repeated") == 1
    doAssert problems.notices("Unknown kind") == 1 and
      problems.notices("Invalid frozen FFT") == 10, $problems

  block countAndBytes:
    var notes: seq[string] = @[]
    var entries = "(fft 33) "
    for id in 1..MaxSpectrumWindows: entries.add "(fft " & $id & ") "
    let full = readLayout(document(entries), "layout.nif", notes)
    var state: PlotBookState
    let windows = state.restore(full.plots, startup = false).spectra
    doAssert windows.len == MaxSpectrumWindows and freeSpectrumId(windows) == 32,
      "layout exceeded the FFT window limit"
    doAssert notes.notices("More than 32") == 1
    notes.setLen 0
    let big = readLayout(document("(fft 1) " & "(unrecognizedKindOfPlotWindow) ".repeat(10_000)),
      "layout.nif", notes)
    doAssert big.imgui == "arrangement" and big.plots.len == 0, "oversized plots node was kept"
    doAssert notes.len == 1 and "over 256 KiB" in notes[0], $notes

  block orderedRuns:
    for runs in ["9 9 4 4", "4 9 9 11"]:
      var problems: seq[string] = @[]
      let layout = readLayout(document("(fft 1 (frozen " & file &
        " (traces " & runs & ")))"), "layout.nif", problems)
      var state: PlotBookState
      let windows = state.restore(layout.plots, startup = false).spectra
      doAssert not windows[0].frozen, "unordered FFT trace runs were kept"

  block mixed:
    var problems: seq[string] = @[]
    let plots = "(fft 1) (plot 1 (view \"spectrogram\") (options (windowMs 256))) " &
      "(plot 1 (view \"envelope\")) (plot 2 (view \"unknown\")) " &
      "(plot 2 (view \"" & $avFk & "\") (frozen " & file &
      " (traces 9 9 2 4) (fromMs 30) (toMs -999999999999999999))) " &
      "(plot 3 (view \"envelope\") (frozen " & file & " (traces 2 4 0 2))) " &
      "(plot 4 (view \"envelope\") (frozen " & file & " (traces 0 256)))"
    let layout = readLayout(document(plots), "layout.nif", problems)
    let again = readLayout(layoutDocument(layout), "layout.nif", problems)
    doAssert again.plots == layout.plots and again.imgui == layout.imgui
    var state: PlotBookState
    let windows = state.restore(again.plots, startup = true)
    doAssert windows.spectra.mapIt(it.id) == @[1] and windows.plots.mapIt(it.id) == @[1, 2, 3, 4],
      "plot IDs were not checked separately"
    doAssert windows.plots[1].view == avFk, "an unknown view took the saved f-k's ID"
    doAssert windows.plots[0].params.windowMs == 256
    doAssert windows.plots[1].frozen and windows.plots[1].params.fkFromMs == 30 and
      windows.plots[1].params.fkToMs.isNaN, "invalid f-k time bound"
    doAssert again.plots.resolveTraces(kpAnalysis, 2, 10) == @[9, 2, 3, 4]
    doAssert not windows.plots[2].frozen, "overlapping analysis traces were kept"
    doAssert not windows.plots[3].frozen, "overlong analysis traces were kept"
    doAssert problems.notices("known view") == 1 and problems.notices("repeated") == 1 and
      problems.notices("Invalid f-k time bound") == 1, $problems

  block forceSource:
    let params = AnalysisParams(forceHundredPct: 500, forceHundredWeighted: 600, targetPct: 70,
      forceHundredUnit: "counts", forceHundredHow: hhSweep, forceHundredFile: "sweep.sgy",
      forceHundredAtPct: 65, forceHundredSet: asA, forceHundredVibrator: 2,
      forceHundredSetKnown: false, forceHundredFromProfile: true, targetTyped: true)
    let plots = @[AnalysisWindow(id: 1, view: avVibrator, params: params)]
    let spectra = @[SpectrumWindow(id: LiveSpectrum)]
    var state: PlotBookState
    var log = initMessageLog()
    doAssert state.update(spectra, plots, none(CompareOptions), log)
    var problems: seq[string] = @[]
    let layout = readLayout(layoutDocument(Layout(plots: state.book)), "layout.nif", problems)
    let back = state.restore(layout.plots, startup = true).plots[0].params
    doAssert problems.len == 0, $problems
    doAssert back == params, "the force and where it was set did not round-trip: " &
      hundredSource(back)

    let invalid = readLayout(document("(plot 1 (view \"" & $avVibrator & "\") (forces signature) " &
      "(force (forceHundredUnit \"other\") (forceHundredAtPct 0) (unrelated 3))) " &
      "(plot 2 (view \"" & $avSpectrogram & "\") (force (targetPct 50)))"), "layout.nif", problems)
    let read = state.restore(invalid.plots, startup = true).plots
    doAssert read[0].params.forceHundredUnit.len == 0 and read[0].params.forceHundredAtPct.isNaN,
      "invalid calibration was restored"
    doAssert read[1].params.targetPct == 100, "a spectrogram read a vibrator force"
    doAssert problems.notices("forceHundredUnit") == 1 and problems.notices("forceHundredAtPct") == 1
    doAssert problems.notices("unrelated") == 1 and problems.notices("Analysis window setting") == 1

  block windowChoices:
    var problems: seq[string] = @[]
    let vibrator = "(view \"" & $avVibrator & "\") "
    let layout = readLayout(document(
      "(plot 1 (view \"" & $avCorrelation & "\") (options) (fileReference true)) " &
      "(plot 2 " & vibrator & "(options (details true)) (accelSet A)) " &
      "(plot 3 " & vibrator & "(options (targetPct 65) (forceHundredPct 4000))) " &
      "(plot 4 " & vibrator & "(accelSet C)) " &
      "(plot 5 (view \"" & $avSpectrogram & "\") (fileReference true) (accelSet A)) " &
      "(plot 6 (view \"" & $avEnvelope & "\") (fileReference yes))"), "layout.nif", problems)
    doAssert problems.notices("Unknown Analysis window setting") == 4, $problems
    var state: PlotBookState
    var plots = state.restore(layout.plots, startup = true).plots
    doAssert plots.mapIt(it.params.fileReference) == @[true, false, false, false, false, false]
    doAssert plots.mapIt(it.params.accelSet) == @[asB, asA, asB, asB, asB, asB]
    doAssert plots[1..3].mapIt(it.params.forceHundredPct.isNaN) == @[true, false, true]
    doAssert plots[2].params.forceHundredPct == 4000 and plots[2].params.targetPct == 65
    var log = initMessageLog()
    let spectra = @[SpectrumWindow(id: LiveSpectrum)]
    doAssert not state.update(spectra, plots, none(CompareOptions),
      log), "a restore changed the project's entries"
    doAssert plots[1].params.targetPct == 100, "an entry without a drive lost the built-in one"
    plots[1].forces = foSignature
    doAssert state.update(spectra, plots, none(CompareOptions),
      log), "a change of owner alone was lost"
    plots[2].forces = foSignature
    doAssert state.update(spectra, plots, none(CompareOptions),
      log), "a followed sweep did not change the entry"
    let saved = layoutDocument(Layout(plots: state.book))
    doAssert saved.count("(forces signature)") == 2, "wrong number of signature owners"
    doAssert "4000" in saved and saved.count("(targetPct") == 3,
      "a window lost its saved force or drive"
    doAssert "(accelSet B)" in saved, "a sweep lost set B"
    var again: seq[string] = @[]
    var second: PlotBookState
    let back = second.restore(readLayout(saved, "layout.nif", again).plots, startup = true).plots
    doAssert back[2].forces == foSignature and back[3].forces == foUser, "lost force owner"
    doAssert again.len == 0 and back[2].params.forceHundredPct == 4000 and
      back[2].params.targetPct == 65, $again
    doAssert not second.update(spectra, back, none(CompareOptions),
      log), "a restore changed the project's entries"

    let extra = readLayout(document("(plot 1 " & vibrator & "(forces signature) " &
      "(options (targetPct 65) (forceHundredPct 4000) (forceHundredWeighted 5000))) (plot 2 " &
      vibrator &
      "(forces other)) (plot 3 (view \"envelope\") (forces signature))"), "layout.nif", again)
    let read = second.restore(extra.plots, startup = true).plots
    doAssert read[0].params.forceHundredPct.isNaN and read[0].params.forceHundredWeighted.isNaN and
      read[0].params.targetPct.isNaN, "the sweep took legacy force or drive from the layout"
    doAssert read.mapIt(it.forces) == @[foSignature, foUser, foUser], "invalid owner accepted"
    doAssert again.notices("Unknown Analysis window setting") == 2, $again

  block mixedCount:
    var problems: seq[string] = @[]
    var entries = ""
    for id in 1..33:
      entries.add "(plot " & $id & " (view \"envelope\")) "
      entries.add "(fft " & $id & ") "
    let layout = readLayout(document(entries), "layout.nif", problems)
    var state: PlotBookState
    let windows = state.restore(layout.plots, startup = true)
    doAssert windows.spectra.len == 32 and windows.plots.len == 32,
      "plot count was not bounded for each kind"
    doAssert problems.notices("More than 32") == 2

  block followingFallback:
    var state: PlotBookState
    var log = initMessageLog()
    var window = SpectrumWindow(id: 1, file: "shot.sgy", path: path, frozen: true)
    for t in countup(0, 512, 2): window.traces.add t
    var windows = @[SpectrumWindow(id: LiveSpectrum), window]
    doAssert state.update(windows, @[], none(CompareOptions), log)
    doAssert not state.update(windows, @[], none(CompareOptions), log)
    windows[1].display.scale = ssLinear
    doAssert state.update(windows, @[], none(CompareOptions), log)
    doAssert log.len == 1, "repeated the fallback message"
    let saved = layoutDocument(Layout(plots: state.book))
    doAssert "(frozen" notin saved, "more than 256 runs were written"
    doAssert "(fft 1" in saved and "(scale linear)" in saved
    windows[1].frozen = false
    discard state.update(windows, @[], none(CompareOptions), log)
    windows[1].frozen = true
    discard state.update(windows, @[], none(CompareOptions), log)
    doAssert log.len == 2, "a second freeze did not report that the pick cannot be kept"

  block changedPick:
    var state: PlotBookState
    var log = initMessageLog()
    var spectra = @[SpectrumWindow(id: LiveSpectrum),
      SpectrumWindow(id: 1, path: path, frozen: true, first: 1, traces: @[1, 2, 3])]
    doAssert state.update(spectra, @[], none(CompareOptions), log)
    spectra[1].traces[^1] = 4
    doAssert state.update(spectra, @[], none(CompareOptions), log),
      "a changed trace at the end of the pick was lost"
    doAssert state.book.resolveTraces(kpFft, 1, 5) == @[1, 2, 4]

  block writerBytes:
    var state: PlotBookState
    var log = initMessageLog()
    let large = path & "x".repeat(256 * 1024)
    doAssert state.update(@[SpectrumWindow(id: LiveSpectrum),
      SpectrumWindow(id: 1, path: large, frozen: true, traces: @[0])], @[], none(CompareOptions),
        log)
    let saved = layoutDocument(Layout(plots: state.book))
    doAssert "(fft 1" in saved and "(frozen" notin saved, "the writer exceeded the plots budget"
    doAssert log.len == 1

  block optionsBytes:
    var state: PlotBookState
    var log = initMessageLog()
    let large = "x".repeat(256 * 1024)
    let plots = @[AnalysisWindow(id: 1, view: avVibrator,
      params: AnalysisParams(tops: @[TopFrequency(reference: large, hz: 80)])),
      AnalysisWindow(id: 2, view: avSpectrogram, params: AnalysisParams(windowMs: 256))]
    doAssert state.update(@[SpectrumWindow(id: LiveSpectrum)], plots, none(CompareOptions), log)
    let saved = layoutDocument(Layout(imgui: "arrangement", plots: state.book))
    var notes: seq[string] = @[]
    let copy = readLayout(saved, "layout.nif", notes)
    doAssert copy.plots.len == 2 and copy.imgui == "arrangement" and notes.len == 0,
      "large settings prevented the plot windows from loading"
    let windows = state.restore(copy.plots, startup = true)
    doAssert windows.plots[1].params.windowMs == 256 and log.len == 1

  block compareBytes:
    proc saved(record: int; compare: Option[CompareOptions]): string =
      var state: PlotBookState
      var log = initMessageLog()
      discard state.update(@[SpectrumWindow(id: LiveSpectrum), SpectrumWindow(id: 1,
        path: path, record: "x".repeat(record), frozen: true, traces: @[0])], @[], compare, log)
      layoutDocument(Layout(imgui: "a", plots: state.book))
    var lo = 0 # the longest record a frozen window alone can keep
    var hi = 256 * 1024
    while lo < hi:
      let mid = (lo + hi + 1) div 2
      if "(frozen" in saved(mid, none(CompareOptions)): lo = mid
      else: hi = mid - 1
    var notes: seq[string] = @[]
    let copy = readLayout(saved(lo, some(CompareOptions())), "layout.nif", notes)
    doAssert copy.plots.len == 2 and notes.len == 0, $notes

when isMainModule: main()
