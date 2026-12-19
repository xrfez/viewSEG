## Project > Database > Import replaces the open writable project's local records
## database with the folder's `records.vsdb`, after a confirmation. Nothing is imported
## on open. The project folder is not written.
##
## Seen to fail first: a close answered before the connection was gone (the place then
## saw the file still open); a version poke with `fmReadWrite` (it truncates the copy,
## so a newer copy was refused as damaged); a cancel check that compared raw bytes of
## an open database, or looked for a kill the earlier import had already replaced.
## Keeping the old join after importing a backup made before the survey left
## receiver X at 500100 instead of the file's 0.
## Without the `memoryExpect` guard, a list from before the import was applied.
## Without the `truncateWal` check, an ordinary close truncated the wal. Without
## `dropClose`, the timed-out close finished and the store was opened again.
## With the held close finished right after `rqClose`, the withdrawal queued behind it
## found no database and the import opened the store again (`closeGivesUp`).
## With `importReopenOnClose` left set after a given-up close whose withdrawal had
## already put the store back, a second Import's own close reopened the old file
## while that import was replacing it (`givenUpThenImport`).
## With the confirmation naming only edits, kills and marks, the check of what it
## names failed, in the window's question and in the one an agent's import parks.
## With "the preplots" left out of ImportReplaces, namesReplaced failed the same
## way: "the preplots is not named".
## Without the survey-work refusal first in Import, an Import while the survey's fill
## waited on the store was not refused with "Survey work is running" (surveyWorkRefuses).
## Without forgetting the survey count on a swap, the survey noted for the replaced
## database was still noted after the import ("the replaced database's survey is still noted").
## With a running Import not counted by `surveyRefusal` (only `surveyBusy`), the survey
## import started during the Import was taken ("the window's survey import was not
## refused"); with the drop's check given only `surveyBusy`, the file dropped during the
## Import was loaded once it ended ("the opened or dropped survey file was not refused"),
## and so was a survey file opened during it with its admission given only `surveyBusy`;
## with the named files' listing given only `surveyBusy`, a survey file named to Files
## during the Import was loaded ("the survey file named during the import was not
## refused") (surveyWorkWaitsForImport).
## Without the closed store reopening the import (`reopenIfImportClosed` not called when the
## store says closed), "the late close did not reopen the store": the close, held behind the
## second chunk of a bulk write, ends after it and its withdrawal both timed out
## (lateCloseReopens).
## With the reopen flag cleared when an import starts, a given-up close that ended while a
## second Import ran left the store closed in the open project, and that Import said "The
## project closed meanwhile." (lateCloseUnderImport, "during"); without the reopen at that
## Import's end, the same; with the flag cleared by an Import that ended without closing,
## the late close after it was not reopened ("refused"). Without the `importHold` check in
## `reopenIfImportClosed`, the second Import's own close reopened the old file under it
## (givenUpThenImport).
## Cancelling a queued import in `whileTheOtherRuns` left the import running in state:
## with the background lane held, the worker never posted "The import was stopped".

## Returning after a copy error or stop leaves the import job marked done.
import parseSEG
import std/[assertions, atomics, importutils, json, locks, options, os, sequtils, strutils, times]
import viewSEG/core/state {.all.}
import viewSEG/core/[agentask, agentlevel, inbox, jobs]
import viewSEG/core/records/[schema, storeprotocol, surveypoints, travelnames]
import viewSEG/core/store/db
from viewSEG/core/projectjobs import ClosedMeanwhile, EarlierCloseEnded, importCloseAskMs
from viewSEG/core/app/surveycount import writtenGeometry
from viewSEG/core/diskio import statCopies
from viewSEG/core/flows/base import diskIo
from viewSEG/core/records/storethread import ask, isNone, jobAskMs, pauseGate, pauseHits,
  pauseRelease, send, walTruncates
from viewSEG/core/records/storethread {.all.} import Queued, StoreLink, StoreObj
import viewSEG/remote/tools
import utils/[faultyfs, fixtures, records, waiting]

var
  holdImport, importHeld, holdClose: Gate

proc holdCloseHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  discard id
  if phase != "Replacing the local database" or back: return
  holdClose.open()
  var n = 0
  while pauseHits.load < 1 and n < 10000:
    sleep 1
    inc n

proc importHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  discard id
  if phase != "Checking the copy" or back: return
  importHeld.open()
  var n = 0
  while not holdImport.isOpen and n < 120000:
    sleep 1
    inc n

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc showFile(st: var AppState; path: string) =
  ## Shows `path` and waits for its match to the project's survey: an import is refused
  ## while survey work runs.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.anyIt(it.path == path) and st.panel(MainPanel).laidOut and
    st.decided(path) and not st.remembering(path).looking and not st.surveyBusy),
    "not shown: " & path

proc kill(st: var AppState; trace: int) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
    edited: @[st.sessions[0].base + trace], on: true)

proc openProject(st: var AppState; job: string) =
  ## Opens `job` and waits for its held survey to be restored: an import is refused while
  ## survey work runs.
  st.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady and
    not st.surveyBusy), "the project did not open"

