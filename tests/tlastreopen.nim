## A window on a file that is read again, and what the project keeps of a frozen window.
## A file read again with the same traces keeps its windows on them. One whose traces could
## not be confirmed (another file under the same name) gives its windows
## nothing by position: a window that follows chooses again in the record now shown, as at any
## step to another record, and is named for that record; a frozen one keeps its picture and
## its name. A correlation that says it has no reference still knows its file, so the project
## keeps its traces when it is frozen. A frozen window that goes back to the picture it shows,
## because its file closed before the next answer, is kept by the project with that picture's
## traces and options. The records are from `utils/lastrecords`.
##
## Seen to fail: with the windows of a file that could not be confirmed moved to the same
## positions (`carryOver`), "the analysis window kept the old record's name"; with the windows
## deleted on a count change, "a changed trace count closed the plot windows"; with the path set
## only after finding a correlation's reference (`askPlot`), "a correlation without a reference
## has no file"; with the project's
## stamps blind to a frozen window's traces (`plotbook.stamp`), "the project kept traces the
## frozen window does not show"; without the options in the stamp, "the project kept options
## from the dropped pick".
## With every reread reverting the pending pick, "reread lost the typed window length"
## and "reread lost the typed force or target". Without reverting a frozen or closed window,
## "the abandoned window length was kept".
## With every id in the displayed pick shifted, "the reread shifted an id from another file".
##
## A window frozen while its request is dropped or put off, and a following one whose file does
## not come back, go back to what the picture on show is of (`backToShown`). Without the call as
## a window freezes (`showPlot`), "frozen while the file was away: settings of 256 ms over the
## picture of 128", "put off: ..." and "the project shows another record"; with that call for a
## window already frozen, "a frozen window lost the colours' range set on it"; without the check
## for an answer, "a window without an answer lost its setting". Without the call in
## `followPlots`, "removed: settings of 256 ms ...", so too for each other end of the wait and
## the correlated copy; with `asked` left behind `since` there, "a setting typed after the
## wait was undone".
## A setting typed while the file is away is unanswered too: without its mark (`showPlot`),
## "typed and frozen while the file was away: ..."; marked though no file comes, "a setting typed
## after the wait was undone", and marked for a file only busy, "a busy file dropped the request
## under way". In `hasNoFile`: the panel's file not looked at, "reread lost the typed window
## length"; no open looked at, "another file: the typed length was not used"; no wait looked at,
## "typed and frozen while the file was away: ..."; without `dmGone`, "removed: ...", without
## `dmBroken`, "cannot be opened: ...". With `dmGone` left on a file that is back (`onDisk`),
## "typed once the file was back: ...". With a panel that is gone looked up all the same,
## `tcorrref` ends with an IndexDefect.

