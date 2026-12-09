## The coordinate-system state: what survey headers say of their unit, the
## library's list, the system chosen for this run or a survey file, and the
## look-ups still to be answered. Session only, except what a project keeps
## of a choice (that write stays with the project).

import std/[options, os, sequtils, sets, strutils, tables]
import ../command, ../crsdef, ../crsjobs, ../crsrows, ../inbox, ../jobs, ../join, ../log
import ../session, ../surveycrs, ../surveyjobs, ../surveyunit

type
  CrsState* = object
    ## The coordinate systems of this run: survey headers, the library's list,
    ## choices, and the look-ups still waiting.
    heads: seq[SurveyHead]
      ## what survey files' headers say of their unit, as read for the
      ## import's window (`ckSurveyUnits`), by the path it named
    headJobs: seq[tuple[job: JobId; path: string]]
      ## the job reading each of `heads` that is not done
    catalog: CrsCatalog
      ## the coordinate systems the library lists, read once (`needCrsCatalog`)
    catalogJob: JobId = NoJob
    runCrs: Option[CrsDef]
      ## the coordinate system for this run: chosen with no project open, never kept, dropped
      ## when a project opens
    crsSerial: int
      ## the number of the last look-up asked for or voided (`ckProjectCrs`, `ckChooseCrs`)
    crsProjectAsk: int
      ## the look-up whose answer the project's (or the run's) system takes; another is stale
    crsFileAsks: Table[string, tuple[ask: int; store: bool; origin: CommandOrigin; job: JobId]]
      ## per survey file, the look-up whose answer its choice takes, whether that
      ## answer is kept on the file's survey copy (a window, or an agent who may keep),
      ## and who asked, so a late refusal uses their words
    crsChoices: ImportCrs
      ## the systems the user chose by hand for survey files in the import's window
    crsChoiceStores: Table[string, bool]
      ## whether the session choice for that path was allowed to be kept when it was made
    unitChoices: ImportUnits
      ## the units the user chose by hand in the import's window
    unitsWarned: string
    unitsSaid: HashSet[string] ## the units said to disagree, once a session
                                 ## the disagreement of the units the loaded files name said last
                                 ## (`unitsDisagree`); "" while they agree
    crsWarned: HashSet[string]
      ## the files (by path) already warned about for stating another coordinate system than
      ## the project's: one warning per file per run
    waiting: seq[string]
      ## the survey files (by path) refused for want of a coordinate system, in the order
      ## refused: the one list the Files window's line reads (`waitingForCrs`). A file leaves
      ## it when a load of it ends otherwise, or the survey is cleared.
    chosen: tuple[ask: int; job: JobId]
      ## the look-up of the one system chosen for the waiting files (`chooseWaiting`) still
      ## to be answered; `ask` 0 for none (a newer one, or Clear survey, makes it stale)
    chosenFor: seq[string] ## the waiting files it is chosen for

  CrsTail* = object
    ## What the caller still does after `takeCrs` has written the coordinate-system
    ## state, in this order: keep a choice on the survey copy, set the project's system,
    ## say `say`, place the underlays again, and load the files that waited.
    keepPath*: string ## the survey file whose choice is kept on its copy; "" when none
    keepDef*: CrsDef ## the system kept with `keepPath`
    setProject*: bool ## the caller writes `m.crsDef` into the open project
    say*: string ## the sentence the caller logs; "" when there is nothing to say
    sev*: Severity ## how `say` is logged
    reopen*: bool ## the caller places the underlays again
    waited*: seq[string]
      ## the waiting survey files the one system was just chosen for in a window: the caller
      ## keeps it on their copies, and loads them together

const CrsLockedWords* = "The project's coordinate system cannot be changed while the " &
  "project has a survey: remove the survey files to change it."
  ## What a change of the project's system is told once a survey is imported.

func heads*(crs: CrsState): lent seq[SurveyHead] {.inline.} =
  ## What survey files' headers say of their unit (`ckSurveyUnits`); `done`
  ## false while a file's job runs.
  crs.heads

