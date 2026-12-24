## Without cleanup on Close the next project inherited edits.
## Dropping choices from the window row lost the forced source below two header rows.
## Without releasing the unread project reply at shutdown, "the default project could not
## reopen after shutdown" fails.
## With shutdown only draining mail already present, "the project stayed locked after its
## late open reply" fails. The worker is held with the lock until shutdown has returned.
## Releasing locks on a normal drain fails "the open reply gave up its lock before shutdown".
## Accessing a lock on a late inspection or log message raises FieldDefect.
##
## Without Import again in the survey check it gave no reason to wait.
## During the database check, direct survey loads through Load survey, Open and Browse
## give its reason.
## Seen to fail when admission used a busy flag or checked again after identification
## without the captured reason: Open lost the check warning. A drop loses the same
## warning if classification drops that reason.
##
## A project in `core`, without a window (docs/project.md), on synthetic
## SEG-D records and an SPS survey (S, R, X and the generated O records held as a fourth
## entry):
##
## - New project with its data folder: a kill made, the survey imported into
##   its database, the plot's filters and a
##   display preset kept in it, the run ended;
## - opened again in a new run: the survey is on the map and the file opened
##   is matched to it **without the import and without a survey file read**
##   (the file system's calls counted: no copy opened, each original opened
##   once for its first and last 64 KiB, to see whether it changed), its kill back, its filters and
##   preset back; the data folder's names and times unchanged;
## - a second program opening it meanwhile is refused (the log says why) and writes
##   nothing into it;
## - an original that changed (an S file that grew) is said and offered, not
##   taken; "Update from the original" imports it again and the map has the
##   new source; an original gone leaves its held source records available;
## - Close project: what is
##   remembered without a project is the program's own again;
## - Files can list a project folder without opening it. An explicit project
##   open then opens that project;
## - two projects made by New project carry two different ids, each 32
##   lower-case hexadecimal digits, and project.nif reads back with it.
## - New project from the window or the agent makes no cache, survey or survey-copy folder.
##
## Reading no project bins left unknown fields when opening a project. Forcing a natural
## count ignored the second project's bins. Removing the writer lost the saved sizes and
## giving the New project document nonzero bins defeated the natural defaults. Removing the
## change check dirtied the project on an equal edit. Applying the agent minimum refused a
## small window bin.
##
## Creating those old folders made "New created old project folders" fail; checked by
## adding "survey" back to the folders New makes (projectjobs.nim makeProject).
## Without seeding the layout in makeProject, the new folder had no layout.nif.
## Leaving the new layout off the rollback list left it after the vendor note failed.
## Seen to fail: with New project taking only stored presets, "New project did not take the
## presets in effect"; with `followProject` not called after the drained inbox,
## "the file was not matched to the project's survey".
## With the waiting-row check removed, waiting removal erased the finished New Project.
## With New Project offered removal in the window, its waiting row showed a trash button.
## Without the queue's waiting removal check, New Project did not stay queued.
## With Update applied after the reopen's restore had posted the survey and before that job
## ended, the command was refused ("Survey work is running: try again when it ends") and
## "the update did not come: 3".
## With the kill sent while the shown file is still being checked, it is ignored once ("its edits
## wait") and "the kill is not back".
## With Open requesting a restart before inspecting the folder, "empty: Open asked to restart".
## Allowing a cancelled inspection to post success makes "cancelled Open asked to restart" fail.
## Accepting mail from a replaced job makes "replaced Open asked to restart" fail.
## Skipping the held-lock, newer-version, or writability refusal requests a restart for that
## folder. Skipping the lock error check tells users that another viewSEG has the folder open.
## Refusing a missing lock file reports a lock error for the newer-version project.
## Sending Open to the ordinary open job leaves the empty folder's refusal status blank.
## Replacing Files before classifying a project drop makes "a held project drop changed Files" fail.
## Requiring successful stat for a named project.nif drop makes "the refused document
## drop gave no read refusal" fail.
## Letting the paused classification finish without cancelling it makes the drain start
## inspection and "a cancelled drop asked to restart" fail.
## Accepting an old drop's result makes "a replaced drop asked to restart" fail.
## Waiting for idle workers makes the data-file and usable-drop checks fail when
## classification and its follow-up listing or inspection finish just after inbox drains.
## Skipping restart after a usable drop makes "a usable drop did not ask to restart" fail.
## Waiting for idle workers instead of a fresh refusal fails with "unreadable: "
## when the drop classification and its inspection each finish just after an inbox drain.
## Returning after a failed open or restore leaves the corresponding job marked done.
## Waiting for idle alone can read a blank refusal before the inspection's mail is drained.
## Without rollback after a refused New, "New left the folder it made" fails.
## Leaving the lock off the rollback list leaves entries after the writability check fails.
## Recursive removal after a refused New removes the user's file from the new folder.
## Dropping the cleanup clause hides the folder that could not be removed.
## Listing a lock that New did not create removes a lock file it found there.
## Forgetting the temporary write probe hides its leftover file from the refusal.
## Rolling back a refused Open adds a cleanup clause for a project it did not create.
## Listing an existing folder as newly made removes a folder that appeared during New.
## Trying to make an existing ancestor refuses New before it reaches the lock.
## Treating an absent folder as a removal failure reports it as a leftover.
## Writing the document before taking the lock lets a refused New remove the winner's document.
## Skipping the empty-folder check under the lock lets New publish beside another writer's file.
## Unlocking before rollback lets another New take the lock while project files still exist.
## Replaying every filter group saved the agent's choices when the window changed one.
## Sourcing a fresh layer from the document lost the session's filters.
## Making the default from the filters in effect carried over the current project's band.
## Omitting the filter snapshot from New dropped the filters with the presets box clear.
## Removing the lock before the subfolders leaves them in place when the lock removal starts.
## Dropping rollback's leftover paths from a creation error hides the project document it left.
## Omitting a failed lock removal hides a lock file that remains after rollback.
## Adding an empty cleanup clause misreports a refused creation that cleaned up completely.
## Folder names differ by more than case: on Windows, New's retry in "Empty" made the project
## that Open's "empty" case then found ("empty: no reason logged", seen under wine).
## A changed original was said in the retired copies' words ("copied into the project; the
## project uses its copy"), not the held survey's.
## Including automatic matches in the session message said no O was made for a held survey.
## With the saved admission reduced to a busy flag, delayed Open, Browse and a drop
## reported survey work instead of the open-time check.
## Saving an unchanged model dirtied the project. Copying the model through settings
## put Given in the user display. Replaying a colour edit saved a temporary model.
## Ignoring the origin stored the agent model. Unconditional projectChanged dirtied the
## project on a colour edit.
## Old project files treated fold sizes as unknown fields. Marking the project changed for
## an unchanged bin edit dirtied it. Using the agent minimum for a box rejected a small bin.
import std/[algorithm, assertions, atomics, importutils, locks, monotimes, options, os, sequtils,
    strutils, times]
when not defined(windows):
  from std/posix import mkfifo
import parseSEG
import viewSEG/core/app/surveyrequest
import viewSEG/core/[agentlevels, breakmodel, filesystem, foldjobs, geometry, jobs, layouts, project,
  projectnif, qualityjobs]
import viewSEG/core/state {.all.}
from viewSEG/core/app/surveystate import askedHeld, tookHeld
from viewSEG/core/records/storeprotocol import RequestId
import viewSEG/view/joblist
from viewSEG/core/vendormaps import VendorFolderName, VendorReadmeName
import utils/[faultyfs, fixtures, jobcountfiles, waiting]

var surveyOpens, originalOpens: Atomic[int]
var watched: string ## the survey files' names opened are counted
var copies: string ## the project's copies of them

