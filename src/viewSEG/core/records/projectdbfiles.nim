## This computer's project databases as files: the folders under
## `<config>/records/projects/`, one per project key (`travelnames`), listed with what each
## says of its project, and one of them removed with every file beside it. Both run on a
## job, never on the UI thread, and every file call goes through the `fs` seam. The records
## database kept outside a project (`<config>/records/records.vsdb`) is not under that folder,
## so it is never listed or removed here.
##
## - `listProjectDbs` reads the folder and each database's meta read-only: a database is never
##   opened for writing and one of an older schema is never set aside (its meta is then not
##   read). The project's name, folder and last open come from the meta `stampOpened` writes;
##   a database made before names were stored is named from a recent project whose folder
##   gives its key's folder hash, else it is listed by its key, size and file date. Each
##   project folder is looked at on a thread of its own, with a time limit: one that does not
##   answer in time (a share that does not answer) is "not reachable", not gone.
## - `removeProjectDb` removes the database, then every side file beside it (`-wal`, `-shm`,
##   `-journal`, `outgoing-*`, `records-old-schema-*`), then the empty folder. A database
##   the program has open is refused. On Windows a database another program holds is not
##   removed (nothing is); elsewhere it is removed even when another program has it open.
##   Another viewSEG on this configuration folder is refused at start (`instance.lock`). A
##   side file that cannot be removed is named in the outcome, and the folder stays, so the
##   next listing still shows what is left.
## - `findGoneDb` finds, for a project folder that can take a database, the database of the
##   same project id whose recorded folder is gone (the folder was renamed or moved on this
##   computer) and whose own folder is a plain directory of plain files; `moveProjectDb`
##   takes it for the folder's key once the user said yes.

import std/[algorithm, atomics, monotimes, os, strutils, times]
import ../filesystem
import ../store/db
import queries, schema, travelnames

when defined(windows):
  from std/winlean import closeHandle

type
  DbPlace* = enum
    ## Where a listed database's project stands.
    dpUnnamed = "unnamed"
      ## made before names were stored, and no recent project matches its key
    dpThis = "this project"      ## the project open now
    dpPresent = "folder present" ## its project folder is there
    dpGone = "folder gone"       ## its project folder is not: the database is orphaned
    dpUnreachable = "not reachable"
      ## its project folder did not answer in time, or could not be looked at

  ProjectDb* = object
    ## One project database on this computer.
    key*: string      ## its folder's name: `<project id>-<folder hash>`
    name*: string
      ## the project's name, from its meta, else the last part of the recent project's folder
      ## that matched; "" for none
    folder*: string ## the project folder, the same way; "" for none
    fromRecent*: bool ## `name` and `folder` come from a recent project, not the database
    lastOpened*: int64
      ## Unix ns: the last open its meta records, else the newest date of its files; 0: none
    size*: int64 ## the bytes of every file in its folder (the database and its side files)
    files*: int ## how many files its folder holds
    place*: DbPlace
    why*: string ## why its meta or its files could not be read; "" when they could

  ProjectDbList* = object
    ## What a listing found.
    dbs*: seq[ProjectDb] ## by key
    why*: string         ## why the folder could not be listed; "" when it could

  DbRemoval* = object
    ## What a removal did.
    key*: string
    removed*: seq[string] ## the names of the files removed
    left*: seq[string]    ## the files left, each with why
    why*: string          ## why the database was not removed, and so nothing was; "" when it was
    folderGone*: bool     ## the folder went too

  OpenProject* = object
    ## What the listing is told of the project open now: its database is not read.
    key*, name*, folder*: string

  FoundDb* = object
    ## What `findGoneDb` found for a project folder that can take a database.
    offered*: ProjectDb
      ## the database offered: the last opened of `gone`; its `key` is "" when none is
    gone*: int
      ## how many databases of the project's id have a folder that is gone and could be taken:
      ## one `findGoneDb` would not offer is not counted, including one whose folder is not a
      ## plain directory
    into*: string ## the folder's own key, which a taken database is renamed to

  DbMove* = object
    ## What `moveProjectDb` did (`mkDbTaken`).
    key*, into*: string ## the database's key, and the key it was to take
    why*: string        ## why it was not moved, and so nothing was; "" when it was

  ProjectDbsMail* = object
    ## A job's answer (`mkProjectDbs`).
    removal*: bool ## a removal's outcome (`removed`), else a listing's (`list`)
    list*: ProjectDbList
    removed*: DbRemoval

