## The jobs of a project (docs/project.md), each off the UI thread: a project
## folder may be on a drive that does not answer, and its survey is large.
##
## - `inspectProjectWork` checks the document, lock and writability before a restart.
##   It leaves the new copy to open the project and keep its lock.
## - `openProjectWork` (interactive lane) takes the lock between programs and reads
##   the project document under that lock. It saves an id when the id field is absent,
##   then looks up the records database, reads the project's window arrangement, and
##   looks at the data folders. With a
##   `NewProject`, it makes the folder, takes its lock before writing the document, and copies in
##   what the program remembers about the files of its data folders.
## - Project imports and updates write to the records database in `projectjobs/surveyimport`.
## - `restoreWork` (background lane) places the held survey from its records
##   database, making the map layers and match geometry in one result (`pnSurvey`).
## - `planWork` (interactive lane) works out a file's join with the project's
##   survey as the import does, from the geometry already made
##   (`mkJoining`): every file opened in a project is matched without the
##   import's window.
## - `lookWork` looks at the data folders again;
##   `unlockWork` lets the lock go.
## - `backupDatabaseWork` (background lane) copies the open project's records
##   database into the project folder as `records.vsdb`, when the user asks.
## - `importDatabaseWork` (background lane) replaces that local database with
##   the folder's copy, when the user asks. It never writes the project folder.
##
## What they find is posted as `mkProject` (`ProjectNews`).

import std/[locks, options, os, sequtils, sets, strutils, sysrand, times]
when not defined(windows):
  from std/posix import ENOENT, ENOTDIR
from command import coAgent, coWindow
import diskio, displaypresets, filesystem, identity, inbox, jobs, layouts, nif, persist, processing,
  project, projectnif, vendormaps
import app/[defaultproject, relaunch]
import projectjobs/[dbtransfer, jobpost, surveyrestore]
from records/projectdbfiles import findGoneDb
export dbtransfer.backupDatabaseWork, dbtransfer.importDatabaseWork, dbtransfer.importCloseAskMs,
  dbtransfer.ImportSwapped, dbtransfer.ImportReopen, dbtransfer.ImportIdle,
  dbtransfer.ImportCloseLeft, dbtransfer.ImportCloseLater, dbtransfer.ClosedMeanwhile,
  dbtransfer.EarlierCloseEnded
export surveyrestore.restoreWork, surveyrestore.planWork

type NewProject* = object
  ## What Project > New project makes.
  name*: string
  data*: seq[string]           ## the data folders, absolute
  arrangement*: string         ## The window arrangement to save, or empty to skip the layout file.
  presets*: seq[DisplayPreset] ## presets selected for the new project, empty to start without any
  processing*: Processing      ## effective plot filters, unfiltered by default

proc lookPlace*(p: ProjectPath; dir: string): PlaceLook =
  ## Where data folder `p` of the project in `dir` is now.
  result = PlaceLook(state: psMissing)
  for c in p.candidates(dir):
    if fs.dirExists(c): return PlaceLook(state: psFound, path: c)

proc lookOriginal*(c: SurveyEntry; dir: string;
    progress: proc (done, total: int64): bool {.gcsafe.} = nil): OriginalLook =
  ## Where survey file `c`'s original is now, and whether its content
  ## changed since it was imported into the project in `dir`: by its size and
  ## the hash of its first and last 64 KiB, and, when those agree but its
  ## modification time moved, by the hash of every byte against its held hash
  ## (read with `progress`, which may raise to stop). A file touched, renamed
  ## or copied with its content as it was has not changed (`confirmed` when
  ## its time moved: the new time is then the one to record); one whose
  ## content differs has, whatever its time says.
  result = OriginalLook(state: osNotFound)
  for path in c.original.candidates(dir):
    if path.len > 0 and fs.fileExists(path):
      try:
        var t: Time
        let id = quickIdentity(path, t)
        result = OriginalLook(state: osAsCopied, path: path, size: id.size, modified: t)
        if id.size != c.size or id.quick != c.quick: result.state = osChanged
        elif t != c.modified and c.full != 0:
          if t == c.changedModified: result.state = osChanged # found so, as it stands now
          elif fullHash(path, progress) != c.full:
            result.state = osChanged # other content between
            result.readChanged = true
          else: result.confirmed = true
        return
      except IOError, OSError:
        discard

