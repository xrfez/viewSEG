## This computer's project databases (`<config>/records/projects/<key>/records.vsdb`):
##
## - listing reads the open database's log. The snapshot compares a content hash and
##   the handle size of each file except `-shm` (a reader may touch that file).
##   Growing the outgoing copy by one byte between snapshots failed the comparison.
##
## - every open of a project records its name, its folder and the time in its working
##   database's meta: a new project, one opened from the window, one an agent opens, the
##   default project, and the same project opened again (a later time); a name over 65536
##   bytes or a negative time is refused and writes nothing;
##
## - the find for a project folder with no database here (`findGoneDb`) offers the database
##   of its id whose folder is gone: not one whose folder is present, nor one whose folder does
##   not answer in time (not waited for), nor another id's; of two gone, the one opened last;
##   it changes no file. Seen to fail: with the time limit's answer taken as gone, the slow
##   folder's (opened later) was offered; with the first found kept, the older one was.
##
## - a deletion is refused for the open project's database, while a project is opening,
##   while the list is being read, and while the store holds the file; a side file that
##   cannot be removed is named and the folder stays; a deletion that succeeds removes the
##   database and its side files, leaves a file that is not one, and does not touch the
##   records database used with no project.
##
## Seen to fail: with the stamp left out of the store thread's open (`stampOpened` not called),
## "no name recorded" for the new project; with the length check left out of `stampOpened`, the
## long name was written ("expected raising 'StoreError'"), and the same with the negative time's.
## With `readMeta` opened read-write and stamping `lastOpenedAt + 1`, the listing comparison
## failed (`after == before`): database hashes changed while the size stayed 188416, and the
## held log grew 4152 to 8272.
## With the open-project refusal left out of `remove` and `whyNotRemove`, the log said the file
## "is open" instead of "open project's database". With the "a project is opening" refusal left
## out of `remove`, the log did not say "a project is opening" ("a deletion while a project is
## opening was not refused"). With the listing refusal left out, the log did not say "the list
## is being read". With a held side file removed anyway, "side file held" was not in what was left.

import std/[algorithm, monotimes, os, sequtils, sha1, strutils, times]
import viewSEG/core/state {.all.}
import viewSEG/core/[agentlevel, project, projectnif]
import viewSEG/core/app/defaultproject
import viewSEG/core/filesystem
import viewSEG/core/app/projectdbs
import viewSEG/core/store/[db, sqlite]
import viewSEG/core/records/[projectdbfiles, queries, schema, travelnames]
import utils/[defaultproj, fixtures, records, steps, waiting]

import std/importutils
privateAccess(AppState)
privateAccess(ProjectState)

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc openProject(st: var AppState; job: string; origin = coWindow) =
  st.apply Command(kind: ckOpenProject, projectPath: job, origin: origin)
  doAssert st.settle(st.inProject and st.project.dir == job and
    st.projectOpening.len == 0 and st.recordsReady), "the project did not open: " & job

proc newProject(st: var AppState; job, field: string) =
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc projectDb(config, job: string): string =
  var problems: seq[string] = @[]
  let doc = readProject(readFile(documentOf(job)), ProjectFileName, problems)
  doAssert isProjectId(doc.id), $doc.id & " " & $problems
  localDir(config, projectKey(doc.id, canonicalFolder(job))) / WorkingName

proc metaOf(path: string): TravelMeta =
  var c = open(path, RecordsAppId, Migrations, dmReadOnly)
  try:
    result = c.readTravelMeta
  finally:
    c.close()

proc stamped(path, folder, name: string; after: int64) =
  let m = metaOf(path)
  doAssert m.projectName.len > 0, "no name recorded in " & path
  doAssert m.projectName == name, m.projectName & " is not " & name
  doAssert m.projectFolder == folder, m.projectFolder & " is not " & folder
  doAssert m.lastOpenedAt >= after, $m.lastOpenedAt & " is before " & $after
  doAssert m.unreadable == {}, $m.unreadable

