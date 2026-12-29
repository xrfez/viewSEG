## A file that changed on disk never comes back in front of a file asked for since in
## its window. The watch reports and a job gate fix the order. Before the rule, a steady
## change, a cut and a reappearance each cancelled the queued choice. Without the wait kept
## behind the choice, a failed or cancelled choice leaves the window empty. With a return
## still marked behind after another cut, it opens before the next steady look. Without the
## wait's record, a click on the changed file shows its first record.
import std/[assertions, importutils, options, os, sequtils, strutils, times]
import viewSEG/core/[appstate, filelist, inbox, jobs, openchoice, watch]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/files import showPath
from utils/auxfiles import twoRecordsSegy
import utils/[faultyfs, fixtures, waiting]

privateAccess(AppState)
privateAccess(Pending)
privateAccess(Reopen)

type
  DiskChange = enum Steady, Cut, Gone
  ChoiceEnd = enum Show, Fail, Cancel, Third, ThirdFails, ThirdSurvey, Prepared, CutAgain
  ClickOrder = enum ## When the changed file is clicked.
    WhileCut, WhileCutReading, OnReturn, AfterChoice, OpenElsewhere, ChoiceFailsAfter

var lane, secondLane: Gate

proc shown(st: AppState; panel = MainPanel): string =
  let i = st.shownFile(st.findPanel(panel))
  if i >= 0:
    result = st.sessions[i].diskPath

proc report(st: var AppState; path: string; change: DiskChange; size: int64;
    modified: Time) =
  let steady = WatchedFile(path: path, exists: true, kind: fkSegy, size: size,
    modified: modified)
  if change != Steady:
    var first = steady
    first.exists = change == Cut
    first.changing = change == Cut
    first.size = 1
    st.mailbox.post Msg(kind: mkWatched, watched: @[first])
    discard st.drainInbox()
  st.mailbox.post Msg(kind: mkWatched, watched: @[steady])
  discard st.drainInbox()

proc checkChoice(change: DiskChange; finish: ChoiceEnd; running = false; follow = false;
    returnFirst = false): string =
  withFixtures fx:
    let a = canonical(fx.surveySegy)
    let b = canonical(fx.pilotSegy)
    let c = if finish == ThirdSurvey: canonical(fx.surveySps().s) else: canonical(fx.oneTraceSegy)
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer:
      lane.open()
      releaseAll()
      st.shutdown()

    st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
    doAssert st.settle(st.shown() == a and st.panel(MainPanel).laidOut and not st.jobBusy())
    st.folderWatch.stop()
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.settle(st.panel(MainPanel).laidOut and not st.jobBusy())
    if finish == Prepared:
      st.files.entries.add FileEntry(path: c, name: c.extractFilename, kind: fkSegy,
        status: fsSteady, size: getFileSize(c), modified: getLastModificationTime(c))
      var settings = st.settings
      settings.files.prepareNext = true
      st.apply Command(kind: ckSettings, settings: settings)
      st.apply Command(kind: ckView, panel: MainPanel,
        view: fitAll(st.panel(MainPanel).layout, 800, 600))
      st.apply Command(kind: ckPrepare, panel: MainPanel, path: c)
      doAssert st.settle(not st.prepared.session.isNil), "the third choice was not prepared"
    let size = getFileSize(a)
    let modified = if change == Steady:
      getLastModificationTime(a) + initDuration(seconds = 9)
    else:
      getLastModificationTime(a)
    if change == Steady:
      setLastModificationTime(a, modified)
    if running:
      faultyfs.install()
      fault(b, fkHang, {foMapped})
    else:
      lane.close()
      discard st.jobs.submit(JobSpec(title: "Hold", lane: jlInteractive),
        proc (ctx: JobContext) = lane.waitAt(ctx))
    if finish in {Fail, ThirdFails}:
      faultyfs.install()
      fault(if finish == Fail: b else: c, fkFail, {foMapped})
    if returnFirst:
      st.report(a, change, size, modified)
    if follow:
      st.files.entries.add FileEntry(path: b, name: b.extractFilename, kind: fkSegy,
        status: fsSteady, modified: getLastModificationTime(b), isNew: true)
      st.apply Command(kind: ckFollowLatest, followLatest: true)
    else:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
    if finish == Third:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: c)
    let job = st.opening[^1].job
    if running:
      doAssert waitUntil(hung() > 0), "the choice was not reading"
    if not returnFirst:
      st.report(a, change, size, modified)
    let pending = st.jobs.info(job).get
    let kept = pending.state == (if running: jsRunning else: jsQueued) and
      not pending.cancelRequested
    let words = st.reopening(MainPanel)
    if running:
      release(b)
    case finish
    of Show, Fail, Third: discard
    of Cancel, CutAgain:
      if finish == CutAgain:
        st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: a, exists: true,
          kind: fkSegy, size: 1, modified: modified, changing: true)])
        discard st.drainInbox()
      st.apply Command(kind: ckCancelJob, job: job)
    of ThirdFails, ThirdSurvey, Prepared:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: c)
      if finish == Prepared:
        doAssert st.shown() == c, "the prepared choice did not show immediately"
    lane.open()
    if finish == CutAgain:
      doAssert st.settle(not st.jobBusy()), "the cancelled open did not end"
      doAssert st.shown() == "", "the return opened while its file was changing"
      st.report(a, change, size, modified)
    doAssert st.settle(not st.jobBusy() and st.opening.len == 0 and
      st.panel(MainPanel).laidOut), "no file was shown after " & $change & " / " & $finish
    let expected = case finish
      of Show: b
      of Fail, Cancel, ThirdFails, ThirdSurvey, CutAgain: a
      of Third, Prepared: c
    let scenario = $change & " / " & $finish
    if not kept:
      result = scenario & ": returning file cancelled the pending choice"
    elif finish == Show and words != (b, false):
      result = scenario & ": the window speaks of the file that is not coming"
    elif st.shown() != expected:
      result = scenario & ": expected " & expected.extractFilename & ", got " &
        st.shown().extractFilename
    elif expected == a:
      let k = st.findPanel(MainPanel)
      if st.panels[k].layers[0].source.gather != 1:
        result = scenario & ": the return lost its record"