import std/[assertions, importutils, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[appstate, filejobs, jobs, openchoice, panels, selection, watch]
import viewSEG/core/state {.all.}
import viewSEG/core/app/plotbook
import utils/[chosenref, faultyfs, fixtures, lastrecords, vibfiles, waiting]

const Traces = 5 ## traces in each file of `oneRecord`

proc oneRecord(path: string; ffid: int; count = Traces) =
  ## Writes one record of `count` channels under FFID `ffid`.
  var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
  var buf = newSeq[float32](200)
  for n in 0..<count:
    var key = initTraceKeys()
    (key.record, key.channel) = (float64(ffid), float64(n + 1))
    (key.intervalUs, key.status) = (2000.0, tsLive)
    for j in 0..<buf.len: buf[j] = float32(ffid * (j mod (n + 5)))
    writer.writeTrace(key, buf)
  doAssert writer.close().len == 0

proc readAgain(replace, freeze: bool; count = Traces; fromWatch = false) =
  ## A Spectrogram and an FFT window on channel 3; the file is read again, as it was or
  ## (`replace`) after another with `count` traces took its name.
  withFixtures fx:
    let path = fx.dir / "first.sgy"
    let other = fx.dir / "second.sgy"
    oneRecord(path, 11)
    oneRecord(other, 99, count)
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.mainView.shown.len == Traces)
    st.folderWatch.stop()
    let old = st.onShow.id
    let click = @[st.at(0, 2)]
    st.apply Command(kind: ckSelect, traces: click, mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
    st.apply Command(kind: ckSpectrum)
    st.apply Command(kind: ckSpectrumPanel, onScreen: true)
    template plot: untyped = st.plots[0]
    template fft: untyped = st.spectra[1]
    template live: untyped = st.spectra[0]
    doAssert st.settle(not plot.waiting and not fft.waiting and not live.waiting)
    doAssert "trace 3 · FFID 11" in plot.title and "trace 3 · FFID 11" in fft.title
    if freeze:
      st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: plot.params,
        plotFrozen: true)
      st.apply Command(kind: ckSpectrumDisplay, spectrum: fft.id, spectrumShow: fft.display,
        frozen: true)
    let modified = getLastModificationTime(path)
    if replace: moveFile(other, path)
    if fromWatch:
      setLastModificationTime(path, modified + initDuration(seconds = 30))
      let changed = WatchedFile(path: st.onShow.path, exists: true, kind: fkSegy,
        size: getFileSize(path), modified: getLastModificationTime(path))
      st.mailbox.post Msg(kind: mkWatched, watched: @[changed])
    else:
      st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
      # Take the reopened file before the answer using the new length.
      doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
    var params = plot.params
    let oldMs = params.windowMs
    params.windowMs *= 2
    st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: params, plotFrozen: freeze)
    doAssert plot.waiting, "the new length did not request an answer"
    doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != old and
      st.mainView.laidOut and st.jobs.active.len == 0 and not live.waiting)
    doAssert st.plots.len == 1 and st.spectra.len == 2,
      "a changed trace count closed the plot windows"
    doAssert st.settle(not plot.waiting and not fft.waiting)
    if freeze:
      doAssert plot.params.windowMs == oldMs, "the abandoned window length was kept"
    else:
      doAssert plot.params.windowMs == params.windowMs and
        plot.result.pick.params.windowMs == params.windowMs, "reread lost the typed window length"
    let now = @[st.at(0, 2)]
    let ffid = if replace and not freeze: "FFID 99" else: "FFID 11"
    doAssert "trace 3 · " & ffid in plot.title,
      "the analysis window kept the old record's name: " & plot.title
    doAssert "trace 3 · " & ffid in fft.title,
      "the FFT window kept the old record's name: " & fft.title
    # each sample of the FFT's trace tells its file: the picture is the one named
    let sample = if ffid == "FFID 99": 99'f32 else: 11'f32
    doAssert fft.spectrum.trace.samples[1] == sample,
      "the FFT's picture is of another file than its name: " & $fft.spectrum.trace.samples[1]
    doAssert live.spectrum.pick.traces == now and
      live.spectrum.pick.record == (if replace: "FFID 99" else: "FFID 11"),
      "the live spectrum did not follow the reopened record: " & live.spectrum.pick.record
    if not replace:
      doAssert st.selection.selected.contains(now[0]), "the same traces lost their selection"
      doAssert plot.traces == now and fft.traces == now, "the same traces lost their windows"
    elif freeze:
      # nothing of the file now open is the frozen window's: it asks for nothing there
      doAssert plot.traces == click, "the frozen analysis window moved to the replacement file"
      doAssert fft.traces == click, "the frozen FFT window moved to the replacement file"
    else:
      doAssert plot.traces == now and fft.traces == now,
        "the window did not choose channel 3 again: " & $plot.traces & $fft.traces

