## Pins the back edges of the open-file cycle that no test drove.
##
## A reopen with options that fails after the watch has let the file go is
## opened again as it was: one new "Open" job, and the file stays chosen.
## The same when that open fails outright. A failed read of a correlated
## view, retried, opens the origin again (the shown session is not a file).
## Showing a file prepared in the background starts no open job, and the
## file is in the recent files.
##
## Seen to fail: with `openAsItWas` not called from `reopenFailed`, "no new
## Open after the failed reopen: opens 2, chosen"; with it not called from
## `endOpening`, "no new Open after the open failed: opens 2, chosen"; with
## the derived `reopen` not calling `reopen` on the origin, "the origin was
## not opened again (opens 1)"; with the prepared session not adopted, "the
## prepared file was not shown".
## With the default local mapping on Windows, injecting the failed read
## stopped at "the file is not mapped" because the map had no guard slot.
## A job title holding either path separator is left out (`{DirSep, AltSep}`).
## Checking only `DirSep` keeps a Windows title that uses '/'. Checking only
## for '/' left "List the files in" and a temporary Windows path in the
## prepared file's job sequence.
##
## The sequences (swap, revive, reopen, changed on disk) compare the chosen file,
## `opening`, the jobs that ran and viewSEG's own words, once no job is left. A
## file shown in two panels and opened again is shown new in both, each at its own
## gather. Seen to fail: with `showAgain` not called from `adopt`, sequenceSwap:
## "panel 2 shows file 1 at gather 0, not file 2 at gather 0"; with `openAsItWas`
## not called from `reopenFailed`, sequenceRevive's scene (no file chosen, one Open).
##
## The swap and reopen hold the file until its replacement is adopted, then wait
## for each panel to lay out after the close. Without the check for the old file's
## close, sequenceSwap logged two "is busy" warnings after a successful swap.
##
## Finishing the close before adoption caught a missing second panel when
## showAgain was skipped. Looking up the job again after a refused hold warned
## when the close finished in between. Suppressing every warning hid a writer.
## Retrying after a writer finished showed the panels without another request.
## Refusing the prepared file while a different file closed held back the main panel.
## When the pending open kept only its last panel, a cut followed by a stable look
## lost the main panel or the second panel's gather. Opening for a panel already
## closed failed with an index of -1. Asking to show each return separately lost
## the first panel's pending open. Attaching returns to an already adopted file
## left records missing after the close. Attaching a survey's return to a recording
## open that did not start indexed an empty list. Ignoring the panels on a fallback
## open lost the second panel. Selecting a closed replacement panel reopened the
## file after both panels were closed. When adoption withdrew no wait, the first
## pending open was assigned to the wrong panel; when it cancelled ordinary opens,
## the newer ordinary open was lost.
## Seen to fail: with `reopening` matching only the open's own panel, "the second
## waiting panel does not say it reopens: SameGather"; with `retryPanel` opening for
## its one panel, "a waiting panel did not get the new session: RetryFirst"; with
## `showReturning` not keeping an open already asked for in a third panel, the same
## for AskedThird; with `clearSession` keeping `reopens`, "the waits outlived the
## project" (and the old file opened in the next project for New, Open and Close
## project); with it not telling the watch, "the watch still reports the file left
## behind".
## With Aux waiting on its own, choosing another file in Seismic left the
## cut file open with neither window showing it.
## With the live watch running during a simulated cut on Windows, it reported
## the unchanged file as stable and reopened it before the test sent its
## stable report. The wait for zero open files timed out.

import std/[assertions, atomics, importutils, locks, options, os, sequtils, strutils, times]
import parseSEG
import parseSEG/model/traceindex {.all.}
import parseSEG/io/memsource
import parseSEG/private/mapguard {.all.}
from viewSEG/core/cutgatherjobs import cutGatherSpec
from viewSEG/core/outputjobs import outputSpec
import viewSEG/core/jobs {.all.}
import viewSEG/core/references
import viewSEG/core/state {.all.}
import viewSEG/core/appstate
import viewSEG/core/watch {.all.}
from viewSEG/remote/stateparts import pictureOf
from viewSEG/remote/toolargs import Frontend
from utils/auxfiles import twoRecordsSegy
import utils/[faultyfs, fixtures, waiting]

privateAccess(AppState)
privateAccess(Pending)
privateAccess(SeismicFile)
privateAccess(MapOwner)
privateAccess(MemFileSource)
privateAccess(GuardSlot)
privateAccess(FolderWatch)
privateAccess(WatchObj)

func has(log: MessageLog; part: string): bool =
  for e in log:
    if part in e.text: return true
  false

func opens(st: AppState; name: string): int =
  for j in st.jobs.list:
    if j.spec.title == "Open " & name: inc result

func jobsIdle(st: AppState): bool =
  for j in st.jobs.list:
    if j.state in {jsQueued, jsRunning}: return false
  true