proc looks(doc: ProjectDoc; dir: string; folders: var seq[PlaceLook]) =
  for p in doc.data: folders.add lookPlace(p, dir)

proc hostName(): string =
  result = getEnv("HOSTNAME")
  if result.len == 0: result = getEnv("COMPUTERNAME")
  if result.len == 0:
    try: result = fs.readFile("/etc/hostname").strip
    except IOError, OSError: discard

const IgnoredFolderFiles = [".ds_store", "desktop.ini", "thumbs.db"]
  ## the files a file manager leaves in a folder: a folder holding only these
  ## is empty (lower case)

proc isEmptyFolder(dir: string): bool =
  # The lock is already held. Only it and the file manager's files may be present.
  for kind, path in fs.walkDirChecked(dir):
    let name = path.extractFilename
    if kind != pcFile or (cmpPaths(name, LockName) != 0 and
        name.toLowerAscii notin IgnoredFolderFiles): return false
  true

proc newProjectId*(): string =
  ## A random id for a new project: 32 lower-case hexadecimal characters.
  result = newStringOfCap(32)
  for b in urandom(16): result.add toHex(int(b), 2).toLowerAscii

type ProjectCreation = object
  dirs, files: seq[string]
  rootDirs: int ## the prefix of dirs ending at the destination, before its subfolders

proc takeBack(made: ProjectCreation; lockPath: string; lock: var FileLock): seq[string] =
  defer: fs.unlock(lock)
  for i in countdown(made.files.high, 0):
    if not fs.tryRemoveFile(made.files[i]): result.add made.files[i]
  for i in countdown(made.dirs.high, made.rootDirs):
    if not fs.tryRemoveEmptyDir(made.dirs[i]): result.add made.dirs[i]
  if not fs.tryRemoveCreatedLock(lockPath, lock): result.add lockPath
  # The lock's containing folder can only be empty after its entry is gone.
  for i in countdown(made.rootDirs - 1, 0):
    if not fs.tryRemoveEmptyDir(made.dirs[i]): result.add made.dirs[i]

proc makeProjectDir(dir: string; made: var ProjectCreation) =
  var missing = @[dir]
  for parent in parentDirs(dir, inclusive = false):
    if fs.dirExists(parent): break
    missing.add parent
  for i in countdown(missing.high, 0):
    let folder = missing[i]
    if not fs.existsOrCreateDir(folder): made.dirs.add folder

proc checkFolderFree(dir: string) =
  ## Raises when a project is already in `dir` or `dir` is not empty.
  if fs.fileExists(documentOf(dir)):
    raise newException(IOError, "there is a project in " & dir & " already")
  if not isEmptyFolder(dir):
    raise newException(IOError, "the folder " & dir & " is not empty: a project is made in " &
      "an empty folder, or in a new one")

proc makeProject(dir: string; np: NewProject; made: var ProjectCreation): ProjectDoc =
  checkFolderFree(dir) # again under the lock: the folder may have been filled meanwhile
  for part in [VendorFolderName]:
    makeProjectDir(dir.partOf(part), made)
  result = ProjectDoc(id: newProjectId(), name: np.name, created: getTime(),
    displayPresets: np.presets, processing: np.processing)
  for d in np.data:
    if result.data.len < MaxProjectData: result.data.add placeOf(dir, d)
  let doc = documentOf(dir)
  writeWhole(doc, projectDocument(result))
  made.files.add doc
  if np.arrangement.len > 0:
    let layout = dir / ProjectLayoutName
    writeWhole(layout, layoutDocument(Layout(imgui: np.arrangement)))
    made.files.add layout
  for (name, text) in VendorNotes:
    let note = dir.partOf(VendorFolderName) / name
    writeWhole(note, text)
    made.files.add note

