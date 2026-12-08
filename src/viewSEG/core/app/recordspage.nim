## The File memory window's look at the records database itself: what it holds and
## what a compaction would remove (`ckLookDatabase`: its files, edits, job rows and size,
## and the compaction plan with the space it frees), and the compaction the user confirms
## (`ckCompactDatabase`: what is left of the plan shown is removed and the database
## rebuilt in place). Each is a job that asks the store thread, so nothing of it runs on
## the UI thread. Session only, not saved: each look reads again. Built as
## `core/app/comparestate` is: its procs take the page's state and the jobs, the poster
## and the log they need, never the program's state.
##
## When the database opens, an age limit above 0 days (`Settings.recordsAgeDays`, D150) has
## the plan read by itself (`autoLook`): one that holds a file not seen for that long is said
## in the log and shown in the window, never removed unasked.
##
## The plan (`compactionPlan`) is every content last seen before the age limit and every
## content with nothing kept, except the contents files open now are bound to, park edits
## of, are, or are checked against (`spareIds`; the caller passes those ids). A compaction
## is refused while a file open now is still being
## identified (no content id yet: `FileIdentifying`), while a job that writes runs (an
## import, a backup, a slice, another compaction), for a plan other than the one shown,
## and for an agent: what is remembered is the user's. The store thread removes only what
## the plan still holds when it runs (a file opened or edited since stays), and refuses
## the same way when the request says a file is still being identified. A removal that
## committed and a rebuild that did not give the space back is said as what was removed
## and why (`Compacted.shrinkWhy`), never as if the compaction had not run.

import std/times
import ../[command, inbox, jobs, log]
import ../records/[queries, storeprotocol, storethread]
from ../writeest import sizeWords

type
  OpenContent* = object
    ## A file this run remembers, as ids only: its content, and the contents a check still
    ## compares it with. The caller passes these; this module does not know how a file is
    ## remembered.
    content*: int64
    candidates*: seq[int64]

const CompactAskMs = 30 * 60 * 1000
  ## how long a job waits for the compaction or the plan (both read or write every row)

type
  RecordsPage* = object
    ## What the window shows of the records database, and the jobs that read or compact it.
    look: RecordsLook ## the last look's answer
    counted: bool     ## `look.counts` is of the database open now
    planned: bool     ## `look.plan` is
    store: StoreId    ## the database the look is of
    why: string       ## why the last look's counts failed; "" when they did not
    looking: JobId = NoJob
    compacting: JobId = NoJob
    compactions: int  ## the compactions ended
    offers: int       ## the plans shown by themselves: those of an opening that held an old file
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

func planFrees*(p: RecordsPage): int64 {.inline.} =
  ## The bytes the plan gives back at least.
  p.look.freed

func planBefore*(p: RecordsPage): int64 {.inline.} =
  ## The plan's age limit: what was last seen before it (Unix ns; 0 for none) goes.
  p.look.planBefore

func planRevision*(p: RecordsPage): int {.inline.} =
  ## The plan shown: a compaction names it (`Command.planRevision`).
  p.planRevision

func compacting*(p: RecordsPage): bool {.inline.} =
  ## Whether a compaction is under way.
  p.compacting != NoJob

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

proc lookWork(access: RecordsAccess; seenBefore: int64; spare, planned: seq[ContentId];
    compact, auto: bool; to: Poster): JobWork =
  ## Posts `mkRecordsInfo`: with `compact`, what removing what is left of `planned` and
  ## the vacuum did; then the counts and the plan, read again.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var look = RecordsLook(compactAsked: compact, planBefore: seenBefore, auto: auto)
    if compact:
      ctx.setPhase "removing the plan and rebuilding the database"
      let done = access.link.ask(compactRequest(access.store, planned, seenBefore, spare),
        CompactAskMs)
      if done.kind == akOk: look.compacted = done.compacted
      else: look.compactWhy = failure(done.why)
    ctx.setPhase "counting"
    let counted = access.link.ask(countsRequest(access.store), CompactAskMs)
    if counted.kind == akOk: look.counts = counted.counts
    else: look.countsWhy = failure(counted.why)
    ctx.setPhase "planning"
    let plan = access.link.ask(planRequest(access.store, seenBefore, spare), CompactAskMs)
    if plan.kind == akOk: (look.plan, look.freed) = (plan.rows, plan.freed)
    else: look.planWhy = failure(plan.why)
    to.post Msg(job: ctx.id, kind: mkRecordsInfo, recordsLook: look)

proc writeJob(jobs: Jobs): string =
  ## The title of a job that writes, queued or running; "" when there is none.
  for info in jobs.active:
    if info.spec.userWrite: return info.spec.title

