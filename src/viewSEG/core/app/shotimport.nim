## The shot-log import's merge into the project's shot table, and its question.
##
## An import read on its worker (`shotlogjobs.importShotLog`) is staged here with the
## store it goes to. A job asks the store's plan (`planShotMerge`); nothing is written
## yet, and the database is not held while the question is open. That plan is not
## ordered writing work: a project change or a quit does not ask about it. The merge
## is: while it runs they ask once, naming the import of the log. When the table holds
## times the file lacks, the user answers Remove, Keep or Cancel (`answer`); a file that
## only grows the table is merged at once. The answer is bound to the staged input and
## the table's revision (`answerShotPlan`); when the merge finds the table changed, the
## question is asked again for the table as it is (or the merge goes on, when nothing is
## missing any more). An import staged with its own answer (an agent's `logAnswer`)
## is not asked: that answer is taken at the question, every time it is asked, and
## Messages says how many shots it removes or keeps. Without one, an agent's import
## waits for the user's answer like any other: the question and the outcome are in
## Messages.
##
## One import is in hand at a time; one read while another waits is staged after it.
## A cancel, a refusal or a failed ask writes nothing and leaves the table's revision
## as it was. `drop` forgets every import, with its jobs, when the project or its
## database goes.
##
## A menu import (`review`) is held at its column map before any plan or no-time
## refusal, unless the project's last map fits the file and already has GPSTB or
## Time (UTC): that one goes on, and the caller says the columns were remembered.
## Apply accepts the map; a different one is parsed again from the text already
## read. Cancel discards the staged file. An import that does not ask for the map
## (an agent's) is refused at once when the map it used has no time.

import std/[options, strutils]
import ../[command, jobs, log, shotlog, shotlogjobs]
import shotcalls
import shottable
import ../records/[jobqueries, storeprotocol, storethread]

type
  ImportStep = enum
    isPlan    ## the plan is being asked
    isAsk     ## the user is asked
    isMerge   ## the merge is being asked
    isMap     ## the column map is shown; nothing is asked of the store
    isReparse ## the held text is parsed again with the accepted map

  StoreSinkObj {.acyclic.} = object of RootObj
    ## What a job's ask brought back; filled on the worker, read after the job ended.
    ## The submitter keeps it alive until that job's work is back (`holdRef`).
    ok: bool
    why: string
    plan: ShotMergePlan
    merge: ShotMerge
  StoreSink = ref StoreSinkObj

  Staged = object
    read: ShotLogJobResult ## the read, with its staged input; the loaded log at commit
    name, source: string
    access: RecordsAccess
    held: string           ## the records file the jobs need to themselves
    step: ImportStep
    plan: ShotMergePlan
    asked: int             ## the question's number while `step` is `isAsk`
    review: int            ## the map dialog's number while `step` is `isMap`
    job: JobId = NoJob
    sink: StoreSink
    parsed: ShotLogSink    ## the re-parse, while `step` is `isReparse`
    answer: Option[ShotImportAnswer]
      ## the import's own answer to the question (remove or keep); none asks the user
    calls: ShotCallSource  ## where the merge's worker finds a moved shot's calls and the
                           ## survey join that places them; held until that job's work is back

  ShotImport* = object
    ## Shot-log imports between their read and their commit: the first is in hand,
    ## the others wait for it.
    staged: seq[Staged]
    asks: int ## questions asked so far; numbers them
    reviews: int ## map dialogs shown so far; numbers them

  ShotQuestion* = object
    ## The question open, if any: `asked` is 0 when there is none.
    asked*: int   ## pass it back with the answer (`ckAnswerShotImport.shotAsked`)
    name*: string ## the shot log's name
    missing*: int ## shots of the table the file lacks

  ShotImported* = object
    ## An import whose merge committed: what the caller loads as the shot log.
    name*, source*: string
    read*: ShotLogJobResult
    left*: seq[ShotDuplicate] ## the rows left out for a time the file held twice

  MapOffer* = object
    ## The column map open for a menu import, before any plan or write.
    ## `open` is false when there is none.
    open*: bool
    review*: int ## pass it back with the accept or the drop (`logReview`)
    name*: string ## the shot log's name
    map*: ShotLogMap
    log*: ShotLog ## the file as read; nil when `open` is false

const LogSource = "shot log"

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

func importQuestion*(name: string; missing: int): string =
  ## What the question asks about `missing` shots of the table that file `name` lacks.
  plural(missing, "shot", "shots") & " of the shot table " &
    (if missing == 1: "is" else: "are") & " not in " & name &
    ": remove them with their results, or keep them?"