proc viewOf(st: AppState; first, last: float64): Viewport =
  result = fitAll(st.panel(MainPanel).layout, 800, 600)
  result.traces = Span(lo: first - 0.5, hi: last + 0.5)

proc showIt(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == path and
    st.panel(MainPanel).laidOut and st.jobsIdle), "not shown: " & path

proc markReadFailed(s: Session) =
  ## Simulate a persistent mapped read failure in the source's tracking slot.
  let f = s.filePtr
  doAssert f != nil and f.map != nil and f.map.src != nil and f.map.src.guard != nil,
    "the source has no read failure slot"
  f.map.src.guard.failed.store(true, moSequentiallyConsistent)

proc letWatchGo(st: var AppState; path: string; c: OpenChoice): int =
  ## Hangs a reopen of `path` and lets the watch show it again. The reopen
  ## job is marked revived; how many Open jobs the name had is returned.
  let name = path.extractFilename
  let size = st.sessions[0].size
  result = st.opens(name)
  fault(path, fkHang, {foMapped})
  st.apply Command(kind: ckReopen, reopenPath: path, openChoice: c)
  doAssert waitUntil(hung() > 0), "the reopen was not held in its read"
  st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: canonical(path),
    exists: true, kind: fkSegy, size: size + 1, modified: getTime(), changing: false)])
  discard st.drainInbox()
  doAssert st.opening.anyIt(it.reopened and it.revived), "the watch did not revive the reopen"

proc revived(st: var AppState; path: string; before: int; what: string) =
  let name = path.extractFilename
  doAssert st.settle(st.opens(name) == before + 2 and st.sessions.len == 1 and
    st.sessions[0].path == canonical(path) and st.fileList.chosen == canonical(path) and
    st.log.has("It is opened again as it was.")), what & ": opens " & $st.opens(name) &
    ", chosen " & st.fileList.chosen &
    (if st.log.len > 0: ", " & st.log[st.log.len - 1].text else: "")

proc correlated(st: var AppState; raw: string) =
  ## Shows `raw` correlated on demand, so the view reads the open file.
  st.setCorrelateLimit(0)
  var settings = st.settings
  settings.files.prepareNext = false
  st.apply Command(kind: ckSettings, settings: settings)
  st.rememberFilesIn(raw.parentDir / "knot-config")
  when mapsTracked:
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: raw)
  else:
    # Windows maps have no fault handler. The unmapped reader owns a slot
    # where the test can set the same failure flag before Retry.
    st.apply Command(kind: ckReopen, reopenPath: raw, openChoice: OpenChoice(access: acUnmapped))
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut), "not shown"
  doAssert st.settle(st.referencesLoaded), "the archive was not read"
  let trace = st.sessions[0].base
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "knot",
    trace: trace, fromMs: 0, toMs: 100))
  doAssert st.settle(st.references.entries.anyIt(it.name == "knot")), "the sweep was not stored"
  var id = ""
  for e in st.references.entries:
    if e.name == "knot": id = e.id
  st.apply Command(kind: ckSelectReference, refId: id)
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  doAssert st.settle(st.sessions.anyIt(it.derived) and
    st.shownFile(st.findPanel(MainPanel)) >= 0 and
    st.sessions[st.shownFile(st.findPanel(MainPanel))].derived and
    st.sessions.anyIt(not it.derived)), "the correlated record was not shown"

func own(text: string): string =
  ## A line in viewSEG's own words: what parseSEG said after "failed:" and a file's byte
  ## counts are left out (they change with parseSEG and with the fixture, not the cycle).
  result = text
  let f = text.find(" failed: ")
  if f >= 0:
    let last = text.rfind(". ")
    result = text[0 ..< f + len(" failed:")] & " ..." &
      (if last > f: text[last + 1 .. ^1] else: "")
  let b = result.find(" bytes, now ")
  if b >= 0:
    let open = result.rfind(" (", last = b)
    let close = result.find(')', b)
    if open >= 0 and close > b: result = result[0 ..< open] & result[close + 1 .. ^1]

proc scene(st: AppState): string =
  ## The sequence as text: chosen file, opening, the titles of the jobs that ran, in
  ## order, then notices and log in viewSEG's own words. A job cancelled while queued
  ## may leave the list or stay in it as cancelled, so cancelled ones are not listed.
  result = "chosen " & st.fileList.chosen.extractFilename
  result.add "\nopening"
  for o in st.opening:
    result.add " " & o.path.extractFilename
    if o.reopened: result.add "/reopened"
    if o.revived: result.add "/revived"
    if o.unwanted: result.add "/unwanted"
  result.add "\njobs"
  for j in st.jobs.list:
    if j.state in {jsDone, jsFailed} and {DirSep, AltSep} notin j.spec.title:
      result.add "\n  " & j.spec.title
  result.add "\nnotices"
  for n in st.notices:
    result.add "\n  " & own(n.text)
  result.add "\nlog"
  for e in st.log:
    result.add "\n  " & own(e.text)