proc correlationInProject() =
  ## Freezes a correlation with no reference chosen, then opens another file.
  privateAccess(AppState)
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    let path = pilotRecordsSegy(fx.dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.shown.len == PilotSeismic and st.jobs.active.len == 0)
    let count = st.onShow.len
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 2)], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avCorrelation)
    template corr: untyped = st.plots[0]
    doAssert corr.result.problem.startsWith("No reference is chosen"), corr.result.problem
    doAssert corr.path == path, "a correlation without a reference has no file: " & corr.path
    doAssert corr.result.pick.path == path, "what it says names no file"
    st.apply Command(kind: ckPlotDisplay, plot: corr.id, plotParams: corr.params,
      plotFrozen: true)
    template kept: untyped = st.plotBook.book.resolveTraces(kpAnalysis, corr.id, count)
    doAssert kept == @[2], "the project kept no traces of a frozen correlation: " & $kept
    let frozenTraces = corr.traces
    let next = fx.dir / "next.sgy"
    oneRecord(next, 33)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: next)
    doAssert st.settle(st.mainView.layers.len > 0 and st.onShow.path == next and
      st.mainView.laidOut and st.jobs.active.len == 0)
    doAssert corr.traces == frozenTraces and corr.path == path and kept == @[2],
      "the frozen correlation moved to the next file"
    st.apply Command(kind: ckPlotDisplay, plot: corr.id, plotParams: corr.params,
      plotFrozen: false)
    doAssert st.settle(corr.traces.len == 1 and corr.traces[0] in st.onShow and corr.path == next),
      "the correlation without a reference did not follow the next file: " & corr.path

proc frozenInProject() =
  ## Closes a file while its frozen Spectrogram and FFT are waiting on the next record.
  privateAccess(AppState)
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    let path = pilotRecordsSegy(fx.dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.shown.len == PilotSeismic and st.jobs.active.len == 0)
    let count = st.onShow.len
    template bookOf(kind: KeptPlotKind; id: int): seq[int] =
      st.plotBook.book.resolveTraces(kind, id, count)
    st.apply Command(kind: ckSelect, traces: @[st.at(0, 2)], mode: smReplace)
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
    st.apply Command(kind: ckSpectrum)
    template plot: untyped = st.plots[0]
    template fft: untyped = st.spectra[1]
    doAssert st.settle(not plot.waiting and not fft.waiting)
    let shown = @[st.at(0, 2)]
    # no drain between the step and the close: the answers of record 1 are never taken
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    let asked = @[st.at(1, 2)]
    doAssert plot.waiting and fft.waiting and plot.traces == asked and fft.traces == asked
    st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: plot.params,
      plotFrozen: true)
    st.apply Command(kind: ckSpectrumDisplay, spectrum: fft.id, spectrumShow: fft.display,
      frozen: true)
    let base = st.onShow.base
    doAssert bookOf(kpAnalysis, plot.id) == @[asked[0] - base] and
      bookOf(kpFft, fft.id) == @[asked[0] - base]
    st.apply Command(kind: ckClose, file: st.onShow.id)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert plot.traces == shown and fft.traces == shown and
      "trace 3 · FFID 1" in plot.title and "trace 3 · FFID 1" in fft.title,
      "a frozen window did not go back to its picture: " & plot.title & ", " & fft.title
    doAssert bookOf(kpAnalysis, plot.id) == @[shown[0] - base] and
      bookOf(kpFft, fft.id) == @[shown[0] - base],
      "the project kept traces the frozen window does not show: " &
      $bookOf(kpAnalysis, plot.id) & $bookOf(kpFft, fft.id) & ", the windows hold " &
      $plot.traces & $fft.traces

proc optionsInProject(freeze: bool) =
  ## Drops a request with new options for the same traces when the file closes.
  privateAccess(AppState)
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job")
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    let path = fx.dir / "first.sgy"
    oneRecord(path, 11)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.mainView.shown.len == Traces and st.jobs.active.len == 0)
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
    template plot: untyped = st.plots[0]
    doAssert st.settle(not plot.waiting)
    let shown = plot.result.pick
    var params = shown.params
    params.windowMs *= 2
    st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: params, plotFrozen: freeze)
    doAssert plot.waiting and plot.traces == shown.traces
    var copy: PlotBookState
    doAssert copy.restore(st.plotBook.book, startup = false).plots[0].params.windowMs ==
      params.windowMs, "the project did not record the pending options"
    st.apply Command(kind: ckClose, file: st.onShow.id)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert plot.params.windowMs == shown.params.windowMs and plot.traces == shown.traces,
      "the abandoned window length was kept"
    doAssert copy.restore(st.plotBook.book, startup = false).plots[0].params.windowMs ==
      shown.params.windowMs, "the project kept options from the dropped pick"

