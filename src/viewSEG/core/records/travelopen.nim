## Opening a project's records database by the decision of `traveldecide`: the file steps
## between the working copy kept on this computer and the copy fetched from the project
## folder. It runs on the records thread only (a `Database` is never shared) and touches
## only local files, all in the project's key folder (`travelnames.localDir`): the fetched
## copy was brought there by the caller, and nothing here opens, creates, renames or
## removes anything in the project folder itself.
##
## Every move, copy and removal of a `.vsdb` file goes through the closed-file calls of
## `fs`, with no connection of ours open on it. A working copy is never removed: it is set
## aside (renamed within its folder, to a name nothing holds) before anything takes its
## place. Each step either happens whole or not at all, so a failure leaves the state
## before it or the one after it:
##
## - a file taken from the fetched copy is a rename that never replaces: the working copy
##   is where it was, or the fetched copy is in its place;
## - a working copy is set aside first. When that fails, the working copy stays where it is
##   and is used unchanged, nothing is taken, and nothing is written back until the project
##   folder is read again. When it cannot be used at all (its meta is unreadable) the records
##   live for the session only;
## - when the fetched copy cannot then be taken, the working copy is put back (a rename the
##   other way). When that fails too the set-aside file holds the work, and the next open
##   takes the folder copy by the first row of the table.
##
## The folder file that is damaged, not this program's or another project's is NOT renamed
## here: the status carries the name it is to take (`TravelStatus.folderAside`) and the words
## to say once that was done (`afterWords`); until then the write-back is blocked.

import std/[algorithm, os, strutils, times]
import ../filesystem
import ../store/db
import ./[queries, schema, storeprotocol, traveldecide, travelnames, travelstore]

type
  TravelOpen* = object
    ## What the open came to: the connection (open when `state` is ready or read-only), its
    ## path, and what to tell.
    db*: Database
    state*: StoreState
    path*: string ## the file the connection is on, or the working copy's name
    why*: string ## `ssUnavailable`: the reason
    view*: string ## a read-only view file made for this open, to be removed at its close
    travel*: TravelStatus

  LocalKind = enum
    lrAbsent     ## no working copy
    lrOk         ## open and readable
    lrCannotOpen ## it could not be opened or read
    lrBadMeta    ## it opened, but a meta row is unreadable or names another project

  Prep = object
    ## What was read before the decision.
    kind: LocalKind
    db: Database ## open when `kind` is `lrOk` or `lrBadMeta`
    local: LocalInfo
    why: string
    reading: CopyReading
    folder: FolderInfo

const
  StaleKinds = ["incoming-", "outgoing-"]
  Sides = ["", "-wal", "-shm", "-journal"]
  StaleIncoming = initDuration(minutes = 10)
    ## A fetched copy of another run is swept only when it is this old: a program that is
    ## fetching right now (its copy is made into the view in a moment) is left alone.

proc nowNs(): int64 =
  let t = getTime()
  t.toUnix * 1_000_000_000'i64 + int64(t.nanosecond)

func cleanWord(s: string): string =
  ## `s` as a meta word: no control characters, at most 4096 bytes.
  for c in s:
    if result.len < 4096 and c >= ' ' and c != '\x7f':
      result.add c

func workingPath(spec: TravelSpec): string =
  spec.keyFolder / WorkingName

proc freeAside(keyFolder: string): string =
  ## A name for a working copy to be set aside by: `aside-<time>.vsdb`, the next second on
  ## when that is taken (the rename itself never replaces).
  let t = getTime().toUnix
  for i in 0 ..< 120:
    let name = keyFolder / asideNameAt(t + i)
    if not fs.fileExists(name) and not fs.fileExists(name & "-wal"):
      return name
  keyFolder / asideNameAt(t)

proc damagedName(folder: string): string =
  ## The name an unusable file in the project folder is to take.
  let t = asideNameAt(getTime().toUnix)
  folder / ("damaged-" & t["aside-".len .. ^1])

proc statusOf(d: OpenDecision; wb: WriteBack): TravelStatus =
  TravelStatus(decided: true, outcome: d.outcome, row: d.row, severity: d.severity,
    words: d.words, writeBack: wb, confirmPending: d.confirmPending,
    expectAbsent: d.expectAbsent, offerImport: d.offerImport)