proc prepareVendorFolder(dir: string) =
  ## The project's `vendormaps` folder and its notes, made when they are not
  ## there (a project made by an older program); what cannot be made is left,
  ## and nothing says so. Never replaces a file.
  let folder = dir.partOf(VendorFolderName)
  try:
    if not fs.dirExists(folder): fs.createDir(folder)
    for (name, text) in VendorNotes:
      if name == VendorReadmeName and fs.fileExists(folder / "README.md"): continue # one note
      if not fs.fileExists(folder / name): writeWhole(folder / name, text)
  except CatchableError:
    discard

var
  releasing: seq[tuple[id: int; dir: string; lock: FileLock]]
    ## the locks that are to be let go by a job queued but not yet run
  releasingNext = 0
  releasingGuard: Lock

initLock releasingGuard

proc stageRelease*(dir: string; lock: FileLock): int =
  ## Notes that `lock` of the project in `dir` is to be let go by `unlockWork(id)`: a program
  ## that opens that project first lets it go itself, so that a project closed and opened at
  ## once is not found held by the program that has just closed it.
  withLock releasingGuard:
    inc releasingNext
    result = releasingNext
    {.cast(gcsafe).}:
      releasing.add (releasingNext, dir, lock)

proc letGo(id: int; dir: string) =
  ## Lets go the staged lock `id`, or every one staged for `dir` when `id` is 0.
  var mine: seq[FileLock] = @[]
  withLock releasingGuard:
    {.cast(gcsafe).}:
      var kept: seq[tuple[id: int; dir: string; lock: FileLock]] = @[]
      for r in releasing:
        if (id != 0 and r.id == id) or (id == 0 and r.dir == dir): mine.add r.lock
        else: kept.add r
      releasing = kept
  for l in mine.mitems: fs.unlock(l)

proc letGoStaged*() =
  ## Lets go every lock `stageRelease` noted and no job let go yet: at a quit, so that the
  ## program started after it (a project change) finds none of them held.
  var mine: seq[FileLock] = @[]
  withLock releasingGuard:
    {.cast(gcsafe).}:
      for r in releasing: mine.add r.lock
      releasing.setLen 0
  for l in mine.mitems: fs.unlock(l)

func projectRefusal(name, dir, why: string): string =
  let shown = if name.len > 0: name else: untitled(dir)
  "The project " & shown & " (" & dir & "): " & why & "; it was not opened."

proc projectOpenProblem(available: bool; failure: string; version: int; owner: Owner): string =
  if not available and failure.len > 0:
    result = "the project's lock file cannot be opened (" & failure & ")"
  elif not available:
    result = owner.words & " has it open"
  elif version > ProjectVersion:
    result = "a newer viewSEG made it"

proc refusedOpen*(name, dir: string; lock: FileLock; version: int; owner: Owner): string =
  ## The one sentence when the project in `dir` cannot be written; "" when it can.
  ## Names the project and the cause, and ends "it was not opened".
  let reason = projectOpenProblem(lock.locked, lock.failure, version, owner)
  if reason.len > 0: result = projectRefusal(name, dir, reason)

func firstLine(message: string): string =
  for line in splitLines(message):
    return line

proc folderWriteProblem(dir: string; made: var ProjectCreation): string =
  # An old lock file can be writable while the directory denies new files.
  # Use the same exclusive temporary creation as a project layout save.
  var f: File
  try:
    let probe = fs.createTemporary(f, dir / ProjectLayoutName)
    made.files.add probe
    try:
      fs.closeChecked(f, probe)
    finally:
      fs.removeFile(probe)
      discard made.files.pop()
  except IOError, OSError:
    result = firstLine(getCurrentExceptionMsg())