proc sceneIs(st: var AppState; want: string): bool =
  ## Waits for the last state of the sequence: no job queued or running, and the
  ## sequence reads `want`.
  st.settle(st.jobsIdle and st.scene == want)

proc reopenWhileHeld(st: var AppState; path: string) =
  # Keep the old file's close queued until the new file has taken its place.
  # Each panel then waits for the close, even when the reader lets go at once.
  let old = st.sessions[0].id
  doAssert st.jobs.hold(path), "could not hold the open file"
  try:
    st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
    doAssert st.settle(st.sessions.anyIt(it.id != old)), "the replacement was not adopted"
  finally:
    doAssert st.jobs.release(path), "the file was not held"

func laidOutAt(st: AppState; panel: PanelId; file: SessionId; gather: int): bool =
  template p: untyped = st.panel(panel)
  result = p.laidOut and p.layout.traces > 0 and p.layers.len > 0 and
    p.layers[0].source.file == file and p.layers[0].source.gather == gather

type WatchChange {.pure.} = enum
  SinglePanel, SameGather, AlreadyStable, ClosedBeforeStable, ClosedFirst, ClosedSecond,
  ClosedBoth, ChoseBeforeStable, AdoptedBeforeStable, AdoptedDuringOpen, ChoseFirst,
  ChoseSecond, AskedFirstAgain, AskedSecondAgain, ReclassifiedAsSurvey, RetryFirst, AskedThird

proc forgetPanel(st: var AppState; panel: PanelId) =
  # A second seismic panel has no close command. Remove its panel and reader
  # together to exercise adoption after the panel disappears.
  let k = st.findPanel(panel)
  doAssert k >= 0
  st.readers.delete(k)
  st.tiles.delete(k)
  st.panels.delete(k)

proc initCutState(): AppState =
  # Changing the open files triggers a look even with a long watch interval.
  # Keep the watch registrations, but let the test supply every report.
  result = initAppState()
  result.folderWatch.stop()

proc checkWatchedCut(change: WatchChange) =
  withFixtures fx:
    let path = fx.surveySegy()
    let other = fx.oneTraceSegy()
    var st = initCutState()
    defer:
      if change in {AdoptedDuringOpen, AskedThird}: faultyfs.releaseAll()
      st.shutdown()
    let first = if change in {ClosedBeforeStable, ClosedFirst, ClosedBoth}: st.addPanel()
                else: MainPanel
    let second = if change in {SinglePanel, ReclassifiedAsSurvey}: NoPanel else: st.addPanel()
    let third = if change == AskedThird: st.addPanel() else: NoPanel
    st.apply Command(kind: ckShowFile, panel: first, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(first).laidOut and st.jobsIdle)
    let old = st.sessions[0].id
    let firstGather = if change == SameGather: 0 else: 2
    let secondGather = if change == SameGather: 0 else: 1
    st.apply Command(kind: ckGather, panel: first, gather: firstGather)
    if second != NoPanel:
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      st.apply Command(kind: ckGather, panel: second, gather: secondGather)
    doAssert st.settle(st.laidOutAt(first, old, firstGather) and
      (second == NoPanel or st.laidOutAt(second, old, secondGather)))
    let look = WatchedFile(path: path, exists: true, kind: fkSegy, size: st.sessions[0].size - 1,
      modified: getTime(), changing: change != AlreadyStable)
    st.mailbox.post Msg(kind: mkWatched, watched: @[look])
    if look.changing:
      doAssert st.settle(st.sessions.len == 0 and st.closing.len == 0 and st.jobsIdle),
        "the cut file stayed open"
      if change == ClosedBeforeStable: st.forgetPanel(first)
      if change in {ChoseBeforeStable, AdoptedBeforeStable}:
        if change == ChoseBeforeStable:
          st.apply Command(kind: ckShowFile, panel: first, path: other)
        else:
          st.apply Command(kind: ckOpen, paths: @[other])
        doAssert st.settle(st.sessions.len == 1 and st.sessions[0].path == other and
          st.laidOutAt(first, st.sessions[0].id, 0)), "the other file was not adopted during the wait"
      if change == AdoptedDuringOpen:
        faultyfs.install()
        fault(other, fkHang, {foMapped})
        st.apply Command(kind: ckOpen, paths: @[other])
        doAssert waitUntil(hung() > 0), "the other file was not held before adoption"
      if change == AskedThird:
        faultyfs.install()
        fault(path, fkHang, {foMapped})
        st.apply Command(kind: ckShowFile, panel: third, path: path)
        doAssert waitUntil(hung() > 0), "the third panel's open was not held"
      if change == ReclassifiedAsSurvey:
        copyFile(fx.mapSps().r, path)
        st.files.entries = @[FileEntry(path: path, name: path.extractFilename, kind: fkSpsReceiver)]
      var stable = look
      stable.changing = false
      st.mailbox.post Msg(kind: mkWatched, watched: @[stable])
    discard st.drainInbox()
    if change == ReclassifiedAsSurvey:
      doAssert st.opening.len == 0 and st.sessions.len == 0,
        "a file listed as a survey started a recording open"
      return
    let primary = if change in {ClosedBeforeStable, ChoseBeforeStable, AdoptedBeforeStable}:
                    second
                  else: first
    doAssert st.reopening(primary) == (path, false), "the first waiting panel lost its pending open"
    if second notin [NoPanel, primary]:
      doAssert st.reopening(second) == (path, false),
        "the second waiting panel does not say it reopens: " & $change
    case change
    of ClosedFirst: st.forgetPanel(first)
    of ClosedSecond: st.forgetPanel(second)
    of ClosedBoth:
      st.forgetPanel(second)
      st.forgetPanel(first)
    of ChoseFirst: st.apply Command(kind: ckShowFile, panel: first, path: other)
    of ChoseSecond: st.apply Command(kind: ckShowFile, panel: second, path: other)
    of AdoptedDuringOpen, AskedThird: faultyfs.releaseAll()
    of RetryFirst: st.apply Command(kind: ckRetry, panel: first)
    of AskedFirstAgain: st.apply Command(kind: ckShowFile, panel: first, path: path)
    of AskedSecondAgain: st.apply Command(kind: ckShowFile, panel: second, path: path)
    else: discard
    doAssert st.settle(st.jobsIdle and st.opening.len == 0), "the opens did not finish"
    let fresh = st.sessions.filterIt(it.path == path and it.id != old)
    if change == ClosedBoth:
      doAssert fresh.len == 0, "the file reopened after both panels were closed"
    else:
      doAssert fresh.len == 1, "the waiting panels did not get one new session"
    for (panel, gather) in [(first, firstGather), (second, secondGather), (third, 0)]:
      if panel != NoPanel and st.findPanel(panel) >= 0:
        let choseOther = (panel == first and change in {ChoseBeforeStable, AdoptedBeforeStable,
          AdoptedDuringOpen, ChoseFirst}) or (panel == second and change == ChoseSecond)
        let shown = st.shownFile(st.findPanel(panel))
        if choseOther:
          doAssert shown >= 0 and st.sessions[shown].path == other,
            "the returning file replaced a newer choice"
          doAssert st.settle(st.laidOutAt(panel, st.sessions[shown].id, 0))
        else:
          doAssert shown >= 0 and st.sessions[shown].id == fresh[0].id,
            "a waiting panel did not get the new session: " & $change
          doAssert st.panel(panel).layers[0].source.gather == gather,
            "a waiting panel lost its gather"
          doAssert st.settle(st.laidOutAt(panel, fresh[0].id, gather)),
            "a waiting panel did not lay out its gather"
    doAssert not st.log.has("is busy"), "the close triggered a warning"

