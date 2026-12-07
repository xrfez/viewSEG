## The shot-log import's merge into the project's shot table, and its question.
##
## An import read on its worker (`shotlogjobs.importShotLog`) is staged here with the
## store it goes to. A job asks the store's plan (`planShotMerge`); nothing is written
## yet, and the database is not held while the question is open. When the table holds
## times the file lacks, the user answers Remove, Keep or Cancel (`answer`); a file that
## only grows the table is merged at once. The answer is bound to the staged input and
## the table's revision (`answerShotPlan`); when the merge finds the table changed, the
## question is asked again for the table as it is (or the merge goes on, when nothing is
## missing any more). An agent's import waits for the user's answer like any other:
## the question and the outcome are in Messages.
##
## One import is in hand at a time; one read while another waits is staged after it.
## A cancel, a refusal or a failed ask writes nothing and leaves the table's revision
## as it was. `drop` forgets every import, with its jobs, when the project or its
## database goes.

import std/[math, strutils, times]
import ../[command, jobs, log, shotlog, shotlogjobs]
import ../records/[jobqueries, storeprotocol, storethread]

type
  ImportStep = enum
    isPlan  ## the plan is being asked
    isAsk   ## the user is asked
    isMerge ## the merge is being asked

  StoreSink = ref object
    ## What a job's ask brought back; filled on the worker, read after the job ended.
    ok: bool
    why: string
    plan: ShotMergePlan
    merge: ShotMerge

  Staged = object
    read: ShotLogJobResult ## the read, with its staged input; the loaded log at commit
    name, source: string
    access: RecordsAccess
    held: string           ## the records file the jobs need to themselves
    step: ImportStep
    plan: ShotMergePlan
    asked: int             ## the question's number while `step` is `isAsk`
    job: JobId = NoJob
    sink: StoreSink

  ShotImport* = object
    ## Shot-log imports between their read and their commit: the first is in hand,
    ## the others wait for it.
    staged: seq[Staged]
    asks: int ## questions asked so far; numbers them

  ShotQuestion* = object
    ## The question open, if any: `asked` is 0 when there is none.
    asked*: int   ## pass it back with the answer (`ckAnswerShotImport.shotAsked`)
    name*: string ## the shot log's name
    missing*: int ## shots of the table the file lacks

  ShotImported* = object
    ## An import whose merge committed: what the caller loads as the shot log.
    name*, source*: string
    read*: ShotLogJobResult

const LogSource = "shot log"

proc utcWords(us: int64): string =
  ## `us` (UTC microseconds since 1970) as a date and time to the microsecond.
  let secs = floorDiv(us, 1_000_000)
  let micros = us - secs * 1_000_000
  fromUnix(secs).utc.format("yyyy-MM-dd HH:mm:ss") & "." & align($micros, 6, '0') & " UTC"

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
  if m.duplicates.len > 0:
    let d = m.duplicates[0]
    result.add " Time " & utcWords(d.timeUtcUs) & " is in the file more than once: row " &
      $d.firstRow & " was kept and row " & $d.row & " left out"
    if m.duplicates.len > 1:
      result.add " (" & plural(m.duplicates.len, "row", "rows") & " left out in all)"
    result.add "."

proc askWork(access: RecordsAccess; input: ref ShotInput; remove: bool; plan: ShotMergePlan;
    merge: bool; sink: StoreSink): JobWork =
  ## The plan, or the merge with the answer `remove` to `plan`, asked of `access.store`.
  ## The input is copied here, on the worker. A cancel before the ask sends nothing.
  result = proc (ctx: JobContext) {.gcsafe.} =
    if ctx.cancelled: return
    let payload =
      if merge: mergeShotsPayload(input[], answerShotPlan(plan, remove))
      else: planShotsPayload(input[])
    let a = access.link.ask(jobRequest(access.store, payload), jobAskMs)
    if ctx.cancelled: return
    sink.ok = a.kind == akOk
    sink.why = a.why
    if sink.ok:
      if merge: sink.merge = a.shotMerge
      else: sink.plan = a.shotPlan

proc submit(s: var Staged; jobs: var Jobs; merge: bool; remove = false) =
  s.sink = StoreSink()
  s.step = if merge: isMerge else: isPlan
  let title = (if merge: "Merge " else: "Compare ") & s.name & " with the shot table"
  s.job = jobs.submit(JobSpec(title: title, lane: jlBackground, exclusive: @[s.held],
    auto: true), askWork(s.access, s.read.staged, remove, s.plan, merge, s.sink))

proc startFirst(imp: var ShotImport; jobs: var Jobs) =
  if imp.staged.len > 0 and imp.staged[0].job == NoJob and imp.staged[0].step == isPlan:
    imp.staged[0].submit(jobs, merge = false)

