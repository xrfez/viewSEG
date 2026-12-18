## A writable project's records database is its own, under the configuration folder
## (`<config>/records/projects/<id>-<folder hash>/records.vsdb`), created empty when it is
## not there. The working database lives outside the project folder.
##
## - records made in project A are not seen in project B or with no project, and are there
##   again when A is opened again;
## - a write queued before the switch lands in the database that was open;
## - a failed open switches nothing;
## - a quit during a switch loses nothing already handed to the old database;
## - a write queued before a renamed project's question (`core/app/dbfind`) lands in the
##   database that was open, and none is open while the question waits;
## - a project with no id (made by 0.5.1 and earlier) is given one at open, written to its
##   file, and with it its own database: a survey fill is queued there, a kill is kept, and a
##   reopen keeps the id and the database. A failed save of the id is said, opens nothing,
##   leaves the file as it was and lets the lock go. A held project and a folder that cannot
##   be written are refused as before and their file is not given an id.
## - a startup and an overlapping open keep the first saved id and use the same database.
## - an id field that cannot be read is left as it was.
## - an id that would make the document too large is refused, with the original file
##   intact and the lock released.
## - a kill made with no project is not copied into a new project: the plot shows none, the
##   project's database has no row, a reopen still has none, and closing the project shows
##   the kill again from the user's database. `bringMemory` brings nothing, true or false.
##
## Seen to fail: with `storeEdits` leaving the kill in memory, `becomeNew` called `makeContent`
## and the plot showed the kill ("the plot shows a kill made with no project").
## Seen to fail: with the id not given at open (`giveId` not called), "a project whose id was
## not saved was opened"; given before the lock's refusal, "a held project was given an id";
## before the folder's check, "a project in a folder that cannot be written was given an id";
## with the save's error not translated, "the failed save was not said"; with the lock kept
## after a failed open, "a failed save kept the lock".
## With the document from before the lock, "the delayed opener replaced the id".
## With an unreadable id treated as missing, "a malformed id was changed".
## With the checked save bypassed, "an oversized id save opened the project".
## With an id assigned at every open, "the id changed at a reopen".
## With Import database refusing with "the project has no id", "Import database did not refuse
## with the unreadable-id words"; with the notice not said (NoIdKept off), "a malformed id was not
## said at open".
## With the old id refusal, "Import again did not report that there was no missing survey".
## Seen to fail: with the switch forced off (`recordsWanted` always the user's), "db ==
## projectDb": the open database stayed `<config>/records/records.vsdb`.

import parseSEG
from viewSEG/core/flows/survey import submitSurveyFill, submitSurveyClear
from viewSEG/core/records/jobqueries import SurveyPreplot
import std/[assertions, options, os, sequtils, strutils, times]
import viewSEG/core/state {.all.}
from viewSEG/core/app/dbfind import asking
from viewSEG/core/app/listsync import NoIdKept
from viewSEG/core/nif import MaxNifBytes
import viewSEG/core/[project, projectnif]
import viewSEG/core/records/[storeprotocol, storethread, travelnames]
import viewSEG/core/filesystem
import utils/[faultyfs, fixtures, records, waiting]

import std/importutils
privateAccess(AppState)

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

proc written(st: var AppState): bool =
  st.settle(st.allWritten and st.jobs.active.len == 0)

proc openProject(st: var AppState; job: string) =
  st.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project did not open"

proc newProject(st: var AppState; job, field: string) =
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc projectDb(config, job: string): string =
  var problems: seq[string] = @[]
  let doc = readProject(readFile(documentOf(job)), ProjectFileName, problems)
  doAssert isProjectId(doc.id), $doc.id & " " & $problems
  localDir(config, projectKey(doc.id, canonicalFolder(job))) / WorkingName

proc noVsdb(dir: string): bool =
  ## No records file anywhere under `dir`.
  if not dirExists(dir): return true
  for kind, path in walkDir(dir):
    if kind == pcFile and path.endsWith(".vsdb"): return false
    if kind == pcDir and not noVsdb(path): return false
  true

proc holdStore(st: var AppState; ms: int) =
  ## The store thread busy for `ms`, so what is handed to it next waits (as `trecordsafety`).
  doAssert st.records.send(bulkWriteRequest(st.recordsStore, @[@[pauseOp(ms)]])) != NoRequest
  sleep 50