type AuxChange {.pure.} = enum
  MoveWhileOpening, MoveWhileWaiting, CloseThenMove, StableLater, StableNow, OpenWhileWaiting,
  CloseWhileWaiting, CloseWhileOpening, RetryOpen, AskAgain, ReopenWithOptions, Rewritten

proc checkWatchedCut(change: AuxChange) =
  withFixtures fx:
    let path = twoRecordsSegy(fx.dir)
    let other = fx.spectrumAuxSegy()
    var st = initCutState()
    defer: st.shutdown()
    st.showIt(path)
    let old = st.sessions[0].id
    let gather = if change in {StableNow, RetryOpen, AskAgain}: 1 else: 0
    st.apply(Command(kind: ckGather, panel: MainPanel, gather: gather))
    if change != OpenWhileWaiting:
      st.apply(Command(kind: ckAuxWindow, onScreen: true))
      doAssert st.settle(st.shownFile(st.auxIndex) == 0 and
        st.panels[st.auxIndex].layers[0].source.gather == gather)
    let size = st.sessions[0].size
    var look = WatchedFile(path: path, exists: true, kind: fkSegy,
      modified: st.sessions[0].modified + initDuration(seconds = 1),
      size: if change == Rewritten: size else: size - 1,
      changing: change notin {StableNow, Rewritten})
    let before = st.opens(path.extractFilename)
    let movedEarly = change in {MoveWhileWaiting, CloseThenMove}
    if look.changing:
      st.mailbox.post(Msg(kind: mkWatched, watched: @[look]))
      doAssert st.settle(st.sessions.len == 0 and st.closing.len == 0 and st.jobsIdle)
      if change in {CloseWhileWaiting, CloseThenMove, OpenWhileWaiting}:
        st.apply(Command(kind: ckAuxWindow, onScreen: change == OpenWhileWaiting))
      if movedEarly:
        st.showIt(other)
      elif change == StableLater:
        doAssert st.pictureOf(st.findPanel(MainPanel), Frontend()) ==
          "waiting for its file to stop changing"
        doAssert st.pictureOf(st.auxIndex, Frontend()) == "nothing shown", "Aux reported a wait"
      look.changing = false
    st.mailbox.post(Msg(kind: mkWatched, watched: @[look]))
    discard st.drainInbox()
    if not movedEarly:
      doAssert st.reopening(MainPanel) == (path, false), $change
      doAssert st.reopening(st.panels[st.auxIndex].id) == ("", false), $change
    case change
    of MoveWhileOpening: st.apply(Command(kind: ckShowFile, panel: MainPanel, path: other))
    of CloseWhileOpening: st.apply(Command(kind: ckAuxWindow, onScreen: false))
    of RetryOpen: st.apply(Command(kind: ckRetry, panel: MainPanel))
    of AskAgain: st.apply(Command(kind: ckShowFile, panel: MainPanel, path: path))
    of ReopenWithOptions:
      st.apply(Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true)))
    else: discard
    doAssert st.settle(st.jobsIdle and st.opening.len == 0)
    let moved = movedEarly or change == MoveWhileOpening
    if moved:
      doAssert st.sessions.allIt(it.path != path),
        "the cut file stayed open after moving: " & $change
    doAssert st.sessions.len == 1, $change
    let expectedOpens = if movedEarly: 0 elif change in {RetryOpen, ReopenWithOptions}: 2 else: 1
    doAssert st.opens(path.extractFilename) == before + expectedOpens, $change
    let shown = st.sessions[0]
    doAssert shown.id != old and shown.path == (if moved: other else: path), $change
    if change == ReopenWithOptions: doAssert shown.facts.opened.choice.verifyAll
    doAssert st.settle(st.laidOutAt(MainPanel, shown.id, gather)), $change
    if change in {CloseWhileWaiting, CloseWhileOpening, CloseThenMove}:
      doAssert st.panels[st.auxIndex].layers.len == 0, $change
    else:
      doAssert st.settle(st.shownFile(st.auxIndex) == 0 and st.panels[st.auxIndex].laidOut and
        st.panels[st.auxIndex].layers[0].source.gather == gather), $change
    doAssert not st.log.has("is busy"), $change