func noTime*(name: string): string =
  ## The refusal of a log whose map has no time column: the time is a shot's key.
  name & " was not imported: no column is mapped as GPSTB or Time (UTC), and the shot " &
    "table needs one of them."

proc stage*(imp: var ShotImport; read: sink ShotLogJobResult; name, source: string;
    access: RecordsAccess; held: string; jobs: var Jobs; log: var MessageLog) =
  ## Stages an import read with its staged input (`read.staged`, not nil), for the store
  ## `access` names; `held` is that database's file. Its plan is asked at once, or
  ## after the imports staged before it. A read whose map has neither GPSTB nor Time
  ## (UTC) is refused, said in Messages, and nothing is asked.
  doAssert read.staged != nil, "an import without its staged input"
  if crTime notin read.map.roles and crGpsMicros notin read.map.roles:
    log.add(sevError, LogSource, noTime(name))
    return
  imp.staged.add Staged(read: read, name: name, source: source, access: access, held: held)
  imp.startFirst(jobs)

proc next(imp: var ShotImport; jobs: var Jobs) =
  imp.staged.delete(0)
  imp.startFirst(jobs)

proc question(imp: var ShotImport; plan: ShotMergePlan; log: var MessageLog) =
  ## Asks the user about `plan`'s missing times, and says so in Messages.
  inc imp.asks
  template s: untyped = imp.staged[0]
  s.plan = plan
  s.step = isAsk
  s.asked = imp.asks
  s.job = NoJob
  log.add(sevWarning, LogSource, importQuestion(s.name, plan.missing.len) &
    " The import waits for the answer in the program's question.")

proc ended*(imp: var ShotImport; job: JobInfo; jobs: var Jobs; log: var MessageLog;
    done: var seq[ShotImported]): bool =
  ## Takes the end of `job` when it is one of the imports' asks; true then. A merge that
  ## committed is added to `done` and said in Messages; a refused or failed ask is said
  ## and its import dropped.
  if imp.staged.len == 0 or imp.staged[0].job != job.id: return false
  result = true
  template s: untyped = imp.staged[0]
  s.job = NoJob
  if job.state == jsCancelled:
    imp.next(jobs)
  elif job.state != jsDone or not s.sink.ok:
    let why = if s.sink.why.len > 0: s.sink.why elif job.error.len > 0: job.error
              else: "the shot table could not be read"
    log.add(sevError, LogSource, s.name & " was not imported: " & why.strip(
      leading = false, chars = {'.'}) & ".")
    imp.next(jobs)
  elif s.step == isPlan:
    if s.sink.plan.missing.len == 0:
      s.plan = s.sink.plan
      s.submit(jobs, merge = true)
    else:
      imp.question(s.sink.plan, log)
  else:
    let m = s.sink.merge
    if m.committed:
      log.add(sevInfo, LogSource, importSummary(s.name, m))
      done.add ShotImported(name: s.name, source: s.source, read: move s.read)
      imp.next(jobs)
    elif m.plan.missing.len == 0:
      s.plan = m.plan
      s.submit(jobs, merge = true)
    else:
      log.add(sevWarning, LogSource, "The shot table changed while " & s.name &
        " was being merged: nothing was written, and the question is asked again.")
      imp.question(m.plan, log)

proc answer*(imp: var ShotImport; asked: int; a: ShotImportAnswer; jobs: var Jobs;
    log: var MessageLog): string =
  ## Takes the user's answer to question `asked`: Remove or Keep merges, Cancel drops the
  ## import and writes nothing. "" when taken; otherwise why it was not (no such
  ## question is open).
  if imp.staged.len == 0 or imp.staged[0].step != isAsk or imp.staged[0].asked != asked:
    return "that shot-log question is not open"
  case a
  of siaCancel:
    log.add(sevInfo, LogSource, "The import of " & imp.staged[0].name &
      " was cancelled: the shot table was not changed.")
    imp.next(jobs)
  of siaRemove, siaKeep:
    imp.staged[0].submit(jobs, merge = true, remove = a == siaRemove)
  ""

func question*(imp: ShotImport): ShotQuestion =
  ## The question open, for the window that asks it and for `state`.
  if imp.staged.len > 0 and imp.staged[0].step == isAsk:
    let s = imp.staged[0]
    result = ShotQuestion(asked: s.asked, name: s.name, missing: s.plan.missing.len)

func busy*(imp: ShotImport): bool {.inline.} =
  ## An import is staged, asked or being merged.
  imp.staged.len > 0

proc drop*(imp: var ShotImport; jobs: var Jobs) =
  ## Forgets every import and cancels its ask; nothing more is written. An ask already
  ## past its cancel check still ends in the store it was given.
  for s in imp.staged:
    if s.job != NoJob: discard jobs.cancel(s.job)
  imp.staged.setLen(0)