proc countOpens(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foOpen and watched.len > 0 and path.extractFilename in watched.split(';'):
      if path.startsWith(copies): surveyOpens.atomicInc
      else: originalOpens.atomicInc

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

var
  restoreHold: Atomic[bool]
  restoreLock: Lock
  restoreSeen: seq[JobId]
  restoreLockReady = false

proc holdRestoreEnd(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the reopen's restore after it has posted and before it ends, so Update is asked
  ## while that job is still survey work.
  {.cast(gcsafe).}:
    acquire restoreLock
    if phase == "making the survey kept in the project": restoreSeen.add id
    var mine = false
    if back:
      for seen in restoreSeen:
        if seen == id: mine = true
    if mine and restoreHold.load:
      let deadline = getMonoTime() + initDuration(seconds = 30)
      while restoreHold.load and getMonoTime() < deadline:
        release restoreLock
        sleep 1
        acquire restoreLock
    release restoreLock

proc armRestoreHold() =
  if not restoreLockReady:
    initLock restoreLock
    restoreLockReady = true
  withLock restoreLock:
    restoreSeen.setLen 0
  restoreHold.store(true)
  setJobHook(holdRestoreEnd)

proc dropRestoreHold() =
  restoreHold.store(false)
  setJobHook(nil)

var releaseOpen: Gate

proc holdOpenReply(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if phase == "looking at its folders":
    discard waitUntil(releaseOpen.isOpen)

template settleRefusal(st: var AppState; before: int; afterDrain: untyped = (discard)): bool =
  # An inspection can finish while its result is still in the inbox. A drop can also
  # still show the previous refusal while its classification is in flight.
  st.settle((block:
    afterDrain
    st.log.since(before).toSeq.anyIt(it.text == st.openRefusal)))

proc seen(st: AppState; before: int): string =
  ## What a failed wait needs: the open's refusal, the log lines since `before` and the
  ## jobs still running.
  result = "refusal: \"" & st.openRefusal & "\"; new log lines:"
  for e in st.log.since(before): result.add "\n  " & e.text
  result.add "\nactive jobs:"
  for j in st.jobs.active: result.add " [" & j.spec.title & " " & $j.state & "]"

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc showFile(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path
  doAssert st.settle(not st.editsChecking(path)), "stayed being checked: " & path

proc checkBreakModel(dir, record: string) =
  let folder = dir / "Models"
  let cfg = dir / "model-config"
  let given = BreakModel(source: bmGiven, v1: 2300, interceptMs: 12)
  let temporary = BreakModel(source: bmGiven, v1: 2900, interceptMs: 8)
  var st = start(cfg)
  st.apply Command(kind: ckNewProject, projectPath: folder)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0)
  st.showFile(record)
  var d = st.panel(MainPanel).layers[0].display
  doAssert d.breakModel == BreakModel(), "New did not start fitted"
  d.breakModel = given
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert st.project.doc.breakModel == given, "Given did not reach the document"
  doAssert st.settings.plot.display.breakModel == BreakModel(), "Given in the user display"
  st.shutdown()

  st = start(cfg)
  st.apply Command(kind: ckOpenProject, projectPath: folder)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0)
  st.showFile(record)
  d = st.panel(MainPanel).layers[0].display
  doAssert d.breakModel == given, "Given lost on reopen"
  let rev = st.project.revision
  d.breakModel = temporary
  st.apply Command(kind: ckDisplay, panel: MainPanel, origin: coAgent, display: d)
  doAssert st.project.doc.breakModel == given, "agent model stored"
  d.breakModelColour = Rgba(r: 72, g: 100, b: 128, a: 255)
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert st.project.doc.breakModel == given, "colour saved a temporary model"
  doAssert st.project.revision == rev, "colour dirtied the project"
  st.apply Command(kind: ckClose, file: st.sessions[0].id)
  doAssert st.settle(st.sessions.len == 0)
  st.showFile(record)
  doAssert st.panel(MainPanel).layers[0].display.breakModel == temporary,
    "fresh layer lost the temporary model"
  st.shutdown()

  st = start(cfg)
  st.apply Command(kind: ckOpenProject, projectPath: folder)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0)
  st.showFile(record)
  d = st.panel(MainPanel).layers[0].display
  doAssert d.breakModel == given, "temporary model survived restart"
  let before = st.project.revision
  d.breakModel = temporary
  st.apply Command(kind: ckDisplay, panel: MainPanel, origin: coAgent, display: d)
  d.breakModel = given
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert st.project.revision == before, "unchanged model dirtied the project"
  st.apply Command(kind: ckAuxWindow, onScreen: true)
  doAssert st.settle(st.auxIndex >= 0 and st.panels[st.auxIndex].layers.len > 0)
  d.breakModel = temporary
  st.apply Command(kind: ckDisplay, panel: st.panels[st.auxIndex].id, display: d)
  doAssert st.project.doc.breakModel == given, "Aux changed the project model"
  doAssert st.settings.aux.display.breakModel == BreakModel(), "Aux stored a model"
  d.breakModel = BreakModel()
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  doAssert st.project.doc.breakModel == BreakModel(), "fitted did not replace Given"
  doAssert st.project.revision > before, "fitted did not mark the document changed"
  d.breakModel = temporary
  st.apply Command(kind: ckDisplay, panel: MainPanel, origin: coAgent, display: d)
  st.keepDefaultProjectIn(cfg)
  st.openDefaultProject()
  doAssert st.settle(st.project.dir == st.defaultProjectDir and st.projectOpening.len == 0)
  st.showFile(record)
  doAssert st.panel(MainPanel).layers[0].display.breakModel == BreakModel(),
    "the default project inherited a temporary model"
  st.shutdown()

proc surveyLayers(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: inc result

proc listing(dir: string): seq[(string, Time)] =
  for kind, p in walkDir(dir): result.add (p, getLastModificationTime(p))

const IgnoredHere = [OwnerName, LockName, "vendormaps"] ## what any writable open makes or tends

proc tree(dir: string): seq[string] =
  ## Every name under `dir` with its size and time, but what a writable open makes itself.
  for p in walkDirRec(dir, yieldFilter = {pcFile, pcDir, pcLinkToFile, pcLinkToDir}):
    let rel = p.relativePath(dir)
    if rel.split(DirSep)[0] notin IgnoredHere:
      let info = getFileInfo(p, followSymlink = false) # (a pipe is never opened)
      result.add rel & ":" & $info.kind & ":" & $info.size & ":" &
        $info.lastWriteTime.toUnixFloat
  result.sort

proc filesIn(dir: string): seq[string] =
  ## The files under `dir` (none when it is not there), without the empty folders.
  for p in walkDirRec(dir): result.add p

proc checkOpenBeforeRestart(fx: Fixtures) =
  let root = canonical(fx.dir)
  let config = root / "open-config"
  var st = start(config)
  defer: discard st.shutdown()
  st.keepDefaultProjectIn(config)
  st.openDefaultProject()
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  st.relaunchOnProjectChange(true)
  st.useLiveAgentLevel(alKeep)
  let current = st.project.dir
  let records = st.recordsFile
  let held = root / "held"
  createDir(held)
  var lock = fs.lockFile(held / LockName, initDuration())
  doAssert lock.locked, lock.failure
  defer: fs.unlock(lock)
  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)
  let listed = root / "listed-data"
  createDir(listed)
  let record = listed / "original.sgd"
  moveFile(fx.stationsSegd(), record)
  st.apply Command(kind: ckBrowse, paths: @[listed], projectDrop: true, showFirst: true)
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == listed and
    st.fileList.entries.len == 1 and st.fileList.chosen == record), "a data folder drop did not list"
  let listGen = st.fileList.gen
  template heldDrop(target: string) =
    let before = st.log.nextSerial
    st.apply Command(kind: ckBrowse, paths: @[target], projectDrop: true, showFirst: true)
    doAssert st.settleRefusal(before), "the drop gave no lock refusal"
    doAssert not st.relaunchWanted and "has it open" in st.openRefusal,
      "the drop gave no lock refusal"
    doAssert st.fileList.gen == listGen and st.fileList.folder == listed and
      st.fileList.entries.len == 1 and st.fileList.entries[0].path == record and
      st.fileList.chosen == record, "a held project drop changed Files: " & target.extractFilename
  let cases = [("empty", "there is no project.nif"), ("held", "has it open"),
    ("newer", "a newer viewSEG made it"), ("unreadable", "project.nif cannot be read"),
    ("read-only", "the project folder cannot be written"),
    ("probe-cleanup", "the project folder cannot be written"),
    ("lock-error", "the project's lock file cannot be opened"),
    ("missing", "there is no project.nif")]
  for (name, reason) in cases:
    let dir = root / name
    if name != "missing": createDir(dir)
    let doc = dir / ProjectFileName
    if name notin ["empty", "missing"]:
      var text = projectDocument(ProjectDoc(name: name))
      if name == "newer":
        let version = "(version " & $ProjectVersion & ")"
        doAssert version in text
        text = text.replace(version, "(version " & $(ProjectVersion + 1) & ")")
      writeFile(doc, text)
    case name
    of "unreadable": fault(doc, fkFail, {foRead})
    of "read-only":
      writeFile(dir / LockName, "")
      fault(dir, fkFail, {foWrite})
    of "probe-cleanup": fault(dir / ProjectLayoutName, fkFail, {foWrite})
    of "lock-error": fault(dir / LockName, fkFail, {foOpen})
    else: discard
    defer: fault(dir, fkNone)
    template refusedOpen(cmd: Command; afterDrain: untyped = (discard)) =
      let before = st.log.nextSerial
      st.apply cmd
      doAssert st.settleRefusal(before, afterDrain), name & ": no reason logged"
      doAssert not st.relaunchWanted, name & ": Open asked to restart"
      doAssert reason in st.openRefusal, name & ": " & st.openRefusal
      doAssert "could not remove" notin st.openRefusal, name & ": Open tried New's cleanup"
      doAssert st.project.dir == current and st.recordsFile == records
    refusedOpen Command(kind: ckOpenProject, projectPath: dir)
    refusedOpen Command(kind: ckOpenProject, projectPath: dir, origin: coAgent)
    if fileExists(doc):
      if name == "held":
        heldDrop(dir)
        heldDrop(doc)
      else:
        if name == "unreadable":
          fault(doc, fkHang, {foStat})
          defer: fault(doc, fkNone, {foStat})
          var drains = 0
          refusedOpen(Command(kind: ckBrowse, paths: @[dir], projectDrop: true)):
            inc drains
            if drains == 1:
              doAssert waitUntil(hung() > 0), "the classification did not pause"
              fault(doc, fkNone, {foStat})
              doAssert waitUntil(st.jobs.active.len == 0), "the classification did not end"
            elif drains == 2:
              doAssert waitUntil(st.jobs.active.len == 0), "the inspection did not end"
              doAssert st.projectOpening == dir and st.openRefusal.len == 0,
                "the inspection's refusal should still be in the inbox"
        else:
          refusedOpen Command(kind: ckBrowse, paths: @[dir], projectDrop: true)
        refusedOpen Command(kind: ckBrowse, paths: @[doc], projectDrop: true)

  block refusedDocumentDrop:
    let doc = root / "unreadable" / ProjectFileName
    fault(doc, fkFail, {foStat})
    defer: release(doc)
    let before = st.log.nextSerial
    const ReadRefusal = "project.nif cannot be read"
    st.apply Command(kind: ckBrowse, paths: @[doc], projectDrop: true, showFirst: true)
    doAssert st.settle(ReadRefusal in st.openRefusal or st.fileList.gen != listGen),
      "the refused document drop produced neither a read refusal nor a new listing; " &
      st.seen(before)
    doAssert st.log.since(before).toSeq.anyIt(ReadRefusal in it.text) and
      ReadRefusal in st.openRefusal, "the refused document drop gave no read refusal; " &
      st.seen(before)
    doAssert not st.relaunchWanted and st.project.dir == current, st.seen(before)
    doAssert st.fileList.gen == listGen and st.fileList.chosen == record,
      "the refused document drop changed Files; " & st.seen(before)

  let good = root / "good"
  createDir(good)
  writeFile(good / ProjectFileName, projectDocument(ProjectDoc(name: "Good")))

  # A drop with several items browses them even when one is a project.
  st.apply Command(kind: ckBrowse, paths: @[held, record], projectDrop: true)
  doAssert st.settle(st.jobs.active.len == 0 and st.fileList.entries.len == 1)
  doAssert not st.relaunchWanted and st.fileList.asked.len == 2,
    "a multiple-item drop was treated as a project"

  let dataInProject = held / "data.sgd"
  copyFile(record, dataInProject)
  st.apply Command(kind: ckBrowse, paths: @[dataInProject], projectDrop: true)
  doAssert st.settle(st.fileList.folder == held and
    st.fileList.entries.anyIt(it.path == dataInProject)),
    "a data file drop was treated as its parent project"

  let goodDoc = good / ProjectFileName
  fault(goodDoc, fkHang, {foStat})
  let check = block:
    defer: release(goodDoc)
    st.apply Command(kind: ckBrowse, paths: @[good], projectDrop: true)
    doAssert st.settle(hung() > 0)
    let checks = st.jobs.active.filterIt(it.spec.title == "Check " & good.extractFilename)
    doAssert checks.len == 1
    let id = checks[0].id
    doAssert st.jobs.cancel(id)
    id
  # The drop's completion is consumed on the first drain after its worker stops.
  doAssert waitUntil(not st.jobs.workingOn(check)), "the cancelled drop did not end"
  discard st.drainInbox()
  doAssert st.projectOpening.len == 0 and not st.relaunchWanted,
    "a cancelled drop asked to restart"

  # A newer browse wins even when the classification has already posted.
  st.apply Command(kind: ckBrowse, paths: @[good], projectDrop: true)
  doAssert waitUntil(st.jobs.active.len == 0)
  st.apply Command(kind: ckBrowse, paths: @[listed])
  doAssert st.settle(st.jobs.active.len == 0 and st.fileList.folder == listed)
  doAssert not st.relaunchWanted, "a replaced drop asked to restart"

  # The stalled inspection must leave the current project usable and can be cancelled.
  fault(good / ProjectFileName, fkHang, {foRead})
  block:
    defer: release(good / ProjectFileName)
    st.apply Command(kind: ckOpenProject, projectPath: good)
    doAssert st.settle(hung() > 0)
    doAssert not st.relaunchWanted and st.project.dir == current
    doAssert st.jobs.cancel(st.relaunchPreparation)
  doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
  doAssert not st.relaunchWanted, "cancelled Open asked to restart"

  # A completion cannot act on the slot after another project job took it.
  fault(good / ProjectFileName, fkHang, {foRead})
  block:
    defer: release(good / ProjectFileName)
    st.apply Command(kind: ckOpenProject, projectPath: good)
    doAssert st.settle(hung() > 0)
    st.openStartupProject(some(current), coWindow, @[])
  doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
  doAssert not st.relaunchWanted, "replaced Open asked to restart"

  st.apply Command(kind: ckBrowse, paths: @[good], projectDrop: true)
  doAssert st.settle(st.jobs.active.len == 0 and st.relaunchWanted),
    "a usable drop did not ask to restart: " & st.openRefusal
  doAssert st.relaunchProject == canonical(good)
  doAssert not fileExists(good / OwnerName), "the inspection wrote an owner file"
  doAssert uiCalls().len == 0, $uiCalls()

