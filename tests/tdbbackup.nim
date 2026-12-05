## Project > Database > Backup copies the open writable project's records database into
## the project folder as `records.vsdb`. The working database stays under the configuration
## folder. Close, quit and open do not write that copy.
##
## - a kill handed to the store, then a backup, is in the copy (the backup does not wait
##   for the write to finish);
## - a second kill, then another backup, replaces the copy and holds both kills; the copy
##   is not the working file's bytes;
## - a project folder whose writes fail keeps the copy it has, and the warning says the
##   database was not copied;
## - a cancel while the copy is being placed, before the rename, leaves the earlier copy
##   byte for byte, removes the temporary file and says the backup was stopped;
## - quitting while that place is held in the disk thread does the same;
## - no project and a backup already running are ignored;
## - closing the project while the snapshot is about to be written copies nothing, including
##   into a project opened afterwards;
## - a leftover temporary in the project folder and a leftover snapshot in the local folder
##   are removed; another file, and the real copy, stay.
##
## The file is decided before the kill. The inbox is drained once afterwards, which queues
## the write that makes the content with that kill, and the backup is asked without waiting
## for that write to finish.
##
## Seen to fail, then restored: `st.backedUp(serial)` The records database was not copied: the copy cannot be looked at: No such file or directory.
## Seen to fail, then restored: a cancel while placing still said "Backed up the records database" (the only cancel check was before the phase text).
## A deliberate temporary check while the quit write was still held failed before cleanup.
## Returning after the placement error or stop leaves the backup job marked done.

import std/[options, os, sequtils, strutils, times]
import viewSEG/core/state {.all.}
import viewSEG/core/[agentlevel, jobs]
import viewSEG/core/records/travelnames
import utils/[faultyfs, fixtures, records, waiting]

var
  holdBackup, backupHeld: Gate

proc backupHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  ## Holds the backup at the snapshot phase, so the test can close the project first.
  discard id
  if phase != "Writing the snapshot" or back: return
  backupHeld.open()
  var n = 0
  while not holdBackup.isOpen and n < 120000:
    sleep 1
    inc n

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc showFile(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.anyIt(it.path == path) and st.panel(MainPanel).laidOut and
    st.decided(path) and not st.remembering(path).looking), "not shown: " & path

proc kill(st: var AppState; trace: int) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
    edited: @[st.sessions[0].base + trace], on: true)

proc openProject(st: var AppState; job: string) =
  st.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc newProject(st: var AppState; job, field: string) =
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc said(st: AppState; part: string; serial = 0): bool =
  for e in st.log.since(serial):
    if part in e.text: return true

proc saidText(st: AppState; serial = 0): string =
  for e in st.log.since(serial):
    result.add e.text & "\n"

proc backup(st: var AppState) =
  st.apply Command(kind: ckBackupDatabase)

proc placing(st: AppState): bool =
  ## The backup job is in the place step, past the phase text.
  for info in st.jobs.active:
    if info.spec.title == "Backup the records database" and
        info.progress.phase == "Placing the copy":
      return true

proc backupJob(st: AppState): JobId =
  ## The running backup, or none.
  result = NoJob
  for info in st.jobs.active:
    if info.spec.title == "Backup the records database": return info.id

proc recordsTemp(dir: string): string =
  ## A temporary copy of the records database left in `dir`, or "".
  for kind, path in walkDir(dir):
    let name = path.extractFilename
    if kind == pcFile and name.startsWith("records.vsdb.") and name.endsWith(".tmp"):
      return path

proc clearTemps(dir: string) =
  ## Removes those temporaries with the real file system: a failed place cannot,
  ## while every write there fails.
  let left = recordsTemp(dir)
  if left.len > 0: removeFile(left)

proc backedUp(st: var AppState; serial: int): bool =
  st.settle(st.said("Backed up the records database", serial) and not st.backupRunning)

const Traces = 200