proc startLook(p: var RecordsPage; jobs: var Jobs; to: Poster; access: RecordsAccess;
    ageDays: int; bound, parked: openArray[int64]; open: openArray[OpenContent]; auto: bool) =
  if access.store != p.store: (p.counted, p.planned, p.store) = (false, false, access.store)
  p.looking = jobs.submit(JobSpec(title: "Count what the records database holds",
    lane: jlInteractive), lookWork(access, ageLimit(ageDays), spareIds(bound, parked, open),
    @[], false, auto, to))
  inc p.revision

proc look*(p: var RecordsPage; jobs: var Jobs; to: Poster; log: var MessageLog;
    access: RecordsAccess; cmd: Command; ageDays: int; bound, parked: openArray[int64];
    open: openArray[OpenContent]) =
  ## `ckLookDatabase`: reads what the records database holds and the compaction plan for
  ## `ageDays` (0: no age limit, only what keeps nothing), sparing `bound`, `parked` and
  ## `open`, on a job. A look asked for while one is under way takes its place: the earlier
  ## one's answer is dropped.
  if access.store == NoStore:
    log.refuse(cmd, "the records database is not open")
    return
  p.startLook(jobs, to, access, ageDays, bound, parked, open, false)

proc autoLook*(p: var RecordsPage; jobs: var Jobs; to: Poster; access: RecordsAccess;
    ageDays: int; bound, parked: openArray[int64]; open: openArray[OpenContent]) =
  ## When the records database has opened: with an age limit (`ageDays` above 0), a look
  ## whose plan, when it holds a file not seen for that long, is said in the log and shown
  ## (`offers`); nothing is removed unless the user confirms it. With 0, nothing at all.
  if ageDays <= 0 or access.store == NoStore: return
  p.startLook(jobs, to, access, ageDays, bound, parked, open, true)

const IdentifyingWhy* = FileIdentifying
  ## The window's and the log's words for `FileIdentifying`.

proc compact*(p: var RecordsPage; jobs: var Jobs; to: Poster; log: var MessageLog;
    access: RecordsAccess; cmd: Command; bound, parked: openArray[int64];
    open: openArray[OpenContent]; identifying: bool) =
  ## `ckCompactDatabase`: removes what is left of the plan shown (`cmd.planRevision`),
  ## sparing `bound`, `parked` and `open`, and rebuilds the database in place, on a job of
  ## the background lane; its outcome is said in the log. Refused for an agent, while a file
  ## open now is still being identified (`identifying`: no content id yet), with no
  ## database, for another plan than the last one read, for an empty one (a plan that
  ## could not be read is empty), and while a job that writes is queued or running (this
  ## one too).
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
    log.refuse(cmd, "the compaction plan changed since it was shown")
    return
  if p.look.plan.len == 0:
    log.refuse(cmd, "the compaction plan removes nothing")
    return
  let writing = jobs.writeJob
  if writing.len > 0:
    log.refuse(cmd, "a job that writes runs (" & writing & "): compact once it has ended")
    return
  var planned = newSeqOfCap[ContentId](p.look.plan.len)
  for r in p.look.plan: planned.add r.id
  p.compacting = jobs.submit(JobSpec(title: "Compact the records database",
    lane: jlBackground, userWrite: true), lookWork(access, p.look.planBefore,
    spareIds(bound, parked, open), planned, true, false, to))
  inc p.revision

proc sayCompacted(log: var MessageLog; look: RecordsLook; planned: int) =
  let c = look.compacted
  if c.shrinkWhy.len > 0:
    log.add(sevWarning, "file memory", $c.removed &
      (if c.removed == 1: " file removed" else: " files removed") &
      "; the database could not be made smaller: " & c.shrinkWhy & ".")
  elif look.compactWhy.len > 0:
    log.add(sevWarning, "file memory", "The records database was not compacted: " &
      look.compactWhy & ".")
  else:
    var text = "Compacted the records database: " & $c.removed &
      (if c.removed == 1: " file" else: " files") & " forgotten, " & sizeWords(c.before) &
      " before and " & sizeWords(c.after) & " now."
    if c.removed < planned:
      text.add " " & $(planned - c.removed) & " of the plan stayed: opened, edited or " &
        "held by a job since it was shown."
    log.add(sevInfo, "file memory", text)

proc take*(p: var RecordsPage; log: var MessageLog; m: sink Msg) =
  ## What a look or a compaction read; a compaction's outcome is said. A look that is no
  ## longer waited for is dropped.
  if m.job == NoJob: return
  let compaction = m.job == p.compacting
  if not compaction and m.job != p.looking: return
  if compaction:
    p.compacting = NoJob
    inc p.compactions
    log.sayCompacted(m.recordsLook, p.look.plan.len)
  else:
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
        " (the age limit): Edit > File memory... shows what compacting would remove, and " &
        "nothing goes unless you confirm it.")
