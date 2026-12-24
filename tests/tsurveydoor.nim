## Routing single-file opens straight to the load left no file for Import survey.
## Treating every open probe as a window show diverted ckOpen from the map.
## Dropping the origin check diverted agent shows. Checking for busy work first
## kept the file out of Import survey. Adding every offer queued duplicate rows.
## Taking the result of a superseded probe offered a file the user had left.
## Skipping direct-load admission let an agent open a survey during an import.
## A project change that forgot the survey draft but not the door handed the old project's
## file to the next one. Suppressing a pending open at first New lost the offer even
## after a Files row click or a direct Open. Without renewal, show file lost it too.
## Clearing the queue with the draft lost a waiting offer on Clear survey.
## Loading named selections directly left Import survey empty, including for drops
## behind a project open or during an import. Using the listing's origin lost an offer
## after an agent's show file. Sending startup or agent selections to the window
## left those files off the map.
## Waiting for Files delayed selections, single drops and direct loads on a held scan.
## Replacing that scan lost the named files. Probing again after the project check
## offered the same drop twice. Ignoring cancellation read the next path or posted
## a cancelled result. Accepting late mail offered a retired probe. Checking admission
## for an empty result logged a busy warning on a seismic browse.
## Keeping the pending selection, show or drop at Open brought old files into
## the new project. Clearing them at first New lost them. Refresh as a new
## browse offered the selection again.
## Declaring the named files as the probe's reads cancelled it when one of them was
## closed or changed on disk, and kept that Close waiting while another file hung.

import std/[assertions, importutils, options, os, sequtils, strutils, times]
import viewSEG/core/filesystem
import viewSEG/core/state {.all.}
import utils/[faultyfs, fixtures, waiting]

const
  Busy = "Survey work is running: try again when it ends"
  ProbeTitle = "Check for survey files"

var importGate, fileGate: Gate

proc shownPath(st: AppState): string =
  let i = st.shownFile(st.findPanel(MainPanel))
  if i >= 0: result = st.sessions[i].path

proc checkNotLoaded(st: AppState; path: string) =
  doAssert st.survey.findFile(path) < 0, "offered survey reached the map"
  let title = "Load " & path.extractFilename
  doAssert not st.jobs.list.anyIt(it.spec.title == title), "offered survey started a Load job"

proc checkSelections(paths, surveyPaths: seq[string]; record: string) =
  for cmd in [
      Command(kind: ckBrowse, paths: paths, showFirst: true),
      Command(kind: ckBrowse, paths: paths, showFirst: true, atStart: true),
      Command(kind: ckBrowse, paths: paths, showFirst: true, origin: coAgent)]:
    var st = initAppState()
    defer: st.shutdown()
    st.apply cmd
    doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
    doAssert st.shownPath == record, "selection did not show the seismic file"
    doAssert st.jobs.list.countIt(it.spec.title.startsWith("List the files in ")) == 1,
      "selection needed more than one listing"
    if cmd.atStart or cmd.origin == coAgent:
      doAssert st.surveyOffers.len == 0, "startup or agent browse offered survey files"
      for path in surveyPaths:
        doAssert st.survey.findFile(path) >= 0, "direct browse did not load " & path
    else:
      doAssert st.surveyOffers == surveyPaths, "selection did not offer survey files in order"
      doAssert st.survey.layers.allIt(it.origin != loSurveyFile), "selection loaded a survey layer"
      for path in surveyPaths: st.checkNotLoaded(path)

type Switch = enum
  swFirstNew = "first New"
  swFirstOpen = "first Open"
  swReplaceNew = "New"
  swReplaceOpen = "Open"
  swClose = "Close project"

proc settleProject(st: var AppState; dir: string) =
  doAssert st.settle(st.project.dir == dir and st.projectOpening.len == 0),
    "the project was not opened: " & dir