func headJobs*(crs: CrsState): lent seq[tuple[job: JobId; path: string]] {.inline.} =
  ## The jobs still reading a survey file's headers, and the path each reads.
  crs.headJobs

func catalog*(crs: CrsState): lent CrsCatalog {.inline.} =
  ## The coordinate systems the library lists: `catIdle` until asked, then
  ## `catLoading`, `catReady`, or `catUnavailable`.
  crs.catalog

func catalogJob*(crs: CrsState): JobId {.inline.} =
  ## The job reading the library's list; `NoJob` when none is.
  crs.catalogJob

func runCrs*(crs: CrsState): lent Option[CrsDef] {.inline.} =
  ## The coordinate system chosen for this run, when no project is open.
  crs.runCrs

func crsSerial*(crs: CrsState): int {.inline.} =
  ## The number of the last look-up asked for or voided.
  crs.crsSerial

func crsChoices*(crs: CrsState): lent ImportCrs {.inline.} =
  ## The systems the user chose by hand for survey files this session.
  crs.crsChoices

func unitChoices*(crs: CrsState): lent ImportUnits {.inline.} =
  ## The units the user chose by hand (`ckChooseUnit`).
  crs.unitChoices

func unitsWarned*(crs: CrsState): lent string {.inline.} =
  ## The disagreement last said; "" while the loaded files' units agree.
  crs.unitsWarned

func waitingForCrs*(crs: CrsState): lent seq[string] {.inline.} =
  ## The survey files refused for want of a coordinate system, in the order refused.
  crs.waiting

proc wantCrs*(crs: var CrsState; paths: openArray[string]) =
  ## Survey files `paths` were refused for want of a system: they wait for one, each once
  ## however often it was refused.
  for path in paths:
    if path notin crs.waiting: crs.waiting.add path

proc unwait*(crs: var CrsState; path: string) =
  ## Survey file `path` waits no more: it loaded, or its load ended for another reason.
  let i = crs.waiting.find(path)
  if i >= 0: crs.waiting.delete(i)

proc forgetPastLimit(crs: var CrsState; path: string; log: var MessageLog) =
  ## The choice for `path` was dropped past `MaxCrsChoices`: forgotten, and said.
  crs.crsChoiceStores.del(path)
  log.add(sevInfo, "project", "The coordinate system chosen for " & path.extractFilename &
    " is forgotten: at most " & $MaxCrsChoices & " survey files keep one.")

proc chooseWaiting*(crs: var CrsState; code: string; files: seq[string]; jobs: var Jobs;
    log: var MessageLog; inbox: var Inbox) =
  ## Choose system...'s OK: `code` is looked up once, on a job; its answer is chosen for
  ## each of `files` (those waiting at the click), and they load together
  ## (`CrsTail.waited`). A system that is not geographic is not chosen, and they wait on.
  ## A newer choice makes this one stale. A window's choice: kept.
  if files.len > 0:
    let why = crsCodeProblem(code)
    if why.len > 0:
      log.add(sevWarning, "project", "The coordinate system \"" & code.shownCode &
        "\" was not chosen: " & why & ".")
    else:
      inc crs.crsSerial
      let job = jobs.submit(JobSpec(title: "Look up " & code.strip, lane: jlInteractive),
        crsCheckWork(code, cfFile, files[0], crs.crsSerial, inbox.poster, geographic = true))
      crs.chosen = (crs.crsSerial, job)
      crs.chosenFor = files

proc takeChosen(crs: var CrsState; m: Msg; log: var MessageLog): CrsTail =
  ## The answer of `chooseWaiting`'s look-up: the system chosen for each of its files, to
  ## load; or why it was not, and they wait on.
  let files = move crs.chosenFor
  crs.chosen = (0, NoJob)
  if m.crsProblem.len > 0:
    log.add(sevWarning, "project", "The coordinate system \"" & m.crsDef.code.shownCode &
      "\" was not chosen: " & m.crsProblem & ".")
  else:
    for path in files:
      let dropped = crs.crsChoices.choose(path, m.crsDef)
      crs.crsChoiceStores[path] = true
      if dropped.len > 0: crs.forgetPastLimit(dropped, log)
    result.waited = files