proc checkTwoWindows(cancel: bool; leaveSecond = false) =
  withFixtures fx:
    let a = canonical(twoRecordsSegy(fx.dir))
    let b = canonical(fx.surveySegy)
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer:
      lane.open()
      st.shutdown()
    let second = st.addPanel()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
    doAssert st.settle(st.shown() == a and st.panel(MainPanel).laidOut)
    st.folderWatch.stop()
    st.apply Command(kind: ckShowFile, panel: second, path: a)
    st.apply Command(kind: ckGather, panel: second, gather: 1)
    st.apply Command(kind: ckFilter, panel: MainPanel,
      filter: TraceFilter(seismic: true, components: {13'u8}))
    st.apply Command(kind: ckAuxWindow, onScreen: true)
    doAssert st.settle(st.panel(second).laidOut and not st.jobBusy())
    let old = st.sessions[st.shownFile(st.findPanel(second))].id
    lane.close()
    let blocker = st.jobs.submit(JobSpec(title: "Hold choice", lane: jlBackground,
      exclusive: @[b]), proc (ctx: JobContext) = lane.waitAt(ctx))
    doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
    let choice = st.opening[^1].job
    st.report(a, Cut, getFileSize(a), getLastModificationTime(a))
    doAssert st.settle(st.shown(second) == a and
      st.panel(second).layers[0].source.file != old and st.panel(second).laidOut),
      "the second window did not get its file back"
    doAssert st.shown() != a and st.files.chosen == b,
      "the second window's return took over Seismic"
    doAssert st.panel(second).layers[0].source.gather == 1, "the second window lost its record"
    doAssert st.panels[st.auxIndex].layers.len == 0, "Aux followed the second window"
    let other = if leaveSecond: canonical(fx.oneTraceSegy) else: a
    if leaveSecond:
      st.apply Command(kind: ckShowFile, panel: second, path: other)
      doAssert st.settle(st.shown(second) == other and st.panel(second).laidOut)
    if cancel:
      st.apply Command(kind: ckCancelJob, job: choice)
    lane.open()
    let wanted = if cancel: a else: b
    doAssert st.settle(st.shown() == wanted and st.panel(MainPanel).laidOut and not st.jobBusy()),
      "Seismic did not resolve its choice"
    doAssert st.shown(second) == other, "Seismic removed the second window's file"
    let aux = st.shownFile(st.auxIndex)
    doAssert aux >= 0 and st.sessions[aux].diskPath == wanted, "Aux did not follow Seismic"
    if cancel:
      doAssert st.panel(MainPanel).layers[0].filter.components == {13'u8},
        "the deferred return lost its component filter"

proc checkClick(order: ClickOrder) =
  ## The file waited for is clicked: it comes back at its record, with its filter.
  withFixtures fx:
    let a = canonical(twoRecordsSegy(fx.dir))
    let b = canonical(fx.surveySegy)
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer:
      lane.open()
      releaseAll()
      st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
    doAssert st.settle(st.shown() == a and st.panel(MainPanel).laidOut)
    st.folderWatch.stop()
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    st.apply Command(kind: ckFilter, panel: MainPanel,
      filter: TraceFilter(seismic: true, components: {13'u8}))
    if order == OpenElsewhere:
      let second = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: second, path: a)
    doAssert st.settle(st.panel(MainPanel).laidOut and not st.jobBusy())
    let size = getFileSize(a)
    let modified = getLastModificationTime(a)
    lane.close()
    if order == WhileCutReading:
      faultyfs.install()
      fault(a, fkHang, {foMapped})
    else:
      # `OpenElsewhere` needs the return to open while the choice is held.
      let blocker = st.jobs.submit(if order == OpenElsewhere:
          JobSpec(title: "Hold", lane: jlBackground, exclusive: @[b])
        else: JobSpec(title: "Hold", lane: jlInteractive),
        proc (ctx: JobContext) = lane.waitAt(ctx))
      doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning)
    let click = Command(kind: ckShowFile, panel: MainPanel, path: a)
    case order
    of WhileCut, WhileCutReading, ChoiceFailsAfter:
      st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: a, exists: true,
        kind: fkSegy, size: 1, modified: modified, changing: true)])
      discard st.drainInbox()
      st.apply click
      if order == WhileCutReading:
        doAssert waitUntil(hung() > 0), "the clicked file was not reading"
      st.report(a, Steady, size, modified)
    of OnReturn:
      st.report(a, Cut, size, modified)
      doAssert st.opening.len == 1, "the return was not under way"
      st.apply click
    of AfterChoice, OpenElsewhere:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
      st.report(a, Cut, size, modified)
      if order == OpenElsewhere:
        doAssert st.settle(st.sessions.anyIt(it.diskPath == a)), "the file is not open"
        doAssert st.shown() == "", "the return took the place of the choice"
      st.apply click
    if order == ChoiceFailsAfter:
      faultyfs.install()
      fault(b, fkFail, {foMapped})
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
    if order == WhileCutReading:
      release(a)
    lane.open()
    doAssert st.settle(st.shown() == a and st.panel(MainPanel).laidOut and
      st.opening.len == 0 and not st.jobBusy()), $order & ": the clicked file is not shown"
    let layer = st.panel(MainPanel).layers[0]
    doAssert layer.source.gather == 1, $order & ": the click lost the record"
    doAssert layer.filter.components == {13'u8}, $order & ": the click lost the filter"
    doAssert st.reopens.len == 0, $order & ": the wait outlived the click"

proc main*() =
  var failures: seq[string] = @[]
  for change in DiskChange:
    let failure = checkChoice(change, Show)
    if failure.len > 0:
      failures.add failure
  for finish in [Fail, Cancel, Third, ThirdFails, ThirdSurvey, Prepared]:
    let failure = checkChoice(Cut, finish)
    if failure.len > 0:
      failures.add failure
  doAssert failures.len == 0, failures.join("\n")
  doAssert checkChoice(Cut, Show, running = true) == "", "a running choice was cancelled"
  doAssert checkChoice(Cut, Show, follow = true) == "", "the followed file was cancelled"
  doAssert checkChoice(Cut, Fail, returnFirst = true) == "", "the failed choice lost the return"
  doAssert checkChoice(Cut, CutAgain) == "", "a second cut lost the return"
  for cancel in [false, true]:
    checkTwoWindows(cancel)
  checkTwoWindows(cancel = true, leaveSecond = true)
  for order in ClickOrder:
    checkClick(order)

when isMainModule:
  main()