proc checkStartup(root: string; paths, surveyPaths: seq[string]) =
  var st = initAppState()
  defer: st.shutdown()
  st.keepDefaultProjectIn(root)
  st.openStartupProject(none(string), coWindow, paths)
  st.settleProject(root / "default")
  doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
  doAssert st.surveyOffers.len == 0, "startup wiring offered survey files"
  for path in surveyPaths:
    doAssert st.survey.findFile(path) >= 0, "startup did not load " & path

proc begin(change: Switch; root: string): AppState =
  ## A run in the project `change` starts from; none for a first New or a first Open.
  result = initAppState()
  if change notin {swFirstNew, swFirstOpen}:
    let dir = root / ($change & " from")
    result.apply Command(kind: ckNewProject, projectPath: dir)
    result.settleProject(dir)

proc make(st: var AppState; change: Switch; root, other: string; hold = NoJob) =
  ## Changes the project, and waits until the new one is in place. `other` is what an
  ## Open opens. With `hold`, a job that holds the interactive lane, the project's job
  ## takes its turn, ahead of what waits there.
  var dir = ""
  case change
  of swFirstNew, swReplaceNew:
    dir = root / ($change & " to")
    st.apply Command(kind: ckNewProject, projectPath: dir)
  of swFirstOpen, swReplaceOpen:
    dir = other
    st.apply Command(kind: ckOpenProject, projectPath: dir)
  of swClose:
    st.apply Command(kind: ckCloseProject)
  if hold != NoJob:
    privateAccess(ProjectState)
    doAssert st.jobs.reorder(st.project.job, 0), "the project's job was not waiting"
    doAssert st.jobs.cancel(hold)
  st.settleProject(dir)

proc holdFile(st: var AppState; path: string) =
  ## Keeps the open job of `path` queued until `fileGate` opens.
  fileGate.close()
  let job = st.jobs.submit(JobSpec(title: "Hold the survey file", lane: jlBackground,
    exclusive: @[path]), proc (ctx: JobContext) {.gcsafe.} = fileGate.waitAt(ctx))
  doAssert waitUntil(st.jobs.info(job).get.state == jsRunning)

proc holdInteractive(st: var AppState): JobId =
  ## Holds the interactive lane, once its turn comes, until `fileGate` opens or the job is
  ## cancelled. It keeps reporting: a silent job would lose the lane to a second runner.
  fileGate.close()
  st.jobs.submit(JobSpec(title: "Hold the interactive lane", lane: jlInteractive),
    proc (ctx: JobContext) {.gcsafe.} =
    while not fileGate.isOpen:
      if not ctx.progress(0, 0): raise newException(JobCancelledError, "cancelled")
      sleep 1)

proc probeJob(st: AppState): JobId =
  let probes = st.jobs.active.filterIt(it.spec.title == ProbeTitle)
  doAssert probes.len == 1, "expected one probe, found " & $probes.len
  result = probes[0].id

proc settleInteractive(st: var AppState) =
  doAssert st.settle(st.jobs.active.allIt(it.spec.lane != jlInteractive) and
    not st.jobs.finishPending), "interactive work did not finish"