proc rereadForce(replace, freeze: bool) =
  withFixtures fx:
    let path = fx.vibFourSegy()
    let other = fx.vibFourAgainSegy()
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut)
    st.folderWatch.stop()
    let old = st.onShow.id
    st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[st.at(0, 0)])
    template plot: untyped = st.plots[0]
    doAssert st.settle(not plot.waiting and plot.result.plots.len > 0)
    let shown = plot.params
    if replace: moveFile(other, path)
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
    doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
    var params = shown
    (params.forceHundredPct, params.targetPct) = (12345.0, 60.0)
    st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: params, plotFrozen: freeze)
    doAssert plot.waiting and plot.params.forceHundredPct == 12345 and plot.params.targetPct == 60
    doAssert st.settle(st.sessions.len == 1 and st.onShow.id != old and st.mainView.laidOut and
      st.jobs.active.len == 0 and not plot.waiting)
    if freeze:
      doAssert plot.params == shown, "the abandoned force or target was kept"
    else:
      let answered = plot.result.pick.params
      doAssert plot.params.forceHundredPct == 12345 and plot.params.targetPct == 60 and
        answered.forceHundredPct == 12345 and answered.targetPct == 60,
        "reread lost the typed force or target"

proc frozenPickFromAnotherFile() =
  withFixtures fx:
    let first = fx.dir / "first.sgy"
    let second = fx.dir / "second.sgy"
    oneRecord(first, 11)
    oneRecord(second, 22)
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
    doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut)
    st.apply Command(kind: ckOpen, paths: @[second])
    doAssert st.settle(st.sessions.len == 2 and st.mainView.laidOut and st.onShow.path == second)
    let other = st.onShow
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[other.base])
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: st.plots[0].params,
      plotFrozen: true)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
    doAssert st.settle(st.sessions.len == 2 and st.mainView.laidOut and st.onShow.path == first)
    let shown = @[st.at(0, 2)]
    st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: shown)
    template plot: untyped = st.plots[1]
    doAssert st.settle(not plot.waiting and plot.result.pick.traces == shown)
    st.apply Command(kind: ckSelect, traces: @[other.base + 2], mode: smReplace)
    st.apply Command(kind: ckReopen, reopenPath: second, openChoice: OpenChoice(verifyAll: true))
    doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: second)
    doAssert plot.waiting and plot.traces == @[other.base + 2],
      "the window did not ask for the other file"
    st.apply Command(kind: ckPlotDisplay, plot: plot.id, plotParams: plot.params, plotFrozen: true)
    doAssert st.settle(st.mainView.laidOut and st.onShow.path == second and
      st.onShow.id != other.id and not plot.waiting)
    doAssert plot.result.pick.traces == shown, "the reread shifted an id from another file"

proc showsSpectrogram(st: var AppState; path: string) =
  ## Shows `path` and its Spectrogram, answered, and stops the watch: the tests say what it saw.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut)
  st.folderWatch.stop()
  st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
  doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)

proc sees(st: var AppState; path: string; exists = true; changing = false; cut = false) =
  ## Posts what the watch would say of `path`; `cut`: as if its last byte were gone.
  var seen = WatchedFile(path: path, exists: exists, changing: changing, kind: fkSegy)
  if exists:
    seen.size = getFileSize(path) - ord(cut)
    seen.modified = getLastModificationTime(path)
  st.mailbox.post Msg(kind: mkWatched, watched: @[seen])

proc setLength(st: var AppState; ms: float64; freeze = false) =
  ## Sets the first window's length and whether it is frozen, in one command.
  var params = st.plots[0].params
  params.windowMs = ms
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: params,
    plotFrozen: freeze)

proc freezes(st: var AppState; frozen = true) =
  st.setLength(st.plots[0].params.windowMs, frozen)

proc letGo(st: var AppState; path: string; typed = 0.0) =
  ## The file is cut short: it is closed until it stops changing. A length `typed` before
  ## that is never answered, for the close lies first in the inbox.
  st.sees(path, changing = true, cut = true)
  if typed > 0:
    st.setLength(typed)
    doAssert st.plots[0].waiting, "the typed length did not request an answer"
  discard st.drainInbox()
  doAssert st.sessions.len == 0 and not st.plots[0].waiting, "the file was not let go of"

