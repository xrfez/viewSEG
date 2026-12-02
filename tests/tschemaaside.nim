## A project's records database from an older schema is renamed aside beside the working
## file (under the configuration folder, not in the project folder) and a new empty one
## starts. The log says so once. A newer database is not renamed. A read-only project
## renames nothing of its own database. The user's own database is set aside the same
## way: with no project, and when a read-only project falls back to it. A failed rename
## leaves the old file.
##
## Seen to fail: with the open still migrating an older file in place, the reopen said
## "table meta already exists" and did not set the file aside. With `retireOlder`
## skipping the user's database, opening that file one version older (no project, and
## again under a read-only project) said "table meta already exists" and did not set
## it aside. With `olderSchema` answering 0 when the file is not older, a read-only
## open of a current database, of none, and of a newer one said "older version
## (schema 0)". With a header that could not be read taken as an older database,
## a second read-write open of a file this process already holds was refused
## ("may be from an older version") and nothing was read back.

import std/[algorithm, os, sequtils, strutils]
import viewSEG/core/inbox
import viewSEG/core/state {.all.}
import viewSEG/core/[project, projectnif]
import viewSEG/core/records/[schema, storeprotocol, storethread, travelnames]
import viewSEG/core/store/[db, sqlite]
import utils/[faultyfs, fixtures, records, waiting]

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
  if not dirExists(dir): return true
  for kind, path in walkDir(dir):
    if kind == pcFile and path.endsWith(".vsdb"): return false
    if kind == pcDir and not noVsdb(path): return false
  true

proc timesSaid(st: AppState; part: string): int =
  for e in st.log:
    if part in e.text: inc result

proc saidText(st: AppState): string =
  for e in st.log:
    result.add e.text & "\n"

proc oldSchemaFile(dir: string; n = 1): string =
  ## The set-aside of a file one version behind the program, in `dir`.
  dir / oldSchemaName(Migrations.len - 1, n)

proc asideNames(dir: string): seq[string] =
  if not dirExists(dir): return
  for kind, path in walkDir(dir):
    let name = path.extractFilename
    if kind == pcFile and name.startsWith("records-old-schema-") and name.endsWith(".vsdb"):
      result.add name
  result.sort()