proc checkConcurrentNew(root: string) =
  let dir = root / "Shared New"
  createDir(dir)
  let doc = dir / ProjectFileName
  let vendors = dir / VendorFolderName
  var first = start(root / "first-config")
  defer: discard first.shutdown()
  var second = start(root / "second-config")
  defer: discard second.shutdown()
  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)
  fault(vendors, fkPermits, {foWrite})
  defer:
    grant(2)
    release(vendors)

  template bothSettled(cond: untyped): bool =
    waitUntil((discard first.drainInbox(); discard second.drainInbox(); cond))

  first.apply Command(kind: ckNewProject, projectPath: dir, projectName: "First")
  doAssert bothSettled(hung() == 1 or first.projectOpening.len == 0) and hung() == 1,
    "the first New did not reach its first subfolder"
  second.apply Command(kind: ckNewProject, projectPath: dir, projectName: "Second")
  doAssert bothSettled(hung() == 2 or second.openRefusal.len > 0),
    "the second New neither reached the subfolder nor refused the lock"
  grant(16) # the folder, then the notes the winner writes into it
  doAssert bothSettled(first.inProject or second.inProject), "neither New made the project"
  let winner = readFile(doc)
  doAssert bothSettled(first.projectOpening.len == 0 and second.projectOpening.len == 0),
    "the two New commands did not finish"
  doAssert first.inProject xor second.inProject, "two New commands opened the same project"
  doAssert fileExists(doc) and readFile(doc) == winner, "the refused New changed the winner's document"
  doAssert uiCalls().len == 0, $uiCalls()