proc newProject(st: var AppState; job, field: string) =
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc queued(link: StoreLink; kind: RequestKind): bool =
  ## Whether a request of `kind` waits in the store thread's interactive queue, not taken yet.
  privateAccess(StoreLink)
  privateAccess(StoreObj)
  privateAccess(Queued)
  withLock link.p.lock:
    result = link.p.inter.anyIt(it.req.kind == kind)

proc said(st: AppState; part: string; serial = 0): bool =
  for e in st.log.since(serial):
    if part in e.text: return true

proc saidText(st: AppState; serial = 0): string =
  for e in st.log.since(serial):
    result.add e.text & "\n"

proc backup(st: var AppState) =
  let serial = st.log.nextSerial
  st.apply Command(kind: ckBackupDatabase)
  doAssert st.settle(st.said("Backed up the records database", serial) and not st.backupRunning),
    st.saidText(serial)

proc doImport(st: var AppState; confirmed = true) =
  st.apply Command(kind: ckImportDatabase, confirmed: confirmed)

proc imported(st: var AppState; path: string; serial: int): bool =
  st.settle(st.said("Imported the records database", serial) and not st.importRunning and
    st.recordsReady and st.decided(path) and not st.remembering(path).looking)

proc importJob(st: AppState): JobId =
  result = NoJob
  for info in st.jobs.active:
    if info.spec.title == "Import the records database": return info.id

proc replacing(st: AppState): bool =
  for info in st.jobs.active:
    if info.spec.title == "Import the records database" and
        info.progress.phase == "Replacing the local database":
      return true

proc placingBackup(st: AppState): bool =
  for info in st.jobs.active:
    if info.spec.title == "Backup the records database" and
        info.progress.phase == "Placing the copy":
      return true

proc pokeVersion(path: string; version: int32) =
  ## `fmReadWrite` truncates. The header's user-version is the four bytes at 60.
  var f: File
  doAssert system.open(f, path, fmReadWriteExisting), "cannot open " & path
  defer: close(f)
  f.setFilePos(60)
  var b: array[4, byte]
  let u = uint32(version)
  b[0] = byte((u shr 24) and 0xff)
  b[1] = byte((u shr 16) and 0xff)
  b[2] = byte((u shr 8) and 0xff)
  b[3] = byte(u and 0xff)
  doAssert f.writeBuffer(addr b[0], 4) == 4

proc textOf(raw: string): string =
  parseJson(raw)["content"][0]["text"].getStr

const
  Traces = 200
  Land = "samples/land/land"
  SurveyBusy = "Survey work is running: try again when it ends"

proc importRunsHeld(st: AppState): bool =
  ## A survey import runs: its write of the records database waits on the store.
  privateAccess(AppState)
  st.importing and st.jobs.active.len > 0

proc heldLayers(st: AppState): int =
  ## The survey layers on the map.
  privateAccess(AppState)
  st.survey.layers.layers.len

proc refusedDuring(st: AppState; serial: int; what: string) =
  ## `what`, asked while the Import runs, is refused with D410's words and starts nothing.
  doAssert st.said(SurveyBusy, serial), what & " was not refused: " & st.saidText(serial)
  doAssert not st.surveyBusy, what & " started during the import"

proc refusals(st: AppState; serial: int): int =
  for e in st.log.since(serial):
    if e.text == SurveyBusy: inc result

proc sps(paths: varargs[string]): seq[JoinFile] =
  for p in paths: result.add JoinFile(path: p, kind: jkSps)

proc namesReplaced(question: string) =
  for held in ["edits, kills and marks", "Treat as choices", "shot table", "job counts",
      "survey stations", "the preplots", "station moves", "trace rules"]:
    doAssert held in question, held & " is not named: " & question