proc importSummary*(name: string; m: ShotMerge): string =
  ## The message of a committed import: new and total shots, those removed, the rows
  ## skipped for an unreadable time and the first time the file holds twice.
  result = name & " imported into the shot table: " & $m.added & " new, " & $m.total &
    " total"
  if m.removed > 0: result.add ", " & $m.removed & " removed"
  result.add "."
  if m.unreadable > 0:
    result.add " " & plural(m.unreadable, "row was", "rows were") &
      " skipped: the time could not be read."
  if m.duplicates.len > 0: result.add " " & leftOutWords(m.duplicates)

proc askWork(access: RecordsAccess; input: ptr ShotInput; remove: bool; plan: ShotMergePlan;
    merge: bool; sink: ptr StoreSinkObj; src: ShotCallReader): JobWork {.jobMaker.} =
  ## The plan, or the merge with the answer `remove` to `plan`, asked of `access.store`,
  ## into `sink` (not nil). `input` (not nil) is that address: the work reads it and
  ## does not change it. The caller keeps both alive until the work is back
  ## (`holdRef`). The input is copied here, on the worker. A cancel before the ask
  ## sends nothing. The step is named so the Jobs window shows which ask is in hand.
  ## A merge that moves measured shots' counts is asked again with their calls, found
  ## here in `src` and placed on the stored grid by its survey join (`callsWithFold`).
  let into = sink
  let rows = input
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled: return
    ctx.setPhase(if merge: "merging the shot log into the shot table"
                 else: "comparing the shot log with the shot table")
    var calls = ShotCallSet()
    var rounds = 0
    var asking = true
    while asking:
      inc rounds
      let payload =
        if merge: mergeShotsPayload(rows[], answerShotPlan(plan, remove), calls)
        else: planShotsPayload(rows[])
      let a = access.link.ask(jobRequest(access.store, payload), jobAskMs)
      if ctx.cancelled: return
      into.ok = a.kind == akOk
      into.why = a.why
      if into.ok:
        if merge: into.merge = a.shotMerge
        else: into.plan = a.shotPlan
      asking = into.ok and merge and into.merge.needCalls.len > 0 and rounds < CallRounds
      if asking: calls = callsWithFold(access, src, into.merge.needCalls, ctx)

proc submit(s: var Staged; jobs: var Jobs; pins: var seq[JobHeld]; merge: bool; remove = false) =
  ## Asks the plan, or the merge. The merge is the user's ordered write: a project
  ## change or a quit asks while it runs, naming the import of the log. The plan
  ## writes nothing and is not asked about. The job just asked is added to `pins`.
  s.sink = StoreSink()
  s.step = if merge: isMerge else: isPlan
  let title = if merge: "the import of " & s.name
              else: "Compare " & s.name & " with the shot table"
  s.job = jobs.submit(JobSpec(title: title, lane: jlBackground, exclusive: @[s.held],
    auto: true, userWrite: merge), askWork(s.access, addr s.read.staged[], remove, s.plan,
    merge, addr s.sink[], s.calls.reader))
  pins.add JobHeld(job: s.job, pin: s.sink)
  pins.add JobHeld(job: s.job, pin: s.read.staged)

proc startFirst(imp: var ShotImport; jobs: var Jobs; pins: var seq[JobHeld]) =
  if imp.staged.len > 0 and imp.staged[0].job == NoJob and imp.staged[0].step == isPlan:
    imp.staged[0].submit(jobs, pins, merge = false)

func noTime*(name: string): string =
  ## The refusal of a log whose map has no time column: the time is a shot's key.
  name & " was not imported: no column is mapped as GPSTB or Time (UTC), and the shot " &
    "table needs one of them."

func mappedTime*(map: ShotLogMap): bool =
  ## A shot's key: GPSTB or Time (UTC).
  crGpsMicros in map.roles or crTime in map.roles

proc stage*(imp: var ShotImport; read: sink ShotLogJobResult; name, source: string;
    access: RecordsAccess; held: string; jobs: var Jobs; log: var MessageLog;
    pins: var seq[JobHeld]; review = false; answer = none(ShotImportAnswer);
    calls = ShotCallSource()) =
  ## Stages an import read with its staged input (`read.staged`, not nil), for the store
  ## `access` names; `held` is that database's file. Its plan is asked at once, or
  ## after the imports staged before it. With `review`, the column map is shown first
  ## and nothing is asked, unless the read used the project's last map and that map
  ## already has a time: that one is planned as if `review` were false. A read that is
  ## not held for the map, and whose map has neither GPSTB nor Time (UTC), is refused,
  ## said in Messages, and nothing is asked. `answer` (remove or keep) is taken at the
  ## question in place of the user's. `calls` is where the merge finds the calls of a
  ## measured shot whose status it changes, with the survey join that places them on the
  ## stored grid; it is held until the merge's work is back. `pins` receives each
  ## job just asked, for the caller to pin (`holdRef`).
  doAssert read.staged != nil, "an import without its staged input"
  doAssert answer != some(siaCancel), "an import's own answer is remove or keep"
  let heldMap = review and not (read.usedLast and mappedTime(read.map))
  if heldMap:
    inc imp.reviews
    imp.staged.add Staged(read: read, name: name, source: source, access: access,
      held: held, step: isMap, review: imp.reviews, answer: answer, calls: calls)
  elif not mappedTime(read.map):
    log.add(sevError, LogSource, noTime(name))
    return
  else:
    imp.staged.add Staged(read: read, name: name, source: source, access: access, held: held,
      answer: answer, calls: calls)
  imp.startFirst(jobs, pins)