func surveyHead*(crs: CrsState; path: string): int =
  ## The index in `heads` of what survey file `path`'s headers say; -1 when it
  ## was never asked for.
  for i in 0 ..< crs.heads.len:
    if crs.heads[i].file.path == path: return i
  -1

func fileAsk*(crs: CrsState; path: string): tuple[ask: int; store: bool; origin: CommandOrigin] =
  ## The look-up still waiting for survey file `path`. The default when none is.
  let asked = crs.crsFileAsks.getOrDefault(path)
  (asked.ask, asked.store, asked.origin)

func sameUserCode(a, b: CrsDef): bool =
  ## Whether `a` and `b` are the same system the user chose: the same code, or the same
  ## custom definition.
  if a.code.len > 0 and b.code.len > 0 and not a.custom and not b.custom:
    normalCode(a.code) == normalCode(b.code)
  else:
    a.custom and b.custom and a.wkt.len > 0 and a.wkt == b.wkt

proc dropNotGeographic*(crs: var CrsState; error: string; paths: openArray[string]): seq[string] =
  ## Forgets the user choice the refusal names, and the same choice on the other files of
  ## `paths` (one choice covers an import). The result is every path forgotten, so the caller
  ## drops it from the survey copies. A refusal that is not this one forgets nothing.
  if not refusedNotGeographic(error): return
  var named = ""
  for path in paths:
    let name = path.extractFilename
    if name.len > 0 and error.startsWith(name & " gives latitude"):
      named = path
      break
  if named.len == 0: return
  var kept = CrsDef()
  if not crs.crsChoices.chosenFor(named, kept): return
  for path in paths:
    var other = CrsDef()
    if crs.crsChoices.chosenFor(path, other) and sameUserCode(other, kept):
      crs.crsChoices.forget(path)
      crs.crsFileAsks.del(path)
      crs.crsChoiceStores.del(path)
      result.add path

proc loadEnded*(crs: var CrsState; path, error: string; onMap: bool;
    log: var MessageLog): seq[string] =
  ## A load of survey file `path` made no layer, `error` saying why ("" when cancelled);
  ## the failure is logged. Refused for want of a system, it waits for one, unless it is
  ## `onMap` already: then it is refused in `onMapDatumWords`, as an import refuses it. Else
  ## it waits no more. A refused projected choice is forgotten (`dropNotGeographic`): the
  ## result is the paths forgotten.
  let name = path.extractFilename
  let wants = refusedForCrs(error, name)
  if error.len > 0:
    log.add(sevError, name, cannotLoadWords(path,
      if wants and onMap: onMapDatumWords(name) else: error))
  if wants and not onMap: crs.wantCrs([path])
  else: crs.unwait(path)
  crs.dropNotGeographic(error, [path])

proc forgetChoices*(crs: var CrsState) =
  ## The survey is cleared: every survey file's choice, look-up and wait is forgotten, so a
  ## file loaded again is placed from its headers, or waits again.
  crs.crsChoices = ImportCrs()
  crs.crsChoiceStores.clear()
  crs.crsFileAsks.clear()
  crs.waiting.setLen 0
  crs.chosen = (0, NoJob)
  crs.chosenFor.setLen 0

proc placeOf*(crs: CrsState; path: string; target: Option[CrsDef];
    gridFolders: seq[string] = @[]): FilePlace =
  ## What a job needs to place survey file `path`: `target` (the map's system), `gridFolders`, and the
  ## system the user chose for the file this run (`ckChooseCrs`) as its source. With no
  ## choice the job takes what the file's headers state, and else the target's
  ## (`readSurveyFile`). A file the project keeps is placed with `placeOfSurvey`.
  result = FilePlace(name: path.extractFilename, target: target, gridFolders: gridFolders)
  var chosen = CrsDef()
  if crs.crsChoices.chosenFor(path, chosen):
    result.source = some(SourceCrs(def: chosen, origin: coUser))