func writeBackOf(o: OpenOutcome): WriteBack =
  case o
  of ooNewEmpty, ooTakeFolder, ooSetAsideTakeFolder, ooUseLocal: wbNormal
  of ooUseLocalWriteBack: wbAtOnce
  of ooUseLocalHold: wbHeld
  of ooAsideFolderNewEmpty, ooAsideFolderUseLocal: wbBlocked
  of ooSessionOnly, ooReadOnlyLocal, ooReadOnlyView, ooReadOnlySession: wbNever

func reasonWords(spec: TravelSpec; p: Prep): string =
  ## Why the folder copy was not good, for the cases the decision names only in general.
  if spec.fetchError.len > 0:
    " The fetch failed: " & spec.fetchError & "."
  elif p.reading.problem notin {cpGood, cpAbsent} and p.reading.words.len > 0:
    " (" & p.reading.words & ".)"
  else:
    ""

proc sessionOnly(r: var TravelOpen; words: string; severity = svWarning; row = 0) =
  ## Nothing is opened: the records live for this run only.
  r.state = ssUnavailable
  r.why = words
  r.travel = TravelStatus(decided: true, outcome: ooSessionOnly, row: row,
    severity: severity, words: words, writeBack: wbNever)

# ------------------------------------------------------------------ reading ---

proc readLocal(spec: TravelSpec; busyMs: int): Prep =
  ## Opens the working copy, when there is one, and reads its meta. The connection stays
  ## open for the steps that use it.
  result.local = LocalInfo(projectId: spec.projectId)
  let work = workingPath(spec)
  if spec.keyFolder.len == 0 or not fs.fileExists(work):
    return
  result.local.present = true
  try:
    result.db = db.open(work, RecordsAppId, Migrations,
      if spec.writable: dmReadWrite else: dmReadOnly, busyMs)
  except CatchableError as e:
    result.kind = lrCannotOpen
    result.why = e.msg
    return
  try:
    let m = result.db.readTravelMeta
    if m.unreadable != {}:
      result.kind = lrBadMeta
      result.why = "a row of its meta cannot be read"
    elif m.projectId.len > 0 and spec.projectId.len > 0 and m.projectId != spec.projectId:
      result.kind = lrBadMeta
      result.why = "its meta names another project"
    else:
      result.local.readable = true
      result.local.changeSeq = result.db.currentSeq
      result.local.writtenSeq = m.writtenSeq
      result.local.pendingSeq = m.pendingSeq
      result.local.baseCopyId = m.baseCopyId
      result.local.baseGeneration = m.baseGeneration
      result.local.pendingCopyId = m.pendingCopyId
      result.kind = lrOk
  except CatchableError as e:
    result.kind = lrCannotOpen
    result.why = e.msg
  if result.kind in {lrCannotOpen, lrBadMeta} and not spec.writable:
    result.kind = lrCannotOpen # a read-only open cannot set anything aside
  if result.kind == lrCannotOpen and result.db.isOpen:
    result.db.close()

proc readFolder(spec: TravelSpec; p: var Prep) =
  ## The folder copy as the caller fetched it.
  if spec.fetchError.len > 0:
    p.folder = FolderInfo(kind: fkReadFailed)
  elif spec.incoming.len == 0:
    p.folder = FolderInfo(kind: fkNone)
  else:
    p.reading = inspectCopy(spec.incoming, spec.projectId)
    p.folder = p.reading.info

# ------------------------------------------------------------------ file steps ---

proc setAside(spec: TravelSpec; p: var Prep; aside: string; why: string): string =
  ## Closes the working copy and renames it to `aside`; "" when done, else why not (the
  ## working copy is then where it was, closed). A note of when and why goes into the
  ## set-aside file afterwards, when it can be written.
  if p.db.isOpen:
    p.db.close()
  try:
    discard fs.setAsideClosedDb(workingPath(spec), aside)
  except CatchableError as e:
    return "cannot set the records aside at " & aside & ": " & e.msg
  try:
    var a = db.open(aside, RecordsAppId, Migrations, dmReadWrite, 5000)
    try:
      a.writeAsideNote(AsideNote(at: nowNs(), why: why))
    finally:
      a.close()
  except CatchableError:
    discard # the file is kept either way; the note is a help, not the record
  ""