proc projectDocumentExists(path: string): bool =
  ## A missing document is distinct from a document that cannot be inspected.
  try:
    let info = fs.getFileInfo(path)
    result = info.kind in {pcFile, pcLinkToFile} and not info.isSpecial
  except OSError as e:
    when defined(windows):
      let missing = e.errorCode in [2'i32, 3] # ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND
    else:
      let missing = e.errorCode in [ENOENT, ENOTDIR]
    if not missing:
      raise newException(IOError, ProjectFileName & " cannot be read (" & firstLine(e.msg) & ")")

proc giveId(path: string; d: var ProjectDoc) =
  # Save a new id before looking up the project's records database.
  d.id = newProjectId()
  try:
    let (text, problem) = projectDocumentChecked(d)
    if problem.len > 0: raise newException(IOError, problem)
    writeWhole(path, text)
  except CatchableError:
    raise newException(IOError, "the project could not be given an id (" &
      firstLine(getCurrentExceptionMsg()) & ")")

proc readOrMakeProject(ctx: JobContext; dir: string; make, orMake: bool;
    np: NewProject; probe = false; records = ""): ProjectNews =
  result = ProjectNews(dir: dir, kind: pnOpened, created: make)
  var made = ProjectCreation()
  let lockPath = dir / LockName
  {.cast(gcsafe).}:
    try:
      let doc = documentOf(dir)
      if not make:
        let exists = projectDocumentExists(doc)
        result.created = orMake and not exists
        if not exists and not result.created:
          raise newException(IOError, "there is no " & ProjectFileName)
      ctx.setPhase(if result.created: "making the project" else: "reading the project")
      if result.created:
        result.doc.name = np.name
        for d in np.data:
          if realPath(dir).isInside(realPath(d)):
            raise newException(IOError, "it would be inside its data folder " & d &
              ", and data folders are never written to")
        if fs.dirExists(dir): checkFolderFree(dir) # before the lock: a refusal leaves no lock
        else: makeProjectDir(dir, made)
        made.rootDirs = made.dirs.len
      var check: LockProbe
      if not probe:
        letGo(0, dir) # (a close of this project not yet carried out: see `stageRelease`)
        result.lock = fs.lockFile(lockPath, initDuration(), trackCreation = result.created)
        check = LockProbe(available: result.lock.locked, failure: result.lock.failure)
      var idMissing = false
      if not result.created:
        var text = ""
        let why = readDocument(doc, text)
        if why.len > 0: raise newException(IOError, ProjectFileName & " cannot be read (" &
          why & ")")
        let nodes = parseNif(text, ProjectFileName)
        result.doc = readProject(nodes, ProjectFileName, result.problems)
        result.retiredCsv = move(result.doc.retiredCsv)
        # Use the same first project tree as readProject. An unreadable id is still present.
        for node in nodes:
          if node.isTree("project"):
            idMissing = not node.kids.anyIt(it.isTree("id"))
            break
      if probe: check = fs.probeLockFile(lockPath)
      if not check.available:
        try: result.owner = readOwner(fs.readFile(dir / OwnerName))
        except CatchableError: discard
      result.refusal = projectOpenProblem(check.available, check.failure, result.doc.version,
        result.owner)
      if result.refusal.len == 0:
        if result.created: result.doc = makeProject(dir, np, made)
        let why = folderWriteProblem(dir, made)
        if why.len > 0:
          result.refusal = "the project folder cannot be written (" & why & ")"
      if result.doc.name.len == 0: result.doc.name = untitled(dir)
      if result.refusal.len > 0:
        if result.created:
          let left = made.takeBack(lockPath, result.lock)
          if left.len > 0: result.refusal.add "; could not remove " & left.join(", ")
        else:
          fs.unlock(result.lock)
        ctx.setPhase(result.refusal)
        return
      if probe: return
      if idMissing: giveId(doc, result.doc)
      prepareVendorFolder(dir)
      try:
        writeWhole(dir / OwnerName, ownerDocument(Owner(host: hostName(),
          user: getEnv("USER", getEnv("USERNAME")), pid: getCurrentProcessId(),
          since: getTime())))
      except CatchableError:
        discard # a note only
      let layout = dir / ProjectLayoutName
      if fs.fileExists(layout):
        let l = loadLayoutFile(layout)
        if l.found:
          result.layout = l.layout.imgui
          result.windows = l.layout.windows
          result.plots = l.layout.plots
          result.layoutFound = true
        for n in l.notes: result.problems.add n.text
      ctx.setPhase "looking at its folders"
      looks(result.doc, dir, result.folders)
      if records.len > 0: # (not a folder relative to this program's own)
        ctx.setPhase "looking for its records database"
        result.found = findGoneDb(records, result.doc.id, dir)
    except JobCancelledError:
      if result.lock.locked: fs.unlock(result.lock)
      raise
    except CatchableError as e:
      result.failure = firstLine(e.msg)
      if result.created:
        let left = made.takeBack(lockPath, result.lock)
        if left.len > 0: result.failure.add "; could not remove " & left.join(", ")
      else:
        fs.unlock(result.lock)

proc openProjectWork*(dir: string; to: Poster; make = false; np = NewProject();
    writes: ptr DiskIo = nil; orMake = false; records = ""): JobWork {.jobMaker.} =
  ## Opens a project on a job and posts its document and lock. With `make` it locks the
  ## destination and makes the project if the folder is empty. With `orMake` it makes
  ## the project only if there is no project document.
  ## A supplied arrangement is saved with an empty window book during creation.
  ## On a creation failure, removes the new files and empty folders it made and names
  ## any it could not remove in the error. It holds any lock it took through cleanup
  ## and only removes a lock file it made.
  ## With `writes`, it waits for earlier writes, including a fast reopen's project save.
  ## An open that is refused posts the reason and fails the job.
  ## An existing document is read under the project lock. If its id field is absent, a new id
  ## is saved before the records database is looked up. A failed save fails the open and lets
  ## the lock go.
  ## After taking the lock, it removes abandoned survey backups and temporaries.
  ## With `records` (the configuration folder of the records databases), a project opened
  ## with no records database there notes the one of its id whose folder is gone
  ## (`ProjectNews.found`): it is offered, never taken here.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if not make and writes != nil: writes.flush()
    var news = readOrMakeProject(ctx, dir, make, orMake, np, records = records)
    if news.refusal.len > 0:
      news.refusal = projectRefusal(news.doc.name, dir, news.refusal)
    let failure = news.failure & news.refusal
    to.postResult(ctx, news, failure)

func requestedProjectFailure(dir, reason: string): string =
  reason & "\nCannot open the project " & dir & "."

proc inspectProjectWork*(dir: string; to: Poster): JobWork {.jobMaker.} =
  ## Checks whether `dir` can open, including a temporary write in its folder.
  ## Posts `pnInspected` with the problem, or an empty one: a project that cannot be
  ## written gets the one sentence of an open in this program ("The project <name>
  ## (<dir>): <why>; it was not opened."). A problem also fails the job.
  ## A successful check leaves project ownership for the program that opens it.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let inspected = readOrMakeProject(ctx, dir, false, false, NewProject(), probe = true)
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    let failure =
      if inspected.failure.len > 0: requestedProjectFailure(dir, inspected.failure)
      elif inspected.refusal.len > 0: projectRefusal(inspected.doc.name, dir, inspected.refusal)
      else: ""
    to.postResult(ctx, ProjectNews(dir: dir, kind: pnInspected, openProblem: failure), failure)

proc isStartupProject(path, dir, defaultDir: string): bool =
  if dir != path or dir == defaultDir: return true
  try:
    result = projectDocumentExists(documentOf(dir)) or fs.fileExists(dir / LockName)
  except IOError:
    result = true # Opening the project reports the document error.

proc startProjectWork*(request: StartRequest; paths: seq[string]; gap: ProjectGap;
    np: NewProject; keepRefusal: string; to: Poster; records = ""): JobWork {.jobMaker.} =
  ## Classifies startup paths and opens the chosen project on the same job.
  ## On refusal, opens the default and returns the first reason with the result: a
  ## requested project that cannot be written gets the one sentence of an open in this
  ## program ("The project <name> (<dir>): <why>; it was not opened.").
  ## The refusal fails the job even when the default opens.
  ## The opened project's abandoned survey backups and temporaries are removed.
  ## If creation of a new default fails, takes back what it just made and reports any leftovers.
  ## `records` notes a database to offer, as `openProjectWork`'s does.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var classified: seq[StartPath] = @[]
    for path in paths:
      let dir = projectDirOf(path)
      let project = if isStartupProject(path, dir, request.defaultProject): dir else: ""
      classified.add StartPath(path: path, project: project)
    var choice = chooseStartProject(request, classified)
    let asked = choice.dir
    var news = ProjectNews(kind: pnOpened)
    var refusal = ""

    proc tryProject(dir: string; makeDefault: bool; denied: string): ProjectNews =
      if denied.len > 0:
        result = ProjectNews(kind: pnOpened, dir: dir, failure: denied)
      else:
        result = readOrMakeProject(ctx, dir, false, makeDefault, np, records = records)
      if result.failure.len == 0 and result.refusal.len > 0:
        result.failure =
          if makeDefault: gap.failureWords(dir, result.refusal, result.created)
          else: projectRefusal(result.doc.name, dir, result.refusal)
      elif result.failure.len > 0:
        if makeDefault and denied.len == 0:
          result.failure = gap.failureWords(dir, result.failure, result.created)
        else:
          result.failure = requestedProjectFailure(dir, result.failure)

    if asked.len > 0:
      let denied = if choice.by == coAgent: keepRefusal else: ""
      news = tryProject(asked, choice.makeDefault, denied)
      if news.failure.len > 0 and request.defaultProject.len > 0 and
          (not choice.makeDefault or denied.len > 0):
        refusal = news.failure
        choice.by = coWindow
        news = tryProject(request.defaultProject, true, "")
    if news.failure.len > 0 and refusal.len > 0:
      news.failure = refusal & "\n\n" & news.failure
      refusal = ""
    let failure = news.failure & refusal
    news.startup = some(StartProjectNews(files: move choice.files, quiet: choice.quiet,
      useOrigin: choice.by != coWindow, refusal: move refusal))
    to.postResult(ctx, news, failure)

proc lookWork*(dir: string; doc: ProjectDoc; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that looks at the data folders of the project in
  ## `dir` again (`pnLooked`).
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnLooked)
    {.cast(gcsafe).}:
      looks(doc, dir, news.folders)
    to.post(ctx.id, news)

func latestSurveyOriginals*(files: openArray[SurveyEntry]): seq[bool] =
  ## Marks just the latest reading of each original in the held list's import order.
  result = newSeq[bool](files.len)
  var seen = initHashSet[(string, string)]()
  for i in countdown(files.high, 0):
    let original = files[i].original
    result[i] = not seen.containsOrIncl((original.absolute, original.path))

proc originalsWork*(dir: string; files: seq[SurveyEntry]; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job (the originals' own lane) that looks at the survey
  ## originals of the project in `dir` (`pnOriginals`): their size and ends,
  ## and, when their time moved, every byte against the held hash, with
  ## progress. The last reading of each original is the one checked for Update.
  ## A cancel stops the check between files and within a file.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnOriginals)
    {.cast(gcsafe).}:
      let latest = latestSurveyOriginals(files)
      for i, c in files:
        ctx.setPhase "looking at " & c.original.displayName
        if not ctx.progress(i, files.len): raise newException(JobCancelledError, "cancelled")
        if not latest[i] or c.original.path.startsWith("survey/made/"):
          news.originals.add OriginalLook(state: osAsCopied)
        else: news.originals.add lookOriginal(c, dir, proc (done, total: int64): bool =
          if not ctx.progress(done, total): raise newException(JobCancelledError, "cancelled")
          true)
    discard ctx.progress(files.len, files.len)
    to.post(ctx.id, news)

proc unlockWork*(id: int): JobWork {.jobMaker.} =
  ## The work of a job that lets a project's lock go (a close on a share
  ## may take a moment); nothing when the program that opens the project has done it.
  result = proc (ctx: JobContext) {.gcsafe.} =
    letGo(id, "")