const
  ReachLimit* = initDuration(seconds = 2)
    ## how long the project folders are waited for before one is "not reachable"
  MetaBusyMs = 1000 ## how long a meta read waits for another connection's lock

# ------------------------------------------------------------ folder looks ---

type
  Reach = enum
    rWaiting, rPresent, rGone, rUnreachable

  ProbeArg = object
    folder: string
    answer: ptr Atomic[int]

  Probe = object
    worker: Thread[ProbeArg]
    answer: Atomic[int]

proc reachOf(folder: string): Reach =
  ## A folder that is there, one that is not (or is not a folder), or one that cannot be
  ## looked at.
  try:
    let info = fs.getFileInfo(folder)
    result = if info.kind in {pcDir, pcLinkToDir}: rPresent else: rGone
  except OSError as e:
    result = if e.errorCode in [2'i32, 3, 20]: rGone else: rUnreachable
    # (not found; on Windows also a missing folder; not a folder)
  except CatchableError:
    result = rUnreachable

proc probeWork(arg: ProbeArg) {.thread.} =
  arg.answer[].store(ord(reachOf(arg.folder)))

proc reachAll(folders: openArray[string]; limit: Duration): seq[Reach] =
  ## Looks at every folder at once, each on a thread of its own, and waits at most `limit`.
  ## A folder not answered by then is unreachable. Its thread is left to end when the drive
  ## answers, and its memory is never freed: the thread writes into it then.
  result = newSeq[Reach](folders.len)
  var probes = newSeq[ptr Probe](folders.len)
  for i, folder in folders:
    let p = createShared(Probe)
    try:
      createThread(p.worker, probeWork, ProbeArg(folder: folder, answer: addr p.answer))
      probes[i] = p
    except ResourceExhaustedError:
      freeShared(p)
  let deadline = getMonoTime() + limit
  var waiting = true
  while waiting and getMonoTime() < deadline:
    waiting = false
    for p in probes:
      if p != nil and p.answer.load == ord(rWaiting): waiting = true
    if waiting: sleep 2
  for i, p in probes:
    let answer = if p == nil: rUnreachable else: Reach(p.answer.load)
    if answer == rWaiting:
      result[i] = rUnreachable
    else:
      result[i] = answer
      if p != nil:
        joinThread(p.worker)
        when defined(windows):
          discard closeHandle(p.worker.handle) # (joinThread does not close it)
        freeShared(p)

# ---------------------------------------------------------------- listing ---

proc measure(d: var ProjectDb; dir: string): int64 =
  ## Adds up the files in `dir`, the folder of `d`; gives the newest one's date (Unix ns).
  try:
    for kind, path in fs.walkDirChecked(dir):
      if kind == pcFile:
        let info = fs.getFileInfo(path, followSymlink = false)
        d.size += info.size
        inc d.files
        result = max(result, nsOf(info.lastWriteTime))
  except OSError as e:
    d.why = e.msg

proc readMeta(d: var ProjectDb; path: string) =
  ## The name, folder and last open the database at `path` records, read through a
  ## read-only connection: an immutable one when no `-wal` lies beside it (the file is then
  ## whole, and the read leaves no side file), else one that reads the log too. One that
  ## cannot be opened that way (an older or newer schema, not a database, locked) says why
  ## and keeps none.
  try:
    let logged = fs.fileExists(path & "-wal")
    var c = db.open(path, RecordsAppId, Migrations, dmReadOnly, busyMs = MetaBusyMs,
      immutable = not logged)
    try:
      let m = c.readTravelMeta # (a row that cannot be read reads as none)
      (d.name, d.folder, d.lastOpened) = (m.projectName, m.projectFolder, m.lastOpenedAt)
    finally:
      c.close()
  except CatchableError as e:
    d.why = e.msg

proc matchRecent(d: var ProjectDb; recent: openArray[string]) =
  ## Names `d` from the first recent project folder whose folder hash its key ends with.
  for folder in recent:
    if folderHash(canonicalFolder(folder)) == folderHashOf(d.key):
      (d.name, d.folder, d.fromRecent) = (folder.lastPathPart, folder, true)
      return

proc listProjectDbs*(config: string; open: OpenProject; recent: openArray[string];
    limit = ReachLimit): ProjectDbList =
  ## Every project database under `config`'s `records/projects/`, by key: a folder whose
  ## name is not a key is left out. The open project's (`open.key`) is not read: its name and
  ## folder are `open`'s, and its last open is now. A missing
  ## `projects` folder lists nothing; one that cannot be read says why. Never raises.
  ## Takes at most `limit` more than the reads of the files, however the project folders
  ## answer.
  let root = config / RecordsFolder / ProjectsFolder
  if not fs.dirExists(root): return
  var keys: seq[string] = @[]
  try:
    for kind, path in fs.walkDirChecked(root):
      if kind == pcDir and isProjectKey(path.lastPathPart): keys.add path.lastPathPart
  except OSError as e:
    result.why = e.msg
    return
  keys.sort()
  var folders: seq[string] = @[]
  for key in keys:
    var d = ProjectDb(key: key)
    let newest = d.measure(localDir(config, key))
    let main = localDir(config, key) / WorkingName
    if key == open.key:
      (d.name, d.folder, d.lastOpened, d.place) = (open.name, open.folder, nsOf(getTime()),
        dpThis)
    elif fs.fileExists(main):
      d.readMeta(main)
    if d.folder.len == 0: d.matchRecent(recent)
    if d.lastOpened <= 0: d.lastOpened = newest
    if d.place != dpThis and d.folder.len > 0 and d.folder notin folders: folders.add d.folder
    result.dbs.add d
  let reach = reachAll(folders, limit)
  for d in result.dbs.mitems:
    if d.place != dpThis:
      d.place = if d.folder.len == 0: dpUnnamed
                else:
                  case reach[folders.find(d.folder)]
                  of rPresent: dpPresent
                  of rGone: dpGone
                  of rWaiting, rUnreachable: dpUnreachable

# ---------------------------------------------------------------- removal ---

proc removeProjectDb*(config, key: string): DbRemoval =
  ## Removes the project database `key` under `config`: the database first, then every file
  ## with a database file's name beside it, then the folder when it is empty. A file of
  ## another name is left and named. When the database cannot be removed (a link, or a file
  ## this program has open), nothing is (`why`). On Windows a database another program holds
  ## is not removed (nothing is); elsewhere it is removed even when another program has it
  ## open. Another viewSEG on this configuration folder is refused at start (`instance.lock`).
  ## Never raises.
  result = DbRemoval(key: key)
  if not isProjectKey(key):
    result.why = key & " is not the name of a project database"
    return
  let dir = localDir(config, key)
  let main = dir / WorkingName
  let there = fs.fileExists(main)
  try:
    fs.removeClosedDb(main)
  except CatchableError as e:
    result.why = e.msg
    return
  if there: result.removed.add WorkingName
  var rest: seq[string] = @[]
  try:
    for kind, path in fs.walkDirChecked(dir):
      rest.add path
  except OSError as e:
    result.left.add "the folder's other files (" & e.msg & ")"
  rest.sort()
  for path in rest:
    let name = path.lastPathPart
    if hasDbName(name):
      try:
        fs.removeClosedDb(path)
        result.removed.add name
      except CatchableError as e:
        result.left.add name & " (" & e.msg & ")"
    else:
      result.left.add name & " (not a database file, left as it is)"
  result.folderGone = fs.tryRemoveEmptyDir(dir)

# ------------------------------------------------- a folder renamed or moved ---

proc recordsIn(path: string; logged: bool): DbContent {.raises: [].} =
  # Whether the database at `path` holds a row in a table other than `meta` and
  # `job_meta` (one row the schema makes), read as `readMeta` reads.
  result = dcUnreadable
  try:
    # `open` lists no raises: it calls SQLite's file methods and a test hook through
    # pointers that carry none, and none of them raises anything else.
    var c = block:
      {.cast(raises: [CatchableError]).}:
        db.open(path, RecordsAppId, Migrations, dmReadOnly, busyMs = MetaBusyMs,
          immutable = not logged)
    try:
      var tables: seq[string] = @[]
      let names = c.prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
      while names.step(): tables.add names.columnText(0)
      result = dcEmpty
      for t in tables:
        if t notin ["meta", "job_meta"] and not t.startsWith("sqlite_"):
          let rows = c.prepare("SELECT EXISTS (SELECT 1 FROM \"" & t & "\")")
          if rows.step() and rows.columnInt(0) != 0: return dcRecords
    finally:
      c.close()
  except CatchableError:
    result = dcUnreadable

proc movable(dir: string): bool {.raises: [].} =
  # Whether `moveDbFolder` would move the database folder `dir`, by its own source check.
  try:
    fs.checkDbSource(dir)
    result = true
  except OSError, IOError:
    result = false

proc findGoneDb*(config, id, folder: string; limit = ReachLimit): FoundDb =
  ## The database under `config` of the project `id` that the project folder `folder` may
  ## take: one whose recorded folder (its meta's) is gone, `dpGone`. Of several, the last
  ## opened is offered and `gone` counts them; one it would not offer is not counted.
  ## If the destination exists, it and any earlier move's folder beside it (`.before-take`)
  ## must contain only an empty working database and its optional WAL and SHM files.
  ## None is offered for an invalid project id or if no database of that id records a folder
  ## that is gone. A folder that does not answer in `limit` is not gone. A database that
  ## records no folder, whose folder's name is not a key, whose folder holds anything but
  ## plain files or is not a plain directory (`checkDbSource`), or that already has this
  ## folder's key is not offered.
  ## Reads the databases read-only. Never raises.
  result = FoundDb(into: projectKey(id, canonicalFolder(folder)))
  let root = config / RecordsFolder / ProjectsFolder
  if not fs.dirExists(root): return
  var keys: seq[string] = @[]
  try:
    fs.checkDbDestination(localDir(config, result.into), WorkingName, recordsIn)
    for kind, path in fs.walkDirChecked(root):
      let key = path.lastPathPart
      if kind == pcDir and key != result.into and isProjectKey(key) and key.startsWith(id & "-"):
        keys.add key
  except OSError, IOError:
    return # The destination refused the take or the listing failed.
  keys.sort()
  var dbs: seq[ProjectDb] = @[]
  for key in keys:
    let main = localDir(config, key) / WorkingName
    if fs.fileExists(main) and movable(localDir(config, key)):
      var d = ProjectDb(key: key)
      d.readMeta(main)
      if d.folder.len > 0: dbs.add d
  var folders: seq[string] = @[]
  for d in dbs: folders.add d.folder
  let reach = reachAll(folders, limit)
  for i, d in dbs:
    if reach[i] == rGone:
      inc result.gone
      if result.offered.key.len == 0 or d.lastOpened > result.offered.lastOpened:
        result.offered = d
        result.offered.place = dpGone

proc moveProjectDb*(config: string; offered: ProjectDb; into: string): DbMove =
  ## Takes the offered database after confirmation, renaming its folder to `into`.
  ## Rechecks that the offered database is still there, records the same missing project
  ## folder, and has a different key. An empty working database at `into` can be replaced
  ## with the take. Other files there, including archives, refuse the move and stay in place.
  ## Clears a previous take's aside only after the same checks. A refusal names the aside
  ## when it blocks the move. Returns the reason if the take could not proceed.
  let key = offered.key
  result = DbMove(key: key, into: into)
  if not isProjectKey(key) or not isProjectKey(into):
    result.why = "it is not the name of a project database"
    return
  if key == into:
    result.why = "the offered database already has this project folder's key"
    return
  let source = localDir(config, key)
  let main = source / WorkingName
  if not fs.fileExists(main):
    result.why = "the offered database is no longer there"
    return
  var current = ProjectDb(key: key)
  current.readMeta(main)
  if current.folder.len == 0 or current.folder != offered.folder:
    result.why = "the offered database no longer records " & offered.folder
    return
  case reachAll([current.folder], ReachLimit)[0]
  of rPresent:
    result.why = "the recorded project folder is present"
    return
  of rWaiting, rUnreachable:
    result.why = "the recorded project folder cannot be reached"
    return
  of rGone: discard
  let dest = localDir(config, into)
  try:
    if not fs.moveDbFolder(source, dest, WorkingName, recordsIn):
      result.why = "this project folder has a records database already"
  except CatchableError as e:
    result.why = e.msg