proc ofOnePiece(st: AppState; what: string; ms = 128.0) =
  ## The first window waits for nothing and holds what its picture, of `ms`, is of.
  let w = st.plots[0]
  doAssert not w.waiting, what & ": it still waits"
  doAssert w.params.windowMs == ms and w.result.pick.params.windowMs == ms, what &
    ": settings of " & $w.params.windowMs & " ms over the picture of " &
    $w.result.pick.params.windowMs
  doAssert w.traces == w.result.pick.traces and w.record == w.result.pick.record and
    w.file == w.result.pick.file, what & ": traces of " & w.record & " over the picture of " &
    w.result.pick.record

proc frozenWhileAway(fx: Fixtures) =
  ## Freezes a window while the file it asked for is away, before and after that.
  let path = canonical(fx.dir / "away.sgy")
  oneRecord(path, 11)
  template withWindow(body: untyped) =
    block:
      var st {.inject.} = initAppState(watchEvery = initDuration(hours = 1))
      defer: st.shutdown()
      st.showsSpectrogram(path)
      body
  withWindow:
    st.letGo(path, typed = 256)
    st.freezes()
    st.ofOnePiece("frozen while the file was away")
    st.sees(path)
    doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut and st.jobs.active.len == 0)
    st.ofOnePiece("the file back under a frozen window")
    st.freezes(false)
    doAssert st.settle(st.plots[0].traces == @[st.at(0, 0)] and not st.plots[0].waiting)
    st.ofOnePiece("following again")
  withWindow:
    st.letGo(path)
    st.setLength(256)
    st.freezes()
    st.ofOnePiece("typed and frozen while the file was away")
  withWindow:
    st.letGo(path)
    st.setLength(256, freeze = true)
    st.ofOnePiece("typed as it was frozen while the file was away")
  withWindow:
    st.letGo(path, typed = 256)
    st.sees(path, exists = false)
    discard st.drainInbox()
    st.sees(path, changing = true)
    discard st.drainInbox()
    st.setLength(256)
    st.freezes()
    st.ofOnePiece("typed once the file was back")
  withWindow: # frozen before the close
    st.sees(path, changing = true, cut = true)
    st.setLength(256)
    st.freezes()
    discard st.drainInbox()
    st.ofOnePiece("frozen before the close")
    var params = st.plots[0].params
    params.floorDb = -40
    st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: params,
      plotFrozen: true)
    doAssert st.plots[0].params.floorDb == -40, "a frozen window lost the colours' range set on it"
  withWindow: # no answer yet
    st.sees(path, changing = true, cut = true)
    st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[st.at(0, 0)])
    st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)
    doAssert st.plots.len == 1 and st.plots[0].waiting
    discard st.drainInbox()
    doAssert st.sessions.len == 0 and st.plots[0].result.gen == 0
    st.setLength(256)
    st.freezes()
    doAssert st.plots[0].params.windowMs == 256, "a window without an answer lost its setting"
    doAssert st.plots[0].result.problem == "its file was closed"

  withWindow: # the file is there, only busy: the answer under way is still taken
    st.setLength(256, freeze = true)
    discard st.jobs.submit(JobSpec(title: "Rewrite", lane: jlInteractive, exclusive: @[path]),
      closeWork())
    st.setLength(512, freeze = true)
    doAssert st.plots[0].waiting and st.plots[0].asked >= st.plots[0].since,
      "a busy file dropped the request under way"

