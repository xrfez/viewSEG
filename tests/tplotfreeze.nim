## New plot windows follow the Seismic plot unless frozen, the same way an
## unfrozen spectrum window follows it.
##
## - not frozen (the default): the window shows the selection in the record
##   on show when there is one, else what that view shows of the record with
##   no selection; a change of the selection, the record, the sort, a kill
##   or the plot's filters asks again, and another file opened in the plot
##   is followed;
## - a file that cannot feed the view (a vibrator signature of a record with
##   no pilot) leaves the window open and says so, and a file that can
##   brings the numbers back;
## - frozen: the traces and the file stay through a selection change and a
##   new file, the title names that file and those traces, and unfreezing
##   follows at once;
## - closing the file a frozen window is frozen on keeps the numbers it has,
##   as a frozen spectrum window does, and waits for nothing;
## - several selection changes in a row leave one request of the window
##   waiting (the latest), not a pile.
##
## Seen to fail: with the windows locked to the traces that opened them,
## "the spectrogram did not follow the selection".
## Without the open-file check, a frozen FFT tried to read the closed file and raised IndexDefect.
## Without the shown-session check in `shownAndLaidOut`, the empty panel read sessions[-1].
## Without the listed/open check in the watch, closing an unlisted file was reported as a removal.
## Waiting only for layout could report "an unfrozen window did not follow the new file".
## With the no-selection open left empty, a Spectrogram on a 24-trace
## record did not show trace 1 alone.
## Skipping the kill or dead check picks the first killed or dead trace.
## Without the empty-selection check the Spectrogram replaces a selection.
## Without the Spectrogram kind check a correlation opens on the default trace.
## With the whole-order Spectrogram fallback, clearing the selection averaged the record.
## Without the edits' stamp in `pickChanged`, a killed trace 1 stayed the window's trace.
## With every choice stamped as the plot's own, a kill took a window off the trace it was
## opened on.
## Without the wait for the panel's order, a step to the next record blanked both windows;
## with the wait asking at once, it asked for the old record's trace at every change; with
## only the layout waited for, a plot whose order was still to come said it shows no trace.
##
## Break to see it fail: in `followSpectra`, skip the repick (an FFT window
## keeps the traces it was opened on: "the FFT window did not follow the
## selection"). The same skip in `followPlots` fails the New plot blocks.

import std/[assertions, importutils, options, os, sequtils, strutils, times]
import viewSEG/core/[inbox, jobs, state, tracerules, watch]
import utils/[fixtures, waiting]

const Land = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"

var openLane: Gate

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc shownAndLaidOut(st: AppState; path: string): bool =
  let i = st.shownFile(st.findPanel(MainPanel))
  result = false
  if i >= 0:
    result = st.sessions[i].path == path and st.panel(MainPanel).laidOut

proc answered(st: AppState; w: int): bool =
  w < st.plots.len and st.plots[w].result.gen > 0 and not st.plots[w].waiting

proc ids(s: Session; traces: openArray[int]): seq[int] =
  for t in traces: result.add s.base + t