proc leftoverWords(spec: TravelSpec): string =
  ## What to tell when a `-wal` or `-journal` file with content lies beside a working copy
  ## that is not there: nothing can be made or put in that place until it is moved away.
  ## "" when there is no such file.
  let work = workingPath(spec)
  for side in ["-journal", "-wal"]:
    let path = work & side
    var inTheWay = false
    try:
      inTheWay = fs.fileExists(path) and fs.getFileSize(path) > 0
    except OSError:
      inTheWay = true
    if inTheWay:
      return "A leftover " & (if side == "-wal": "write-ahead log" else: "journal") &
        " file (" & path.extractFilename & ") is in the way of this project's records; " &
        "move it out of " & spec.keyFolder & " and open the project again. Records are " &
        "kept for this session only."

proc putBack(spec: TravelSpec; aside: string): bool =
  ## Undoes a set-aside after a failed take.
  try:
    discard fs.setAsideClosedDb(aside, workingPath(spec))
    result = true
  except CatchableError:
    result = false

proc reopen(spec: TravelSpec; busyMs: int; mode: DatabaseMode): Database =
  db.open(workingPath(spec), RecordsAppId, Migrations, mode, busyMs)

proc stamp(c: Database; spec: TravelSpec; d: OpenDecision; f: FolderInfo; taken: bool;
    identityOnly = false) =
  ## Writes the working meta: who the database belongs to, and where it stands against the
  ## project folder's copy. Raises `StoreError` (nothing written) when it cannot.
  var m = c.readTravelMeta
  if m.unreadable != {}:
    raise newException(StoreError, "the meta of the working copy cannot be read")
  let base = cleanWord(spec.incomingStamp)
  m.projectId = spec.projectId
  m.projectFolder = spec.folder
  m.projectName = spec.name
  m.lastOpenedAt = nowNs()
  if identityOnly:
    discard
  elif taken:
    m = TravelMeta(projectId: spec.projectId, projectFolder: spec.folder,
      projectName: spec.name, lastOpenedAt: m.lastOpenedAt, baseCopyId: f.copyId,
      baseGeneration: f.generation, baseStamp: base, writtenSeq: c.currentSeq)
  elif d.confirmPending:
    m.baseCopyId = m.pendingCopyId
    m.baseGeneration = f.generation
    m.baseStamp = base
    m.writtenSeq = m.pendingSeq
    m.pendingCopyId = ""
    m.pendingSeq = 0
  elif d.outcome in {ooUseLocal, ooUseLocalWriteBack} and f.kind == fkReadable and
      m.baseCopyId.len > 0 and f.copyId == m.baseCopyId:
    m.baseGeneration = f.generation # the same copy, as it reads now
    m.baseStamp = base
  c.transaction: # not `writing`: a meta write is not an edit
    c.writeTravelMeta(m)

proc take(spec: TravelSpec; busyMs: int; d: OpenDecision; f: FolderInfo): string =
  ## The fetched copy becomes the working copy, with one commit point: its working meta
  ## (the base is itself) is written into the fetched copy, which is closed cleanly, and
  ## then it is renamed into the working copy's place (a rename that never replaces). Before
  ## the rename the working copy is as it was, and the fetched copy is only a file to sweep;
  ## after it the working copy is based on the project folder's copy. "" when done.
  if spec.incoming.parentDir != spec.keyFolder:
    # never write into a file that is not this project's local copy (nothing is opened)
    return "cannot take the folder's records: the fetched copy is not in this project's " &
      "local folder"
  try:
    var c = db.open(spec.incoming, RecordsAppId, Migrations, dmReadWrite, busyMs)
    try:
      c.stamp(spec, d, f, true)
    finally:
      c.close()
    discard fs.setAsideClosedDb(spec.incoming, workingPath(spec))
  except CatchableError as e:
    let left = leftoverWords(spec)
    result = if left.len > 0: left else: "cannot take the project folder's records: " & e.msg