proc userVersion(path: string): int =
  var h: Sqlite3 = nil
  doAssert sqlite3_open_v2(path.cstring, addr h,
    SQLITE_OPEN_READONLY or SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, $sqlite3_errmsg(h)
  defer: discard sqlite3_close_v2(h)
  var st: Stmt = nil
  doAssert sqlite3_prepare_v2(h, "PRAGMA user_version".cstring, -1, addr st, nil) == SQLITE_OK
  defer: discard sqlite3_finalize(st)
  doAssert sqlite3_step(st) == SQLITE_ROW
  result = int(sqlite3_column_int64(st, 0))

proc setUserVersion(path: string; version: int) =
  ## Checkpoints, then sets `user_version`, so the header and any log agree.
  var h: Sqlite3 = nil
  doAssert sqlite3_open_v2(path.cstring, addr h,
    SQLITE_OPEN_READWRITE or SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, $sqlite3_errmsg(h)
  defer: discard sqlite3_close_v2(h)
  var err: cstring = nil
  let sql = "PRAGMA wal_checkpoint(TRUNCATE); PRAGMA user_version = " & $version & ";"
  doAssert sqlite3_exec(h, sql.cstring, nil, nil, addr err) == SQLITE_OK, $err

proc lowerSchema(path: string) =
  let ver = userVersion(path)
  doAssert ver >= 1, "nothing to lower: " & $ver
  setUserVersion(path, ver - 1)

proc raiseSchema(path: string) =
  setUserVersion(path, Migrations.len + 1)
  doAssert userVersion(path) == Migrations.len + 1, "the version was not raised"

proc dropDb(path: string) =
  for ext in ["", "-wal", "-shm", "-journal"]:
    if fileExists(path & ext): removeFile(path & ext)

proc secondOpen(path: string; kind = skProject):
    tuple[state: StoreState; why, said: string; rows: int] =
  ## A read-write open of `path` on a store thread of its own, while another
  ## open in this process may still hold the file.
  var box = initInbox()
  let th = newStoreThread(box.poster)
  var state = ssOpening
  var why = ""
  var said = ""
  var rows = -1
  try:
    let id = th.openStore(path, kind)
    if id == NoStore:
      return (ssUnavailable, "the store thread has stopped", "", -1)
    discard waitUntil(block:
      var got: seq[Msg] = @[]
      box.drainInto(got)
      for x in got:
        if x.kind == mkLog:
          said.add x.entry.text & "\n"
        elif x.kind == mkRecordsState and x.recStatus.store == id and
            x.recStatus.state in {ssReady, ssReadOnly, ssUnavailable}:
          state = x.recStatus.state
          why = x.recStatus.why
      state != ssOpening)
    if state == ssReady:
      let ans = th.ask(pageRequest(id, 10, 0), 30_000)
      if ans.kind == akOk:
        rows = ans.rows.len
      else:
        state = ssUnavailable
        why = ans.why
  finally:
    discard th.stop()
    var rest: seq[Msg] = @[]
    box.drainInto(rest)
    for x in rest:
      if x.kind == mkLog:
        said.add x.entry.text & "\n"
  (state, why, said, rows)

const Traces = 40

proc main*() =
  install()
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let a = field / "line7.sgy"
    copyFile(fx.manyTracesSegy(Traces, 40), a)
    let config = fx.dir / "config"

    block setAside:
      let job = fx.dir / "Job"
      var st = start(config)
      st.newProject(job, field)
      let db = projectDb(config, job)
      doAssert st.recordsFile == db, st.recordsFile
      st.showFile(a)
      st.kill 5
      doAssert st.written
      st.shutdown()
      lowerSchema(db)
      let oldBytes = readFile(db)
      var again = start(config)
      again.openProject(job)
      doAssert again.settle(again.recordsReady and
        again.timesSaid("The old file is now at") == 1), again.saidText
      let aside = oldSchemaFile(db.parentDir)
      doAssert fileExists(aside), "set aside: the old file is not at " & aside
      doAssert readFile(aside) == oldBytes, "the set-aside file's bytes changed"
      doAssert readFile(db) != oldBytes, "the working file is still the old one"
      doAssert asideNames(db.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)]
      doAssert noVsdb(job), "a records file was written in the project folder"
      doAssert "read again as files are opened" in again.saidText
      doAssert aside in again.saidText
      again.showFile(a)
      again.kill 8
      doAssert again.written
      doAssert again.editsOf(0).has(teKilled, 8), "a record was not stored"
      again.shutdown()
      doAssert editsIn(db, a).lists[teKilled] == @[8], "a record was not read back"
      var third = start(config)
      third.openProject(job)
      doAssert third.settle(third.recordsReady)
      doAssert asideNames(db.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)],
        "opening again renamed: " & $asideNames(db.parentDir)
      doAssert third.timesSaid("The old file is now at") == 0, third.saidText
      third.shutdown()
      let fresh = readFile(db)
      lowerSchema(db)
      let secondOld = readFile(db)
      var fourth = start(config)
      fourth.openProject(job)
      doAssert fourth.settle(fourth.recordsReady and
        fourth.timesSaid("The old file is now at") == 1), fourth.saidText
      let aside2 = oldSchemaFile(db.parentDir, 2)
      doAssert readFile(aside2) == secondOld, "the second set-aside is not the old file"
      doAssert readFile(aside) == oldBytes, "the first set-aside was overwritten"
      doAssert readFile(db) != secondOld
      doAssert asideNames(db.parentDir) ==
        @[oldSchemaName(Migrations.len - 1, 2), oldSchemaName(Migrations.len - 1, 1)]
      doAssert fresh != secondOld
      fourth.shutdown()

    block readOnly:
      let job = fx.dir / "ReadOnly"
      var st = start(config)
      st.newProject(job, field)
      let db = projectDb(config, job)
      st.shutdown()
      lowerSchema(db)
      let oldBytes = readFile(db)
      fault(job / LockName, fkFail, {foOpen})
      var ro = start(config)
      ro.openProject(job)
      doAssert ro.settle(ro.inProject and ro.project.readOnly and
        ro.timesSaid("not used in this read-only session") == 1), ro.saidText
      doAssert ro.timesSaid("The old file is now at") == 0, ro.saidText
      doAssert readFile(db) == oldBytes, "a read-only open changed the old file"
      doAssert asideNames(db.parentDir).len == 0, "a read-only open renamed: " &
        $asideNames(db.parentDir)
      doAssert noVsdb(job)
      fault(job / LockName, fkNone)
      ro.shutdown()

    block failedRename:
      let job = fx.dir / "Fail"
      var st = start(config)
      st.newProject(job, field)
      let db = projectDb(config, job)
      st.shutdown()
      lowerSchema(db)
      let oldBytes = readFile(db)
      let aside = oldSchemaFile(db.parentDir)
      fault(aside, fkFail)
      var bad = start(config)
      bad.openProject(job)
      doAssert bad.settle(bad.inProject and bad.timesSaid("not used") >= 1 and
        bad.timesSaid("Input/output error") >= 1), bad.saidText
      doAssert not bad.recordsReady, "a failed set-aside opened the old database"
      doAssert readFile(db) == oldBytes, "a failed rename changed the old file"
      doAssert not fileExists(aside), "a failed rename left a set-aside file"
      doAssert noVsdb(job)
      fault(aside, fkNone)
      bad.shutdown()

    block userNoProject:
      let home = fx.dir / "userconfig"
      var st = start(home)
      doAssert st.settle(st.recordsReady), "the user's database did not open"
      st.showFile(a)
      st.kill 3
      doAssert st.written
      st.shutdown()
      let db = recordsFileIn(home)
      lowerSchema(db)
      let oldBytes = readFile(db)
      var again = start(home)
      doAssert again.settle(again.recordsReady and
        again.timesSaid("The old file is now at") == 1), again.saidText
      let aside = oldSchemaFile(db.parentDir)
      doAssert fileExists(aside), "the user's old file was not set aside"
      doAssert readFile(aside) == oldBytes, "the set-aside file's bytes changed"
      doAssert readFile(db) != oldBytes, "the working file is still the old one"
      doAssert aside in again.saidText
      doAssert "read again as files are opened" in again.saidText
      doAssert again.recordsFile == db, again.recordsFile
      again.showFile(a)
      again.kill 4
      doAssert again.written
      doAssert again.editsOf(0).has(teKilled, 4), "a record was not stored"
      again.shutdown()
      doAssert editsIn(db, a).lists[teKilled] == @[4], "a record was not read back"
      var third = start(home)
      doAssert third.settle(third.recordsReady)
      doAssert third.timesSaid("The old file is now at") == 0, third.saidText
      doAssert asideNames(db.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)],
        "opening again renamed: " & $asideNames(db.parentDir)
      third.shutdown()

    block userUnderReadOnly:
      let home = fx.dir / "roconfig"
      let job = fx.dir / "UserRo"
      var st = start(home)
      doAssert st.settle(st.recordsReady)
      st.showFile(a)
      st.kill 6
      doAssert st.written
      st.newProject(job, field)
      let proj = projectDb(home, job)
      st.shutdown()
      let projBytes = readFile(proj)
      let db = recordsFileIn(home)
      lowerSchema(db)
      let oldBytes = readFile(db)
      fault(job / LockName, fkFail, {foOpen})
      var ro = start(home)
      ro.openProject(job)
      doAssert ro.settle(ro.inProject and ro.project.readOnly and ro.recordsReady and
        ro.timesSaid("The old file is now at") == 1), ro.saidText
      doAssert ro.recordsFile == db, ro.recordsFile
      let aside = oldSchemaFile(db.parentDir)
      doAssert fileExists(aside), "the user's old file was not set aside"
      doAssert readFile(aside) == oldBytes, "the set-aside file's bytes changed"
      doAssert readFile(db) != oldBytes, "the working file is still the old one"
      doAssert aside in ro.saidText
      doAssert readFile(proj) == projBytes, "a read-only open changed the project's database"
      doAssert asideNames(proj.parentDir).len == 0, "a read-only open renamed the project's " &
        "database: " & $asideNames(proj.parentDir)
      ro.showFile(a)
      ro.kill 7
      doAssert ro.written
      doAssert ro.editsOf(0).has(teKilled, 7), "a record was not stored"
      fault(job / LockName, fkNone)
      ro.shutdown()
      doAssert editsIn(db, a).lists[teKilled] == @[7], "a record was not read back"

    block userFailedRename:
      let home = fx.dir / "failuser"
      var st = start(home)
      doAssert st.settle(st.recordsReady)
      st.shutdown()
      let db = recordsFileIn(home)
      lowerSchema(db)
      let oldBytes = readFile(db)
      let aside = oldSchemaFile(db.parentDir)
      fault(aside, fkFail)
      var bad = start(home)
      doAssert bad.settle(bad.timesSaid("not used") >= 1 and
        bad.timesSaid("Input/output error") >= 1), bad.saidText
      doAssert not bad.recordsReady, "a failed set-aside opened the old database"
      doAssert readFile(db) == oldBytes, "a failed rename changed the old file"
      doAssert not fileExists(aside), "a failed rename left a set-aside file"
      fault(aside, fkNone)
      bad.shutdown()

    block readOnlyNotOlder:
      let home = fx.dir / "roquiet"

      block current:
        let job = fx.dir / "RoCurrent"
        var st = start(home)
        st.newProject(job, field)
        let db = projectDb(home, job)
        st.shutdown()
        let bytes = readFile(db)
        fault(job / LockName, fkFail, {foOpen})
        var ro = start(home)
        ro.openProject(job)
        doAssert ro.settle(ro.inProject and ro.project.readOnly)
        doAssert ro.timesSaid("older version") == 0, ro.saidText
        doAssert readFile(db) == bytes, "a read-only open changed the current file"
        doAssert asideNames(db.parentDir).len == 0, "a read-only open renamed: " &
          $asideNames(db.parentDir)
        fault(job / LockName, fkNone)
        ro.shutdown()

      block missing:
        let job = fx.dir / "RoMissing"
        var st = start(home)
        st.newProject(job, field)
        let db = projectDb(home, job)
        st.shutdown()
        dropDb(db)
        doAssert not fileExists(db)
        fault(job / LockName, fkFail, {foOpen})
        var ro = start(home)
        ro.openProject(job)
        doAssert ro.settle(ro.inProject and ro.project.readOnly)
        doAssert ro.timesSaid("older version") == 0, ro.saidText
        doAssert not fileExists(db), "a read-only open wrote the missing database"
        doAssert asideNames(db.parentDir).len == 0, "a read-only open renamed: " &
          $asideNames(db.parentDir)
        fault(job / LockName, fkNone)
        ro.shutdown()

      block newer:
        let job = fx.dir / "RoNewer"
        var st = start(home)
        st.newProject(job, field)
        let db = projectDb(home, job)
        st.shutdown()
        raiseSchema(db)
        let bytes = readFile(db)
        fault(job / LockName, fkFail, {foOpen})
        var ro = start(home)
        ro.openProject(job)
        doAssert ro.settle(ro.inProject and ro.project.readOnly)
        doAssert ro.timesSaid("older version") == 0, ro.saidText
        doAssert readFile(db) == bytes, "a read-only open changed the newer file"
        doAssert asideNames(db.parentDir).len == 0, "a read-only open renamed: " &
          $asideNames(db.parentDir)
        fault(job / LockName, fkNone)
        ro.shutdown()

    block heldCurrentProject:
      let home = fx.dir / "heldproj"
      let job = fx.dir / "Held"
      var st = start(home)
      st.newProject(job, field)
      let db = projectDb(home, job)
      st.showFile(a)
      st.kill 5
      doAssert st.written
      doAssert isStoreFile(db), "the open project database is not listed"
      let looked = schemaVersion(db, RecordsAppId, Migrations.len)
      doAssert looked.look == slNotOlder, "a held current file was " & $looked.look
      let before = asideNames(db.parentDir)
      let second = secondOpen(db)
      doAssert second.state == ssReady, second.why
      doAssert second.rows >= 1, "the second open read no row"
      doAssert "older" notin second.said, second.said
      doAssert asideNames(db.parentDir) == before, $asideNames(db.parentDir)
      doAssert st.recordsReady, st.recordsStatus.why
      st.shutdown()

    block heldCurrentUser:
      let home = fx.dir / "helduser"
      var st = start(home)
      doAssert st.settle(st.recordsReady), st.recordsStatus.why
      st.showFile(a)
      st.kill 3
      doAssert st.written
      let db = st.recordsFile
      doAssert isStoreFile(db), "the open user database is not listed"
      let looked = schemaVersion(db, RecordsAppId, Migrations.len)
      doAssert looked.look == slNotOlder, "a held user file was " & $looked.look
      var two = start(home)
      doAssert two.settle(two.recordsReady), two.recordsStatus.why
      doAssert two.timesSaid("older") == 0, two.saidText
      doAssert asideNames(db.parentDir).len == 0, $asideNames(db.parentDir)
      two.showFile(a)
      doAssert two.settle(two.recordState(a) == rsConfirmed)
      doAssert two.editsOf(0).has(teKilled, 3), "the second open could not read the kill"
      st.shutdown()
      two.shutdown()

    block olderOpenedTwice:
      let home = fx.dir / "twiceuser"
      var st = start(home)
      doAssert st.settle(st.recordsReady), st.recordsStatus.why
      st.shutdown()
      let db = recordsFileIn(home)
      lowerSchema(db)
      var again = start(home)
      doAssert again.settle(again.recordsReady and
        again.timesSaid("The old file is now at") == 1), again.saidText
      doAssert asideNames(db.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)]
      doAssert isStoreFile(db), "the new user file is not held"
      var two = start(home)
      doAssert two.settle(two.recordsReady), two.recordsStatus.why
      doAssert two.timesSaid("older") == 0, two.saidText
      doAssert asideNames(db.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)],
        $asideNames(db.parentDir)
      two.showFile(a)
      two.kill 4
      doAssert two.written
      doAssert two.editsOf(0).has(teKilled, 4), "the second open could not store a kill"
      again.shutdown()
      two.shutdown()

      let job = fx.dir / "Twice"
      let projHome = fx.dir / "twiceproj"
      var made = start(projHome)
      made.newProject(job, field)
      let proj = projectDb(projHome, job)
      made.shutdown()
      lowerSchema(proj)
      var held = start(projHome)
      held.openProject(job)
      doAssert held.settle(held.recordsReady and
        held.timesSaid("The old file is now at") == 1), held.saidText
      doAssert asideNames(proj.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)]
      doAssert isStoreFile(proj), "the new project file is not held"
      let second = secondOpen(proj)
      doAssert second.state == ssReady, second.why
      doAssert second.rows >= 0, second.why
      doAssert "older" notin second.said, second.said
      doAssert asideNames(proj.parentDir) == @[oldSchemaName(Migrations.len - 1, 1)],
        $asideNames(proj.parentDir)
      held.shutdown()

    when defined(posix):
      block headerUnread:
        let home = fx.dir / "unread"
        var st = start(home)
        doAssert st.settle(st.recordsReady), st.recordsStatus.why
        st.shutdown()
        let db = recordsFileIn(home)
        let kept = getFilePermissions(db)
        setFilePermissions(db, {})
        try:
          var readable = true
          try:
            var head: array[HeaderLen, byte]
            discard readHeader(db, head)
          except IOError:
            readable = false
          if not readable:
            let looked = schemaVersion(db, RecordsAppId, Migrations.len)
            doAssert looked.look == slNotOlder, "an unreadable header was " & $looked.look
            let again = secondOpen(db, skUser)
            doAssert again.state == ssUnavailable, $again.state
            doAssert again.why.len > 0, "the refusal named no cause"
            doAssert "older version" notin again.why, again.why
            doAssert db in again.why, again.why
        finally:
          setFilePermissions(db, kept)

  echo "tschemaaside: done"

when isMainModule:
  main()