proc main*() =
  doAssert NeedOf[ckImportDatabase] == nKeep
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let a = field / "line7.sgy"
    copyFile(fx.manyTracesSegy(Traces, 40), a)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let copy = job / FolderCopyName

    block replacesAndShows:
      var st = start(config)
      st.newProject(job, field)
      st.showFile(a)
      st.kill 5
      discard st.drainInbox()
      block:
        let db = open(st.recordsFile, RecordsAppId, Migrations)
        db.transaction:
          db.exec "INSERT INTO survey_file(state,kind,contents,name,path,imported_at,choices) " &
            "VALUES(1,'sps','R','a.r','a.r',0,'')"
          let file = db.lastInsertRowId
          discard db.mergeSurveyPoints(spReceiver, file,
            [SurveyPoint(line: some(1001.0), point: some(2001.0), easting: some(500.0))])
      st.backup()
      namesReplaced(st.importQuestion())
      doAssert 5 in editsIn(copy, a).lists[teKilled], dumpOf(copy)
      st.kill 9
      discard st.drainInbox()
      doAssert st.settle(st.editsOf(0).has(teKilled, 9)), "kill B is not shown"
      block:
        let db = open(st.recordsFile, RecordsAppId, Migrations)
        db.transaction:
          db.clearSurveyPoints()
          db.exec "DELETE FROM survey_file"
      let sid = st.sessions[0].id
      let serial = st.log.nextSerial
      st.doImport()
      doAssert st.imported(a, serial), st.saidText(serial)
      doAssert st.jobs.list.filterIt(it.spec.title == "Import the records database")[^1].state ==
        jsDone
      doAssert st.sessions[0].id == sid, "the open file was reopened"
      doAssert st.editsOf(0).has(teKilled, 5), "kill A is not shown"
      doAssert not st.editsOf(0).has(teKilled, 9), "kill B is still shown"
      doAssert 5 in editsIn(st.recordsFile, a).lists[teKilled], dumpOf(st.recordsFile)
      doAssert 9 notin editsIn(st.recordsFile, a).lists[teKilled], dumpOf(st.recordsFile)
      readDb(st.recordsFile, proc (db: Database) =
        let points = db.surveyPointPage(spReceiver, 10)
        doAssert points.len == 1 and points[0].point.easting == some(500.0),
          "Database Import did not restore the held point"
        let file = db.prepare("SELECT name FROM survey_file WHERE id=?")
        file.bindInt(1, points[0].file)
        doAssert file.step() and file.columnText(0) == "a.r",
          "Database Import did not restore the point's file")
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert not st.editsOf(0).has(teKilled, 9), "undo restored kill B"
      st.shutdown()

    block notConfirmed:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      let before = readFile(st.recordsFile)
      let serial = st.log.nextSerial
      st.doImport(confirmed = false)
      discard st.drainInbox()
      doAssert not st.said("Imported", serial), st.saidText(serial)
      doAssert not st.importRunning
      doAssert readFile(st.recordsFile) == before
      st.shutdown()

    block refusedCopies:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)

      block otherProject:
        let other = fx.dir / "Other"
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        st.newProject(other, field)
        st.showFile(a)
        st.kill 3
        discard st.drainInbox()
        st.backup()
        let foreign = readFile(other / FolderCopyName)
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        st.openProject(job)
        st.showFile(a)
        writeFile(copy, foreign)
        let kept = editsIn(st.recordsFile, a)
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(st.said("another project", serial) and not st.importRunning and
          st.recordsReady), st.saidText(serial)
        doAssert not st.said("Imported the records database", serial)
        doAssert editsIn(st.recordsFile, a) == kept, "another project's copy was imported"

      block truncated:
        let kept = editsIn(st.recordsFile, a)
        writeFile(copy, readFile(copy)[0 ..< 40])
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(st.said("not a records database", serial) and not st.importRunning),
          st.saidText(serial)
        doAssert editsIn(st.recordsFile, a) == kept

      block newer:
        st.backup()
        pokeVersion(copy, int32(Migrations.len + 1))
        let kept = editsIn(st.recordsFile, a)
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(st.said("newer version", serial) and not st.importRunning),
          st.saidText(serial)
        doAssert editsIn(st.recordsFile, a) == kept

      block older:
        st.backup()
        pokeVersion(copy, int32(Migrations.len - 1))
        let kept = editsIn(st.recordsFile, a)
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(st.said("older version", serial) and not st.importRunning),
          st.saidText(serial)
        doAssert editsIn(st.recordsFile, a) == kept

      block unstamped:
        copyFile(st.recordsFile, copy)
        let kept = editsIn(st.recordsFile, a)
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(st.said("not this program's", serial) and not st.importRunning),
          st.saidText(serial)
        doAssert editsIn(st.recordsFile, a) == kept
      st.shutdown()

    install()
    block faultCopy:
      var st = start(config)
      st.openProject(job)
      st.backup()
      let before = readFile(st.recordsFile)
      let outgoing = st.recordsFile.parentDir / "outgoing-"
      fault(outgoing, fkFail, {foWrite})
      try:
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(not st.importRunning and st.recordsReady), st.saidText(serial)
        let ended = st.jobs.list.filterIt(it.spec.title == "Import the records database")[^1]
        doAssert ended.state == jsFailed and "could not be read" in ended.error,
          "Database Import ended " & $ended.state & " with error '" & ended.error & "'"
        var reports = 0
        for e in st.log.since(serial):
          if e.source == "project" and "could not be read" in e.text: inc reports
        doAssert reports == 1, "the import posted " & $reports & " copy errors"
        doAssert st.saidText(serial).count(ended.error) == 1, st.saidText(serial)
        doAssert not st.notices.anyIt(ended.error in it.text), "Notice repeated the import error"
        doAssert not st.said("Imported the records database", serial), st.saidText(serial)
        doAssert readFile(st.recordsFile) == before
      finally:
        releaseAll()
      st.shutdown()

    block faultPlace:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      st.kill 9
      discard st.drainInbox()
      doAssert st.settle(st.editsOf(0).has(teKilled, 9)), "the trace was not stored"
      fault(st.recordsFile.parentDir / "records.vsdb.", fkFail, {foWrite})
      try:
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.settle(not st.importRunning and st.recordsReady and st.decided(a)),
          st.saidText(serial)
        let ended = st.jobs.list.filterIt(it.spec.title == "Import the records database")[^1]
        doAssert ended.state == jsFailed and "was not replaced" in ended.error,
          "Database Import placement ended " & $ended.state & " with error '" & ended.error & "'"
        doAssert not st.said("Imported the records database", serial), st.saidText(serial)
        doAssert 9 in editsIn(st.recordsFile, a).lists[teKilled]
        doAssert fileExists(st.recordsFile)
        doAssert st.editsOf(0).has(teKilled, 9)
      finally:
        releaseAll()
      st.shutdown()

    block cancelBeforeSwap:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      st.kill 9
      discard st.drainInbox()
      doAssert st.settle(st.editsOf(0).has(teKilled, 9)), "the trace was not stored"
      fault(st.recordsFile.parentDir / "records.vsdb.", fkHang, {foWrite})
      try:
        let serial = st.log.nextSerial
        st.doImport()
        doAssert waitUntil(replacing(st) and hung() > 0), "the place did not hang: " &
          st.saidText(serial)
        let id = importJob(st)
        doAssert id != NoJob
        st.apply Command(kind: ckCancelJob, job: id)
        releaseAll()
        doAssert st.settle(st.said("The import was stopped", serial) and not st.importRunning and
          st.recordsReady), st.saidText(serial)
        let stopped = st.jobs.info(id).get.state
        doAssert stopped == jsCancelled, "stopped import ended " & $stopped
        doAssert not st.said("Imported the records database", serial), st.saidText(serial)
        doAssert 9 in editsIn(st.recordsFile, a).lists[teKilled]
      finally:
        releaseAll()
      st.shutdown()

    block closedDuring:
      holdImport.close()
      importHeld.close()
      setJobHook(importHook)
      var st = start(config)
      try:
        st.openProject(job)
        st.showFile(a)
        st.backup()
        st.kill 9
        discard st.drainInbox()
        doAssert st.settle(st.editsOf(0).has(teKilled, 9)), "the trace was not stored"
        let serial = st.log.nextSerial
        st.doImport()
        doAssert waitUntil(importHeld.isOpen), "the import did not reach the check"
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject), "the project did not close"
        holdImport.open()
        doAssert st.settle(st.said("The project closed meanwhile", serial) and
          not st.importRunning), st.saidText(serial)
        doAssert not st.said("Imported the records database", serial), st.saidText(serial)
        st.openProject(job)
        st.showFile(a)
        doAssert st.editsOf(0).has(teKilled, 9)
      finally:
        setJobHook(nil)
        holdImport.open()
      st.shutdown()

    block refusedUpFront:
      var none = start(config)
      none.doImport()
      doAssert none.said("no project is open"), none.saidText()
      none.shutdown()
      var bare = start(config)
      let empty = fx.dir / "Empty"
      bare.newProject(empty, field)
      bare.doImport()
      doAssert bare.settle(bare.said("no records copy") and not bare.importRunning),
        bare.saidText()
      bare.shutdown()

    block whileTheOtherRuns:
      var st = start(config)
      st.openProject(job)
      st.backup()
      fault(job, fkHang, {foWrite})
      try:
        st.apply Command(kind: ckBackupDatabase)
        doAssert waitUntil(placingBackup(st) and hung() > 0), "the backup did not hang"
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.said("a backup is already running", serial), st.saidText(serial)
      finally:
        releaseAll()
      doAssert st.settle(not st.backupRunning)
      holdImport.close()
      importHeld.close()
      setJobHook(importHook)
      let serial = st.log.nextSerial
      try:
        st.doImport()
        doAssert waitUntil(importHeld.isOpen), "the import did not reach the check"
        st.apply Command(kind: ckBackupDatabase)
        doAssert st.said("an import is already running", serial), st.saidText(serial)
        let id = importJob(st)
        doAssert id != NoJob
        st.apply Command(kind: ckCancelJob, job: id)
      finally:
        setJobHook(nil)
        holdImport.open()
      doAssert st.settle(st.said("The import was stopped", serial) and not st.importRunning),
        "the import did not finish after cancellation: " & st.saidText(serial)
      st.shutdown()

    block agentAsk:
      let fe = Frontend()
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      let before = readFile(st.recordsFile)
      st.agentLevel = alChange
      var applied = false
      let low = textOf(st.runCommand(fe, $(%*{"kind": "import database"}), applied))
      doAssert not applied, low
      doAssert "needs keep" in low, low
      doAssert readFile(st.recordsFile) == before
      st.agentLevel = alKeep
      applied = false
      let asked = textOf(st.runCommand(fe, $(%*{"kind": "import database", "confirmed": true}),
        applied))
      doAssert not applied, asked
      let n = parseJson(asked)
      doAssert n["status"].getStr == "asked", asked
      doAssert "ten minutes" in n["words"].getStr, asked
      namesReplaced(st.openAsks()[0].words)
      doAssert readFile(st.recordsFile) == before
      doAssert st.answer(n["ask"].getStr, aaOnce) == ""
      st.takeAsks()
      let serial = st.log.nextSerial - 1
      doAssert st.imported(a, serial), st.saidText(serial)
      doAssert not st.editsOf(0).has(teKilled, 9) or st.editsOf(0).has(teKilled, 5)
      st.shutdown()

    block oldListDropped:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.kill 5
      discard st.drainInbox()
      st.apply Command(kind: ckFileMemory)
      doAssert st.settle(st.memoryList.listed and st.memoryList.records.len > 0),
        "the list did not come: " & st.saidText()
      let oldKey = st.memoryList.records[0].doc
      let oldRec = st.memoryList.records[0]
      st.backup()
      st.kill 9
      discard st.drainInbox()
      doAssert st.settle(st.editsOf(0).has(teKilled, 9))
      let serial = st.log.nextSerial
      st.doImport()
      doAssert st.imported(a, serial), st.saidText(serial)
      doAssert st.memoryList.records.len == 0, "the old list is still shown"
      st.apply Command(kind: ckForgetFiles, forget: @[oldKey])
      discard st.drainInbox()
      doAssert st.settle(5 in editsIn(st.recordsFile, a).lists[teKilled]),
        "forgetting the old key removed the new row"
      var stale = Msg(job: JobId(1), kind: mkMemoryList)
      stale.records = @[oldRec]
      st.takeMemoryList(move stale)
      doAssert st.memoryList.records.len == 0, "a list from before the import was applied"
      st.shutdown()

    block ordinaryCloseLeavesWal:
      var st = start(config)
      st.openProject(job)
      let before = walTruncates
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.recordsReady), "the project did not close"
      doAssert walTruncates == before, "an ordinary close truncated the wal"
      st.shutdown()

    block importTruncatesWal:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      let before = walTruncates
      let serial = st.log.nextSerial
      st.doImport()
      doAssert st.imported(a, serial), st.saidText(serial)
      doAssert walTruncates == before + 1, "the import close did not truncate the wal"
      st.shutdown()

    block closeGivesUp:
      holdClose.close()
      pauseHits.store(0)
      pauseRelease.store(0)
      pauseGate = true
      setJobHook(holdCloseHook)
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      st.kill 9
      discard st.drainInbox()
      doAssert st.settle(st.editsOf(0).has(teKilled, 9)), "the trace was not stored"
      let saved = importCloseAskMs
      importCloseAskMs = 400
      try:
        let serial = st.log.nextSerial
        let kept = st.recordsAccess.store
        st.doImport()
        doAssert waitUntil(holdClose.isOpen), "the import did not reach the close"
        let access = st.recordsAccess
        doAssert access.link.send(bulkWriteRequest(access.store, @[@[pauseOp(1)]])) !=
          NoRequest, "the pause was not queued"
        doAssert waitUntil(pauseHits.load >= 1), "the store thread did not take the pause"
        sleep 600
        pauseRelease.store(1)
        doAssert st.settle(st.said("given up", serial) and not st.importRunning),
          st.saidText(serial)
        let after = st.recordsAccess
        if not after.isNone:
          discard after.link.ask(fenceRequest(after.store), 10_000)
          discard after.link.ask(fenceRequest(after.store), 10_000)
        discard st.drainInbox()
        doAssert st.settle(st.recordsReady), "the store was left closed: " & st.saidText(serial)
        doAssert st.recordsAccess.store == kept, "the close finished and the store was opened again"
        doAssert not st.said("Imported the records database", serial), st.saidText(serial)
        doAssert st.editsOf(0).has(teKilled, 9)
        doAssert 9 in editsIn(st.recordsFile, a).lists[teKilled]
      finally:
        pauseRelease.store(1_000_000)
        pauseGate = false
        importCloseAskMs = saved
        setJobHook(nil)
      st.shutdown()

    block lateCloseReopens:
      # The store thread takes the close between the two chunks of a bulk write and holds
      # it behind the second. The close and its withdrawal both time out while that chunk
      # runs. When it ends, the thread finishes the close before it reads the withdrawal:
      # the close ends late, and the store is opened again.
      holdClose.close()
      pauseHits.store(0)
      pauseRelease.store(0)
      pauseGate = true
      setJobHook(holdCloseHook)
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      let savedAsk = importCloseAskMs
      let savedJob = jobAskMs
      importCloseAskMs = 3000
      try:
        let serial = st.log.nextSerial
        let kept = st.recordsAccess.store
        let firstJob = st.jobs.list.len
        st.doImport()
        doAssert waitUntil(holdClose.isOpen), "the import did not reach the close"
        jobAskMs = 50
        let access = st.recordsAccess
        doAssert access.link.send(bulkWriteRequest(access.store,
          @[@[pauseOp(1)], @[pauseOp(1)]])) != NoRequest, "the bulk write was not queued"
        doAssert waitUntil(pauseHits.load >= 1), "the store thread did not take the first chunk"
        doAssert waitUntil(access.link.queued(rqClose)), "the import did not ask the close"
        pauseRelease.store(1)
        doAssert waitUntil(pauseHits.load >= 2), "the store thread did not take the second chunk"
        doAssert not access.link.queued(rqClose), "the close was not taken between the chunks"
        doAssert st.settle(st.said("given up", serial) and not st.importRunning),
          st.saidText(serial)
        proc armed(st: AppState; store: StoreId): bool =
          privateAccess(AppState)
          st.importReopenOnClose and st.importReopenStore == store
        doAssert st.armed(kept), "the late close was not armed"
        var text = "given up\n  store " & (if st.recordsAccess.store == kept: "kept" else:
          "replaced") & "\n"
        pauseRelease.store(2)
        doAssert st.settle(st.recordsReady and st.recordsAccess.store != kept),
          "the late close did not reopen the store: " & st.saidText(serial)
        doAssert st.settle(st.jobs.active.len == 0), "a job was left running"
        text.add "closed late\n  store opened again\njobs\n"
        let jobs = st.jobs.list
        for j in firstJob ..< jobs.len:
          text.add "  " & jobs[j].spec.title & ": " & $jobs[j].state & "\n"
        text.add "notices\n"
        for n in st.notices: text.add "  " & n.text & "\n"
        text.add "log\n"
        for e in st.log.since(serial):
          let at = e.text.find(" (")
          text.add "  " & (if at < 0: e.text else: e.text[0 ..< at] & " (...)" &
            e.text[e.text.find(')', at) + 1 .. ^1]) & "\n"
        doAssert text == "given up\n" &
          "  store kept\n" &
          "closed late\n" &
          "  store opened again\n" &
          "jobs\n" &
          "  Import the records database: failed\n" &
          "  Look up what is remembered about line7.sgy: done\n" &
          "  Read the shot table: done\n" &
          "  Count what the records database holds: done\n" &
          "notices\n" &
          "  Load the project's survey is done.\n" &
          "  Backup the records database is done.\n" &
          "log\n" &
          "  The records database was not replaced: the close did not answer in time, so it " &
          "was given up.\n" &
          "  line7.sgy: 2 killed, as you left it (...). The file itself holds none of it.\n",
          text
      finally:
        pauseRelease.store(1_000_000)
        pauseGate = false
        importCloseAskMs = savedAsk
        jobAskMs = savedJob
        setJobHook(nil)
      st.shutdown()

    block givenUpThenImport:
      # Import 1: the store is held in a pause, so the close and its withdrawal both
      # time out ("given up") and the reopen flag stays set. The pause is then
      # released: the queued close and withdrawal run together, the store stays
      # open, and the flag is still set. Import 2's place waits behind a hung disk
      # task, so a frame can take the close's ssClosed before the file is replaced.
      holdClose.close()
      pauseHits.store(0)
      pauseRelease.store(0)
      pauseGate = true
      setJobHook(holdCloseHook)
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.backup()
      st.kill 11
      discard st.drainInbox()
      doAssert st.settle(st.editsOf(0).has(teKilled, 11)), "the trace was not stored"
      let savedClose = importCloseAskMs
      let savedAsk = jobAskMs
      importCloseAskMs = 200
      jobAskMs = 200
      try:
        let serial = st.log.nextSerial
        st.doImport()
        doAssert waitUntil(holdClose.isOpen), "the import did not reach the close"
        let access = st.recordsAccess
        let kept = access.store
        doAssert access.link.send(bulkWriteRequest(access.store, @[@[pauseOp(1)]])) !=
          NoRequest, "the pause was not queued"
        doAssert waitUntil(pauseHits.load >= 1), "the store thread did not take the pause"
        doAssert st.settle(st.said("given up", serial) and not st.importRunning),
          st.saidText(serial)
        privateAccess(AppState)
        doAssert st.importReopenOnClose and st.importReopenStore == kept,
          "the flag was not left set: " & st.saidText(serial)
        pauseRelease.store(1)
        pauseGate = false
        setJobHook(nil)
        let after = st.recordsAccess
        if not after.isNone:
          discard after.link.ask(fenceRequest(after.store), 10_000)
        discard st.drainInbox()
        doAssert st.recordsReady and st.recordsStore == kept and st.importReopenOnClose,
          "the withdrawal did not leave the same store open with the flag set: " &
          st.saidText(serial)
        let hang = fx.dir / "hangstat"
        writeFile(hang, "x")
        fault(hang, fkHang, {foStat})
        st.diskIo.statCopies(hang, hang & "-absent", 1)
        doAssert waitUntil(hung() > 0), "the disk thread did not hang"
        let serial2 = st.log.nextSerial
        let before = readFile(st.recordsFile)
        st.doImport()
        var reopened = false
        template closeTaken(): bool =
          discard st.drainInbox()
          if st.recordsStore != kept: reopened = true
          reopened or not st.importRunning or st.recordsState == ssClosed
        doAssert waitUntil(closeTaken()),
          "the second import's close was not taken: " & st.saidText(serial2)
        doAssert not reopened and st.importRunning and st.recordsState == ssClosed,
          "the second import reopened the old file while replacing it: reopened=" &
          $reopened & " running=" & $st.importRunning & " store=" & $st.recordsStore &
          " kept=" & $kept & " state=" & $st.recordsState & " log=" & st.saidText(serial2)
        release(hang)
        doAssert st.settle(not st.importRunning and st.recordsReady), st.saidText(serial2)
        var diskNote = ""
        try:
          let killed = editsIn(st.recordsFile, a).lists[teKilled]
          diskNote = "disk11=" & $(11 in killed)
        except CatchableError as e:
          diskNote = "disk unreadable: " & e.msg
        let outcome = "reopenedWhileRunning=" & $reopened & " flag=" &
          $st.importReopenOnClose & " store=" & $st.recordsStore & " kept=" & $kept &
          " show11=" & $st.editsOf(0).has(teKilled, 11) & " " & diskNote &
          " bytesSame=" & $(readFile(st.recordsFile) == before) & " log=" &
          st.saidText(serial2)
        doAssert not reopened, "the second import reopened the old file while replacing it: " &
          outcome
        doAssert st.imported(a, serial2), outcome
        doAssert not st.editsOf(0).has(teKilled, 11), outcome
        doAssert 11 notin editsIn(st.recordsFile, a).lists[teKilled], outcome
      finally:
        pauseRelease.store(1_000_000)
        pauseGate = false
        importCloseAskMs = savedClose
        jobAskMs = savedAsk
        setJobHook(nil)
        release(fx.dir / "hangstat")
      st.shutdown()

    block lateCloseUnderImport:
      # Import 1's close is held behind the second chunk of a bulk write and given up, as in
      # lateCloseReopens. Before that chunk ends: "during" starts Import 2, which waits on
      # its check while the chunk runs, so the late close ends under it; "refused" starts an
      # Import 2 that ends at once (no folder copy); "left" closes the project.
      for path in ["during", "refused", "left"]:
        holdClose.close()
        pauseHits.store(0)
        pauseRelease.store(0)
        pauseGate = true
        setJobHook(holdCloseHook)
        var st = start(config)
        st.openProject(job)
        st.showFile(a)
        st.backup()
        let savedAsk = importCloseAskMs
        let savedJob = jobAskMs
        importCloseAskMs = 3000
        try:
          let serial = st.log.nextSerial
          let kept = st.recordsAccess.store
          let keptPath = st.recordsFile
          st.doImport()
          doAssert waitUntil(holdClose.isOpen), "the import did not reach the close"
          jobAskMs = 50
          let access = st.recordsAccess
          doAssert access.link.send(bulkWriteRequest(access.store,
            @[@[pauseOp(1)], @[pauseOp(1)]])) != NoRequest, "the bulk write was not queued"
          doAssert waitUntil(pauseHits.load >= 1), "the store thread did not take the first chunk"
          doAssert waitUntil(access.link.queued(rqClose)), "the import did not ask the close"
          pauseRelease.store(1)
          doAssert waitUntil(pauseHits.load >= 2), "the store thread did not take the second chunk"
          doAssert st.settle(st.said("given up", serial) and not st.importRunning),
            st.saidText(serial)
          let serial2 = st.log.nextSerial
          case path
          of "during":
            st.doImport()
            doAssert waitUntil(access.link.queued(rqInspect)),
              path & ": Import 2 did not ask its check"
          of "refused":
            moveFile(copy, copy & ".aside")
            st.doImport()
            doAssert st.settle(st.said("no records copy", serial2) and not st.importRunning),
              path & ": " & st.saidText(serial2)
            moveFile(copy & ".aside", copy)
          else:
            st.apply Command(kind: ckCloseProject)
            doAssert st.settle(not st.inProject), path & ": the project did not close"
          pauseRelease.store(2)
          doAssert st.settle(not st.importRunning and st.jobs.active.len == 0 and
            st.recordsReady and st.recordsAccess.store != kept),
            path & ": the store is not open again: ready=" & $st.recordsReady & " store=" &
            $st.recordsAccess.store & " kept=" & $kept & " " & st.saidText(serial2)
          if path == "left":
            doAssert not st.inProject and st.recordsFile != keptPath, path
          else:
            doAssert st.inProject and st.recordsFile == keptPath, path
          doAssert not st.said(ClosedMeanwhile, serial2), path & ": " & st.saidText(serial2)
          if path == "during":
            doAssert st.said(EarlierCloseEnded, serial2), st.saidText(serial2)
        finally:
          pauseRelease.store(1_000_000)
          pauseGate = false
          importCloseAskMs = savedAsk
          jobAskMs = savedJob
          setJobHook(nil)
          if fileExists(copy & ".aside"): moveFile(copy & ".aside", copy)
        st.shutdown()

    block folderCopyChecking:
      var st = start(config)
      fault(copy, fkDelay, {foStat}, delay = initDuration(seconds = 3))
      try:
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject), "the project did not open"
        doAssert st.folderCopyWhy == "checking", st.folderCopyWhy
      finally:
        releaseAll()
      st.shutdown()

    block joinedFile:
      var st = start(config)
      defer: st.shutdown()
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      st.newProject(fx.dir / "BeforeSurvey", field)
      st.backup()
      st.showFile(path)
      template receiverX: float64 = st.sessions[0].file.index.keys[5].rcvX
      doAssert receiverX == 0
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r, survey.x))
      doAssert st.settle(not st.surveyBusy and st.joins.len == 1 and receiverX == rcvX(5)),
        st.saidText()
      let serial = st.log.nextSerial
      st.doImport()
      doAssert st.imported(path, serial), st.saidText(serial)
      doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0 and
        st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert receiverX == 0, "backup left receiver X " & $receiverX
      doAssert st.joins.len == 0 and not st.project.surveyHeld

    block surveyWorkRefuses:
      # The survey import's write waits on a paused store: Import from the window and from
      # an agent is refused with D410's words and nothing is imported; once it ends, Import
      # runs, and the map shows the replaced database's survey: none.
      let surveyJob = fx.dir / "JobSurvey"
      var st = start(config)
      st.newProject(surveyJob, field)
      st.backup()
      pauseHits.store(0)
      pauseRelease.store(0)
      pauseGate = true
      try:
        let access = st.recordsAccess
        doAssert access.link.send(bulkWriteRequest(access.store, @[@[pauseOp(1)]])) !=
          NoRequest, "the pause was not queued"
        doAssert waitUntil(pauseHits.load >= 1), "the store thread did not take the pause"
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: sps(Land & ".r",
          Land & ".s", Land & ".x"))
        doAssert st.settle(st.importRunsHeld),
          "the survey import did not start: " & st.saidText()
        let serial = st.log.nextSerial
        st.doImport()
        doAssert st.said(SurveyBusy, serial), st.saidText(serial)
        doAssert not st.importRunning, "the import started while the survey import ran"
        st.agentLevel = alKeep
        var applied = false
        let asked = parseJson(textOf(st.runCommand(Frontend(),
          $(%*{"kind": "import database", "confirmed": true}), applied)))
        doAssert st.answer(asked["ask"].getStr, aaOnce) == "", $asked
        let agentSerial = st.log.nextSerial
        st.takeAsks()
        doAssert st.said(SurveyBusy, agentSerial), st.saidText(agentSerial)
        doAssert not st.importRunning, "the agent's import started while the survey import ran"
      finally:
        pauseRelease.store(1_000_000)
        pauseGate = false
      doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0), st.saidText()
      doAssert st.heldLayers > 0, "the survey import did not show its survey"
      let serial = st.log.nextSerial
      st.doImport()
      doAssert st.settle(st.said("Imported the records database", serial) and
        not st.importRunning and st.recordsReady), st.saidText(serial)
      # the copy was backed up before the survey: the map shows the database's survey, none
      doAssert st.settle(not st.surveyBusy and st.heldLayers == 0),
        "the replaced database's survey is still shown"
      st.shutdown()

    block surveyWorkWaitsForImport:
      # The Import is held at its check of the copy: a survey import from the window and
      # from an agent, Update, Clear survey and a dropped survey file are refused with D410's
      # words and nothing is written; once the Import ends, survey work runs again.
      privateAccess(AppState)
      let duringJob = fx.dir / "JobDuring"
      var st = start(config)
      st.newProject(duringJob, field)
      let all = sps(Land & ".r", Land & ".s", Land & ".x")
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: all)
      doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0), st.saidText()
      let layers = st.survey.layers.layers.len
      doAssert layers > 0, "the survey was not imported"
      st.backup()
      holdImport.close()
      importHeld.close()
      setJobHook(importHook)
      try:
        let begun = st.log.nextSerial
        st.doImport()
        doAssert waitUntil(importHeld.isOpen), "the import did not reach the check"
        var serial = st.log.nextSerial
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: all)
        st.refusedDuring(serial, "the window's survey import")
        serial = st.log.nextSerial
        st.agentLevel = alKeep
        var applied = false
        discard st.runCommand(Frontend(), $(%*{"kind": "load survey",
          "paths": [Land & ".r"]}), applied)
        st.refusedDuring(serial, "the agent's survey import")
        serial = st.log.nextSerial
        st.apply Command(kind: ckUpdateSurvey)
        st.refusedDuring(serial, "Update survey")
        serial = st.log.nextSerial
        st.apply Command(kind: ckClearSurvey)
        st.refusedDuring(serial, "Clear survey")
        doAssert st.survey.layers.layers.len == layers, "the survey changed during the import"
        serial = st.log.nextSerial
        st.doImport()
        doAssert st.said("an import is already running", serial), st.saidText(serial)
        # the open and the drop are taken in after the Import ended: refused all the same
        let late = st.log.nextSerial
        let opened = absolutePath(Land & ".s")
        fault(opened, fkHang, {foOpen, foRead})
        st.apply Command(kind: ckOpen, paths: @[opened])
        doAssert waitUntil(hung() > 0), "the open did not reach the file"
        st.apply Command(kind: ckBrowse, paths: @[Land & ".r"], projectDrop: true)
        doAssert st.importRunning, "the import ended before the checks"
        holdImport.open()
        doAssert st.settle(st.said("Imported the records database", begun) and
          not st.importRunning and st.recordsReady), st.saidText(begun)
        releaseAll()
        doAssert st.settle(st.opening.len == 0 and not st.fileList.scanning and
          st.refusals(late) >= 2), "the opened or dropped survey file was not refused: " &
          st.saidText(late)
        doAssert not st.surveyBusy, "an opened or dropped survey file was loaded"
        # a second Import: survey files named to Files while it runs are listed after it
        # ended (the listing waits behind it), and refused
        holdImport.close()
        importHeld.close()
        let again = st.log.nextSerial
        st.doImport()
        doAssert waitUntil(importHeld.isOpen), "the second import did not reach the check"
        let named = st.log.nextSerial
        let jobsBefore = st.jobs.list.len
        st.apply Command(kind: ckBrowse, paths: @[Land & ".x"])
        holdImport.open()
        doAssert st.settle(st.said("Imported the records database", again) and
          not st.importRunning and not st.fileList.scanning and st.said(SurveyBusy, named)),
          "the survey file named during the import was not refused: " & st.saidText(named)
        # the replaced database's survey is restored; the named file is not loaded
        doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0), st.saidText(named)
        doAssert st.jobs.list[jobsBefore .. ^1].allIt(it.spec.title != "Load land.x"),
          "the survey file named during the import was loaded"
      finally:
        setJobHook(nil)
        holdImport.open()
        releaseAll()
      let after = st.log.nextSerial
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: all)
      doAssert st.settle(not st.surveyBusy and st.jobs.active.len == 0), st.saidText(after)
      doAssert not st.said(SurveyBusy, after), st.saidText(after)
      doAssert st.heldLayers > 0, "no survey was imported after the import"
      st.shutdown()


  echo "tdbimport: done"

when isMainModule:
  main()