proc removeStale(keyFolder: string) =
  ## Removes the fetched copies and snapshots (and their side files) a run left in the key
  ## folder. Only the program that holds the project's lock calls this. Fetched copies of
  ## other runs go only when older than `StaleIncoming`. Nothing else is touched: not the
  ## working copy, not a set-aside file, not a read-only view.
  var names: seq[string] = @[]
  try:
    for kind, name in fs.walkDir(keyFolder, relative = true):
      if kind == pcFile:
        for prefix in StaleKinds:
          if name.startsWith(prefix):
            names.add name
  except OSError:
    return
  let own = incomingName(getCurrentProcessId())
  for name in names:
    var stale = false
    for side in Sides:
      stale = stale or name.endsWith(".vsdb" & side)
    if stale and name.startsWith("incoming-") and not name.startsWith(own):
      # another run's: only when it has lain there a while (that run may be fetching now)
      try:
        stale = getTime() - fs.getLastModificationTime(keyFolder / name) > StaleIncoming
      except OSError:
        stale = false
    if stale:
      try:
        fs.removeClosedDb(keyFolder / name)
      except CatchableError:
        discard # left for the next open

proc removeOwn(path: string) =
  ## Removes the fetched copy this open was given and did not use.
  if path.len > 0:
    for side in Sides:
      try:
        fs.removeClosedDb(path & side)
      except CatchableError:
        discard

# -------------------------------------------------------------------- writable ---

proc finish(r: var TravelOpen; spec: TravelSpec; busyMs: int; d: OpenDecision; f: FolderInfo;
    taken: bool; identityOnly = false) =
  ## Opens the working copy (when it is not open) and writes its meta. `taken`: the copy was
  ## taken from the project folder and carries its meta already.
  try:
    if not r.db.isOpen:
      r.db = reopen(spec, busyMs, dmReadWrite)
    if not taken: # (a taken copy carries its meta since before it was renamed)
      r.db.stamp(spec, d, f, false, identityOnly)
    r.state = ssReady
  except CatchableError as e:
    if r.db.isOpen:
      r.db.close()
    r.state = ssUnavailable
    let left = leftoverWords(spec)
    r.why = if left.len > 0: left
      else: "the records of this project could not be opened: " & e.msg
    if r.travel.asidePath.len > 0:
      r.why.add " The records of this computer are kept at " & r.travel.asidePath & "."
    r.travel.outcome = ooSessionOnly
    r.travel.writeBack = wbNever
    r.travel.severity = svWarning
    r.travel.words = r.why

proc heldAsIs(r: var TravelOpen; spec: TravelSpec; p: var Prep; busyMs: int;
    d: OpenDecision; why: string) =
  ## The working copy could not be set aside, or the folder copy not taken after that and the
  ## working copy was put back: it is used as it is and nothing is written back.
  r.travel.outcome = ooUseLocalHold
  r.travel.row = 0
  r.travel.writeBack = wbHeld
  r.travel.severity = svWarning
  r.travel.asidePath = ""
  r.travel.offerImport = false
  r.travel.words = "The project folder's records could not be taken (" & why & "). The " &
    "records on this computer are used unchanged, and nothing is written into the " &
    "project folder until it is opened again."
  r.finish(spec, busyMs, d, p.folder, false, identityOnly = true)