proc main*() =
  privateAccess(AppState) # to hold back a panel's order

  withFixtures fx:
    var st = initAppState()
    let path = fx.surveySegy()
    block watchWithdrawsAnOpenFile:
      let pilot = fx.pilotSegy()
      let box = initInbox()
      let watcher = newFolderWatch(box.poster, initDuration(days = 1))
      var mail: seq[Msg] = @[]
      template saw(wanted: string): bool =
        block:
          box.drainInto(mail)
          mail.anyIt(it.watched.anyIt(it.path == wanted and it.exists))
      watcher.watchOpen(@[path, pilot])
      doAssert waitUntil(saw(pilot)), "the watch missed the open pilot"
      watcher.watchOpen(@[path], again = path)
      doAssert waitUntil(saw(path)), "the watch missed the changed open-file list"
      doAssert not mail.anyIt(it.watched.anyIt(it.path == pilot and not it.exists)),
        "closing an unlisted file was reported as a removal"

    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
      st.panel(MainPanel).shown.len > 0)
    var s = st.sessions[0]

    block opensOnOneTrace:
      doAssert st.panel(MainPanel).shown.len == 24
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert st.plots[0].traces == @[s.base],
        "a Spectrogram opened on a record of 24 traces shows trace 1 alone"
      doAssert st.settle(st.answered(0)) and st.plots[0].result.used == 1
      doAssert st.plots[0].title.startsWith("Spectrogram 1: trace 1 ·")
      doAssert st.plots[0].headLine.startsWith("trace 1 ·")
      st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation)
      doAssert st.plots[0].result.awaiting, "a correlation with no selection must ask for a trace"
      st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)

    block skipsKilled:
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base],
        on: true)
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert st.plots[0].traces == @[s.base + 1], "the default did not skip the killed trace"
      doAssert st.settle(st.answered(0)) and st.plots[0].result.used == 1
      st.apply Command(kind: ckSelect, traces: @[s.base + 2], mode: smReplace)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
      st.apply Command(kind: ckClearSelection)
      doAssert st.plots[0].traces == @[s.base + 1] and st.plots[1].traces == @[s.base + 1],
        "both windows must follow the first unkilled trace when the selection is cleared"
      st.apply Command(kind: ckClosePlot, plot: st.plots[1].id)
      st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)

    block followsKillAndRestore:
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      st.apply Command(kind: ckSelect, traces: @[s.base + 2], mode: smReplace)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
      st.apply Command(kind: ckClearSelection)
      # opened on the trace under the pointer, with nothing selected
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[s.base + 5])
      doAssert st.settle(st.answered(0) and st.answered(1) and st.answered(2))
      let asks = st.plots[0].asks
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base],
        on: true)
      for w in 0..1:
        doAssert st.plots[w].traces == @[s.base + 1],
          "killing the trace shown was not followed by window " & $w & ": " & $st.plots[w].traces
      doAssert st.plots[2].traces == @[s.base + 5], "a kill took a window off its own trace"
      doAssert st.settle(st.answered(0) and st.answered(1))
      for w in 0..1: doAssert st.plots[w].result.problem.len == 0, st.plots[w].result.problem
      for n in 0..<20: discard st.drainInbox()
      doAssert st.plots[0].asks == asks + 1, "one kill must ask once"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base + 9],
        on: true)
      doAssert st.plots[0].asks == asks + 1, "killing another trace must not ask"
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      for w in 0..1:
        doAssert st.plots[w].traces == @[s.base],
          "the trace restored did not come back to window " & $w
      doAssert st.plots[2].traces == @[s.base + 5]
      for n in 0..2: st.apply Command(kind: ckClosePlot, plot: st.plots[0].id)

    block followsSelection:
      st.apply Command(kind: ckSelect, traces: ids(s, @[0, 1]), mode: smReplace)
      st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope)
      doAssert st.plots.len == 3, st.log[st.log.len - 1].text
      doAssert st.plots[0].traces == ids(s, @[0, 1]), "the selection must win over the default"
      doAssert st.plots[1].traces == ids(s, @[0]), "an envelope is of the first selected"
      doAssert not st.plots[0].frozen
      doAssert st.settle(st.answered(0) and st.answered(1) and st.answered(2))
      st.apply Command(kind: ckSelect, traces: ids(s, @[4, 5, 6]), mode: smReplace)
      doAssert st.plots[0].traces == ids(s, @[4, 5, 6]),
        "the spectrogram did not follow the selection: " & $st.plots[0].traces
      doAssert st.plots[1].traces == ids(s, @[4]),
        "the envelope did not follow the selection: " & $st.plots[1].traces
      doAssert st.plots[2].traces == ids(s, @[4])
      doAssert st.settle(st.answered(0) and st.plots[0].result.gen == st.plots[0].asked)

    block followsRecord:
      # no selection: the record's own traces; the next record is followed
      st.apply Command(kind: ckClearSelection)
      doAssert st.plots[0].traces == @[s.base], "clearing the selection must pick trace 1 alone"
      doAssert st.plots[1].traces == @[s.base],
        "with no selection the envelope is not the record's first trace: " & $st.plots[1].traces
      doAssert st.settle(st.answered(0) and st.answered(1))
      let asks = st.plots[0].asks
      for g in [1, 0, 1]:
        let had = st.plots[0].asks
        st.apply Command(kind: ckGather, panel: MainPanel, gather: g)
        doAssert not st.panel(MainPanel).laidOut
        doAssert st.plots[0].asks == had, "the old record's trace was asked for again"
        for w in 0..1:
          doAssert st.plots[w].result.problem.len == 0 and st.plots[w].waiting and
            st.plots[w].traces.len == 1,
            "window " & $w & " dropped its picture before the record was laid out: " &
            st.plots[w].result.problem
        doAssert st.settle(st.panel(MainPanel).shown.len > 0 and st.answered(0) and
          st.answered(1))
        doAssert st.plots[0].traces == @[s.base + g * Channels]
        doAssert st.plots[0].asks == had + 1, "one step must ask once"
      # the layout comes before the order: laid out, with no trace listed yet
      let k = st.findPanel(MainPanel)
      let shown = st.panels[k].shown
      st.panels[k].shown = @[]
      discard st.drainInbox()
      doAssert st.plots[0].result.problem.len == 0 and st.plots[0].waiting,
        "a plot whose order is still to come was taken for an empty one: " &
        st.plots[0].result.problem
      st.panels[k].shown = shown
      doAssert st.settle(st.answered(0) and st.answered(1))
      doAssert st.plots[0].traces == @[s.base + Channels]
      s = st.sessions[0]
      doAssert st.plots[1].traces == @[s.base + Channels],
        "the envelope did not follow the record: " & $st.plots[1].traces
      doAssert st.plots[0].traces == @[s.base + Channels]
      doAssert st.plots[0].asks > asks, "the spectrogram did not ask again for the record"
      doAssert st.plots[0].record.len > 0

    block followsSort:
      st.apply Command(kind: ckClearSelection)
      doAssert st.settle(st.panel(MainPanel).shown.len > 0)
      let before = st.plots[1].traces
      st.apply Command(kind: ckSort, panel: MainPanel,
        order: @[SortKey(field: hfChannel, descending: true)])
      doAssert st.settle(st.panel(MainPanel).shown.len > 0 and
        st.panel(MainPanel).shown[0] == 2 * Channels - 1)
      doAssert st.plots[1].traces != before,
        "the envelope did not follow the sort: still " & $st.plots[1].traces
      doAssert st.plots[1].first == st.panel(MainPanel).shown[0]
      doAssert st.plots[0].traces == @[s.base + 2 * Channels - 1]
      st.apply Command(kind: ckSort, panel: MainPanel, order: @[])
      doAssert st.settle(st.panel(MainPanel).shown.len > 0 and st.panel(MainPanel).shown[0] == Channels)

    block followsEditsAndFilters:
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 0)
      doAssert st.settle(st.panel(MainPanel).laidOut)
      s = st.sessions[0]
      st.apply Command(kind: ckSelect, traces: ids(s, @[0, 1, 2]), mode: smReplace)
      doAssert st.settle(st.answered(0) and st.plots[0].result.gen == st.plots[0].asked)
      let asks = st.plots[0].asks
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base + 1],
        on: true)
      discard st.drainInbox()
      doAssert st.plots[0].asks == asks + 1, "the kill was not followed"
      doAssert st.settle(st.answered(0) and st.plots[0].result.leftOut == 1),
        $st.plots[0].result.leftOut
      let filterAsks = st.plots[0].asks
      st.apply Command(kind: ckProcessing, panel: MainPanel,
        processing: Processing(band: pbBandPass, f1: 5, f2: 8, f3: 40, f4: 50))
      doAssert st.plots[0].asks == filterAsks + 1, "the filters were not followed"
      doAssert st.plots[0].traces == ids(s, @[0, 1, 2]),
        "a filter change re-picked the traces: " & $st.plots[0].traces
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base + 1],
        on: false)
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: Processing())
      discard st.drainInbox()

    block frozenKeepsTracesAndFile:
      var p = st.plots[0].params
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p, plotFrozen: true)
      let frozen = st.plots[0].traces
      let file = st.plots[0].file
      let asks = st.plots[0].asks
      doAssert file in st.plots[0].title and "trace" in st.plots[0].title,
        "the title does not name the file and traces: " & st.plots[0].title
      st.apply Command(kind: ckSelect, traces: ids(s, @[8, 9]), mode: smReplace)
      doAssert st.plots[0].traces == frozen and st.plots[0].asks == asks,
        "a frozen window followed the selection"
      doAssert st.plots[1].traces == ids(s, @[8]), "the unfrozen envelope did not follow"
      let other = fx.pilotSegy()
      # Return to the first file both before the next open runs and after it posts.
      for posted in [false, true]:
        openLane.close()
        defer: openLane.open()
        discard st.jobs.submit(JobSpec(title: "Hold the open lane", lane: jlInteractive),
          proc (ctx: JobContext) = openLane.waitAt(ctx))
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
        let queued = st.jobs.queued(jlInteractive)
        doAssert queued.len > 0, "the next open was not queued"
        if posted:
          openLane.open()
          doAssert waitUntil(st.jobs.info(queued[^1]).get.state == jsDone),
            "the next open did not post"
        doAssert st.shownAndLaidOut(path), "the plot switched before taking the open"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        openLane.open()
        doAssert st.settle(not st.jobBusy() and st.shownAndLaidOut(path) and st.sessions.len == 1),
          "a superseded open replaced the first file"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
      doAssert st.settle(st.shownAndLaidOut(other) and st.plots[1].file != file),
        "an unfrozen window did not follow the new file: " & st.plots[1].file
      doAssert st.plots[0].traces == frozen and st.plots[0].file == file,
        "a frozen window followed the new file: " & st.plots[0].file & " " & $st.plots[0].traces
      doAssert st.findTrace(frozen[0]) >= 0, "the frozen window's file was closed under it"
      # unfreezing follows at once
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[0].id, plotParams: p, plotFrozen: false)
      doAssert not st.plots[0].frozen and st.plots[0].file != file,
        "unfreezing did not follow: " & st.plots[0].file
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownAndLaidOut(path))
      s = st.sessions[st.shownFile(st.findPanel(MainPanel))]

    block cannotFeedThenRecovers:
      let vib = fx.pilotSegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: vib)
      doAssert st.settle(st.shownAndLaidOut(vib))
      let vibS = st.sessions[st.shownFile(st.findPanel(MainPanel))]
      st.apply Command(kind: ckSelect, traces: @[vibS.base], mode: smReplace)
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator)
      st.apply Command(kind: ckClearSelection)
      doAssert st.plots[^1].view == avVibrator, st.log[st.log.len - 1].text
      let vw = st.plots.high
      doAssert st.settle(st.answered(vw) and st.plots[vw].result.problem == ""),
        st.plots[vw].result.problem
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownAndLaidOut(path) and
        st.plots[vw].result.problem == "this record has no aux reference" and
        not st.plots[vw].waiting), st.plots[vw].result.problem
      doAssert st.plots[vw].view == avVibrator, "the window was closed"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: vib)
      doAssert st.settle(st.shownAndLaidOut(vib) and
        st.answered(vw) and st.plots[vw].result.problem == ""),
        "it did not recover: " & st.plots[vw].result.problem
      st.apply Command(kind: ckClosePlot, plot: st.plots[vw].id)

    block fftFollowsUnlessFrozen:
      ## An FFT window follows the same rule as a New plot window. Seen to
      ## fail while `followFfts` left its traces as opened: "the FFT window
      ## did not follow the selection".
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownAndLaidOut(path))
      s = st.sessions[st.shownFile(st.findPanel(MainPanel))]
      st.apply Command(kind: ckSelect, traces: ids(s, @[0, 1]), mode: smReplace)
      st.apply Command(kind: ckSpectrum, spectrumTraces: @[s.base])
      doAssert st.spectra.len > 1, st.log[st.log.len - 1].text
      let fw = st.spectra.high
      let fid = st.spectra[fw].id
      doAssert st.spectra[fw].traces == @[s.base], "opened on the trace asked for"
      doAssert not st.spectra[fw].frozen
      doAssert st.settle(st.spectra[fw].spectrum.raw.len > 0)
      st.apply Command(kind: ckSelect, traces: ids(s, @[4, 5]), mode: smReplace)
      doAssert st.spectra[fw].traces == ids(s, @[4, 5]),
        "the FFT window did not follow the selection: " & $st.spectra[fw].traces
      st.apply Command(kind: ckClearSelection)
      doAssert st.spectra[fw].traces.len > 0, "with no selection the FFT window shows nothing"
      let asks = st.spectra[fw].asks
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.panel(MainPanel).laidOut and st.panel(MainPanel).shown.len > 0)
      s = st.sessions[0]
      doAssert st.spectra[fw].file == s.name
      doAssert st.findTrace(st.spectra[fw].traces[0]) == 0
      doAssert st.spectra[fw].traces[0] >= s.base + Channels,
        "the FFT window did not follow the record: " & $st.spectra[fw].traces
      doAssert st.spectra[fw].asks > asks, "the FFT window did not ask again for the record"
      var show = st.spectra[fw].display
      st.apply Command(kind: ckSpectrumDisplay, spectrum: fid, spectrumShow: show, frozen: true)
      let frozen = st.spectra[fw].traces
      let file = st.spectra[fw].file
      let frozenAsks = st.spectra[fw].asks
      doAssert "Frozen" in st.spectra[fw].title, st.spectra[fw].title
      st.apply Command(kind: ckSelect, traces: ids(s, @[8]), mode: smReplace)
      doAssert st.spectra[fw].traces == frozen and st.spectra[fw].asks == frozenAsks,
        "a frozen FFT window followed the selection"
      let other = fx.pilotSegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: other)
      doAssert st.settle(st.shownAndLaidOut(other))
      doAssert st.spectra[fw].traces == frozen and st.spectra[fw].file == file,
        "a frozen FFT window followed the new file: " & st.spectra[fw].file
      doAssert st.findTrace(frozen[0]) >= 0, "the frozen FFT window's file was closed under it"
      st.apply Command(kind: ckSpectrumDisplay, spectrum: fid, spectrumShow: show, frozen: false)
      doAssert not st.spectra[fw].frozen and st.spectra[fw].file != file,
        "unfreezing the FFT window did not follow: " & st.spectra[fw].file
      st.apply Command(kind: ckCloseSpectrum, spectrum: fid)

    block liveFollowsRecord:
      ## The live panel follows the record on show, not a selection left in
      ## another record. Seen to fail while `liveTraces` took any selected
      ## trace of the file: "the live panel stayed on the other record".
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownAndLaidOut(path))
      s = st.sessions[st.shownFile(st.findPanel(MainPanel))]
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 0)
      doAssert st.settle(st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckSelect, traces: ids(s, @[2, 3]), mode: smReplace)
      st.apply Command(kind: ckSpectrumPanel, onScreen: true)
      doAssert st.spectra[0].shown and st.spectra[0].traces == ids(s, @[2, 3])
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.panel(MainPanel).laidOut)
      doAssert st.spectra[0].traces.len == 0 or st.spectra[0].traces[0] >= s.base + Channels,
        "the live panel stayed on the other record: " & $st.spectra[0].traces & " " &
        st.spectra[0].record
      st.apply Command(kind: ckSpectrumPanel, onScreen: false)

    block otherPlotKindsFollow:
      ## Correlation and f-k use the same follow as the other New plot kinds.
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownAndLaidOut(path))
      s = st.sessions[st.shownFile(st.findPanel(MainPanel))]
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 0)
      doAssert st.settle(st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckSelect, traces: ids(s, @[0, 1, 2, 3]), mode: smReplace)
      st.apply Command(kind: ckOpenPlot, plotView: avCorrelation)
      st.apply Command(kind: ckOpenPlot, plotView: avFk)
      let c = st.plots.high - 1
      let fk = st.plots.high
      doAssert st.plots[c].view == avCorrelation and st.plots[fk].view == avFk
      doAssert st.plots[c].traces == ids(s, @[0, 1, 2, 3])
      doAssert st.plots[fk].traces == ids(s, @[0, 1, 2, 3])
      st.apply Command(kind: ckSelect, traces: ids(s, @[4, 5, 6, 7]), mode: smReplace)
      doAssert st.plots[c].traces == ids(s, @[4, 5, 6, 7]),
        "the correlation did not follow: " & $st.plots[c].traces
      doAssert st.plots[fk].traces == ids(s, @[4, 5, 6, 7]),
        "the f-k did not follow: " & $st.plots[fk].traces
      st.apply Command(kind: ckClosePlot, plot: st.plots[fk].id)
      st.apply Command(kind: ckClosePlot, plot: st.plots[c].id)

    block closeFrozenFile:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownAndLaidOut(path))
      s = st.sessions[st.shownFile(st.findPanel(MainPanel))]
      # a frozen spectrum and a frozen analysis window of this file
      st.apply Command(kind: ckSelect, traces: @[s.base], mode: smReplace)
      st.apply Command(kind: ckSpectrum, spectrumTraces: @[s.base])
      doAssert st.settle(st.spectra.len > 1 and st.spectra[^1].spectrum.raw.len > 0)
      var show = st.spectra[^1].display
      st.apply Command(kind: ckSpectrumDisplay, spectrum: st.spectra[^1].id, spectrumShow: show,
        frozen: true)
      st.apply Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[s.base])
      let pw = st.plots.high
      doAssert st.settle(st.answered(pw))
      var pp = st.plots[pw].params
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[pw].id, plotParams: pp, plotFrozen: true)
      let specId = st.spectra[^1].id
      let had = st.plots[pw].result.gen
      st.apply Command(kind: ckClose, file: s.id)
      doAssert st.settle(st.sessions.len == 0 or
        st.findSession(s.id) < 0)
      doAssert not st.shownAndLaidOut(path), "a closed file still counted as shown"
      let sw = st.findSpectrum(specId)
      doAssert sw >= 0, "the frozen spectrum window was closed"
      doAssert not st.spectra[sw].waiting, "a frozen spectrum window still waits"
      doAssert st.spectra[sw].spectrum.raw.len > 0, "a frozen spectrum window lost its numbers"
      doAssert st.spectra[sw].spectrum.trace.samples.len > 0, "the recorded trace was lost"
      doAssert st.findPlot(st.plots[pw].id) >= 0
      doAssert not st.plots[pw].waiting, "a frozen analysis window still waits"
      doAssert st.plots[pw].result.gen == had and st.plots[pw].result.plots.len > 0,
        "a frozen analysis window lost its numbers: " & st.plots[pw].result.problem
      discard st.shutdown()

    block latestWins:
      var g = initAppState()
      g.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert g.settle(g.sessions.len == 1 and g.panel(MainPanel).laidOut)
      let gs = g.sessions[0]
      g.apply Command(kind: ckSelect, traces: @[gs.base], mode: smReplace)
      g.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert g.plots.len == 1
      for n in 0 .. 7:
        g.apply Command(kind: ckSelect, traces: @[gs.base + n], mode: smReplace)
      doAssert g.analysisQueued <= 1, "selection changes queued " & $g.analysisQueued &
        " requests"
      doAssert g.settle(g.answered(0) and g.plots[0].result.gen == g.plots[0].asked)
      doAssert g.plots[0].traces == @[gs.base + 7], "the latest selection lost: " &
        $g.plots[0].traces
      discard g.shutdown()

    block followsRule:
      # a project rule kills the record's first trace, shown and then hidden
      var g = initAppState()
      g.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
      doAssert g.settle(g.sessions.len == 1 and g.panel(MainPanel).shown.len > 0)
      g.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert g.settle(g.panel(MainPanel).shown.len > 0)
      let first = g.sessions[0].base + g.panel(MainPanel).shown[0]
      g.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert g.plots[0].traces == @[first]
      var rule = Command(kind: ckTraceRule, ruleLine: 1001, rulePoint: 101, ruleIndex: 1,
        ruleComponent: 12, ruleKind: rkKilled, ruleOn: true, ruleAlways: true)
      for hide in [false, true]:
        var settings = g.settings
        settings.hideKilled = hide
        g.apply Command(kind: ckSettings, settings: settings)
        rule.ruleForget = false
        g.apply rule
        doAssert g.settle(g.plots[0].traces == @[first + 1] and g.answered(0)),
          "a trace killed by a rule stayed: " & $g.plots[0].traces
        doAssert g.plots[0].result.problem.len == 0, g.plots[0].result.problem
        rule.ruleForget = true
        g.apply rule
        doAssert g.settle(g.plots[0].traces == @[first] and g.answered(0)),
          "a rule taken away was not followed: " & $g.plots[0].traces
      discard g.shutdown()

    block deadUnreadableAndAllKilled:
      var g = initAppState()
      let path = fx.deadAndNotANumberSegy()
      g.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert g.settle(g.sessions.len == 1 and g.panel(MainPanel).shown.len == Channels)
      let base = g.sessions[0].base
      g.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true,
        edited: @[base, base + 1, base + 2, base + 3])
      var settings = g.settings
      settings.hideKilled = true
      g.apply Command(kind: ckSettings, settings: settings)
      doAssert g.settle(g.panel(MainPanel).shown.len == Channels - 4)
      doAssert g.panel(MainPanel).shown[0] == 4
      g.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert g.plots[0].traces == @[base + 5], "the default did not skip the dead trace"
      g.apply Command(kind: ckClosePlot, plot: g.plots[0].id)
      g.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true, edited: @[base + 5])
      g.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert g.settle(g.answered(0))
      doAssert g.plots[0].traces == @[base + 6] and g.plots[0].result.notNumber == 1,
        "the default did not report the unreadable trace"
      g.apply Command(kind: ckClosePlot, plot: g.plots[0].id)
      settings.hideKilled = false
      g.apply Command(kind: ckSettings, settings: settings)
      doAssert g.settle(g.panel(MainPanel).shown.len == Channels)
      var all: seq[int] = @[]
      for i in 0..<Channels: all.add base + i
      g.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, on: true, edited: all)
      g.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
      doAssert g.settle(g.answered(0))
      doAssert g.plots[0].traces == @[base] and g.plots[0].result.leftOut == 1,
        "with every trace killed, the default must name trace 1"
      discard g.shutdown()

when isMainModule:
  main()