proc userChose(crs: CrsState; path: string): Option[SourceCrs] =
  ## The system the user chose for `path` this session; none when they did not.
  var chosen = CrsDef()
  if path.len > 0 and crs.crsChoices.chosenFor(path, chosen):
    result = some(SourceCrs(def: chosen, origin: coUser))

proc storableChose*(crs: CrsState; path: string): Option[SourceCrs] =
  ## The session choice for `path`, when it was allowed to be kept when it was made.
  if path.len == 0 or not crs.crsChoiceStores.getOrDefault(path): return
  result = crs.userChose(path)

proc warnStatedCrs*(crs: var CrsState; s: Session; projectDir: string;
    projectCrs: Option[CrsDef]; log: var MessageLog) =
  ## One warning per file and run when none of the systems the file's headers state (a code
  ## each) is the project's: its coordinates are used as they are. Decided from what the
  ## open job read (`Session.crs`); nothing is read or transformed here.
  if projectDir.len > 0 and projectCrs.isSome and s.crs.epsg > 0 and
      not s.derived and s.path notin crs.crsWarned:
    let target = projectCrs.get
    let stated = "EPSG:" & $s.crs.epsg
    if target.code.len > 0 and normalCode(target.code) != stated and
        not s.crs.others.anyIt("EPSG:" & $it == normalCode(target.code)):
      crs.crsWarned.incl s.path
      func label(name, code: string): string =
        (if name.len > 0: name & " (" & code & ")" else: code)
      log.add(sevWarning, s.name, s.name & "'s headers state " &
        label(s.crs.name, stated) & "; the project is in " & label(target.name, target.code) &
        ". The file's coordinates are used as they are, not transformed.")

proc voidCrsAsks*(crs: var CrsState) =
  ## The run's system dropped and every look-up of the project's system still to be answered
  ## made stale (a project opens or closes, or the system is taken away).
  crs.runCrs = none(CrsDef)
  inc crs.crsSerial
  crs.crsProjectAsk = crs.crsSerial

proc refuseCrs(log: var MessageLog; code, why: string) =
  ## Logs that `code` was not set, and why. Nothing is written.
  log.add(sevWarning, "project", "The coordinate system \"" & code.shownCode &
    "\" was not set: " & why & ".")

proc projectCrs*(crs: var CrsState; cmd: Command; jobs: var Jobs; log: var MessageLog;
    inbox: var Inbox; locked: bool): bool =
  ## The coordinate-system part of `ckProjectCrs` after a read-only project and an agent
  ## below keep have been refused. Returns whether the caller takes the system away.
  if locked:
    log.add(sevWarning, "project", CrsLockedWords)
  elif cmd.crsCode.strip.len > 0:
    let why = crsCodeProblem(cmd.crsCode)
    if why.len > 0: refuseCrs(log, cmd.crsCode, why)
    else:
      inc crs.crsSerial
      crs.crsProjectAsk = crs.crsSerial
      discard jobs.submit(JobSpec(title: "Look up " & cmd.crsCode.strip,
        lane: jlInteractive), crsCheckWork(cmd.crsCode, cfProject, "", crs.crsSerial,
        inbox.poster))
  else:
    crs.voidCrsAsks()
    return true