proc openWritable(r: var TravelOpen; spec: TravelSpec; busyMs: int) =
  var p = readLocal(spec, busyMs)
  var lead = ""
  let asideL = if spec.keyFolder.len > 0: freeAside(spec.keyFolder) else: ""
  if p.kind == lrBadMeta:
    # the working copy cannot be trusted whole: set it aside, and go on as with none
    let failed = setAside(spec, p, asideL, "the meta of the working copy was unreadable: " &
      p.why)
    if failed.len > 0:
      sessionOnly(r, "The records kept on this computer for this project could not be " &
        "used and could not be set aside (" & failed & "). They were not changed. Records " &
        "made now are kept for this session only.")
      return
    lead = "The records kept on this computer for this project were unreadable and are " &
      "kept at " & asideL & ". "
    p = Prep(local: LocalInfo(projectId: spec.projectId))
  p.local.asidePath = asideL
  readFolder(spec, p)
  p.folder.asidePath = if spec.folder.len > 0: damagedName(spec.folder) else: ""
  var d: OpenDecision
  try:
    d = decideOpen(p.local, p.folder, true)
  except ValueError as e:
    sessionOnly(r, "The records of this project could not be opened: " & e.msg)
    return
  if spec.keyFolder.len == 0 and d.outcome != ooSessionOnly:
    sessionOnly(r, "This project has no folder for its records, so they are kept for " &
      "this session only.")
    return
  r.path = workingPath(spec)
  r.travel = statusOf(d, writeBackOf(d.outcome))
  r.travel.words = lead & d.words
  if lead.len > 0:
    r.travel.asidePath = asideL
    if r.travel.severity == svNone:
      r.travel.severity = svWarning
  if d.outcome in {ooAsideFolderNewEmpty, ooAsideFolderUseLocal}:
    # the file in the project folder is left alone (it is not ours to touch from here)
    r.travel.folderAside = p.folder.asidePath
    r.travel.afterWords = lead & d.words
    r.travel.words = lead & "The records file in the project folder is damaged, is not " &
      "one of this program's, or belongs to another project. It was not changed, and " &
      "nothing is written into the project folder while it is there." &
      reasonWords(spec, p) & (if d.outcome == ooAsideFolderNewEmpty:
      " New records are started on this computer." else:
      " The records on this computer are used.")
  elif d.outcome in {ooSessionOnly, ooUseLocalHold} and d.words.len > 0:
    r.travel.words = lead & d.words & reasonWords(spec, p)
  case d.outcome
  of ooSessionOnly:
    r.state = ssUnavailable
    r.why = r.travel.words
    if p.db.isOpen:
      p.db.close()
  of ooNewEmpty, ooAsideFolderNewEmpty:
    try:
      fs.createDir(spec.keyFolder)
    except CatchableError as e:
      sessionOnly(r, "The folder for this project's records could not be made: " & e.msg)
      return
    r.finish(spec, busyMs, d, p.folder, false)
  of ooTakeFolder:
    let failed = take(spec, busyMs, d, p.folder)
    if failed.len > 0:
      sessionOnly(r, failed & (if not failed.endsWith("only."):
        ". Records made now are kept for this session only." else: ""))
      return
    r.finish(spec, busyMs, d, p.folder, true)
  of ooSetAsideTakeFolder:
    let failed = setAside(spec, p, asideL, d.words)
    if failed.len > 0:
      r.heldAsIs(spec, p, busyMs, d, failed)
    else:
      r.travel.asidePath = asideL
      let notTaken = take(spec, busyMs, d, p.folder)
      if notTaken.len == 0:
        r.finish(spec, busyMs, d, p.folder, true)
      elif putBack(spec, asideL):
        r.travel.asidePath = ""
        r.heldAsIs(spec, p, busyMs, d, notTaken)
      else:
        sessionOnly(r, notTaken & ". The records of this computer are kept at " & asideL &
          ". Records made now are kept for this session only.")
        r.travel.asidePath = asideL
        return
  of ooUseLocal, ooUseLocalWriteBack, ooUseLocalHold, ooAsideFolderUseLocal:
    r.db = move p.db
    r.finish(spec, busyMs, d, p.folder, false)
  of ooReadOnlyLocal, ooReadOnlyView, ooReadOnlySession:
    doAssert false, "a writable project has no read-only outcome"
  if spec.keyFolder.len > 0:
    removeOwn(spec.incoming)
    removeStale(spec.keyFolder)

# ------------------------------------------------------------------- read-only ---