proc checkHeld(paths, surveys: seq[string]; listed, record: string) =
  block selected:
    var st = initAppState()
    defer: st.shutdown()
    st.holdFile(listed & ".hold")
    defer: fileGate.open()
    st.apply Command(kind: ckBrowse, paths: paths, showFirst: true)
    st.settleInteractive()
    doAssert st.fileList.scanning and st.surveyOffers == surveys, "selection waited for Files"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: record, listFolder: true)
    st.apply Command(kind: ckBrowse, paths: @[record], origin: coAgent)
    st.apply Command(kind: ckBrowse, paths: @[listed], projectDrop: true, showFirst: true)
    st.settleInteractive()
    doAssert st.surveyOffers == surveys & listed, "another listing lost a selection or drop"
    fileGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    for entry in st.log.since(0):
      doAssert "Not opened" notin entry.text, entry.text

  block single:
    var st = initAppState()
    defer: st.shutdown()
    st.holdFile(record & ".hold")
    defer: fileGate.open()
    st.apply Command(kind: ckBrowse, paths: @[listed], projectDrop: true, showFirst: true)
    st.settleInteractive()
    doAssert st.fileList.entries.len == 0 and st.takeSurveyOffers() == @[listed],
      "single drop waited for Files"
    fileGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.fileList.folder == listed.parentDir and st.shownPath.len == 0
    doAssert st.surveyOffers.len == 0, "drop offered twice"

  for start in [false, true]:
    for replace in [false, true]:
      var st = initAppState()
      defer: st.shutdown()
      st.holdFile(listed)
      defer: fileGate.open()
      let by = if start: coWindow else: coAgent
      st.apply Command(kind: ckBrowse, paths: paths, origin: by, atStart: start)
      if replace: st.apply Command(kind: ckBrowse, paths: @[record])
      st.settleInteractive()
      doAssert st.fileList.scanning and st.surveyOffers.len == 0, "direct load was offered"
      for path in surveys:
        doAssert st.survey.findFile(path) >= 0, "direct load waited for Files"

  block folder:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckBrowse, paths: @[listed.parentDir])
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.listedSurvey(listed) and st.surveyOffers.len == 0, "folder offered its files"

  for last in [true, false]:
    var st = initAppState()
    defer: st.shutdown()
    st.holdFile(record)
    defer: fileGate.open()
    install()
    defer:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    fault(listed, fkHang, {foOpen})
    let chosen = if last: @[listed] else: @[listed, surveys[0]]
    let before = calls(foOpen, surveys[0])
    st.apply Command(kind: ckBrowse, paths: chosen)
    doAssert waitUntil(hung() > 0), "no probe before the listing"
    let probe = st.jobs.active.filterIt(it.spec.lane == jlInteractive)
    doAssert probe.len == 1, "expected one probe"
    doAssert st.jobs.cancel(probe[0].id)
    release(listed)
    st.settleInteractive()
    doAssert calls(foOpen, surveys[0]) == before, "cancelled probe read the next file"
    doAssert st.surveyOffers.len == 0, "cancelled probe offered a survey"
    st.mailbox.post Msg(kind: mkNamedSurvey, job: probe[0].id, namedPaths: @[listed],
        toWindow: true)
    discard st.drainInbox()
    doAssert st.surveyOffers.len == 0, "late mail revived a retired probe"

  block unreadable:
    var st = initAppState()
    defer: st.shutdown()
    install()
    defer:
      releaseAll()
      setFsHook(nil)
      setIoHook(nil)
    fault(listed, fkFail, {foOpen})
    st.apply Command(kind: ckBrowse, paths: @[listed, surveys[0]])
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.fileList.unreadable == 1 and st.takeSurveyOffers() == @[surveys[0]],
      "unreadable file changed the remaining offers"
    let missing = listed & ".missing"
    st.apply Command(kind: ckBrowse, paths: @[missing])
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.fileList.error == "there is no file or folder at " & missing
    doAssert st.surveyOffers.len == 0


type OpenFileEnd = enum
  feClosed = "a close"
  feChanged = "a change on disk"
  feCut = "a cut on disk"