proc chooseCrs*(crs: var CrsState; cmd: Command; jobs: var Jobs; log: var MessageLog;
    inbox: var Inbox; loaded: bool; lockedWords: string; mayStore: bool): string =
  ## The coordinate-system part of `ckChooseCrs`. Returns the path whose survey copy
  ## loses the choice, when one was stored; "" otherwise. `loaded` and `lockedWords`
  ## are the caller's: a loaded file is refused and nothing is written.
  template ignore(cmd: Command; why: string) =
    log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & why & ".")
  let c = cmd.crsChoice
  if c.path.len == 0: ignore(cmd, "it names no survey file")
  elif loaded:
    log.add(sevWarning, "project", lockedWords)
  elif not c.byHand:
    crs.crsChoices.forget(c.path)
    crs.crsFileAsks.del(c.path)
    crs.crsChoiceStores.del(c.path)
    if mayStore: result = c.path
  elif c.code.strip.len == 0: ignore(cmd, "it names no system")
  else:
    let why = crsCodeProblem(c.code)
    if why.len > 0:
      log.add(sevWarning, "project", "The coordinate system \"" & c.code.shownCode &
        "\" was not chosen for " & c.path.extractFilename & ": " & why & ".")
    else:
      inc crs.crsSerial
      if crs.crsFileAsks.len > 8 * MaxCrsChoices:
        log.add(sevWarning, "project", $crs.crsFileAsks.len & " coordinate system " &
          "look-ups for survey files were still waiting and are dropped (at most " &
          $(8 * MaxCrsChoices) & " wait at once): choose again for any file that shows no system.")
        crs.crsFileAsks.clear()
      let job = jobs.submit(JobSpec(title: "Look up " & c.code.strip, lane: jlInteractive),
        crsCheckWork(c.code, cfFile, c.path, crs.crsSerial, inbox.poster))
      crs.crsFileAsks[c.path] = (crs.crsSerial, mayStore, cmd.origin, job)

proc endFileLookup*(crs: var CrsState; job: JobId) =
  ## Forgets a survey source lookup that ended before it answered.
  for path, asked in crs.crsFileAsks.pairs:
    if job == asked.job:
      crs.crsFileAsks.del(path)
      break

proc takeCrs*(crs: var CrsState; m: Msg; log: var MessageLog; target: Option[CrsDef];
    locked, inProject, loaded: bool; lockedWords: string): CrsTail =
  ## A system the job looked up: the coordinate-system writes. An answer that is not the
  ## latest ask for its target is dropped. One that arrives after that survey file is
  ## loaded is refused and stores nothing. A choice past the limit is forgotten, and said.
  ## The caller keeps a choice on the survey copy, writes the project document, says `say`,
  ## places the underlays again, and loads the files that waited (`waited`).
  result.sev = sevInfo
  let words = m.crsDef.name & " (" & m.crsDef.code & ")"
  case m.crsFor
  of cfFile:
    if crs.chosen.ask != 0 and m.crsAsk == crs.chosen.ask: return crs.takeChosen(m, log)
    let asked = crs.crsFileAsks.getOrDefault(m.crsKey)
    if asked.ask != m.crsAsk: return
    crs.crsFileAsks.del(m.crsKey)
    if m.crsProblem.len > 0:
      log.add(sevWarning, "project", "The coordinate system \"" & m.crsDef.code.shownCode &
        "\" was not chosen for " & m.crsKey.extractFilename & ": " & m.crsProblem & ".")
    elif loaded:
      log.add(sevWarning, "project", lockedWords)
    else:
      let dropped = crs.crsChoices.choose(m.crsKey, m.crsDef)
      crs.crsChoiceStores[m.crsKey] = asked.store
      if asked.store:
        result.keepPath = m.crsKey
        result.keepDef = m.crsDef
      if dropped.len > 0: crs.forgetPastLimit(dropped, log)
  of cfProject:
    if m.crsAsk != crs.crsProjectAsk: return
    if m.crsProblem.len > 0:
      refuseCrs(log, m.crsDef.code, m.crsProblem)
      return
    if locked:
      log.add(sevWarning, "project", CrsLockedWords)
      return
    if target.isSome and target.get.code == m.crsDef.code and target.get.wkt == m.crsDef.wkt:
      log.add(sevInfo, "project", words & " is " & (if inProject: "the project's" else:
        "the run's") & " coordinate system already.")
      return
    if inProject: result.setProject = true
    else: crs.runCrs = some(m.crsDef)
    let unit = unitOfWord(m.crsDef.unit)
    result.say = (if inProject: "The project's coordinate system"
      else: "The coordinate system for this run") & " is now " & words &
      (if unit != suNotGiven: ", in " & $unit else: "") &
      (if inProject: "." else: " (no project is open: for this run only).")
    result.reopen = true