proc openReadOnly(r: var TravelOpen; spec: TravelSpec; busyMs: int) =
  if spec.keyFolder.len == 0:
    # no folder to keep a view in: no records, whatever was fetched
    let d = decideOpen(LocalInfo(projectId: spec.projectId), FolderInfo(kind: fkNone), false)
    r.travel = statusOf(d, wbNever)
    r.state = ssUnavailable
    r.why = d.words
    return
  var p = readLocal(spec, busyMs)
  readFolder(spec, p)
  var d: OpenDecision
  try:
    d = decideOpen(p.local, p.folder, false)
  except ValueError as e:
    sessionOnly(r, "The records of this project could not be opened: " & e.msg)
    return
  r.path = workingPath(spec)
  r.travel = statusOf(d, wbNever)
  case d.outcome
  of ooReadOnlyLocal:
    r.db = move p.db
    r.state = ssReadOnly
  of ooReadOnlyView:
    if p.db.isOpen:
      p.db.close()
    let view = spec.keyFolder / viewName(getCurrentProcessId())
    try:
      removeOwn(view) # a file of an earlier run of this name is only a copy of the folder's
      discard fs.setAsideClosedDb(spec.incoming, view)
      r.db = db.open(view, RecordsAppId, Migrations, dmReadOnly, busyMs)
      r.state = ssReadOnly
      r.path = view
      r.view = view
    except CatchableError as e:
      sessionOnly(r, "The records in the project folder could not be shown (" & e.msg &
        "). There are no records to show for this project.", svInfo, 2)
  of ooReadOnlySession:
    r.state = ssUnavailable
    r.why = d.words
  else:
    doAssert false, "a read-only project has only read-only outcomes"
  if r.state != ssReadOnly or r.view.len == 0:
    removeOwn(spec.incoming) # the fetched copy was not made into the view

func utcWords(unix: int64): string =
  let c = civilTime(unix)
  intToStr(c.year, 4) & "-" & intToStr(c.month, 2) & "-" & intToStr(c.day, 2) & " " &
    intToStr(c.hour, 2) & ":" & intToStr(c.minute, 2) & " UTC"

proc announceAsides(r: var TravelOpen; keyFolder: string) =
  ## Names every set-aside file of the key folder the user was not yet told of, in the words
  ## of this open (with `offerImport` set), and marks it told. The open that made one
  ## announces it here as well as any left by an earlier run (a crash between the rename and
  ## the note leaves a file with no note: it is announced from its name and time). A file
  ## whose mark cannot be written is announced again at the next open.
  var found: seq[string] = @[]
  try:
    for kind, name in fs.walkDir(keyFolder, relative = true):
      if kind == pcFile and name.startsWith("aside-") and name.endsWith(".vsdb"):
        found.add name
  except OSError:
    return
  found.sort()
  for name in found:
    let path = keyFolder / name
    var note = AsideNote()
    var a: Database
    var marked = false
    try:
      a = db.open(path, RecordsAppId, Migrations, dmReadWrite, 5000)
      note = a.readAsideNote
      marked = note.told
    except CatchableError:
      discard # announced from its name
    if not marked:
      var at = if note.at > 0: note.at div 1_000_000_000 else: 0'i64
      if at == 0:
        try:
          at = fs.getLastModificationTime(path).toUnix
        except OSError:
          discard
      if path notin r.travel.words:
        let sentence = "Records of this computer" &
          (if at > 0: " from " & utcWords(at) else: "") & " are kept at " & path & "."
        r.travel.words = (if r.travel.words.len > 0: r.travel.words & " " else: "") & sentence
      r.travel.offerImport = true
      if r.travel.severity == svNone:
        r.travel.severity = svWarning
      if r.state == ssUnavailable:
        r.why = r.travel.words
      if a.isOpen:
        try:
          a.markAsideTold()
        except CatchableError:
          discard # told again next time
    if a.isOpen:
      a.close()

proc openProject*(spec: TravelSpec; busyMs: int): TravelOpen =
  ## Opens the records of a project as the decision table says (see `traveldecide`) and
  ## gives the connection and what to tell. Never raises: a failure is a state of its own
  ## (`ssUnavailable`, the words in `why`) with the files in the state before the failed
  ## step, or after it.
  try:
    if spec.writable:
      openWritable(result, spec, busyMs)
    else:
      openReadOnly(result, spec, busyMs)
  except CatchableError as e:
    if result.db.isOpen:
      result.db.close()
    sessionOnly(result, "The records of this project could not be opened: " & e.msg)
  if spec.writable and spec.keyFolder.len > 0 and fs.dirExists(spec.keyFolder):
    announceAsides(result, spec.keyFolder)
