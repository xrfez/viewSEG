## The File memory window's look at the records database itself: what it holds and
## what removing old records would take (`ckLookDatabase`: its files, edits, job rows and
## size, including the free part, and the plan of what would go), and the removal
## the user confirms (`ckCompactDatabase`: what is left of the plan shown is deleted in one
## write). The file is not rebuilt: it keeps its size and a later write reuses the freed
## pages (D484). A look is a job that asks the store thread; the removal is sent to the
## store thread in the step that confirms it, and its answer comes back as mail
## (`takeCompacted`), so nothing of either runs on the UI thread. Session only, not saved:
## each look reads again. Built as `core/app/comparestate` is: its procs take the page's
## state and the jobs, the poster and the log they need, never the program's state.
##
## When the database opens, an age limit above 0 days (`Settings.recordsAgeDays`, D150) has
## the plan read by itself (`autoLook`), on the background lane, so that a file opened while
## the store is busy is not held behind it: one that holds a file not seen for that long is
## said in the log and shown in the window, never removed unasked.
##
## The plan (`compactionPlan`) is every content last seen before the age limit and every
## content with nothing kept, except the contents files open now are bound to, park edits
## of, are, or are checked against (`spareIds`; the caller passes those ids). A removal
## is refused while a file open now is still being identified (no content id yet:
## `IdentifyingWhy`), while a job that writes runs (an import, a backup, a slice) or
## another removal is under way, for a plan other than the one shown, and for an agent:
## what is remembered is the user's. Confirmed, it never waits behind a job (D483): the
## spare list is taken and the request sent in that step, and the store thread serves its
## requests in order, so a file opened after the confirm is looked up after the removal.
## The store thread removes only what the plan still holds when it runs (a file opened or
## edited since stays). Once the answer has come, the database is looked at again. The
## file keeps its size; Messages says how many went, never that the file was made smaller.

import std/times
import ../[command, inbox, jobs, log]
import ../records/[queries, storeprotocol, storethread]

type
  OpenContent* = object
    ## A file this run remembers, as ids only: its content, and the contents a check still
    ## compares it with. The caller passes these; this module does not know how a file is
    ## remembered.
    content*: int64
    candidates*: seq[int64]

const LookAskMs = 30 * 60 * 1000
  ## how long a look waits for the counts or the plan (both read every row)

type
  RecordsPage* = object
    ## What the window shows of the records database, the job that reads it and the
    ## compaction sent to it.
    look: RecordsLook ## the last look's answer
    counted: bool ## `look.counts` is of the database open now
    planned: bool ## `look.plan` is
    store: StoreId ## the database the look is of
    why: string ## why the last look's counts failed; "" when they did not
    looking: JobId = NoJob
    compacting: RequestId = NoRequest ## the compaction the store thread has not answered
    compactPlanned: int ## how many files the plan of the compaction under way named
    compactBefore: int64 ## its plan's age limit: the look after it reads with it
    compactions: int ## the compactions ended
    offers: int ## the plans shown by themselves: those of an opening that held an old file
    planRevision: int ## changes with every plan taken
    revision: int

func dbCounts*(p: RecordsPage): lent Counts {.inline.} =
  ## What the records database held at the last look (`counted`).
  p.look.counts

func counted*(p: RecordsPage): bool {.inline.} =
  ## Whether `dbCounts` was read from the database open now.
  p.counted

func lookWhy*(p: RecordsPage): string {.inline.} =
  ## Why the last look failed; "" when it did not.
  p.why

func looking*(p: RecordsPage): bool {.inline.} =
  ## Whether a look is under way.
  p.looking != NoJob

func plan*(p: RecordsPage): lent seq[ContentRow] {.inline.} =
  ## What a compaction would remove, as the last look read it (`planned`), the oldest
  ## first.
  p.look.plan

func planned*(p: RecordsPage): bool {.inline.} =
  ## Whether `plan` was read from the database open now.
  p.planned

func planWhy*(p: RecordsPage): string {.inline.} =
  ## Why the last plan could not be made; "" when it was.
  p.look.planWhy

func planBefore*(p: RecordsPage): int64 {.inline.} =
  ## The plan's age limit: what was last seen before it (Unix ns; 0 for none) goes.
  p.look.planBefore

func planRevision*(p: RecordsPage): int {.inline.} =
  ## The plan shown: a compaction names it (`Command.planRevision`).
  p.planRevision