proc checkOrdinaryOpenOrder() =
  withFixtures fx:
    let path = fx.surveySegy()
    let first = fx.oneTraceSegy()
    var st = initAppState(watchEvery = initDuration(hours = 1))
    defer:
      faultyfs.releaseAll()
      st.shutdown()
    faultyfs.install()
    fault(first, fkHang, {foMapped})
    st.apply Command(kind: ckOpen, paths: @[first])
    doAssert waitUntil(hung() > 0), "the first open was not held"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    faultyfs.releaseAll()
    doAssert st.settle(st.jobsIdle and st.opening.len == 0)
    let shown = st.shownFile(st.findPanel(MainPanel))
    doAssert shown >= 0 and st.sessions[shown].path == path,
      "adopting the first file cancelled an ordinary pending open"

type ProjectMove {.pure.} = enum
  NewProject, OpenProject, CloseProject

proc watchedOpen(st: AppState): seq[string] =
  ## The files the folder's watch reports as open (none before it starts).
  result = @[]
  if st.watch.p != nil:
    withLock st.watch.p.lock:
      result = st.watch.p.open

proc checkProjectForgetsWaits(move: ProjectMove) =
  # A file cut short in two panels waits to be shown again; the project is
  # left before the file stops changing, so the next one starts without it.
  withFixtures fx:
    let path = fx.surveySegy()
    let name = path.extractFilename
    var st = initCutState()
    defer: st.shutdown()
    proc made(st: var AppState; dir: string): bool =
      st.settle(st.inProject and st.project.dir == dir and st.projectOpening.len == 0 and
        st.jobsIdle)
    let other = canonical(fx.dir / "Other")
    let first = canonical(fx.dir / "First")
    if move == OpenProject:
      st.apply Command(kind: ckNewProject, projectPath: other)
      doAssert st.made(other), "the other project was not made"
    st.apply Command(kind: ckNewProject, projectPath: first)
    doAssert st.made(first), "the first project was not made"
    let second = st.addPanel()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.jobsIdle)
    st.apply Command(kind: ckShowFile, panel: second, path: path)
    let old = st.sessions[0].id
    st.apply(Command(kind: ckAuxWindow, onScreen: true))
    doAssert st.shownFile(st.auxIndex) == 0
    doAssert st.settle(st.laidOutAt(MainPanel, old, 0) and st.laidOutAt(second, old, 0))
    var look = WatchedFile(path: path, exists: true, kind: fkSegy,
      size: st.sessions[0].size - 1, modified: getTime(), changing: true)
    st.mailbox.post Msg(kind: mkWatched, watched: @[look])
    doAssert st.settle(st.sessions.len == 0 and st.closing.len == 0 and st.jobsIdle),
      "the cut file stayed open"
    doAssert st.reopens.len == 2 and path in st.watchedOpen, "the panels do not wait for the file"
    let before = st.opens(name)
    case move
    of NewProject:
      st.apply Command(kind: ckNewProject, projectPath: canonical(fx.dir / "Second"))
      doAssert st.made(canonical(fx.dir / "Second")), "the next project was not made"
    of OpenProject:
      st.apply Command(kind: ckOpenProject, projectPath: other)
      doAssert st.made(other), "the other project was not opened"
    of CloseProject:
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobsIdle), "the project was not closed"
    doAssert st.reopens.len == 0, "the waits outlived the project"
    doAssert path notin st.watchedOpen, "the watch still reports the file left behind"
    look.changing = false
    st.mailbox.post Msg(kind: mkWatched, watched: @[look])
    discard st.drainInbox()
    doAssert st.settle(st.jobsIdle)
    doAssert st.opens(name) == before and st.sessions.len == 0 and st.opening.len == 0,
      "the file of the project left was opened in the next one"