proc checkOpenFile(cmd: Command; how: OpenFileEnd; surveys: seq[string]; record: string) =
  ## One seismic file of a selection is open and goes away while the probe waits.
  let direct = cmd.atStart or cmd.origin == coAgent
  let label = $how & (if direct: ", direct load" else: ", offer")
  var st = initAppState()
  defer: st.shutdown()
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
  doAssert st.settle(st.shownPath == record and st.jobs.active.len == 0)
  let (file, size) = (st.sessions[0].id, st.sessions[0].size)
  let modified = st.sessions[0].modified
  discard st.holdInteractive()
  defer: fileGate.open()
  st.apply cmd
  let probe = st.probeJob
  # What the folder watch posts for a changed file is given here, so the test sets
  # when it comes. A file cut short is let go of now and shown again once steady.
  case how
  of feClosed: st.apply Command(kind: ckClose, file: file)
  of feChanged:
    st.takeWatched(Msg(kind: mkWatched, watched: @[WatchedFile(path: record, exists: true,
      kind: fkSegy, size: size, modified: modified + initDuration(seconds = 5))]))
  of feCut:
    st.takeWatched(Msg(kind: mkWatched, watched: @[WatchedFile(path: record, exists: true,
      kind: fkSegy, size: size - 1, modified: modified, changing: true)]))
    doAssert st.sessions.len == 0
    st.takeWatched(Msg(kind: mkWatched, watched: @[WatchedFile(path: record, exists: true,
      kind: fkSegy, size: size, modified: modified)]))
  doAssert st.findSession(file) < 0, label & " left the file open"
  doAssert st.jobs.info(probe).get.state == jsQueued, label & " ended the probe"
  fileGate.open()
  doAssert st.settle(st.jobs.active.len == 0)
  if how != feClosed: doAssert st.shownPath == record, label & ": not shown again"
  if direct:
    doAssert st.surveyOffers.len == 0, label & " was offered"
    for path in surveys:
      doAssert st.survey.findFile(path) >= 0, label & " lost " & path.extractFilename
  else:
    doAssert st.surveyOffers == surveys, label & " lost an offer or the order"

proc checkCloseBesideHang(survey, hanging, record: string) =
  ## Closes one named file while the probe hangs on another.
  privateAccess(AppState)
  var st = initAppState()
  defer: st.shutdown()
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
  doAssert st.settle(st.shownPath == record and st.jobs.active.len == 0)
  st.holdFile(record & ".hold") # the listing would hang on the same file
  defer: fileGate.open()
  install()
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  fault(hanging, fkHang, {foOpen})
  st.apply Command(kind: ckBrowse, paths: @[hanging, record, survey])
  doAssert waitUntil(hung() > 0), "the probe did not reach the file that hangs"
  let probe = st.probeJob
  st.apply Command(kind: ckClose, file: st.sessions[0].id)
  doAssert st.closing.len == 1
  # The lane gets a second runner once its job has been silent for `StallAfter`.
  st.jobs.tend(fs.now() + StallAfter)
  doAssert st.settle(st.closing.len == 0), "Close waited for the file that hangs"
  doAssert hung() > 0 and st.jobs.info(probe).get.state == jsRunning, "Close ended the probe"
  doAssert st.surveyOffers.len == 0
  release(hanging)
  st.settleInteractive()
  doAssert st.surveyOffers == @[hanging, survey], "the end of the hang offered no survey files"