func compacting*(p: RecordsPage): bool {.inline.} =
  ## Whether a compaction is under way.
  p.compacting != NoRequest

func compactions*(p: RecordsPage): int {.inline.} =
  ## How many compactions ended this session: the window lists again when it changes.
  p.compactions

func offers*(p: RecordsPage): int {.inline.} =
  ## How many times an opening of the database found files older than the age limit: the
  ## window opens on its plan when it changes (`autoLook`).
  p.offers

func pageRevision*(p: RecordsPage): int {.inline.} =
  ## A number that changes whenever anything the window shows of the page changes.
  p.revision

proc ageLimit*(days: int; now = getTime()): int64 =
  ## The plan's age limit for `days` (Unix ns): what was last seen before it goes; 0
  ## (nothing by age) for 0 days.
  if days <= 0: 0'i64 else: nsOf(now - initDuration(days = days))

proc refuse(log: var MessageLog; cmd: Command; why: string) =
  log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & why & ".")

func spareIds*(bound, parked: openArray[int64]; open: openArray[OpenContent]): seq[ContentId] =
  ## Contents a compaction spares: those open files are bound to, hold parked edits of,
  ## are, or are still being checked against.
  for id in bound: result.add ContentId(id)
  for id in parked: result.add ContentId(id)
  for o in open:
    result.add ContentId(o.content)
    for c in o.candidates: result.add ContentId(c)

func failure(why: string): string =
  if why.len > 0: why else: "no answer in time"