var closeEnded {.threadvar.}: bool

proc finishClose(jobs: Jobs; id: JobId) {.nimcall, gcsafe, raises: [].} =
  # The only exclusive job in these sequences is the close. Let its worker
  # finish without taking the completion out of the queue on the UI thread.
  let spec = jobs.info(id).get.spec
  if spec.exclusive.len > 0:
    doAssert jobs.release(spec.exclusive[0]), "the close was not held"
    doAssert waitUntil(jobs.info(id).get.state == jsDone), "the close did not finish"
    closeEnded = true

proc finishBlocker(jobs: Jobs; ids: seq[JobId]) {.nimcall, gcsafe, raises: [].} =
  if ids.len > 0:
    doAssert ids.len == 1, "more than the close blocked the panel"
    jobs.finishClose(ids[0])

proc checkCloseOrder(beforeAdopt, twoPanels: bool) =
  withFixtures fx:
    let path = fx.surveySegy()
    var st = initAppState(watchEvery = initDuration(hours = 1))
    let second = if twoPanels: st.addPanel() else: NoPanel
    st.showIt(path)
    let old = st.sessions[0].id
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
    if twoPanels:
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      st.apply Command(kind: ckGather, panel: second, gather: 1)
    doAssert st.settle(st.laidOutAt(MainPanel, old, 2) and
      (not twoPanels or st.laidOutAt(second, old, 1))), "initial records missing"
    doAssert st.jobs.hold(path), "could not hold the open file"
    closeEnded = false
    try:
      if beforeAdopt: afterSubmit = finishClose
      else: afterHold = finishBlocker
      st.apply Command(kind: ckReopen, reopenPath: path, openChoice: OpenChoice(verifyAll: true))
      doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != old),
        "the replacement was not adopted"
      doAssert closeEnded, "the close did not end at the requested step"
    finally:
      afterSubmit = nil
      afterHold = nil
      if not closeEnded: discard st.jobs.release(path)
    let fresh = st.sessions[0].id
    doAssert st.settle(st.jobsIdle and st.closing.len == 0 and st.laidOutAt(MainPanel, fresh, 2) and
      (not twoPanels or st.laidOutAt(second, fresh, 1))), "new records missing after the close"
    doAssert st.sessions[0].facts.opened.choice.verifyAll and st.fileList.chosen == path
    doAssert not st.log.has("is busy"), "the completed close triggered a warning"
    st.shutdown()

proc checkWriter(slice: bool) =
  withFixtures fx:
    let path = fx.surveySegy()
    let source = fx.oneTraceSegy()
    var st = initAppState(watchEvery = initDuration(hours = 1))
    let second = st.addPanel()
    st.showIt(path)
    let spec = if slice: cutGatherSpec(source, path) else: outputSpec(source, path)
    doAssert st.jobs.hold(path)
    let job = st.jobs.submit(spec, proc (ctx: JobContext) {.gcsafe.} = discard)
    let warning = "survey-clean.sgy is busy (a job needs it to itself), so it is not shown."
    let start = st.log.len
    try:
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.log.len == start + 1, "expected one warning for the first panel"
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      doAssert st.log.len == start + 2, "expected one warning per panel"
      for i in start ..< st.log.len:
        doAssert st.log[i].severity == sevWarning and st.log[i].text == warning, st.log[i].text
    finally:
      doAssert st.jobs.release(path)
    doAssert st.settle(st.jobs.info(job).get.state == jsDone and st.jobsIdle), "writer did not end"
    for panel in [MainPanel, second]:
      doAssert panel in st.heldBack and not st.panel(panel).laidOut,
        "a panel resumed when the writer ended"
    st.shutdown()