proc frozenOncePutOff(fx: Fixtures) =
  ## Freezes a window whose request waits for the order of the record just shown, and one
  ## whose file was read again a moment ago.
  let records = canonical(pilotRecordsSegy(fx.dir))
  block:
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer: st.shutdown()
    st.showsSpectrogram(records)
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    st.setLength(256)
    doAssert st.plots[0].waiting and st.plots[0].asked < st.plots[0].since,
      "the request was not put off"
    st.freezes()
    st.ofOnePiece("put off")
  block:
    let path = canonical(fx.dir / "carried.sgy")
    oneRecord(path, 11)
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer: st.shutdown()
    st.showsSpectrogram(path)
    let old = st.onShow.id
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
    doAssert waitUntil(st.jobs.active.len == 0), "the reread did not finish"
    st.setLength(256)
    doAssert waitUntil((discard st.drainInbox(); st.sessions.anyIt(it.id != old)))
    # (asked already, the answer of 256 ms comes; still put off, the picture stays of 128)
    let asked = st.plots[0].asked >= st.plots[0].since
    st.freezes()
    doAssert st.settle(not st.plots[0].waiting and st.jobs.active.len == 0)
    st.ofOnePiece("frozen after the return", if asked: 256.0 else: 128.0)
    doAssert st.plots[0].traces == @[st.at(0, 0)], "the frozen window lost the same traces"

proc frozenAwayInProject(fx: Fixtures) =
  ## Steps to the next record, freezes while the file is away, and opens the project again.
  privateAccess(AppState)
  let project = fx.dir / "Away"
  let path = canonical(pilotRecordsSegy(fx.dir))
  var st = initAppState(watchEvery = initDuration(hours = 1))
  defer: st.shutdown()
  st.rememberFilesIn(fx.dir / "away-config")
  st.apply Command(kind: ckNewProject, projectPath: project)
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.mainView.shown.len == PilotSeismic and st.jobs.active.len == 0)
  st.folderWatch.stop()
  st.apply Command(kind: ckSelect, traces: @[st.at(0, 2)], mode: smReplace)
  st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
  doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)
  let count = st.onShow.len
  let index = st.at(0, 2) - st.onShow.base
  let next = st.at(1, 2)
  st.sees(path, changing = true, cut = true)
  st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
  doAssert st.plots[0].waiting and st.plots[0].traces == @[next]
  discard st.drainInbox()
  doAssert not st.plots[0].waiting
  st.freezes()
  doAssert "trace 3 · FFID 1" in st.plots[0].title, st.plots[0].title
  doAssert st.settle(st.closing.len == 0 and st.jobs.active.len == 0)
  let kept = st.plotBook.book.resolveTraces(kpAnalysis, st.plots[0].id, count)
  st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Other")
  doAssert st.settle(st.project.dir == fx.dir / "Other" and st.plots.len == 0 and
    st.jobs.active.len == 0)
  st.apply Command(kind: ckOpenProject, projectPath: project)
  doAssert st.settle(st.project.dir == project and st.plots.len == 1 and st.jobs.active.len == 0)
  st.freezes() # a window that waits to be restored stays as it is
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut and st.jobs.active.len == 0 and
    st.plots[0].result.gen > 0 and not st.plots[0].waiting)
  doAssert st.plots[0].traces == @[st.sessions[0].base + index] and
    "trace 3 · FFID 1" in st.plots[0].title, "the project shows another record: " &
    st.plots[0].title & ", it kept " & $kept
  st.ofOnePiece("the project opened again")

type WaitEnd = enum
  weBack = "back"
  weOther = "another file"
  weRemoved = "removed"
  weFailed = "cannot be opened"
  weNoSeismic = "no seismic file"
  weCancelled = "cancelled"