proc lookWork(access: RecordsAccess; seenBefore: int64; spare: seq[ContentId]; auto: bool;
    to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkRecordsInfo`: the counts and the plan, read again.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var look = RecordsLook(planBefore: seenBefore, auto: auto)
    ctx.setPhase "counting records"
    let counted = access.link.ask(countsRequest(access.store), LookAskMs)
    if counted.kind == akOk: look.counts = counted.counts
    else: look.countsWhy = failure(counted.why)
    ctx.setPhase "planning"
    let plan = access.link.ask(planRequest(access.store, seenBefore, spare), LookAskMs)
    if plan.kind == akOk: look.plan = plan.rows
    else: look.planWhy = failure(plan.why)
    to.post Msg(job: ctx.id, kind: mkRecordsInfo, recordsLook: look)

proc writeJob(jobs: Jobs): string =
  ## The title of a job that writes, queued or running; "" when there is none.
  for info in jobs.active:
    if info.spec.userWrite: return info.spec.title

proc startLook(p: var RecordsPage; jobs: var Jobs; to: Poster; access: RecordsAccess;
    seenBefore: int64; spare: seq[ContentId]; auto: bool) =
  if access.store != p.store: (p.counted, p.planned, p.store) = (false, false, access.store)
  # nobody waits on a look the program starts itself: a busy store holds it, never an open
  p.looking = jobs.submit(JobSpec(title: "Count what the records database holds",
    lane: if auto: jlBackground else: jlInteractive, auto: auto),
    lookWork(access, seenBefore, spare, auto, to))
  inc p.revision

proc look*(p: var RecordsPage; jobs: var Jobs; to: Poster; log: var MessageLog;
    access: RecordsAccess; cmd: Command; ageDays: int; spare: seq[ContentId]) =
  ## `ckLookDatabase`: reads what the records database holds and the compaction plan for
  ## `ageDays` (0: no age limit, only what keeps nothing), sparing `spare` (`spareIds`), on
  ## a job. A look asked for while one is under way takes its place: the earlier one's
  ## answer is dropped.
  if access.store == NoStore:
    log.refuse(cmd, "the records database is not open")
    return
  p.startLook(jobs, to, access, ageLimit(ageDays), spare, false)

proc autoLook*(p: var RecordsPage; jobs: var Jobs; to: Poster; access: RecordsAccess;
    ageDays: int; spare: seq[ContentId]) =
  ## When the records database has opened: with an age limit (`ageDays` above 0), a look
  ## on the background lane (an open never waits behind it) whose plan, when it holds a file
  ## not seen for that long, is said in the log and shown (`offers`); nothing is removed
  ## unless the user confirms it. With 0, nothing at all.
  if ageDays <= 0 or access.store == NoStore: return
  p.startLook(jobs, to, access, ageLimit(ageDays), spare, true)

const IdentifyingWhy* = "a file is still being identified: try again when it is ready"
  ## Why a compaction is refused while a file open now has no content id yet: the window's
  ## and the log's words.

proc compact*(p: var RecordsPage; jobs: Jobs; log: var MessageLog; access: RecordsAccess;
    cmd: Command; spare: sink seq[ContentId]; identifying: bool) =
  ## `ckCompactDatabase`: sends the store thread the removal of what is left of the plan
  ## shown (`cmd.planRevision`), sparing `spare` (`spareIds`, taken now), in one write. The
  ## file is not rebuilt. Nothing is waited for (`takeCompacted` takes the answer).
  ## Takes ownership of `spare`.
  ## Refused for an agent, while a file open now is still being identified (`identifying`:
  ## no content id yet), with no database, for another plan than the last one read, for an
  ## empty one (a plan that could not be read is empty), while a job that writes is queued
  ## or running, and while a removal is under way.
  if cmd.origin == coAgent:
    log.refuse(cmd, "what is remembered about files is the user's: an agent cannot remove it")
    return
  if identifying:
    log.refuse(cmd, IdentifyingWhy)
    return
  if access.store == NoStore or access.store != p.store:
    log.refuse(cmd, "the records database is not open")
    return
  if cmd.planRevision != p.planRevision:
    log.refuse(cmd, "the plan changed since it was shown")
    return
  if p.look.plan.len == 0:
    log.refuse(cmd, "the plan removes nothing")
    return
  let writing = jobs.writeJob
  if writing.len > 0:
    log.refuse(cmd, "a job that writes runs (" & writing & "): remove old records once it " &
      "has ended")
    return
  if p.compacting != NoRequest:
    log.refuse(cmd, "a removal of old records is under way")
    return
  var planned = newSeqOfCap[ContentId](p.look.plan.len)
  for r in p.look.plan: planned.add r.id
  let plannedCount = planned.len
  let sent = access.link.send(compactRequest(access.store, planned, p.look.planBefore, spare))
  if sent == NoRequest:
    log.refuse(cmd, "the records database is not open")
    return
  (p.compacting, p.compactPlanned, p.compactBefore) = (sent, plannedCount, p.look.planBefore)
  inc p.revision

proc sayCompacted(log: var MessageLog; ans: Answer; planned: int) =
  let c = ans.compacted
  if ans.kind != akOk:
    log.add(sevWarning, "file memory", "Old records were not removed: " &
      failure(ans.why) & ".")
  else:
    var text = "Removed old records: " & $c.removed &
      (if c.removed == 1: " file" else: " files") &
      " forgotten. The file keeps its size and reuses the space."
    if c.removed < planned:
      text.add " " & $(planned - c.removed) & " of the plan stayed: opened, edited or " &
        "held by a job since it was shown."
    log.add(sevInfo, "file memory", text)

proc takeCompacted*(p: var RecordsPage; jobs: var Jobs; to: Poster; log: var MessageLog;
    access: RecordsAccess; ans: Answer; spare: seq[ContentId]): bool =
  ## The store thread's answer `ans` when it is the compaction's (true): its outcome is
  ## said, and the database is looked at again with the plan's age limit, sparing `spare`
  ## (`spareIds`, taken now). False for any other answer, which is left alone.
  if p.compacting == NoRequest or ans.request != p.compacting: return false
  p.compacting = NoRequest
  inc p.compactions
  log.sayCompacted(ans, p.compactPlanned)
  if access.store != NoStore: p.startLook(jobs, to, access, p.compactBefore, spare, false)
  else: inc p.revision
  true

proc take*(p: var RecordsPage; log: var MessageLog; m: sink Msg) =
  ## What a look read. A look that is no longer waited for is dropped.
  if m.job == NoJob or m.job != p.looking: return
  p.looking = NoJob
  p.look = move m.recordsLook
  p.counted = p.look.countsWhy.len == 0
  p.planned = p.look.planWhy.len == 0
  p.why = p.look.countsWhy
  inc p.planRevision
  inc p.revision
  if p.look.auto and p.planned:
    var old = 0
    for r in p.look.plan:
      if r.lastSeen < p.look.planBefore: inc old
    if old > 0:
      inc p.offers
      log.add(sevInfo, "file memory", $old & (if old == 1: " file was" else: " files were") &
        " not seen since " & timeOfNs(p.look.planBefore).local.format("yyyy-MM-dd") &
        " (the age limit): Edit > File memory... shows what removing old records would " &
        "take, and nothing goes unless you confirm it.")