proc main*() =
  block watchedCutReturns:
    for change in AuxChange: checkWatchedCut(change)
    for change in WatchChange: checkWatchedCut(change)

  block ordinaryOpenOrder:
    checkOrdinaryOpenOrder()

  block projectForgetsWaits:
    for move in ProjectMove: checkProjectForgetsWaits(move)

  block closeEndsBeforeAdopt:
    checkCloseOrder(beforeAdopt = true, twoPanels = true)
    checkCloseOrder(beforeAdopt = true, twoPanels = false)

  block closeEndsBeforeWarning:
    checkCloseOrder(beforeAdopt = false, twoPanels = true)
    checkCloseOrder(beforeAdopt = false, twoPanels = false)

  block userJobKeepsTheFile:
    checkWriter(slice = false)
    checkWriter(slice = true)

  block reviveAfterFailedReopen:
    # The watch lets the file go while a reopen named SEG-D is still reading.
    # That open has no traces: it is opened again as it was.
    faultyfs.install()
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      let old = st.sessions[0].id
      let second = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      st.apply Command(kind: ckGather, panel: second, gather: 1)
      doAssert st.settle(st.laidOutAt(second, old, 1))
      let before = st.letWatchGo(path, OpenChoice(standard: scSegd))
      faultyfs.releaseAll()
      st.revived(path, before, "no new Open after the failed reopen")
      let fresh = st.sessions[0].id
      doAssert st.panel(second).layers[0].source.file == fresh,
        "the fallback open lost the second panel"
      doAssert st.settle(st.laidOutAt(MainPanel, fresh, 0) and st.laidOutAt(second, fresh, 1)),
        "the fallback open did not restore both gathers"
      st.shutdown()
    faultyfs.releaseAll()

  block reviveAfterOpenFailed:
    # The same let-go, then the hung read fails: the job ends failed, and
    # the file is opened again as it was.
    faultyfs.install()
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      let before = st.letWatchGo(path, OpenChoice(verifyAll: true))
      fault(path, fkFail, {foMapped})
      doAssert waitUntil(hung() == 0), "the hung read did not fail"
      faultyfs.releaseAll()
      st.revived(path, before, "no new Open after the open failed")
      st.shutdown()
    faultyfs.releaseAll()

  block derivedRetryOpensOrigin:
    # The view reads the open file. Retry after a failed read asks to open
    # the shown session again; it is not a file, so the origin is opened.
    withFixtures fx:
      let raw = fx.oneTraceSegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.correlated(raw)
      let path = canonical(raw)
      let name = path.extractFilename
      var old = SessionId(0)
      for s in st.sessions:
        if not s.derived and s.diskPath == path: old = s.id
      doAssert old != SessionId(0), "the origin is not open"
      let shown = st.shownFile(st.findPanel(MainPanel))
      st.sessions[shown].markReadFailed()
      doAssert st.sessions[shown].file.readFailed, "the shown file's read was not failed"
      let before = st.opens(name)
      st.apply Command(kind: ckRetry, panel: MainPanel)
      doAssert st.settle(st.opens(name) == before + 1 and
        st.sessions.anyIt(not it.derived and it.diskPath == path and it.id != old)),
        "the origin was not opened again (opens " & $st.opens(name) & ")"
      st.shutdown()

  block preparedShowStartsNoOpen:
    # A file opened in the background is shown at once: no "Open" job, and
    # it is one of the recent files.
    withFixtures fx:
      let folder = fx.dir / "prep"
      createDir(folder)
      let a = folder / "a.sgy"
      let b = folder / "b.sgy"
      copyFile(fx.oneTraceSegy, a)
      copyFile(fx.oneTraceSegy, b)
      var st = initAppState(watchEvery = initDuration(hours = 1))
      var settings = st.settings
      settings.files.prepareNext = true
      st.apply Command(kind: ckSettings, settings: settings)
      st.apply Command(kind: ckBrowse, paths: @[folder], showFirst: true)
      doAssert st.settle(not st.fileList.scanning and st.panel(MainPanel).laidOut),
        "the first file was not shown"
      st.apply Command(kind: ckView, panel: MainPanel, view: st.viewOf(0, 0))
      doAssert st.settle(st.tiles(st.findPanel(MainPanel)).len > 0),
        "the first file has no tile"
      st.apply Command(kind: ckPrepare, panel: MainPanel, path: b)
      doAssert st.settle(not st.prepared.session.isNil and st.prepared.session.path ==
        canonical(b)), "the next file was not prepared"
      let name = b.extractFilename
      let before = st.opens(name)
      doAssert st.jobs.hold(canonical(a))
      try:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
        doAssert MainPanel notin st.heldBack, "the other file's close held back the prepared file"
        doAssert st.settle(st.closing.anyIt(it.path == canonical(a)) and st.sessions.len == 1 and
          st.sessions[0].path == canonical(b) and st.laidOutAt(MainPanel, st.sessions[0].id, 0)),
          "the prepared file was not shown while the other file closed"
      finally:
        doAssert st.jobs.release(canonical(a))
      doAssert st.opens(name) == before, "a new Open job was started (" & $st.opens(name) & ")"
      doAssert canonical(b) in st.settings.recentFiles, "not in the recent files"
      doAssert st.sceneIs("""chosen b.sgy
opening
jobs
  Read what the files are
  Open a.sgy
  Read the positions in a.sgy
  Prepare b.sgy
  Read the positions in b.sgy
  Close a.sgy
notices
log
  Opened a.sgy: 1 trace in 1 gather.
  a.sgy carries no source or receiver coordinates.
  Opened b.sgy: 1 trace in 1 gather."""), "\n" & st.scene
      st.shutdown()

  block sequenceSwap:
    # The file shown in two panels is opened again with options: each panel shows the
    # new session at its own gather.
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      let second = st.addPanel()
      st.showIt(path)
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 2)
      doAssert st.settle(st.panel(MainPanel).layers[0].source.gather == 2)
      st.apply Command(kind: ckShowFile, panel: second, path: path)
      doAssert st.settle(st.panel(second).layers[0].source.gather == 0 and st.jobsIdle)
      let old = st.sessions[0].id
      st.reopenWhileHeld(path)
      doAssert st.settle(st.panel(MainPanel).laidOut and st.panel(second).laidOut),
        "not shown once the close ended"
      doAssert st.sceneIs("""chosen survey-clean.sgy
opening
jobs
  Open survey-clean.sgy
  Read the positions in survey-clean.sgy
  Open survey-clean.sgy
  Close survey-clean.sgy
  Read the positions in survey-clean.sgy
notices
log
  Opened survey-clean.sgy: 72 traces in 3 gathers.
  survey-clean.sgy is opened again: every trace header checked.
  Opened survey-clean.sgy: 72 traces in 3 gathers."""), "\n" & st.scene
      doAssert st.sessions.len == 1 and st.sessions[0].id != old, "not swapped"
      let fresh = st.sessions[0].id
      for (panel, gather) in [(MainPanel, 2), (second, 0)]:
        let source = st.panel(panel).layers[0].source
        doAssert source.file == fresh and source.gather == gather,
          $panel & " shows " & $source.file & " at gather " & $source.gather & ", not " &
          $fresh & " at gather " & $gather
      st.shutdown()

  block sequenceRevive:
    faultyfs.install()
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      discard st.letWatchGo(path, OpenChoice(standard: scSegd))
      faultyfs.releaseAll()
      let failed = "  Reopening survey-clean.sgy with read as SEG-D, not detected failed: ... " &
        "It is opened again as it was."
      doAssert st.sceneIs(join([
        "chosen survey-clean.sgy",
        "opening",
        "jobs",
        "  Open survey-clean.sgy",
        "  Read the positions in survey-clean.sgy",
        "  Open survey-clean.sgy",
        "  Close survey-clean.sgy",
        "  Open survey-clean.sgy",
        "  Read the positions in survey-clean.sgy",
        "notices",
        failed,
        "log",
        "  Opened survey-clean.sgy: 72 traces in 3 gathers.",
        "  survey-clean.sgy changed on disk: it is shown again as it is now.",
        failed,
        "  Opened survey-clean.sgy: 72 traces in 3 gathers."], "\n")), "\n" & st.scene
      st.shutdown()
    faultyfs.releaseAll()

  block sequenceReopen:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      st.reopenWhileHeld(path)
      doAssert st.settle(st.panel(MainPanel).laidOut),
        "not shown once the close ended"
      doAssert st.sceneIs("""chosen survey-clean.sgy
opening
jobs
  Open survey-clean.sgy
  Read the positions in survey-clean.sgy
  Open survey-clean.sgy
  Close survey-clean.sgy
  Read the positions in survey-clean.sgy
notices
log
  Opened survey-clean.sgy: 72 traces in 3 gathers.
  survey-clean.sgy is opened again: every trace header checked.
  Opened survey-clean.sgy: 72 traces in 3 gathers."""), "\n" & st.scene
      doAssert st.sessions.len == 1 and st.sessions[0].facts.opened.choice.verifyAll,
        "not reopened"
      st.shutdown()

  block sequenceChanged:
    withFixtures fx:
      let path = fx.surveySegy()
      var st = initAppState(watchEvery = initDuration(hours = 1))
      st.showIt(path)
      let size = st.sessions[0].size
      let old = st.sessions[0].id
      st.mailbox.post Msg(kind: mkWatched, watched: @[WatchedFile(path: canonical(path),
        exists: true, kind: fkSegy, size: size + 1, modified: getTime(), changing: false)])
      doAssert st.sceneIs("""chosen survey-clean.sgy
opening
jobs
  Open survey-clean.sgy
  Read the positions in survey-clean.sgy
  Close survey-clean.sgy
  Open survey-clean.sgy
  Read the positions in survey-clean.sgy
notices
log
  Opened survey-clean.sgy: 72 traces in 3 gathers.
  survey-clean.sgy changed on disk: it is shown again as it is now.
  Opened survey-clean.sgy: 72 traces in 3 gathers."""), "\n" & st.scene
      doAssert st.sessions.anyIt(it.id != old and it.diskPath == canonical(path)),
        "the changed file was not shown again"
      st.shutdown()

  echo "tknot: ok"

when isMainModule: main()