proc next(imp: var ShotImport; jobs: var Jobs; pins: var seq[JobHeld]) =
  imp.staged.delete(0)
  imp.startFirst(jobs, pins)

func givenAnswer*(name: string; missing: int; a: ShotImportAnswer): string =
  ## What Messages says when an import's own answer takes the question about `missing`
  ## shots of the table that file `name` lacks.
  plural(missing, "shot", "shots") & " of the shot table " &
    (if missing == 1: "is" else: "are") & " not in " & name & ": " &
    (if a == siaRemove: "removed with their results" else: "kept") &
    ", as the import asked."

proc question(imp: var ShotImport; plan: ShotMergePlan; jobs: var Jobs; log: var MessageLog;
    pins: var seq[JobHeld]) =
  ## Asks the user about `plan`'s missing times, and says so in Messages; an import with
  ## its own answer merges with it at once and says what it did.
  template s: untyped = imp.staged[0]
  if s.answer.isSome:
    let a = s.answer.get
    log.add(sevInfo, LogSource, givenAnswer(s.name, plan.missing.len, a))
    s.plan = plan
    s.submit(jobs, pins, merge = true, remove = a == siaRemove)
    return
  inc imp.asks
  s.plan = plan
  s.step = isAsk
  s.asked = imp.asks
  s.job = NoJob
  log.add(sevWarning, LogSource, importQuestion(s.name, plan.missing.len) &
    " The import waits for the answer in the program's question.")

proc tookReparse(imp: var ShotImport; job: JobInfo; jobs: var Jobs; log: var MessageLog;
    pins: var seq[JobHeld]) =
  ## The accepted map was parsed. A time then plans; none refuses, and nothing is written.
  template s: untyped = imp.staged[0]
  let parsed = s.parsed
  if job.state != jsDone or parsed == nil or not parsed.result.ok or
      parsed.result.staged == nil:
    var why = if parsed != nil and parsed.result.reason.len > 0: parsed.result.reason
              elif job.error.len > 0: job.error
              else: "the shot log could not be read"
    why = why.strip(leading = false, chars = {'.'})
    log.add(sevError, LogSource, s.name & " was not imported: " & why & ".")
    imp.next(jobs, pins)
    return
  if not mappedTime(parsed.result.map):
    log.add(sevError, LogSource, noTime(s.name))
    imp.next(jobs, pins)
    return
  s.read = parsed.result
  s.parsed = nil
  s.step = isPlan
  s.submit(jobs, pins, merge = false)

proc ended*(imp: var ShotImport; job: JobInfo; jobs: var Jobs; log: var MessageLog;
    done: var seq[ShotImported]; pins: var seq[JobHeld]): bool =
  ## Takes the end of `job` when it is one of the imports' asks; true then. A merge that
  ## committed is added to `done` and said in Messages; a refused or failed ask is said
  ## and its import dropped. `pins` receives each job just asked, for the caller
  ## to pin (`holdRef`).
  if imp.staged.len == 0 or imp.staged[0].job != job.id: return false
  result = true
  template s: untyped = imp.staged[0]
  s.job = NoJob
  if job.state == jsCancelled:
    imp.next(jobs, pins)
  elif s.step == isReparse:
    imp.tookReparse(job, jobs, log, pins)
  elif job.state != jsDone or s.sink == nil or not s.sink.ok:
    let why = if s.sink.why.len > 0: s.sink.why elif job.error.len > 0: job.error
              else: "the shot table could not be read"
    log.add(sevError, LogSource, s.name & " was not imported: " & why.strip(
      leading = false, chars = {'.'}) & ".")
    imp.next(jobs, pins)
  elif s.step == isPlan:
    if s.sink.plan.missing.len == 0:
      s.plan = s.sink.plan
      s.submit(jobs, pins, merge = true)
    else:
      imp.question(s.sink.plan, jobs, log, pins)
  else:
    let m = s.sink.merge
    if m.committed:
      log.add(sevInfo, LogSource, importSummary(s.name, m))
      done.add ShotImported(name: s.name, source: s.source, read: move s.read,
        left: m.duplicates)
      imp.next(jobs, pins)
    elif m.plan.missing.len == 0:
      s.plan = m.plan
      s.submit(jobs, pins, merge = true)
    else:
      log.add(sevWarning, LogSource, "The shot table changed while " & s.name &
        " was being merged: nothing was written, and the question is asked again.")
      imp.question(m.plan, jobs, log, pins)