proc checkProjectChange(root, record, listed, unlisted: string) =
  let folder = listed.parentDir
  let other = root / "other"
  block:
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckNewProject, projectPath: other)
    st.settleProject(other)

  for change in [swFirstNew, swFirstOpen]:
    block selection:
      var st = initAppState()
      defer: st.shutdown()
      st.holdFile(listed)
      let first = st.holdInteractive()
      discard st.holdInteractive()
      defer: fileGate.open()
      st.apply Command(kind: ckBrowse, paths: @[listed, record], showFirst: true)
      let probe = st.probeJob
      st.make(change, root / "selection", other, first)
      doAssert st.jobs.info(probe).get.state == (if change == swFirstNew: jsQueued
        else: jsCancelled), $change & " left the probe in the wrong state"
      fileGate.open()
      doAssert st.settle(st.jobs.active.len == 0)
      if change == swFirstNew:
        doAssert st.surveyOffers == @[listed], "first New lost the pending selection"
        doAssert st.shownPath == record, "first New lost the pending show"
      else:
        doAssert st.surveyOffers.len == 0, "Open kept the pending selection"
        doAssert st.shownPath.len == 0, "Open showed the old selection"

    block drop:
      var st = initAppState()
      defer: st.shutdown()
      st.holdFile(listed)
      let first = st.holdInteractive()
      discard st.holdInteractive()
      defer: fileGate.open()
      st.apply Command(kind: ckBrowse, paths: @[listed], projectDrop: true)
      st.make(change, root / "drop", other, first)
      fileGate.open()
      doAssert st.settle(st.jobs.active.len == 0)
      if change == swFirstNew:
        doAssert st.fileList.folder == folder, "first New lost the drop check"
        doAssert st.surveyOffers == @[listed], "first New lost the drop"
      else:
        doAssert st.fileList.folder != folder, "Open kept the drop check"
        doAssert st.surveyOffers.len == 0, "Open kept the drop"

  block posted:
    var st = begin(swClose, root / "posted")
    defer: st.shutdown()
    st.apply Command(kind: ckBrowse, paths: @[listed, unlisted])
    doAssert waitUntil(st.jobs.active.len == 0)
    # Both answers are still in the inbox when Close leaves the project.
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.surveyOffers.len == 0, "Close accepted the old project's reply"

  for change in Switch:
    block waiting:
      var st = begin(change, root / "waiting")
      defer: st.shutdown()
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(st.listedSurvey(listed) and not st.fileList.scanning)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed)
      doAssert st.surveyOffers == @[listed]
      st.make(change, root / "waiting", other)
      doAssert st.surveyOffers.len == 0, $change & " kept a waiting survey file"
      st.checkNotLoaded(listed)

    block probing:
      var st = begin(change, root / "probing")
      defer: st.shutdown()
      st.holdFile(unlisted)
      try:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted)
        st.make(change, root / "probing", other)
      finally:
        fileGate.open()
      doAssert st.settle(st.jobs.active.len == 0)
      if change == swFirstNew:
        doAssert st.surveyOffers == @[unlisted], "first New lost a survey file being opened"
      else:
        doAssert st.surveyOffers.len == 0, $change & " offered the old project's probe"
      st.checkNotLoaded(unlisted)

  for cmd in [
      Command(kind: ckLoadSurvey, paths: @[listed]),
      Command(kind: ckShowFile, panel: MainPanel, path: unlisted, origin: coAgent),
      Command(kind: ckOpen, paths: @[unlisted], origin: coAgent)]:
    let row = cmd.kind == ckLoadSurvey
    let path = if row: listed else: unlisted
    var st = initAppState()
    defer: st.shutdown()
    st.holdFile(path)
    try:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, listFolder: row)
      st.make(swFirstNew, root / $cmd.kind, other)
      if row:
        # Files sends Load for a row whose file is still opening.
        doAssert st.settle(st.listedSurvey(path) and not st.fileList.scanning)
      else:
        doAssert not st.listedSurvey(path)
      doAssert st.surveyLoading(path)
      st.apply cmd
    finally:
      fileGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.surveyOffers == @[path] or st.survey.findFile(path) >= 0,
      $cmd.kind & " left neither an offer nor a load after first New"

  block seismicStays:
    var st = begin(swFirstNew, root / "seismic")
    defer: st.shutdown()
    st.holdFile(record)
    try:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      st.make(swFirstNew, root / "seismic", other)
    finally:
      fileGate.open()
    doAssert st.settle(st.shownPath == record), "first New dropped a seismic file being opened"

  block clearSurvey:
    # The project stays, so a probe under way keeps its request.
    var st = initAppState()
    defer: st.shutdown()
    st.apply Command(kind: ckBrowse, paths: @[folder])
    doAssert st.settle(st.listedSurvey(listed) and not st.fileList.scanning)
    st.apply Command(kind: ckLoadSurvey, paths: @[listed])
    doAssert st.settle(st.survey.findFile(listed) >= 0 and st.jobs.active.len == 0)
    st.holdFile(unlisted)
    try:
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted)
      doAssert st.surveyOffers == @[listed]
      st.apply Command(kind: ckClearSurvey)
      doAssert st.survey.findFile(listed) < 0, "the survey was not cleared"
      doAssert st.takeSurveyOffers() == @[listed], "Clear survey dropped a waiting survey file"
    finally:
      fileGate.open()
    doAssert st.settle(st.jobs.active.len == 0)
    doAssert st.surveyOffers == @[unlisted], "Clear survey dropped a probe under way"