proc main*() =
  doAssert NeedOf[ckBackupDatabase] == nKeep
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let a = field / "line7.sgy"
    copyFile(fx.manyTracesSegy(Traces, 40), a)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let copy = job / FolderCopyName

    block killThenBackup:
      var st = start(config)
      st.newProject(job, field)
      st.showFile(a)
      st.kill 5
      discard st.drainInbox()
      let serial = st.log.nextSerial
      st.backup()
      doAssert st.backedUp(serial), st.saidText(serial)
      doAssert st.jobs.list.filterIt(it.spec.title == "Backup the records database")[^1].state ==
        jsDone
      doAssert 5 in editsIn(copy, a).lists[teKilled], dumpOf(copy)
      doAssert fileExists(copy)
      st.shutdown()

    block replacement:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      doAssert st.editsOf(0).has(teKilled, 5), "the first kill is not in the project"
      st.kill 9
      discard st.drainInbox()
      let serial = st.log.nextSerial
      st.backup()
      doAssert st.backedUp(serial), st.saidText(serial)
      let killed = editsIn(copy, a).lists[teKilled]
      doAssert 5 in killed and 9 in killed, $killed
      doAssert readFile(copy) != readFile(st.recordsFile), "the copy is the working file's bytes"
      st.shutdown()

    install()
    block unwritableFolder:
      var st = start(config)
      st.openProject(job)
      let before = readFile(copy)
      fault(job, fkFail, {foWrite})
      try:
        let serial = st.log.nextSerial
        st.backup()
        doAssert st.settle(st.said("The records database was not copied: cannot place", serial) and
          not st.backupRunning), st.saidText(serial)
        let ended = st.jobs.list.filterIt(it.spec.title == "Backup the records database")[^1]
        doAssert ended.state == jsFailed and "cannot place" in ended.error,
          "Backup ended " & $ended.state & " with error '" & ended.error & "'"
        doAssert st.saidText(serial).count(ended.error) == 1, st.saidText(serial)
        doAssert not st.notices.anyIt(ended.error in it.text), "Notice repeated the backup error"
        doAssert not st.said("Backed up", serial), st.saidText(serial)
        doAssert readFile(copy) == before, "the copy was replaced"
      finally:
        releaseAll()
        clearTemps(job)
      st.shutdown()

    block cancelWhilePlacing:
      var st = start(config)
      st.openProject(job)
      let before = readFile(copy)
      let serial = st.log.nextSerial
      clearTemps(job)
      fault(job, fkHang, {foWrite})
      try:
        st.backup()
        doAssert waitUntil(placing(st) and hung() > 0), "the place did not hang: " &
          st.saidText(serial)
        let id = backupJob(st)
        doAssert id != NoJob, "the backup is not listed"
        st.apply Command(kind: ckCancelJob, job: id)
        releaseAll()
        doAssert st.settle(st.said("The backup was stopped", serial) and not st.backupRunning),
          st.saidText(serial)
        let stopped = st.jobs.info(id).get.state
        doAssert stopped == jsCancelled, "stopped backup ended " & $stopped
        doAssert not st.said("Backed up", serial), st.saidText(serial)
        doAssert readFile(copy) == before, "the copy was replaced"
        doAssert recordsTemp(job).len == 0, "a temporary stayed: " & recordsTemp(job)
      finally:
        releaseAll()
      st.shutdown()

    block quitWhilePlacing:
      var st = start(config)
      st.openProject(job)
      let before = readFile(copy)
      let serial = st.log.nextSerial
      clearTemps(job)
      fault(job, fkHang, {foWrite})
      var released = false
      proc letGo() =
        if not released:
          released = true
          releaseAll()
      var down = false
      try:
        st.backup()
        doAssert waitUntil(placing(st) and hung() > 0), "the place did not hang"
        discard st.shutdown(wait = initDuration(milliseconds = 80), tick = letGo)
        down = true
        letGo()
        doAssert st.settle(st.said("The backup was stopped", serial)), st.saidText(serial)
        doAssert readFile(copy) == before, "quit replaced the copy"
        doAssert recordsTemp(job).len == 0, "a temporary stayed: " & recordsTemp(job)
        discard st.drainInbox()
      finally:
        letGo()
        if not down: st.shutdown()

    block ignored:
      var none = start(config)
      none.backup()
      doAssert none.said("no project is open"), none.saidText()
      none.shutdown()

    block leftovers:
      var st = start(config)
      st.openProject(job)
      let pid = getCurrentProcessId()
      let tmp = job / ("records.vsdb." & $pid & ".tmp")
      let notes = job / "notes.txt"
      let local = st.recordsFile.parentDir
      let outgoing = local / ("outgoing-" & $pid & "-7.vsdb")
      writeFile(tmp, "temp")
      writeFile(notes, "keep")
      writeFile(outgoing, "out")
      let serial = st.log.nextSerial
      st.backup()
      doAssert st.backedUp(serial), st.saidText(serial)
      doAssert not fileExists(tmp), "the temporary stayed"
      doAssert not fileExists(outgoing), "the snapshot stayed"
      doAssert readFile(notes) == "keep"
      doAssert fileExists(copy)
      st.shutdown()

    block closedWhileWriting:
      let otherJob = fx.dir / "Other"
      holdBackup.close()
      backupHeld.close()
      setJobHook(backupHook)
      var st = start(config)
      try:
        st.newProject(fx.dir / "Closing", field)
        let first = st.project.dir
        st.backup()
        doAssert waitUntil(backupHeld.isOpen), "the backup did not reach the snapshot"
        let serial = st.log.nextSerial
        st.backup()
        doAssert st.said("a backup is already running", serial), st.saidText(serial)
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject), "the project did not close"
        st.newProject(otherJob, field)
        holdBackup.open()
        doAssert st.settle(st.said("The project closed meanwhile", serial) and
          not st.backupRunning), st.saidText(serial)
        doAssert not fileExists(first / FolderCopyName), "the closed project got a copy"
        doAssert not fileExists(otherJob / FolderCopyName), "the next project got the copy"
      finally:
        setJobHook(nil)
        holdBackup.open()
      st.shutdown()

  echo "tdbbackup: done"

when isMainModule:
  main()