proc answer*(imp: var ShotImport; asked: int; a: ShotImportAnswer; jobs: var Jobs;
    log: var MessageLog; pins: var seq[JobHeld]): string =
  ## Takes the user's answer to question `asked`: Remove or Keep merges, Cancel drops the
  ## import and writes nothing. "" when taken; otherwise why it was not (no such
  ## question is open). `pins` receives a merge just asked, for the caller to pin
  ## (`holdRef`).
  if imp.staged.len == 0 or imp.staged[0].step != isAsk or imp.staged[0].asked != asked:
    return "that shot-log question is not open"
  case a
  of siaCancel:
    log.add(sevInfo, LogSource, "The import of " & imp.staged[0].name &
      " was cancelled: the shot table was not changed.")
    imp.next(jobs, pins)
  of siaRemove, siaKeep:
    imp.staged[0].submit(jobs, pins, merge = true, remove = a == siaRemove)
  ""

func question*(imp: ShotImport): ShotQuestion =
  ## The question open, for the window that asks it and for `state`.
  if imp.staged.len > 0 and imp.staged[0].step == isAsk:
    let s = imp.staged[0]
    result = ShotQuestion(asked: s.asked, name: s.name, missing: s.plan.missing.len)

func mapping*(imp: ShotImport): MapOffer =
  ## The column map open, for the dialog and for `state`.
  if imp.staged.len > 0 and imp.staged[0].step == isMap:
    let s = imp.staged[0]
    result = MapOffer(open: true, review: s.review, name: s.name, map: s.read.map,
      log: s.read.log)

proc acceptMap*(imp: var ShotImport; review: int; map: ShotLogMap; jobs: var Jobs;
    log: var MessageLog; pins: var seq[JobHeld]): string =
  ## Accepts the map of review `review`. The same map, with a time, is planned; without
  ## one it is refused and nothing is written. A different map is parsed from the text
  ## already read, then planned or refused. "" when taken; otherwise why it was not.
  ## `pins` receives each job just asked, for the caller to pin (`holdRef`).
  if imp.staged.len == 0 or imp.staged[0].step != isMap or imp.staged[0].review != review:
    return "that column map is not open"
  let fault = mapFault(map)
  if fault.len > 0: return fault.strip(leading = false, chars = {'.'})
  template s: untyped = imp.staged[0]
  if map == s.read.map:
    if not mappedTime(map):
      log.add(sevError, LogSource, noTime(s.name))
      imp.next(jobs, pins)
    else:
      s.step = isPlan
      s.submit(jobs, pins, merge = false)
    return ""
  s.parsed = ShotLogSink()
  s.step = isReparse
  s.job = jobs.submit(JobSpec(title: "Read " & s.name & " again", lane: jlBackground,
    auto: true), reparseShotLog(s.read.text, map, addr s.parsed[]))
  pins.add JobHeld(job: s.job, pin: s.parsed)
  ""

proc cancelMap*(imp: var ShotImport; review: int; jobs: var Jobs; log: var MessageLog;
    pins: var seq[JobHeld]): string =
  ## Discards the staged import of review `review`. Nothing is written. "" when taken;
  ## otherwise why it was not (no such map is open). `pins` receives a job the next
  ## import asks, for the caller to pin (`holdRef`).
  if imp.staged.len == 0 or imp.staged[0].step != isMap or imp.staged[0].review != review:
    return "that column map is not open"
  log.add(sevInfo, LogSource, "The import of " & imp.staged[0].name &
    " was cancelled: the shot table was not changed.")
  imp.next(jobs, pins)
  ""

func busy*(imp: ShotImport): bool {.inline.} =
  ## An import is staged, asked or being merged.
  imp.staged.len > 0

func pendingImports*(imp: ShotImport): seq[tuple[job: JobId; calls: ShotCallSource]] =
  ## Each staged import's job and the calls source its worker reads, while one runs.
  for s in imp.staged:
    if s.job != NoJob: result.add (s.job, s.calls)

proc drop*(imp: var ShotImport; jobs: var Jobs) =
  ## Forgets every import and cancels its ask; nothing more is written. An ask already
  ## past its cancel check still ends in the store it was given.
  for s in imp.staged:
    if s.job != NoJob: discard jobs.cancel(s.job)
  imp.staged.setLen(0)