proc main*() =
  withFixtures fx:
    let survey = fx.surveySps()
    let folder = fx.dir / "listed"
    createDir(folder)
    let record = folder / "record.sgy"
    copyFile(fx.surveySegy(), record)
    let listed = folder / "listed.r"
    copyFile(survey.r, listed)
    let unlisted = fx.dir / "unlisted.txt"
    copyFile(survey.r, unlisted)

    let paths = @[survey.x, survey.s, record, survey.r]
    let surveyPaths = @[survey.x, survey.s, survey.r]
    block refresh:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckBrowse, paths: paths)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.takeSurveyOffers() == surveyPaths
      let gen = st.fileList.gen
      st.apply Command(kind: ckBrowse, paths: st.fileList.asked, listOnly: true)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.fileList.gen > gen and st.fileList.entries.len == paths.len
      doAssert st.surveyOffers.len == 0, "Refresh offered the selection again"

    checkHeld(paths, surveyPaths, listed, record)
    for cmd in [
        Command(kind: ckBrowse, paths: paths),
        Command(kind: ckBrowse, paths: paths, atStart: true),
        Command(kind: ckBrowse, paths: paths, origin: coAgent)]:
      for how in OpenFileEnd: checkOpenFile(cmd, how, surveyPaths, record)
    checkCloseBesideHang(survey.s, listed, record)
    checkSelections(paths, surveyPaths, record)
    checkStartup(fx.dir / "startup", paths, surveyPaths)

    block replacedListing:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckBrowse, paths: @[listed], showFirst: true)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record, listFolder: true,
        origin: coAgent)
      doAssert st.settle(st.shownPath == record and not st.fileList.scanning and
        st.jobs.active.len == 0)
      doAssert st.surveyOffers == @[listed], "agent listing lost the user's survey offer"
      st.checkNotLoaded(listed)

    block dropWhileOpening:
      var st = initAppState()
      defer: st.shutdown()
      let root = fx.dir / "drop-start"
      st.keepDefaultProjectIn(root)
      st.openStartupProject(none(string), coWindow, @[])
      st.apply Command(kind: ckBrowse, paths: @[listed], showFirst: true, projectDrop: true)
      doAssert st.surveyOffers.len == 0 and not st.fileList.scanning
      st.settleProject(root / "default")
      doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
      doAssert st.surveyOffers == @[listed], "a drop waiting for the project was not offered"
      st.checkNotLoaded(listed)

    block projectChange:
      checkProjectChange(fx.dir / "projects", record, listed, unlisted)

    block windowShows:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record, listFolder: true)
      doAssert st.settle(st.shownPath == record and not st.fileList.scanning and
        st.jobs.active.len == 0)
      doAssert st.listedSurvey(listed) and not st.listedSurvey(unlisted)
      for path in [listed, unlisted]:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.surveyOffers == @[path], "show file did not offer " & path.extractFilename
        st.checkNotLoaded(path)
        doAssert st.shownPath == record and st.fileList.chosen == record
        doAssert st.takeSurveyOffers() == @[path]
        doAssert st.surveyOffers.len == 0

      st.apply Command(kind: ckShowTrace, panel: MainPanel, path: listed, traceIndex: 0)
      doAssert st.surveyOffers == @[listed], "show trace did not offer the listed survey"
      let alias = folder & DirSep & "." & DirSep & "listed.r"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: alias)
      doAssert st.surveyOffers == @[listed], "the same canonical path was offered twice"
      st.apply Command(kind: ckShowTrace, panel: MainPanel, path: unlisted, traceIndex: 0)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.takeSurveyOffers() == @[listed, unlisted], "show trace lost the unlisted survey"
      doAssert st.surveyOffers.len == 0
      st.checkNotLoaded(listed)
      st.checkNotLoaded(unlisted)
      doAssert st.shownPath == record and st.fileList.chosen == record
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted)
      doAssert waitUntil(st.jobs.active.len == 0), "the survey probe did not finish"
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.surveyOffers.len == 0, "a superseded probe offered a survey"

    block directLoads:
      for cmd in [
          Command(kind: ckShowFile, panel: MainPanel, path: listed, origin: coAgent),
          Command(kind: ckShowFile, panel: MainPanel, path: unlisted, origin: coAgent),
          Command(kind: ckShowTrace, panel: MainPanel, path: listed, origin: coAgent),
          Command(kind: ckOpen, paths: @[unlisted]),
          Command(kind: ckOpen, paths: @[unlisted], origin: coAgent),
          Command(kind: ckLoadSurvey, paths: @[unlisted], origin: coAgent)]:
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckBrowse, paths: @[folder])
        doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
        doAssert st.listedSurvey(listed) and not st.listedSurvey(unlisted)
        let path = if cmd.kind in {ckShowFile, ckShowTrace}: cmd.path else: unlisted
        st.apply cmd
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert st.surveyOffers.len == 0, $cmd.kind & " offered a direct load"
        doAssert st.survey.findFile(path) >= 0, $cmd.kind & " did not load " & path.extractFilename

    block duringImport:
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
      importGate.close()
      let hold = st.jobs.submit(JobSpec(title: "Hold the survey source file", lane: jlBackground,
        exclusive: @[survey.s]), proc (ctx: JobContext) {.gcsafe.} = importGate.waitAt(ctx))
      try:
        doAssert waitUntil(st.jobs.info(hold).get.state == jsRunning)
        st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: survey.s, kind: jkSps)])
        doAssert st.importing, "the import was not in progress"
        let before = st.log.nextSerial
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: listed)
        doAssert st.takeSurveyOffers() == @[listed], "busy import refused a listed show"
        st.apply Command(kind: ckShowTrace, panel: MainPanel, path: listed)
        doAssert st.takeSurveyOffers() == @[listed], "busy import refused show trace"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: unlisted, listFolder: true)
        let title = "Open " & unlisted.extractFilename
        doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == title) and
          not st.fileList.scanning)
        doAssert st.takeSurveyOffers() == @[unlisted], "busy import refused an open probe"
        doAssert st.importing
        st.apply Command(kind: ckBrowse, paths: @[listed], showFirst: true, projectDrop: true)
        doAssert st.settle(st.fileList.folder == folder and not st.fileList.scanning)
        doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == ProbeTitle) and
          not st.jobs.finishPending)
        doAssert st.takeSurveyOffers() == @[listed], "busy import refused a dropped survey"
        st.apply Command(kind: ckBrowse, paths: @[record], origin: coAgent)
        doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == ProbeTitle) and
          not st.jobs.finishPending)
        doAssert st.settle(not st.fileList.scanning)
        for entry in st.log.since(before):
          doAssert Busy notin entry.text, "an offer or seismic browse logged a busy refusal"

        let beforeBrowse = st.log.nextSerial
        st.apply Command(kind: ckBrowse, paths: @[listed, record], origin: coAgent)
        doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == ProbeTitle) and
          not st.jobs.finishPending and not st.fileList.scanning)
        doAssert st.log.since(beforeBrowse).toSeq.countIt(it.text == Busy) == 1,
          "busy survey browse was not refused once"
        # Exercise both direct-load routes with one file in the list.
        doAssert st.listedSurvey(listed) and not st.listedSurvey(unlisted)
        for path in [listed, unlisted]:
          let beforeAgent = st.log.nextSerial
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: path, origin: coAgent)
          let probe = "Open " & path.extractFilename
          doAssert st.settle(not st.jobs.active.anyIt(it.spec.title == probe))
          var refused = false
          for entry in st.log.since(beforeAgent):
            refused = refused or entry.text == Busy
          doAssert refused, "busy agent load was not refused for " & path.extractFilename
        doAssert st.surveyOffers.len == 0
        st.checkNotLoaded(listed)
        st.checkNotLoaded(unlisted)
      finally:
        importGate.open()
      doAssert st.settle(st.jobs.active.len == 0)

when isMainModule:
  main()
