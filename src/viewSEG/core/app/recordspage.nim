## The File memory window's look at the records database itself: what it holds
## (`ckLookDatabase`: its files, edits, job rows and size, read on the store thread
## for a job of the interactive lane). Session only, not saved: each look reads
## again. Built as `core/app/comparestate` is: its procs take the page's state and
## the jobs, the poster and the log they need, never the program's state.

import ../[command, inbox, jobs, log]
import ../records/[queries, storeprotocol, storethread]

type
  RecordsPage* = object
    ## What the window shows of the records database, and the job that reads it.
    counts: Counts
    counted: bool  ## `counts` is of the database open now
    store: StoreId ## the database `counts` is of
    why: string    ## why the last look failed; "" when it did not
    looking: JobId = NoJob
    revision: int

func dbCounts*(p: RecordsPage): lent Counts {.inline.} =
  ## What the records database held at the last look (`counted`).
  p.counts

func counted*(p: RecordsPage): bool {.inline.} =
  ## Whether `dbCounts` was read from the database open now.
  p.counted

func lookWhy*(p: RecordsPage): string {.inline.} =
  ## Why the last look failed; "" when it did not.
  p.why

func looking*(p: RecordsPage): bool {.inline.} =
  ## Whether a look is under way.
  p.looking != NoJob

func pageRevision*(p: RecordsPage): int {.inline.} =
  ## A number that changes whenever anything the window shows of the page changes.
  p.revision

proc refuse(log: var MessageLog; cmd: Command; why: string) =
  log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & why & ".")

proc lookWork(access: RecordsAccess; to: Poster): JobWork =
  ## Posts `mkRecordsInfo`: the store thread's `counts` of the database.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "counting"
    to.post Msg(job: ctx.id, kind: mkRecordsInfo,
      recAnswer: access.link.ask(countsRequest(access.store), jobAskMs))

proc look*(p: var RecordsPage; jobs: var Jobs; to: Poster; log: var MessageLog;
    access: RecordsAccess; cmd: Command) =
  ## `ckLookDatabase`: reads what the records database holds, on a job. A look asked for
  ## while one is under way takes its place: the earlier one's answer is dropped.
  if access.store == NoStore:
    log.refuse(cmd, "the records database is not open")
    return
  if access.store != p.store: (p.counted, p.store) = (false, access.store)
  p.looking = jobs.submit(JobSpec(title: "Count what the records database holds",
    lane: jlInteractive), lookWork(access, to))
  inc p.revision

proc take*(p: var RecordsPage; m: sink Msg) =
  ## What a look read. One of a look that is no longer waited for is dropped.
  if m.job == NoJob or m.job != p.looking: return
  p.looking = NoJob
  let ans = m.recAnswer
  if ans.kind == akOk:
    (p.counts, p.counted, p.why) = (ans.counts, true, "")
  else:
    p.why = if ans.why.len > 0: ans.why else: "no answer in time"
  inc p.revision