proc checkNewLayout(root: string; origin: CommandOrigin) =
  let config = root / "layout-config"
  var st = start(config)
  defer: discard st.shutdown()
  st.keepDefaultProjectIn(config)
  st.openDefaultProject()
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  st.relaunchOnProjectChange(true)
  st.useLiveAgentLevel(alWrite)
  let arrangement = "[Window][Seismic]\nPos=120,200\nSize=640,480\nCollapsed=0\n\n" &
    "[viewSEG][Windows]\nHidden=map\n"
  st.apply Command(kind: ckLayout, arrangement: arrangement)
  st.apply Command(kind: ckWindows, window: widOutput,
    windowPatch: WindowPatch(output: OutputPatch(filter: some("shot 12"))))
  st.flushFiles()
  let current = loadLayoutFile(st.project.dir / ProjectLayoutName)
  doAssert current.found and current.layout.windows != WindowBook(), "the old book is empty"

  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)
  block failedCreation:
    let dir = root / "Layout rolled back"
    createDir(dir)
    let layout = dir / ProjectLayoutName
    let note = dir / VendorFolderName / VendorReadmeName
    fault(note, fkHang, {foOpen})
    defer: release(note)
    st.apply Command(kind: ckNewProject, projectPath: dir, origin: origin)
    doAssert st.settle(hung() == 1), "New did not reach the vendor note"
    doAssert fileExists(layout), "New did not write layout.nif before the vendor note"
    fault(note, fkFail, {foOpen})
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert not st.relaunchWanted, "failed New requested a restart"
    doAssert not fileExists(layout), "New left layout.nif after rollback"

  block successfulCreation:
    let dir = root / $origin
    st.apply Command(kind: ckNewProject, projectPath: dir, origin: origin)
    doAssert st.settle(st.relaunchWanted and st.relaunchProject == dir),
      "New did not request a restart for " & $origin
    let path = dir / ProjectLayoutName
    doAssert fileExists(path), "New did not write layout.nif for " & $origin
    var problems: seq[string] = @[]
    let made = readLayout(readFile(path), ProjectLayoutName, problems)
    doAssert problems.len == 0 and made.imgui == arrangement,
      "New did not write the arrangement for " & $origin
    doAssert made.windows == WindowBook(), "New copied the window book for " & $origin

proc checkRefusedNew(root: string) =
  let config = root / "new-config"
  var st = start(config)
  defer: discard st.shutdown()
  st.keepDefaultProjectIn(config)
  st.openDefaultProject()
  doAssert st.settle(st.inProject and st.jobs.active.len == 0)
  let current = st.project.dir
  st.relaunchOnProjectChange(true)
  st.useLiveAgentLevel(alWrite)
  install()
  defer:
    setFsHook(nil)
    setIoHook(nil)

  let parent = root / "existing-parent"
  createDir(parent)
  let newParent = parent / "new-parent"
  fault(parent, fkFail, {foWrite})
  defer: release(parent)
  fault(newParent, fkNone, {foWrite})
  defer: release(newParent)
  for (origin, dir) in [(coWindow, newParent / "New"),
      (coAgent, root / "Existing empty")]:
    if origin == coAgent: createDir(dir)
    let cmd = Command(kind: ckNewProject, projectPath: dir, origin: origin)
    let lock = dir / LockName
    fault(lock, fkFail, {foOpen})
    defer: release(lock)
    st.apply cmd
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert not st.relaunchWanted and st.project.dir == current
    doAssert "the project's lock file cannot be opened" in st.openRefusal, st.openRefusal
    doAssert "could not remove" notin st.openRefusal, "New reported leftovers after cleanup"
    doAssert calls(foWrite, dir / ProjectFileName) == 0, "New tried writing before taking its lock"
    if origin == coWindow:
      doAssert not dirExists(dir), "New left the folder it made"
      doAssert not dirExists(dir.parentDir), "New left a parent folder it made"
    else:
      doAssert dirExists(dir), "New removed a folder that was already there"
      doAssert toSeq(walkDir(dir)).len == 0, "New left entries in the existing empty folder"
    release(lock)

    # Run each retry in its own instance so a requested restart cannot affect the next case.
    var retry = start(root / (dir.extractFilename & "-retry-config"))
    defer: discard retry.shutdown()
    retry.useLiveAgentLevel(alWrite)
    retry.apply cmd
    doAssert retry.settle(retry.inProject and retry.projectOpening.len == 0),
      "a second New could not make the project"
    doAssert retry.project.dir == dir and fileExists(dir / ProjectFileName)
    let oldFolders = ["cache", "survey", "survey" / "files"].filterIt(dirExists(dir / it))
    doAssert oldFolders.len == 0, "New created old project folders: " & $oldFolders

  block folderAppeared:
    let dir = root / "Folder already there"
    fault(dir, fkHang, {foWrite})
    defer: release(dir)
    st.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert st.settle(hung() == 1), "New did not reach folder creation"
    createDir(dir)
    fault(dir / LockName, fkFail, {foOpen})
    release(dir)
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert dirExists(dir) and toSeq(walkDir(dir)).len == 0, "New removed a folder it found"

  block folderWriteRefused:
    let dir = root / "Unwritable"
    let userFile = dir / "desktop.ini"
    let lock = dir / LockName
    createDir(dir)
    writeFile(userFile, "my notes")
    let layout = dir / ProjectLayoutName
    fault(layout, fkFail, {foOpen})
    defer: release(layout)
    st.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert "the project folder cannot be written" in st.openRefusal, st.openRefusal
    when defined(windows):
      doAssert fileExists(lock) and "could not remove " & lock in st.openRefusal,
        "New did not report the lock it could not safely remove"
    else:
      doAssert not fileExists(lock), "New left the lock it made"
    doAssert toSeq(walkDir(dir)).filterIt(it.path != lock) == @[(pcFile, userFile)] and
      readFile(userFile) == "my notes",
      "New left entries after the writability check or changed the user's file"

  block rollbackKeepsLock:
    let dir = root / "Rollback while locked"
    let doc = dir / ProjectFileName
    let layout = dir / ProjectLayoutName
    let lock = dir / LockName
    let vendors = dir / VendorFolderName
    let userFile = vendors / "notes.txt"
    var other = start(root / "rollback-other-config")
    defer: discard other.shutdown()
    fault(layout, fkHang, {foOpen})
    defer: release(layout)
    st.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert st.settle(hung() == 1), "New did not reach its writability check"
    writeFile(userFile, "my notes")
    let docWrites = calls(foWrite, doc)
    fault(doc, fkHang, {foWrite})
    defer: release(doc)
    when not defined(windows):
      fault(lock, fkHang, {foWrite})
      defer: release(lock)
    fault(layout, fkFail, {foOpen})
    doAssert st.settle(calls(foWrite, doc) > docWrites or hung() == 1 and
      calls(foWrite, lock) > 0), "New did not start rollback"
    let otherBefore = other.log.nextSerial
    other.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert other.settle(other.projectOpening.len == 0)
    # the folder holds files, so the pre-lock check refuses first
    doAssert "has it open" in other.openRefusal or
      other.log.since(otherBefore).toSeq.anyIt("is not empty" in it.text or "already" in it.text),
      "another New took the lock during rollback"
    release(doc)
    when not defined(windows):
      doAssert st.settle(calls(foWrite, lock) > 0), "New did not reach lock removal"
      doAssert not fileExists(vendors / VendorReadmeName),
        "New removed its lock before its vendor note"
      release(lock)
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert not fileExists(doc), "New left the project document"
    doAssert readFile(userFile) == "my notes", "New removed the user's file during rollback"
    doAssert vendors in st.openRefusal,
      "the refusal omitted the folder that contained the user's file"

  when not defined(windows):
    block rollbackBeforeLockRemoval:
      for alreadyGone in [false, true]:
        let dir = root / ("Rollback subfolder " & $alreadyGone)
        let vendors = dir / VendorFolderName
        let lock = dir / LockName
        let layout = dir / ProjectLayoutName
        fault(layout, fkHang, {foOpen})
        defer: release(layout)
        st.apply Command(kind: ckNewProject, projectPath: dir)
        doAssert st.settle(hung() == 1), "New did not reach its writability check"
        doAssert fileExists(vendors / VendorReadmeName), "New did not make the vendor folder"
        if alreadyGone:
          removeDir(vendors)
        let lockWrites = calls(foWrite, lock)
        fault(lock, fkHang, {foWrite})
        defer: release(lock)
        fault(layout, fkFail, {foOpen})
        doAssert st.settle(hung() == 1 and calls(foWrite, lock) > lockWrites),
          "New did not pause at lock removal"
        doAssert not dirExists(vendors), "New started lock removal before cleaning up vendormaps"
        release(lock)
        doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
        doAssert vendors notin st.openRefusal, "New reported a removed folder"

  block stillInUse:
    let dir = root / "New with notes"
    let lock = dir / LockName
    let folder = dir / "cache"
    let userFile = folder / "notes.txt"
    fault(lock, fkHang, {foOpen})
    defer: release(lock)
    let before = st.log.nextSerial
    st.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert st.settle(hung() == 1), "New did not reach the lock"
    createDir(folder)
    writeFile(userFile, "my notes")
    writeFile(lock, "existing lock")
    release(lock)
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert st.log.since(before).toSeq.anyIt("is not empty" in it.text),
      "New accepted a folder filled before locking"
    doAssert fileExists(userFile) and readFile(userFile) == "my notes",
      "New removed the user's file"
    doAssert not fileExists(dir / ProjectFileName), "New wrote into a folder filled before locking"
    doAssert fileExists(lock) and readFile(lock) == "existing lock", "New removed an existing lock"

  block nonEmptyLeavesNoLock:
    let dir = root / "Full folder"
    createDir(dir)
    writeFile(dir / "mine.txt", "mine")
    fault(dir / LockName, fkFail, {foOpen}) # any try to take the lock now fails
    defer: release(dir / LockName)
    let before = st.log.nextSerial
    st.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    doAssert st.log.since(before).toSeq.anyIt("is not empty" in it.text),
      "New did not refuse the non-empty folder before taking the lock"
    doAssert not fileExists(dir / LockName), "New left viewSEG.lock in a non-empty folder"
    doAssert readFile(dir / "mine.txt") == "mine"

  block probeRemovalRefused:
    let dir = root / "Probe left"
    let layout = dir / ProjectLayoutName
    let probe = layout & "." & $getCurrentProcessId() & ".tmp"
    fault(layout, fkFail, {foWrite})
    defer: release(layout)
    st.apply Command(kind: ckNewProject, projectPath: dir)
    doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
    let entries = toSeq(walkDir(dir))
    when defined(windows):
      doAssert entries.filterIt(it.path != dir / LockName) == @[(pcFile, probe)],
        "New left entries besides the lock and the write probe"
    else:
      doAssert entries == @[(pcFile, probe)], "New left entries besides the write probe"
    doAssert "could not remove " & probe in st.openRefusal, "the refusal omitted the write probe"

  block failedVendorNote:
    for (origin, keepDocument, name) in [(coWindow, true, "Window document left"),
        (coAgent, true, "Agent document left"), (coWindow, false, "Cleaned creation")]:
      let dir = root / name
      createDir(dir)
      let doc = dir / ProjectFileName
      let note = dir / VendorFolderName / VendorReadmeName
      let lock = dir / LockName
      fault(note, fkHang, {foOpen})
      defer: release(note)
      let before = st.log.nextSerial
      st.apply Command(kind: ckNewProject, projectPath: dir, origin: origin)
      doAssert st.settle(hung() == 1), "New did not reach its vendor note"
      doAssert fileExists(doc), "New did not write the document before the vendor note"
      if keepDocument: fault(doc, fkFail, {foWrite})
      defer: release(doc)
      if origin == coAgent: fault(lock, fkFail, {foWrite})
      defer: release(lock)
      fault(note, fkFail, {foOpen})
      doAssert st.settle(st.jobs.active.len == 0 and st.projectOpening.len == 0)
      let errors = st.log.since(before).toSeq.filterIt("Cannot make the project" in it.text)
      doAssert errors.len == 1 and note in errors[0].text, "New did not report the vendor note error"
      doAssert fileExists(doc) == keepDocument, "unexpected document after rolling back New"
      if keepDocument:
        doAssert "could not remove " & doc in errors[0].text,
          "the creation error omitted the project document it could not remove"
        if origin == coAgent:
          doAssert fileExists(lock) and ", " & lock in errors[0].text,
            "the creation error omitted the lock it could not remove"
          doAssert errors[0].text.count("could not remove") == 1,
            "New reported its leftover files in more than one clause"
      else:
        when not defined(windows):
          doAssert "could not remove" notin errors[0].text, "New reported leftovers after cleanup"
  doAssert uiCalls().len == 0, $uiCalls()