proc made(config, id, folder: string; stamp = OpenStamp()): string =
  ## A project database for the project `id` in `folder` under `config`, closed, its meta
  ## stamped with `stamp` (none when `stamp.folder` is ""). Gives its key.
  result = projectKey(id, canonicalFolder(folder))
  let path = localDir(config, result) / WorkingName
  createDir(path.parentDir)
  var c = open(path, RecordsAppId, Migrations, dmReadWrite)
  try:
    if stamp.folder.len > 0: c.stampOpened(stamp)
  finally:
    c.close()

proc lowerSchema(path: string) =
  ## Makes the database at `path` one of the schema before this one.
  var h: Sqlite3 = nil
  doAssert sqlite3_open_v2(path.cstring, addr h,
    SQLITE_OPEN_READWRITE or SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, $sqlite3_errmsg(h)
  defer: discard sqlite3_close_v2(h)
  var err: cstring = nil
  let sql = "PRAGMA wal_checkpoint(TRUNCATE); PRAGMA user_version = " & $(Migrations.len - 1)
  doAssert sqlite3_exec(h, sql.cstring, nil, nil, addr err) == SQLITE_OK, $err

proc filesUnder(dir: string): seq[string] =
  # On Windows a directory entry can lag behind writes to a still-open file.
  # Read the size from the file handle, as the listing does for the live log.
  # A `-shm` file is left out: a reader may touch it without writing the database.
  for path in walkDirRec(dir):
    if not path.extractFilename.endsWith("-shm"):
      result.add path.relativePath(dir) & " " & $secureHash(readFile(path)) & " " &
        $getFileInfo(path).size
  result.sort()

func byKey(list: ProjectDbList; key: string): ProjectDb =
  for d in list.dbs:
    if d.key == key: return d
  doAssert false, key & " is not listed"

proc slowShare(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if path.endsWith("Slow"): sleep 1500

var holdSides = false ## `failHeldSide` refuses a `-wal` removal while this is set

proc failHeldSide(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if holdSides and op == foWrite and path.endsWith("records.vsdb-wal"):
    raise newException(OSError, "the side file is held")

proc said(st: AppState; words: string): string =
  for e in st.log:
    if words in e.text: return e.text

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let other = fx.dir / "Other"

    block stamp:
      let t0 = nsOf(getTime())
      var st = start(config)
      st.newProject(job, field)
      st.newProject(other, field)
      st.shutdown()
      stamped(projectDb(config, job), job, "Job", t0)
      stamped(projectDb(config, other), other, "Other", t0)
      let first = metaOf(projectDb(config, job)).lastOpenedAt
      sleep 5
      var again = start(config)
      again.openProject(job)
      again.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
      again.openProject(other, coAgent)
      again.shutdown()
      stamped(projectDb(config, job), job, "Job", first + 1)
      stamped(projectDb(config, other), other, "Other", first + 1)
      let defaultDir = makeDefaultProject(config / "own")
      stamped(defaultRecordsIn(config / "own"), defaultDir, DefaultProjectName, t0)

    block listing:
      let cfg = fx.dir / "listed"
      let here = fx.dir / "Alpha"
      let recentOne = fx.dir / "Recent one"
      createDir(here)
      createDir(recentOne)
      let t1 = 1_700_000_000_000_000_000'i64
      let named = made(cfg, '1'.repeat(32), here, OpenStamp(folder: here, name: "Alpha", at: t1))
      let gone = made(cfg, '2'.repeat(32), fx.dir / "Gone",
        OpenStamp(folder: fx.dir / "Gone", name: "Gone", at: t1))
      let slow = made(cfg, '3'.repeat(32), fx.dir / "Slow",
        OpenStamp(folder: fx.dir / "Slow", name: "Slow", at: t1))
      let matched = made(cfg, '4'.repeat(32), recentOne)
      let unmatched = made(cfg, '5'.repeat(32), fx.dir / "Nowhere")
      let older = made(cfg, '6'.repeat(32), here, OpenStamp(folder: here, name: "Old", at: t1))
      lowerSchema(localDir(cfg, older) / WorkingName)
      let mine = made(cfg, '7'.repeat(32), fx.dir / "Mine")
      writeFile(localDir(cfg, named) / outgoingName(1, 1), "x".repeat(100))
      createDir(cfg / RecordsFolder / ProjectsFolder / "not-a-key")
      writeFile(cfg / RecordsFolder / RecordsFile, "")
      let logged = made(cfg, '8'.repeat(32), here)
      var holder = open(localDir(cfg, logged) / WorkingName, RecordsAppId, Migrations)
      holder.stampOpened(OpenStamp(folder: here, name: "Logged", at: t1)) # in its -wal only
      let before = filesUnder(cfg)
      setFsHook(slowShare)
      let t0 = getMonoTime()
      let list = listProjectDbs(cfg, OpenProject(key: mine, name: "Mine", folder: fx.dir / "Mine"),
        @[fx.dir / "Other", recentOne], limit = initDuration(milliseconds = 300))
      let took = getMonoTime() - t0
      setFsHook(nil)
      let after = filesUnder(cfg)
      holder.close()
      doAssert list.why == "", list.why
      doAssert list.dbs.len == 8, $list.dbs.mapIt(it.key)
      doAssert list.byKey(logged).name == "Logged", $list.byKey(logged)
      doAssert took < initDuration(milliseconds = 1200), "the slow share was waited for: " & $took
      doAssert after == before, "the listing changed files: before " &
        $before.filterIt(it notin after) & ", after " & $after.filterIt(it notin before)
      let a = list.byKey(named)
      doAssert a.name == "Alpha" and a.folder == here and a.place == dpPresent and
        a.lastOpened == t1 and not a.fromRecent and a.why == "", $a
      doAssert a.files == 2 and a.size == getFileSize(localDir(cfg, named) / WorkingName) + 100, $a
      doAssert list.byKey(gone).place == dpGone, $list.byKey(gone)
      doAssert list.byKey(slow).place == dpUnreachable, $list.byKey(slow)
      let m = list.byKey(matched)
      doAssert m.name == "Recent one" and m.folder == recentOne and m.fromRecent and
        m.place == dpPresent and m.lastOpened > 0, $m
      let u = list.byKey(unmatched)
      doAssert u.name == "" and u.folder == "" and u.place == dpUnnamed and u.size > 0 and
        u.lastOpened > 0, $u
      let o = list.byKey(older)
      doAssert o.name == "" and o.place == dpUnnamed and o.why.len > 0, $o
      let me = list.byKey(mine)
      doAssert me.place == dpThis and me.name == "Mine" and me.why == "", $me
      doAssert listProjectDbs(fx.dir / "none", OpenProject(), @[]).dbs.len == 0

    block goneFound:
      # a project folder with no database here: the database of its id whose folder is gone
      let cfg = fx.dir / "found"
      let id = 'a'.repeat(32)
      let here = fx.dir / "Here"
      let present = fx.dir / "Present"
      createDir(here)
      createDir(present)
      let t1 = 1_700_000_000_000_000_000'i64
      # two gone: the one opened last is offered, though its key sorts last
      let (first, last) =
        if projectKey(id, canonicalFolder(fx.dir / "Gone")) <
            projectKey(id, canonicalFolder(fx.dir / "Gone too")): ("Gone", "Gone too")
        else: ("Gone too", "Gone")
      discard made(cfg, id, fx.dir / first, OpenStamp(folder: fx.dir / first, at: t1))
      let gone = made(cfg, id, fx.dir / last, OpenStamp(folder: fx.dir / last, at: t1 + 1))
      discard made(cfg, id, fx.dir / "Slow", OpenStamp(folder: fx.dir / "Slow", at: t1 + 2))
      discard made(cfg, id, present, OpenStamp(folder: present, at: t1 + 3))
      discard made(cfg, 'b'.repeat(32), fx.dir / "Other gone",
        OpenStamp(folder: fx.dir / "Other gone", at: t1 + 4))
      let before = filesUnder(cfg)
      setFsHook(slowShare)
      let t0 = getMonoTime()
      let found = findGoneDb(cfg, id, here, limit = initDuration(milliseconds = 300))
      let took = getMonoTime() - t0
      setFsHook(nil)
      doAssert found.offered.key == gone and found.offered.place == dpGone and
        found.offered.folder == fx.dir / last and found.gone == 2, $found
      doAssert found.into == projectKey(id, canonicalFolder(here)), $found
      doAssert took < initDuration(milliseconds = 1200), "the slow folder was waited for"
      doAssert filesUnder(cfg) == before, "the find changed files"
      doAssert findGoneDb(cfg, 'c'.repeat(32), here).offered.key == "", "another id's offered"

    block listedByTheWindow:
      var st = start(config)
      st.openProject(job)
      st.listProjectDbs()
      doAssert st.settle(st.projectDbs.listed and not st.projectDbs.listing), "no list came"
      let key = projectDb(config, job).parentDir.lastPathPart
      var places: seq[(string, DbPlace)] = @[]
      for d in st.projectDbs.dbs: places.add (d.name, d.place)
      doAssert places.len == 2 and ("Job", dpThis) in places and ("Other", dpPresent) in places,
        $places
      doAssert st.projectDbs.whyNotRemove(key) == "it is the open project's database",
        st.projectDbs.whyNotRemove(key)
      st.shutdown()

    block refusedOpen:
      let cfg = fx.dir / "del-open"
      var st = start(cfg)
      let job = fx.dir / "Del open"
      st.newProject(job, field)
      let key = projectDb(cfg, job).parentDir.lastPathPart
      st.listProjectDbs()
      doAssert st.settle(st.projectDbs.listed and not st.projectDbs.listing), "no list came"
      let before = filesUnder(cfg)
      st.deleteProjectDb(key)
      let text = st.said("open project's database")
      doAssert text.len > 0, "the open project was not refused"
      doAssert filesUnder(cfg) == before, "a refused deletion changed files"
      st.shutdown()

    block storeHolds:
      let cfg = fx.dir / "del-store"
      var st = start(cfg)
      let job = fx.dir / "Del store"
      st.newProject(job, field)
      let key = projectDb(cfg, job).parentDir.lastPathPart
      let path = projectDb(cfg, job)
      let r = removeProjectDb(cfg, key)
      doAssert "is open" in r.why, r.why
      doAssert r.removed.len == 0, $r.removed
      doAssert fileExists(path), "the open database was removed"
      st.shutdown()

    block sideLeft:
      let cfg = fx.dir / "del-side"
      let key = made(cfg, 'a'.repeat(32), fx.dir / "Side",
        OpenStamp(folder: fx.dir / "Side", name: "Side", at: 1))
      let dir = localDir(cfg, key)
      let wal = dir / (WorkingName & "-wal")
      writeFile(wal, "wal")
      writeFile(dir / "keep.txt", "keep")
      holdSides = true
      setFsHook(failHeldSide)
      let r = removeProjectDb(cfg, key)
      setFsHook(nil)
      holdSides = false
      doAssert r.why == "", r.why
      doAssert WorkingName in r.removed, $r.removed
      doAssert not fileExists(dir / WorkingName), "the database was left"
      var named = false
      for left in r.left:
        if "records.vsdb-wal" in left and "side file is held" in left: named = true
      doAssert named, "the held side file was not named: " & $r.left
      doAssert fileExists(wal), "the held side file was removed"
      doAssert fileExists(dir / "keep.txt"), "a file that is not a database file was removed"
      doAssert dirExists(dir), "the folder went while a file was left"
      doAssert not r.folderGone, "the folder was said to have gone"

    block removed:
      let cfg = fx.dir / "del-ok"
      let key = made(cfg, 'b'.repeat(32), fx.dir / "Gone db",
        OpenStamp(folder: fx.dir / "Gone db", name: "Gone db", at: 1))
      let dir = localDir(cfg, key)
      let sides = [WorkingName & "-wal", WorkingName & "-shm", WorkingName & "-journal",
        outgoingName(3, 1), oldSchemaName(2, 1)]
      for name in sides: writeFile(dir / name, "s")
      writeFile(dir / "notes.txt", "leave")
      let user = cfg / RecordsFolder / RecordsFile
      createDir(user.parentDir)
      writeFile(user, "user")
      let bad = removeProjectDb(cfg, "not-a-key")
      doAssert bad.why.len > 0 and bad.removed.len == 0, $bad
      doAssert readFile(user) == "user", "the database used with no project was touched"
      let r = removeProjectDb(cfg, key)
      doAssert r.why == "", r.why
      doAssert WorkingName in r.removed, $r.removed
      for name in sides:
        doAssert name in r.removed, name & " was not removed: " & $r.removed
        doAssert not fileExists(dir / name), name & " is still there"
      doAssert not fileExists(dir / WorkingName)
      var leftNote = false
      for left in r.left:
        if left.startsWith("notes.txt"): leftNote = true
      doAssert leftNote, $r.left
      doAssert fileExists(dir / "notes.txt")
      doAssert dirExists(dir) and not r.folderGone
      doAssert readFile(user) == "user"

    block listingRefuses:
      let cfg = fx.dir / "del-list"
      var st = start(cfg)
      let job = fx.dir / "Del list"
      st.newProject(job, field)
      let key = projectDb(cfg, job).parentDir.lastPathPart
      installSteps()
      holdStep("reading the project databases")
      try:
        st.listProjectDbs()
        doAssert st.settle(inStep("reading the project databases").len == 1),
          "the list was not held"
        st.deleteProjectDb(key)
        let text = st.said("the list is being read")
        doAssert text.len > 0, "a deletion during a listing was not refused"
        doAssert fileExists(projectDb(cfg, job))
      finally:
        releaseStep("reading the project databases")
      doAssert st.settle(st.projectDbs.listed and not st.projectDbs.listing), "the list did not end"
      st.shutdown()

    block openingRefuses:
      let cfg = fx.dir / "del-opening"
      let job = fx.dir / "Del opening"
      var maker = start(cfg)
      maker.newProject(job, field)
      let key = projectDb(cfg, job).parentDir.lastPathPart
      maker.shutdown()
      var st = start(cfg)
      st.listProjectDbs()
      doAssert st.settle(st.projectDbs.listed and not st.projectDbs.listing), "no list came"
      doAssert st.projectDbs.whyNotRemove(key) == "", st.projectDbs.whyNotRemove(key)
      installSteps()
      holdStep("reading the project")
      try:
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(inStep("reading the project").len == 1 and
          st.project.job != NoJob), "the open was not held"
        let before = filesUnder(cfg)
        st.deleteProjectDb(key)
        let text = st.said("a project is opening")
        doAssert text.len > 0, "a deletion while a project is opening was not refused"
        doAssert filesUnder(cfg) == before, "a refused deletion changed files"
      finally:
        releaseStep("reading the project")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the open did not end"
      st.shutdown()

    block stampLimits:
      let path = fx.dir / "limits.vsdb"
      var c = open(path, RecordsAppId, Migrations, dmReadWrite)
      try:
        c.stampOpened(OpenStamp(folder: "/a", name: "A", at: 1))
        doAssertRaises(StoreError):
          c.stampOpened(OpenStamp(folder: "/a", name: 'n'.repeat(65537), at: 2))
        doAssertRaises(StoreError):
          c.stampOpened(OpenStamp(folder: "/a", name: "B", at: -1))
        let m = c.readTravelMeta
        doAssert m.projectName == "A" and m.lastOpenedAt == 1 and m.unreadable == {}, $m
      finally:
        c.close()

when isMainModule:
  main()