proc waitEnds(fx: Fixtures; how: WaitEnd; typedAway: bool) =
  ## A following window's typed length is used by the file that comes, and goes when none does.
  privateAccess(AppState)
  privateAccess(Pending)
  let what = $how & (if typedAway: ", typed while away" else: "")
  let path = canonical(fx.dir / ("wait " & $ord(how) & $ord(typedAway) & ".sgy"))
  let other = canonical(fx.dir / "other.sgy")
  oneRecord(path, 11)
  oneRecord(other, 22)
  var st = initAppState(watchEvery = initDuration(hours = 1))
  defer: st.shutdown()
  st.showsSpectrogram(path)
  if typedAway:
    st.letGo(path)
    st.setLength(256)
  else:
    st.letGo(path, typed = 256)
  doAssert st.settle(st.closing.len == 0 and st.jobs.active.len == 0)
  doAssert st.plots[0].params.windowMs == 256, "the typed length did not wait for the file"
  template opened(name: string): bool =
    st.sessions.len == 1 and st.sessions[0].path == name and st.mainView.laidOut and
      st.plots[0].result.pick.file == name.extractFilename and not st.plots[0].waiting and
      st.plots[0].traces[0] in st.sessions[0]
  case how
  of weBack, weOther:
    if how == weBack: st.sees(path)
    else: st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
    doAssert st.settle(opened(if how == weBack: path else: other)), what & ": not shown"
    doAssert st.plots[0].params.windowMs == 256, what & ": the typed length was not used"
    st.ofOnePiece(what, 256)
  of weRemoved, weFailed, weNoSeismic, weCancelled:
    case how
    of weRemoved: st.sees(path, exists = false)
    of weNoSeismic:
      writeFile(path, "no seismic file")
      st.sees(path)
    else:
      install()
      fault(path, if how == weFailed: fkFail else: fkHang,
        if how == weFailed: {foMapped} else: {foHeaders})
      st.sees(path)
    if how == weCancelled:
      doAssert waitUntil((discard st.drainInbox(); hung() > 0)), "no open was held"
      doAssert st.plots[0].params.windowMs == 256, "the typed length did not wait for the file"
      st.apply Command(kind: ckCancelJob, job: st.opening[^1].job)
      release(path)
    discard st.drainInbox()
    doAssert st.settle(st.jobs.active.len == 0 and st.opening.len == 0)
    if how notin {weRemoved, weNoSeismic}:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    doAssert st.sessions.len == 0
    st.ofOnePiece(what)
    st.setLength(256)
    discard st.drainInbox()
    doAssert st.plots[0].params.windowMs == 256, "a setting typed after the wait was undone"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
    doAssert st.settle(opened(other)), what & ": the next file was not shown"
    st.ofOnePiece("the next file", 256)

proc correlatedCopyCloses(fx: Fixtures) =
  ## The file changes under its correlated copy and cannot be opened again: the copy closes.
  let path = canonical(fx.dir / "copy.sgy")
  oneRecord(path, 11)
  var st = initAppState(watchEvery = initDuration(hours = 1))
  defer: st.shutdown()
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.mainView.laidOut)
  st.folderWatch.stop()
  st.readyArchive(fx.dir / "copy-refs")
  doAssert st.settle(st.referencesLoaded), "the archive was not read"
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "short",
    trace: st.sessions[0].base, fromMs: 0, toMs: 100))
  doAssert st.settle(st.references.entries.len == 1), "the reference was not stored"
  st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  doAssert st.settle(st.mainView.laidOut and st.onShow.derived and st.jobs.active.len == 0)
  st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
  doAssert st.settle(st.plots[0].result.gen > 0 and not st.plots[0].waiting)
  doAssert st.plots[0].traces[0] in st.onShow
  install()
  fault(path, fkFail, {foMapped})
  st.sees(path, cut = true)
  discard st.drainInbox()
  doAssert waitUntil(st.jobs.active.len == 0), "the reread did not end"
  # its failure lies in the inbox, so no answer of the typed length is taken before the close
  st.setLength(256)
  doAssert st.plots[0].waiting, "the typed length did not request an answer"
  doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0), "the copy stayed open"
  releaseAll()
  setFsHook(nil)
  setIoHook(nil)
  st.ofOnePiece("the correlated copy closed")

proc main*() =
  ## Check the three ways a file is read again, each with a frozen window too, what the
  ## project keeps of a frozen window, and a file that is away for a while or for good.
  for freeze in [false, true]:
    readAgain(replace = false, freeze)
    rereadForce(replace = false, freeze)
    when not defined(windows): # replacing an open mapped file requires delete sharing
      readAgain(replace = true, freeze)
      readAgain(replace = true, freeze, Traces + 1)
      readAgain(replace = true, freeze, fromWatch = true)
      rereadForce(replace = true, freeze)
    optionsInProject(freeze)
  correlationInProject()
  frozenInProject()
  frozenPickFromAnotherFile()
  withFixtures fx:
    fx.frozenWhileAway()
    fx.frozenOncePutOff()
    fx.frozenAwayInProject()
    for how in WaitEnd:
      for typedAway in [false, true]: fx.waitEnds(how, typedAway)
    fx.correlatedCopyCloses()

when isMainModule: main()