proc checkSurveyRefusal(fx: Fixtures) =
  privateAccess(AppState)
  let survey = fx.surveySps()
  let config = fx.dir / "config-survey-check"
  var st = start(config)
  defer: st.shutdown()
  const words = "The project's survey is being checked: try again in a moment"
  let pending = RequestId(1_000_001)
  for cmd in [Command(kind: ckImportAgain), Command(kind: ckLoadSurvey, paths: @[survey.r]),
      Command(kind: ckOpen, paths: @[survey.r]),
      Command(kind: ckBrowse, paths: @[survey.r], origin: coAgent),
      Command(kind: ckBrowse, paths: @[survey.r], projectDrop: true, origin: coAgent)]:
    let before = st.log.toSeq.len
    st.survey.askedHeld(pending)
    st.apply cmd
    doAssert st.survey.tookHeld(pending)
    doAssert st.settle(st.jobs.active.len == 0 and not st.fileList.scanning)
    doAssert st.log.toSeq[before..^1].countIt(it.text == words) == 1,
      $cmd.kind & " did not name the survey check (drop: " & $cmd.projectDrop & ")"
    doAssert st.survey.layers.layers.len == 0, "a file entered the survey despite the pending check"

proc main*() =
  block projectFoldBins:
    withFixtures fx:
      let first = fx.dir / "first"
      let second = fx.dir / "second"
      createDir(first)
      createDir(second)
      writeFile(first / "project.nif", "(project (version " & $ProjectVersion &
        ") (id \"11111111111111111111111111111111\") (name \"First\") " &
        "(foldAlong 40) (foldAcross 20))")
      writeFile(second / "project.nif", "(project (version " & $ProjectVersion &
        ") (id \"22222222222222222222222222222222\") (name \"Second\") " &
        "(foldAlong 60) (foldAcross 30))")
      var st = start(fx.dir / "config")
      defer: discard st.shutdown()
      let survey = writeSurvey(fx.dir)
      for (dir, sizes) in [(first, (40.0, 20.0)), (second, (60.0, 30.0))]:
        let before = st.log.nextSerial
        st.apply Command(kind: ckOpenProject, projectPath: dir)
        doAssert st.settle(st.project.dir == canonical(dir) and st.projectOpening.len == 0 and
          st.jobs.active.len == 0 and not st.surveyBusy), st.seen(before)
        doAssert st.project.doc.later.len == 0, "project did not read its fold bins"
        doAssert (st.project.doc.foldAlong, st.project.doc.foldAcross) == sizes
        st.apply Command(kind: ckLoadSurvey, paths: survey)
        doAssert st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= 3), st.seen(before)
        let grid = st.jobFoldGrid
        doAssert grid.isSome and grid == st.survey.surveyFoldGrid(sizes[0], sizes[1]),
          "fold grid did not follow the project"
      let revision = st.project.revision
      st.apply Command(kind: ckMapOptions,
        mapOptions: MapOptionEdit(fold: FoldEdit(along: some(60.0))))
      doAssert st.project.revision == revision, "unchanged bins dirtied the project"
      st.apply Command(kind: ckMapOptions,
        mapOptions: MapOptionEdit(fold: FoldEdit(along: some(1e-7))))
      doAssert st.project.revision == revision + 1, "the small window bin did not dirty the project"
      doAssert st.project.doc.foldAlong == 1e-7 and st.project.doc.foldAcross == 30.0
      st.flushFiles()
      let fresh = fx.dir / "fresh"
      st.apply Command(kind: ckNewProject, projectPath: fresh)
      doAssert st.settle(st.project.dir == canonical(fresh) and st.projectOpening.len == 0)
      doAssert st.project.doc.foldAlong == 0 and st.project.doc.foldAcross == 0,
        "New project carried the previous project's bins"
      st.apply Command(kind: ckOpenProject, projectPath: second)
      doAssert st.settle(st.project.dir == canonical(second) and st.projectOpening.len == 0)
      doAssert st.project.doc.foldAlong == 1e-7 and st.project.doc.foldAcross == 30.0,
        "project fold bins did not survive save and reopen"

  block editedRow:
    withFixtures fx:
      let path = fx.dir / "forced.r"
      var point = initSpsPoint(pkReceiver)
      (point.line, point.point, point.easting, point.northing) = (1.0, 2.0, 300000.0, 5100000.0)
      let first = encodeSps(point, sps21)
      point.point = 3
      var second = encodeSps(point, sps21)
      second[0] = 'H'
      writeFile(path, "H00 SPS format version num.     SPS V2.1;\n" & first & "\n" & second & "\n")
      var st = initAppState()
      defer: discard st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckSurveyDraft,
        draftFile: JoinFile(path: path, choices: some(SpsChoices())))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job")
      doAssert st.settle(st.inProject and not st.surveyBusy and st.jobs.active.len == 0)
      let file = JoinFile(path: path, kind: jkSps)
      doAssert st.importRow(file).choices.isNone, "new project retained draft"
      let choices = some(initSpsChoices(headerLines = 2, readAs = sraSources))
      st.apply Command(kind: ckSurveyDraft, draftFile: JoinFile(path: path, choices: choices))
      st.apply Command(kind: ckJoin, joinFiles: @[st.importRow(file)])
      doAssert st.settle(st.joinReport.serial > 0 and not st.importing)
      let at = st.survey.findFile(path)
      doAssert at >= 0 and st.survey.layers[at].points[prSource].len == 1, "wrong forced count"
      doAssert st.project.doc.survey[0].choices == choices.get
      st.apply Command(kind: ckCloseProject)
      doAssert st.importRow(file).choices.isNone, "project retained draft"


  withFixtures surveyFixture:
    checkSurveyRefusal(surveyFixture)

  withFixtures pendingOpen:
    block quitWithUnreadDefault:
      let config = pendingOpen.dir / "config"
      var st = start(config)
      st.keepDefaultProjectIn(config)
      let defaultDir = st.defaultProjectDir
      let projectDir = canonical(pendingOpen.dir / "project")
      discard st.drainInbox()
      st.apply Command(kind: ckNewProject, projectPath: projectDir)
      doAssert waitUntil(st.jobs.active.len == 0), "the first project open job did not finish"
      let firstLock = fs.probeLockFile(projectDir / LockName)
      doAssert not firstLock.available and firstLock.failure.len == 0,
        "the open reply gave up its lock before shutdown"
      doAssert st.settle(st.project.dir == projectDir and not st.jobBusy),
        "the project did not open before Close"

      st.apply Command(kind: ckCloseProject)
      doAssert st.projectOpening == defaultDir, "Close did not ask for the default project"
      doAssert waitUntil(st.jobs.active.len == 0), "the default project's job did not finish"
      doAssert st.mailWaiting and not st.inProject, "the default project's reply was already read"
      let lock = fs.probeLockFile(defaultDir / LockName)
      doAssert not lock.available and lock.failure.len == 0,
        "the unread reply did not hold the default project's lock"
      discard st.shutdown()

      var again = start(config)
      defer: discard again.shutdown()
      again.keepDefaultProjectIn(config)
      again.openDefaultProject()
      doAssert again.settle(again.projectOpening.len == 0), "the default open did not finish"
      doAssert again.project.dir == defaultDir,
        "the default project could not reopen after shutdown"

    block quitWithLateOpen:
      privateAccess(AppState)
      let config = pendingOpen.dir / "config-late"
      let projectDir = canonical(pendingOpen.dir / "late-project")
      let lockPath = projectDir / LockName
      var st = start(config)
      defer: discard st.shutdown()
      releaseOpen.close()
      setJobHook(holdOpenReply)
      defer:
        releaseOpen.open()
        setJobHook(nil)

      st.apply Command(kind: ckNewProject, projectPath: projectDir)
      let opening = st.jobs.active[^1].id
      doAssert waitUntil(st.jobs.info(opening).get.progress.phase == "looking at its folders"),
        "the project open did not reach the gate"
      let held = fs.probeLockFile(lockPath)
      doAssert not held.available and held.failure.len == 0, "the open did not hold the lock"
      doAssert not st.shutdown(wait = initDuration(milliseconds = 25)),
        "shutdown did not leave the held worker"
      doAssert st.jobs.info(opening).get.state == jsRunning, "the open already returned"
      releaseOpen.open()
      doAssert waitUntil(st.jobs.info(opening).get.state == jsDone), "the open did not post"
      doAssert fs.probeLockFile(lockPath).available,
        "the project stayed locked after its late open reply"

      st.mailbox.post Msg(kind: mkProject, news: ProjectNews(kind: pnInspected))
      st.mailbox.post Msg(kind: mkLog, entry: LogEntry(text: "late note"))
      var late: seq[Msg] = @[]
      st.inbox.drainInto(late)
      doAssert late.anyIt(it.kind == mkProject and it.news.kind == pnOpened and
        it.job == opening and not it.news.lock.locked), "the late reply lost its unlocked result"
      doAssert late.anyIt(it.kind == mkProject and it.news.kind == pnInspected),
        "the late inspection reply was lost"
      doAssert late.anyIt(it.kind == mkLog and it.entry.text == "late note"), "the late log was lost"

      var again = start(config)
      defer: discard again.shutdown()
      again.apply Command(kind: ckOpenProject, projectPath: projectDir)
      doAssert again.settle(again.projectOpening.len == 0), "the next open did not finish"
      doAssert again.project.dir == projectDir, "the project could not reopen after the late reply"

  withFixtures fx:
    checkConcurrentNew(canonical(fx.dir))
    for origin in [coWindow, coAgent]:
      checkNewLayout(canonical(fx.dir / $origin), origin)
    checkRefusedNew(canonical(fx.dir))
    checkOpenBeforeRestart(fx)
    let field = fx.dir / "field"
    createDir(field)
    let record = field / "stations-only.sgd"
    moveFile(fx.stationsSegd(), record)
    let survey = fx.surveySps()
    let job = fx.dir / "Job 7"
    let config = fx.dir / "config"
    let before = listing(field)
    var joined: TraceKeys
    checkBreakModel(fx.dir, record)
    block filterGroups:
      let folder = fx.dir / "Filters"
      let cfg = fx.dir / "filter-config"
      var saw = start(cfg)
      saw.apply Command(kind: ckNewProject, projectPath: folder)
      doAssert saw.settle(saw.inProject and saw.projectOpening.len == 0)
      saw.showFile(record)
      let temporary = Processing(dc: dcTrend, band: pbLowCut, f1: 2, f2: 6,
        notches: @[NotchFilter(hz: 33)], aux: true)
      saw.apply Command(kind: ckProcessing, panel: MainPanel, origin: coAgent,
        processing: temporary)
      doAssert saw.project.doc.processing == Processing(), "agent filters were stored"
      let rev = saw.project.revision
      var shown = temporary
      shown.raw = true
      saw.apply Command(kind: ckProcessing, panel: MainPanel, processing: shown)
      doAssert saw.project.revision == rev, "Raw dirtied the project"
      saw.apply Command(kind: ckClose, file: saw.sessions[0].id)
      doAssert saw.settle(saw.sessions.len == 0)
      saw.showFile(record)
      doAssert saw.panel(MainPanel).layers[0].processing == temporary,
        "fresh Seismic layer missed the effective filters"
      saw.shutdown()
      saw = start(cfg)
      saw.apply Command(kind: ckOpenProject, projectPath: folder)
      doAssert saw.settle(saw.inProject and saw.projectOpening.len == 0)
      saw.showFile(record)
      doAssert saw.panel(MainPanel).layers[0].processing == Processing(),
        "Raw stored the agent's low-cut across restart"
      saw.apply Command(kind: ckProcessing, panel: MainPanel, origin: coAgent,
        processing: temporary)
      shown = temporary
      shown.dc = dcMean
      saw.apply Command(kind: ckProcessing, panel: MainPanel, processing: shown)
      doAssert saw.project.doc.processing == Processing(dc: dcMean),
        "DC edit stored another filter group"
      shown.dc = dcTrend
      saw.apply Command(kind: ckProcessing, panel: MainPanel, origin: coAgent,
        processing: shown)
      shown.band = pbBandPass
      shown.f3 = 44
      saw.apply Command(kind: ckProcessing, panel: MainPanel, processing: shown)
      saw.shutdown()
      var again = start(cfg)
      again.apply Command(kind: ckOpenProject, projectPath: folder)
      doAssert again.settle(again.inProject and again.projectOpening.len == 0)
      again.showFile(record)
      let stored = again.project.doc.processing
      doAssert stored.dc == dcMean, "band edit changed stored DC removal"
      doAssert stored.notches.len == 0, "band edit stored the agent's notch"
      doAssert not stored.aux, "band edit stored the agent's Aux"
      doAssert stored == Processing(dc: dcMean, band: pbBandPass, f1: 2, f2: 6, f3: 44),
        "band edit did not store the whole band"
      doAssert again.panel(MainPanel).layers[0].processing == stored,
        "a new Seismic layer missed the stored band"
      again.keepDefaultProjectIn(cfg)
      again.openDefaultProject()
      doAssert again.settle(again.project.dir == again.defaultProjectDir and
        again.projectOpening.len == 0), "default project did not open"
      doAssert again.project.doc.processing == Processing(),
        "default project copied the current project's filters"
      again.shutdown()
      again = start(cfg)
      again.keepDefaultProjectIn(cfg)
      again.openDefaultProject()
      doAssert again.settle(again.inProject and again.projectOpening.len == 0)
      again.showFile(record)
      doAssert again.panel(MainPanel).layers[0].processing == Processing(),
        "the default reopened with filters"
      again.shutdown()
    block refusedNewRemoval:
      let settings = fx.dir / "config-remove-new"
      var st = start(settings)
      st.keepDefaultProjectIn(settings)
      st.openDefaultProject()
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.relaunchOnProjectChange(true)
      var gate: Gate
      defer: gate.open()
      let blocker = st.jobs.submit(JobSpec(title: "Hold project work"),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      doAssert waitUntil(st.jobs.info(blocker).get.state == jsRunning), "the lane was not held"
      let kept = fx.dir / "kept-project"
      st.apply Command(kind: ckNewProject, projectPath: kept)
      let waiting = st.jobs.active[^1]
      doAssert waiting.state == jsQueued and waiting.spec.title.startsWith("Make the project")
      let rows = jobRows(st.jobs.list, st.jobs.queues, fs.now())
      doAssert rows.queued.len == 1 and rows.queued[0].id == waiting.id and
        not rows.queued[0].canRemove, "waiting New Project had a trash button"
      st.apply Command(kind: ckRemoveJob, job: waiting.id)
      discard st.drainInbox()
      let stillWaiting = st.jobs.info(waiting.id)
      doAssert stillWaiting.isSome and stillWaiting.get.state == jsQueued and
        st.projectOpening.len > 0 and not st.relaunchWanted and
        not fileExists(kept / "project.nif") and
        "cannot be removed" in st.log[st.log.len - 1].text, "New Project did not stay queued"
      gate.open()
      doAssert waitUntil(st.jobs.info(waiting.id).get.state == jsDone),
        "the queued New Project did not finish"
      st.apply Command(kind: ckRemoveJob, job: waiting.id, queuedOnly: true)
      doAssert st.jobs.info(waiting.id).isSome, "waiting removal erased the finished New Project"
      doAssert st.settle(st.relaunchWanted and st.relaunchProject == kept),
        "the finished New Project did not request a restart"
      doAssert fileExists(kept / "project.nif"), "the queued project was not created"
      discard st.shutdown()
    block made:
      var st = start(config)
      st.showFile(record)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field],
        takePresets: true)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      doAssert fileExists(job / "project.nif") and st.project.doc.data.len == 1
      doAssert st.project.doc.data[0].path == "../field", $st.project.doc.data
      doAssert st.sessions.len == 1, "New project keeps the files open"
      doAssert st.settle(not st.editsChecking(record)), "the file stayed being checked"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 3], on: true)
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and not st.importing)
      doAssert st.joinReport.outcome == joJoined, $st.joinReport.words
      doAssert st.settle(st.project.survey == srLoaded and
        st.project.doc.survey.len == 4),
        "the survey and its O file were not kept: " & $st.project.survey & " " &
        st.project.surveyNote
      for entry in st.log:
        doAssert "No O file is made" notin entry.text, "O notice for a held match"
      for p in [survey.s, survey.r, survey.x]:
        doAssert not fileExists(job / "survey" / "files" / p.extractFilename), p
      doAssert st.project.doc.survey[0].original.absolute == survey.s
      joined = st.sessions[0].file.index.keys[5]
      # the project's filters and a preset of its own
      var pr = st.panel(MainPanel).layers[0].processing
      pr.band = pbBandPass
      pr.f3 = 44
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: pr)
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Job look")
      st.flushFiles()
      st.shutdown()
    let text = readFile(job / "project.nif")
    doAssert "(f3 44.0)" in text and "\"Job look\"" in text and "survey.s" in text, text

    block failedOpenAndIgnoredLooseStore:
      var st = start(config)
      defer: discard st.shutdown()
      install()
      defer:
        releaseAll()
        setFsHook(nil)
        setIoHook(nil)
      let doc = job / ProjectFileName
      let openTitle = "Open the project " & job.extractFilename
      fault(doc, fkFail, {foRead})
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      let direct = st.jobs.list.filterIt(it.spec.title == openTitle)[^1]
      st.openStartupProject(some(job), coWindow, @[])
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      let startup = st.jobs.list.filterIt(it.spec.title == "Open the startup project")[^1]
      releaseAll()
      let store = job / SurveyStoreName
      createDir(job / SurveyFolder) # an older project has it; a new one does not
      writeFile(store, "obsolete survey data")
      fault(store, fkFail, {foOpen})
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded and st.jobs.active.len == 0),
        "the loose survey store prevented a database restore"
      release(store)
      doAssert readFile(store) == "obsolete survey data"
      let restored = st.jobs.list.filterIt(it.spec.title == "Load the project's survey")
      doAssert restored.len == 1 and restored[0].state == jsDone, $restored
      doAssert st.jobs.list.filterIt(it.spec.title == openTitle)[^1].state == jsDone,
        "successful Open did not end done"

      let candidate = fx.dir / "Other"
      createDir(candidate)
      let otherDoc = candidate / ProjectFileName
      writeFile(otherDoc, projectDocument(ProjectDoc(name: "Other")))
      fault(otherDoc, fkFail, {foRead})
      st.relaunchOnProjectChange(true)
      st.apply Command(kind: ckOpenProject, projectPath: candidate)
      doAssert st.settle(not st.relaunchWanted and st.jobs.active.len == 0)
      let inspected = st.jobs.list.filterIt(it.spec.title == "Open the project Other")[^1]

      var wrong: seq[string] = @[]
      for (label, info, reason) in [("Open", direct, "cannot be read"),
          ("Startup Open", startup, "cannot be read"),
          ("Open inspection", inspected, "cannot be read")]:
        if info.state != jsFailed or reason notin info.error:
          wrong.add label & " ended " & $info.state & " with error '" & info.error & "'"
      doAssert wrong.len == 0, wrong.join("\n")
      for info in [direct, startup, inspected]:
        let repeated = info.spec.title & " failed: " & info.error
        for entry in st.log:
          doAssert entry.text != repeated, "Messages repeated " & info.spec.title
        doAssert not st.notices.anyIt(it.text == repeated), "Notice repeated " & info.spec.title

    block reopened:
      watched = "survey.s;survey.r;survey.x"
      copies = job / "survey"
      surveyOpens.store(0)
      originalOpens.store(0)
      setFsHook(countOpens)
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
      doAssert st.settle(st.inProject and st.project.survey == srLoaded), "the project's survey " &
        "did not come: " & $st.project.survey & " " & st.project.surveyNote
      doAssert st.surveyLayers == 4, "the survey and its O file are not on the map: " &
        $st.surveyLayers
      doAssert st.liveProcessing.f3 == 44, "the project's filters are not back"
      doAssert st.livePresets.anyIt(it.name == "Job look"), "its preset is not back"
      st.showFile(record)
      doAssert st.settle(st.joinedOf(st.sessions[0].id) >= 0 and not st.importing),
        "the file was not matched to the project's survey"
      let k = st.sessions[0].file.index.keys[5]
      doAssert k.rcvX == joined.rcvX and k.srcX == joined.srcX and
        k.rcvX != 0, "the keys are not joined as before: " & $k.rcvX
      doAssert st.settle(st.jobs.active.len == 0 and st.survey.findTraces(st.sessions[0].id) >= 0)
      let layer = st.survey.findTraces(st.sessions[0].id)
      doAssert st.survey.layers[layer].pointOf(prReceiver, 5) == -1,
        "the reopened file's empty header acquired a Recorded point from the survey"
      doAssert st.settle(st.editsOf(0).has(teKilled, 3)), "the kill is not back"
      doAssert surveyOpens.load == 0, "a survey file was opened: " & $surveyOpens.load
      # each original looked at once, for its first and last 64 KiB (has it changed?)
      doAssert originalOpens.load == 3, "the originals were opened " & $originalOpens.load &
        " times"
      echo "tprojectflow: restored in ", st.project.restoreMs, " ms; ", st.joinReport.words[0]
      # a second program meanwhile: its open is refused and it writes nothing
      var other = start(config)
      let doc = readFile(job / "project.nif")
      other.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert other.settle(other.log.anyIt("it was not opened." in it.text)),
        "the second program's open was not refused"
      doAssert not other.inProject, "the second program opened a project that is held"
      doAssert other.log.anyIt("has it open" in it.text and "read-only" notin it.text)
      other.flushFiles()
      doAssert readFile(job / "project.nif") == doc, "the second program wrote the project"
      other.shutdown()
      setFsHook(nil)
      st.shutdown()
    doAssert listing(field) == before, "the data folder changed"

    block cancelledMatch:
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      var gate: Gate
      defer: gate.open()
      discard st.jobs.submit(JobSpec(title: "Hold the match lane"),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}: gate.waitAt(ctx))
      doAssert st.settle(st.joinUnderWay.job != NoJob), "the project did not ask for a match"
      let matching = st.jobs.info(st.joinUnderWay.job).get
      doAssert matching.state == jsQueued and matching.spec.title.startsWith("Match "),
        "the project's match did not wait"
      st.apply Command(kind: ckCancelJob, job: matching.id, origin: coAgent)
      discard st.drainInbox()
      doAssert not st.importing and st.joinReport.outcome == joCancelled,
        "the project's stopped match did not end cancelled"
      gate.open()
      st.apply Command(kind: ckClose, file: st.sessions[0].id)
      doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0)
      st.showFile(record)
      doAssert st.settle(st.joinReport.outcome == joJoined and not st.importing),
        "the project could not match the file again"
      discard st.shutdown()

    block changedOriginal:
      var sf = readSps(survey.s)
      var p = sf.points[^1]
      p.point += 1
      p.pointName = ""
      p.easting += 50
      sf.points.add p
      sf.order.setLen 0
      sleep 20 # a later modification time
      doAssert writeSps(sf, survey.s).len == 0
      armRestoreHold()
      defer: dropRestoreHold()
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded)
      doAssert st.settle(st.project.offer and st.project.originals.anyIt(
        it.path == survey.s and it.state == osChanged)),
        $st.project.originals
      doAssert st.log.toSeq.anyIt("survey.s has changed since it was imported into the " &
        "project" in it.text and "the project uses what is held in the records database" in
        it.text), "the changed original was not said in the held survey's words"
      let sources = st.project.doc.store.sources
      doAssert sources == Shots, "the change was taken without asking"
      doAssert st.surveyBusy, "the restore ended before Update was asked"
      let refusedAt = st.log.len
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.log.since(refusedAt).toSeq.anyIt(
        "Survey work is running: try again when it ends" in it.text),
        "Update was not refused while the restore had not ended: " & st.seen(refusedAt)
      doAssert st.project.doc.store.sources == Shots, "a refused update changed the store"
      dropRestoreHold()
      doAssert st.settle(not st.surveyBusy), "survey work did not end: " & st.seen(refusedAt)
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.project.survey == srLoaded and
        st.project.doc.store.sources == Shots + 1),
        "the update did not come: " & $st.project.doc.store.sources
      doAssert st.settle(not st.project.offer and st.project.originals.anyIt(
        it.path == survey.s and it.state == osAsCopied))
      # The database supplies the geometry after the original disappears.
      removeFile(survey.r)
      st.shutdown()
      var again = start(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.project.survey == srLoaded)
      doAssert again.settle(again.project.originals.anyIt(it.state == osNotFound) and
        not again.project.offer)
      doAssert again.settle(again.surveyLayers == 4)
      # Close project: back to the user's own
      again.apply Command(kind: ckCloseProject)
      doAssert not again.inProject
      doAssert again.sessions.len == 0
      again.shutdown()

    block listedAsFolder:
      var st = start(config)
      st.apply Command(kind: ckBrowse, paths: @[job])
      doAssert st.settle(not st.fileList.scanning)
      doAssert not st.inProject and st.projectOpening.len == 0,
        "listing a project folder opened the project"
      doAssert st.fileList.folder == canonical(job), "the project folder was not listed"
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject), "the explicit open did not open the project"
      st.shutdown()
      var data = start(config)
      data.apply Command(kind: ckBrowse, paths: @[field])
      doAssert data.settle(not data.fileList.scanning and data.fileList.entries.len == 1)
      doAssert not data.inProject and data.projectOpening.len == 0, "a data folder opened a project"
      data.shutdown()

    block madeIds:
      # Two projects made by New project: each id is 32 lower-case hex digits, and the two differ.
      var ids: array[2, string]
      for k, name in ["Job 8", "Job 9"]:
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / name, dataFolders: @[field],
          takePresets: true)
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
        st.flushFiles()
        st.shutdown()
        var problems: seq[string]
        let back = readProject(readFile(fx.dir / name / "project.nif"), "project.nif", problems)
        doAssert problems.len == 0, $problems
        doAssert back.id.len == 32 and back.id.allCharsInSet({'0' .. '9', 'a' .. 'f'}), back.id
        ids[k] = back.id
      doAssert ids[0] != ids[1], "two made projects have the same id: " & ids[0]

    block takePresetsInEffect:
      # New project with the tick takes the presets in effect.
      var st = start(config)
      st.showFile(record)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Look 1", dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Changed look")
      st.apply Command(origin: coAgent, kind: ckDisplayPreset, panel: MainPanel,
        presetAction: paSave, presetName: "Temporary")
      doAssert st.livePresets.len == 2 and st.project.doc.displayPresets.len == 1
      let filters = Processing(band: pbLowCut, f1: 2, f2: 6)
      st.apply Command(kind: ckProcessing, panel: MainPanel, origin: coAgent, processing: filters)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Look 2", dataFolders: @[field],
        takePresets: true)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and
        st.project.dir == canonical(fx.dir / "Look 2")), "the second project was not made"
      doAssert st.livePresets.len == 2, "New project did not take the presets in effect"
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Look 3", dataFolders: @[field])
      doAssert st.settle(st.project.dir == canonical(fx.dir / "Look 3") and
        st.projectOpening.len == 0)
      doAssert st.livePresets.len == 0 and st.project.doc.displayPresets.len == 0,
        "unticked New copied presets"
      doAssert st.project.doc.processing == filters, "unticked window New dropped the filters"
      st.flushFiles()
      st.shutdown()
      var problems: seq[string]
      let back = readProject(readFile(fx.dir / "Look 2" / "project.nif"), "project.nif", problems)
      doAssert back.processing == filters, "window New missed the effective filters"
      doAssert back.displayPresets.mapIt(it.name) == @["Changed look", "Temporary"],
        "New project did not take the presets in effect: " & $back.displayPresets.mapIt(it.name)
  echo "tprojectflow: done"

when isMainModule:
  main()