proc followUnits*(crs: var CrsState; log: var MessageLog; words, kind: string) =
  ## Says once in the log when the loaded files' units come to disagree. `words` is
  ## the sentence ("" while they agree); `kind` is the units already said this session.
  if words != crs.unitsWarned:
    crs.unitsWarned = words
    # Once a session for the same units (stepping through files that say the same
    # does not repeat it with another file's name).
    if words.len > 0 and kind notin crs.unitsSaid:
      crs.unitsSaid.incl kind
      log.add(sevWarning, "map", words & ".")

proc needCrsCatalog*(crs: var CrsState; jobs: var Jobs; inbox: var Inbox) =
  ## Asks for the list of coordinate systems: the first call starts the job,
  ## later ones (while it reads, or once it is read) do nothing. After a job
  ## that was cancelled or failed, a later call starts it again; not in a build
  ## with no coordinate library, which says so for good.
  if crs.catalog.status == catIdle or
      (crs.catalog.status == catUnavailable and crs.catalog.retry):
    crs.catalog = CrsCatalog(status: catLoading)
    crs.catalogJob = jobs.submit(JobSpec(title: "List the coordinate systems",
      lane: jlInteractive), crsCatalogWork(inbox.poster))

proc applyCmdSurveyUnits*(crs: var CrsState; cmd: Command; jobs: var Jobs;
    inbox: var Inbox; log: var MessageLog) =
  ## `ckSurveyUnits`: reads the units named in each survey file's headers, one short
  ## job a file. An empty name is ignored.
  template ignore(cmd: Command; why: string) =
    log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & why & ".")
  for f in cmd.unitsOf:
    if f.path.len == 0: ignore(cmd, "a file name was empty")
    elif crs.surveyHead(f.path) < 0 or crs.heads[crs.surveyHead(f.path)].problem.len > 0:
      # A short job each, on a lane of their own: one file on a drive that
      # does not answer holds the lane until it is said not to answer
      # (`StallAfter`), and nothing else.
      let job = jobs.submit(JobSpec(title: "Read the units of " &
        f.path.extractFilename, lane: jlPeeks, reads: @[f.path]),
        surveyHeadWork(f, inbox.poster))
      let i = crs.surveyHead(f.path)
      if i >= 0: crs.heads[i] = SurveyHead(file: f)
      else: crs.heads.add SurveyHead(file: f)
      crs.headJobs.add (job, f.path)

proc endListJob*(crs: var CrsState; job: JobInfo): bool =
  ## Whether `job` was the catalog's or a header read's; then it is let go of. One that ended
  ## without posting (cancelled or failed) leaves the list unavailable, so a later ask tries
  ## again, or its file's headers done with the reason they were not read.
  if job.id == crs.catalogJob:
    crs.catalogJob = NoJob
    if crs.catalog.status == catLoading:
      crs.catalog.status = catUnavailable
      crs.catalog.retry = true
      crs.catalog.reason = if job.state == jsFailed: "the list failed (" & job.error & ")"
        else: "the list was not read (the reading was stopped)"
    return true
  for k, h in crs.headJobs:
    if h.job == job.id:
      let i = crs.surveyHead(h.path)
      if i >= 0 and not crs.heads[i].done:
        crs.heads[i].done = true
        crs.heads[i].problem = if job.state == jsFailed: "its headers cannot be read (" &
          job.error & ")" else: "its headers were not read (the reading was stopped)"
      crs.headJobs.delete(k)
      return true

proc chooseUnit*(crs: var CrsState; c: UnitChoice) =
  ## Records the unit the user chose by hand (`ckChooseUnit`).
  crs.unitChoices.choose(c)

proc storeSurveyHead*(crs: var CrsState; i: int; head: sink SurveyHead) =
  ## Stores the headers read for the file already at `heads[i]`.
  crs.heads[i] = head

proc takeCatalog*(crs: var CrsState; problem: string; retry: bool; rows: sink seq[CrsRow]) =
  ## Stores the catalog the job read, or why it could not.
  if problem.len > 0:
    crs.catalog = CrsCatalog(status: catUnavailable, reason: problem, retry: retry)
  else:
    crs.catalog = CrsCatalog(status: catReady, rows: rows)