const Traces = 200

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let a = field / "line7.sgy"
    copyFile(fx.manyTracesSegy(Traces, 40), a)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let other = fx.dir / "Other"
    let t0 = initTime(getTime().toUnix - 3600, 0)
    setLastModificationTime(a, t0)

    block isolated:
      var st = start(config)
      st.newProject(job, field)
      let id = st.project.doc.id
      let db = st.recordsFile
      doAssert db == projectDb(config, job), db
      doAssert countsOf(db).contents == 0, "a new project's database was not empty"
      st.showFile(a)
      st.kill 5
      doAssert st.written
      st.shutdown()
      doAssert editsIn(db, a).lists[teKilled] == @[5], dumpOf(db)
      doAssert editsAt(config, a).isEmpty, "a project's edits are in the user's database"
      doAssert noVsdb(job), "the project folder holds a records file"
      var plain = start(config)
      plain.showFile(a)
      doAssert not plain.editsOf(0).has(teKilled, 5), "seen with no project"
      plain.shutdown()
      var st2 = start(config)
      st2.newProject(other, field)
      st2.showFile(a)
      doAssert not st2.editsOf(0).has(teKilled, 5), "seen in another project"
      doAssert countsOf(st2.recordsFile).contents == 0, dumpOf(st2.recordsFile)
      st2.shutdown()
      var back = start(config)
      back.openProject(job)
      doAssert back.project.doc.id == id, "the id changed at a reopen"
      back.showFile(a)
      doAssert back.editsOf(0).has(teKilled, 5), "not there when the project is opened again"
      doAssert back.recordsFile == db
      back.shutdown()

    block queuedBeforeSwitch:
      # a write handed to the store, then the project changes, before that write is answered
      var st = start(config)
      st.openProject(job)
      let db = st.recordsFile
      st.showFile(a)
      st.holdStore(3000)
      st.kill 7
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.recordsReady)
      doAssert st.recordsFile == recordsFileIn(config), st.recordsFile
      doAssert waitUntil(editsIn(db, a).lists[teKilled] == @[5, 7]), dumpOf(db)
      doAssert editsAt(config, a).isEmpty, "the queued write landed in the user's database"
      doAssert noVsdb(job)
      st.shutdown()

    block failedOpen:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      doAssert st.editsOf(0).has(teKilled, 5)
      let db = st.recordsFile
      let missing = fx.dir / "not-a-project"
      createDir(missing)
      st.apply Command(kind: ckOpenProject, projectPath: missing)
      doAssert st.settle(st.projectOpening.len == 0)
      doAssert st.inProject and st.project.dir == job, "a failed open changed the project"
      doAssert st.recordsFile == db, "a failed open switched the records database"
      doAssert editsIn(db, a).lists[teKilled] == @[5, 7], dumpOf(db)
      doAssert noVsdb(missing)
      doAssert noVsdb(job)
      st.shutdown()

    block quitDuringSwitch:
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.holdStore(2500)
      st.kill 9
      st.apply Command(kind: ckOpenProject, projectPath: other)
      doAssert st.settle(st.inProject and st.project.dir == other)
      # the close of the old database and the open of the new one may still be queued
      st.shutdown()
      let db = projectDb(config, job)
      doAssert editsIn(db, a).lists[teKilled] == @[5, 7, 9], dumpOf(db)
      doAssert 9 notin editsAt(config, a).lists[teKilled], dumpRows(config)
      doAssert noVsdb(job) and noVsdb(other)

    block queuedBeforeQuestion:
      # a project renamed on this computer is opened while a write waits: its question holds
      # its database back, and the write lands in the database that was open
      var made = start(config)
      made.newProject(fx.dir / "Renamed before", field)
      made.shutdown()
      moveDir(fx.dir / "Renamed before", fx.dir / "Renamed")
      var st = start(config)
      st.openProject(job)
      let db = st.recordsFile
      st.showFile(a)
      st.holdStore(3000)
      st.kill 11
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Renamed")
      doAssert st.settle(st.inProject and st.project.dir == fx.dir / "Renamed" and
        st.dbFind.asking), "the renamed project asked nothing"
      doAssert st.recordsFile == "", st.recordsFile
      doAssert waitUntil(editsIn(db, a).lists[teKilled] == @[5, 7, 9, 11]), dumpOf(db)
      st.answerDbFind(yes = false)
      doAssert st.settle(st.recordsReady)
      doAssert st.recordsFile == projectDb(config, fx.dir / "Renamed"), st.recordsFile
      st.shutdown()

    block noIdGiven:
      let bare = fx.dir / "Bare"
      var st = start(config)
      st.newProject(bare, field)
      st.shutdown()
      let doc = documentOf(bare)
      var text = readFile(doc)
      let at = text.find("(id ")
      doAssert at >= 0, text
      let close = text.find(')', at)
      doAssert close > at, text
      text.delete(at .. close)
      writeFile(doc, text)
      # a project another program holds, and a folder that cannot be written, are refused as
      # before, and their file is not given an id
      var held = fs.lockFile(bare / LockName, initDuration())
      doAssert held.locked, held.failure
      var refused = start(config)
      refused.apply Command(kind: ckOpenProject, projectPath: bare)
      doAssert refused.settle(refused.projectOpening.len == 0 and refused.jobs.active.len == 0)
      fs.unlock(held)
      doAssert refused.project.dir != bare, "a held project was opened"
      doAssert readFile(doc) == text, "a held project was given an id"
      install()
      fault(bare / ProjectLayoutName, fkFail)
      refused.apply Command(kind: ckOpenProject, projectPath: bare)
      doAssert refused.settle(refused.projectOpening.len == 0 and refused.jobs.active.len == 0)
      fault(bare / ProjectLayoutName, fkNone)
      doAssert refused.project.dir != bare, "a project in a folder that cannot be written opened"
      doAssert readFile(doc) == text, "a project in a folder that cannot be written was given an id"
      refused.shutdown()
      # a failed save of the id is said, opens nothing and lets the lock go
      fault(doc, fkFail, {foWrite})
      var failed = start(config)
      failed.apply Command(kind: ckOpenProject, projectPath: bare)
      doAssert failed.settle(failed.projectOpening.len == 0 and failed.jobs.active.len == 0)
      fault(doc, fkNone)
      setFsHook(nil)
      doAssert failed.project.dir != bare, "a project whose id was not saved was opened"
      doAssert failed.log.anyIt("could not be given an id" in it.text),
        "the failed save was not said"
      doAssert readFile(doc) == text, "a failed save changed the project's file"
      var lock = fs.lockFile(bare / LockName, initDuration())
      doAssert lock.locked, "a failed save kept the lock: " & lock.failure
      fs.unlock(lock)
      failed.shutdown()
      var again = start(config)
      again.openProject(bare)
      let id = again.project.doc.id
      doAssert isProjectId(id), id
      doAssert again.settle(again.recordsReady)
      doAssert again.recordsFile == projectDb(config, bare), again.recordsFile
      let before = again.jobs.list.len
      let geometry = new SurveyGeometry
      geometry[] = initSurveyGeometry()
      let preplot = new SurveyPreplot
      again.submitSurveyFill(geometry, "", preplot)
      doAssert again.jobs.list.len > before, "no survey write was queued"
      doAssert again.settle(again.jobs.active.len == 0)
      again.showFile(a)
      again.kill 4
      doAssert again.written
      let db = again.recordsFile
      doAssert editsIn(db, a).lists[teKilled] == @[4], dumpOf(db)
      again.shutdown()
      var third = start(config)
      third.openProject(bare)
      doAssert third.project.doc.id == id, "the id changed at a reopen: " & third.project.doc.id
      doAssert third.settle(third.recordsReady)
      doAssert third.recordsFile == db, third.recordsFile
      third.showFile(a)
      doAssert third.editsOf(0).has(teKilled, 4), "the kill was not kept at a reopen"
      third.shutdown()

    block overlappingOpens:
      let dir = fx.dir / "Overlapping"
      let doc = documentOf(dir)
      createDir(dir)
      writeFile(doc, projectDocument(ProjectDoc(name: "Overlapping")))
      var delayed = start(config)
      delayed.agentLevel = alKeep
      delayed.keepDefaultProjectIn(config)
      let lockPath = dir / LockName
      install()
      fault(lockPath, fkHang, {foOpen})
      defer:
        release(lockPath)
        setFsHook(nil)
        delayed.shutdown()
      delayed.openStartupProject(some(dir), coAgent, @[])
      doAssert waitUntil(hung() == 1), "the first opener did not reach the lock"
      # The hook already waiting keeps its fault while the other opener runs.
      setFsHook(nil)
      var first = start(config)
      first.openProject(dir)
      doAssert first.settle(first.recordsReady)
      let id = first.project.doc.id
      let db = first.recordsFile
      doAssert isProjectId(id), id
      first.shutdown()
      release(lockPath)
      doAssert delayed.settle(delayed.inProject and delayed.projectOpening.len == 0 and
        delayed.recordsReady), "the delayed opener did not open the project"
      doAssert delayed.project.doc.id == id, "the delayed opener replaced the id"
      doAssert delayed.recordsFile == db and delayed.recordsFile == projectDb(config, dir),
        delayed.recordsFile

    block malformedId:
      for field in ["(id \"ABCDEF0123456789ABCDEF0123456789\")", "(id 1)"]:
        let dir = fx.dir / "Malformed"
        createDir(dir)
        let doc = documentOf(dir)
        let text = "(project (version " & $ProjectVersion & ") (name \"Malformed\") " & field & ")"
        writeFile(doc, text)
        var st = start(config)
        defer: st.shutdown()
        st.openProject(dir)
        doAssert readFile(doc) == text, "a malformed id was changed"
        doAssert st.project.doc.id.len == 0, "a malformed id was replaced in memory"
        doAssert st.log.anyIt(NoIdKept in it.text), "a malformed id was not said at open"
        st.apply Command(kind: ckImportDatabase, confirmed: true)
        doAssert st.log.anyIt("the project's id cannot be read" in it.text),
          "Import database did not refuse with the unreadable-id words"
        st.apply Command(kind: ckImportAgain)
        doAssert st.log.anyIt("the project has no missing survey to import" in it.text),
          "Import again did not report that there was no missing survey"

    block oversizedId:
      let dir = fx.dir / "Large"
      let doc = documentOf(dir)
      createDir(dir)
      let prefix = "(project (version " & $ProjectVersion & ") (name \"Large\") (extra \""
      let suffix = "\"))"
      let text = prefix & repeat('x', MaxNifBytes - prefix.len - suffix.len) & suffix
      writeFile(doc, text)
      var st = start(config)
      defer: st.shutdown()
      st.apply Command(kind: ckOpenProject, projectPath: dir)
      doAssert st.settle(st.projectOpening.len == 0 and st.jobs.active.len == 0)
      doAssert st.project.dir != dir, "an oversized id save opened the project"
      doAssert st.log.anyIt("could not be given an id" in it.text and
        "larger than 4 MB" in it.text), "the oversized id save was not said"
      doAssert readFile(doc) == text, "an oversized id save changed the file"
      var lock = fs.lockFile(dir / LockName, initDuration())
      doAssert lock.locked, "an oversized id save kept the lock: " & lock.failure
      fs.unlock(lock)

    block notCarried:
      # a kill made with no project stays in the user's database; a new project shows none
      for bring in [false, true]:
        let tag = if bring: "bring" else: "plain"
        let shot = field / (tag & ".sgy")
        # its own size, so it is not the content an earlier block already remembered
        copyFile(fx.manyTracesSegy(Traces + (if bring: 2 else: 1), 40), shot)
        setLastModificationTime(shot, t0)
        let made = fx.dir / ("Made-" & tag)
        var st = start(config)
        st.showFile(shot)
        st.kill 3
        doAssert st.written
        doAssert st.editsOf(0).has(teKilled, 3)
        st.apply Command(kind: ckNewProject, projectPath: made, dataFolders: @[field],
          bringMemory: bring)
        doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady and
          st.sessions.len == 1 and st.decided(shot) and not st.remembering(shot).looking),
          "the new project did not keep the file open"
        doAssert not st.editsOf(0).has(teKilled, 3),
          "the plot shows a kill made with no project (bringMemory " & $bring & ")"
        let db = projectDb(config, made)
        doAssert st.written
        doAssert countsOf(db).contents == 0, "the project's database has a row: " & dumpOf(db)
        doAssert editsAt(config, shot).lists[teKilled] == @[3],
          "the kill left the user's database: " & dumpRows(config)
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject and st.recordsReady)
        st.openProject(made)
        st.showFile(shot)
        doAssert not st.editsOf(0).has(teKilled, 3), "the kill came back on reopen"
        doAssert countsOf(db).contents == 0, dumpOf(db)
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject and st.recordsReady)
        st.showFile(shot)
        doAssert st.editsOf(0).has(teKilled, 3), "the kill is not back from the user's database"
        doAssert noVsdb(made)
        st.shutdown()

  echo "tprojstore: done"

when isMainModule:
  main()
