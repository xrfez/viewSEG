## Commits a staged selection of job counts, or clears them, through the store
## thread. The policy decides before any ask. A cancel before the ask sends
## nothing. After the ask is handed, a timeout counts as applied: the store still
## runs a request it was given. A failure of one file is recorded and the later
## files are still asked.

import std/[os, strutils]
import ../jobs
import ../records/[jobcountswitches, jobcountwrite, storeprotocol, storethread]

type
  JobCountMember* = object
    ## One file of a captured selection. `readable` false is recorded and not asked.
    commit*: JobFileCommit
    readable*: bool
    path*: string

  JobCountPlan* = object
    ## The selection captured for one commit. `kind` is "shot" or "receiver".
    ## `generation` and `shotRevision` are what the files were read at. `changed`
    ## is set when an input moved after the capture. `holdBefore` waits until
    ## cancelled and asks nothing; `holdAfter` asks, then waits until cancelled.
    kind*: string
    mixed*: bool
    changed*: bool
    generation*: int64
    shotRevision*: int64
    members*: seq[JobCountMember]
    holdBefore*: bool
    holdAfter*: bool

  FileOutcome* = object
    ## What one file of a commit came to.
    path*: string
    ordinal*: int
    applied*: bool
    why*: string

  JobCountRun* = object
    ## What a commit or a clear came to. `applied` is true when any file was
    ## written, or the clear was handed to the store.
    applied*: bool
    generation*: int64
    kind*: string
    why*: string
    outcomes*: seq[FileOutcome]

  FileAsk* = proc (file: JobFileCommit): tuple[applied: bool, why: string] {.gcsafe.}
  ClearAsk* = proc (clear: JobCountClear): tuple[applied: bool,
    generation: int64, kind, why: string] {.gcsafe.}
  StopAsk* = proc (): bool {.gcsafe.}

  CountSink* = ref object
    ## What the worker fills. The UI thread reads it after the job has ended.
    run*: JobCountRun

const
  AddJobCountsTitle* = "Add the job counts"
  ClearJobCountsTitle* = "Clear the job counts"

func jobCountQuestion*(clearing: bool): string =
  ## What a destructive commit asks. An append is not asked.
  if clearing:
    "Clear the project's job counts? Survey stations, the shot log and the preplots stay."
  else:
    "Add the job counts over what the project already holds?"

func askApplied*(kind: AnswerKind; wrote: bool): bool =
  ## A handed ask counts as applied when the store wrote it, or when the deadline
  ## came after it was handed and the store still runs it.
  kind == akTimeout or (kind == akOk and wrote)

func needsConfirm*(plan: JobCountPlan): bool =
  ## An owned overwrite is destructive. An append, a mixed selection and an empty
  ## one are not asked: the last two are refused in words.
  if plan.mixed or plan.members.len == 0: return false
  for m in plan.members:
    let own = if m.commit.kind == jgkReceiver: m.commit.switches.receivers
              else: m.commit.switches.sources
    if own == jswOverwrite: return true
  false

func refuse*(plan: JobCountPlan): string =
  ## Why `plan` must not be asked, or "" when it may. No file is asked.
  if plan.mixed: return "the selection mixes shot and receiver files"
  if plan.changed: return "the selection changed since it was prepared"
  if plan.kind notin ["shot", "receiver"]:
    return "the project counts neither shot nor receiver files"
  if plan.members.len == 0: return "no file is staged"
  for m in plan.members:
    if m.commit.generation != plan.generation:
      return "a file was read at another generation"
    if m.commit.shotRevision != plan.shotRevision:
      return "a file was keyed against another shot table"
    if plan.kind == "shot" and m.commit.kind != jgkShot:
      return "a file is not a shot gather"
    if plan.kind == "receiver" and m.commit.kind != jgkReceiver:
      return "a file is not a receiver gather"
  ""

proc preparedClear*(setKind: bool; kind: string): tuple[clear: JobCountClear, why: string] =
  ## The clear to ask. With `setKind`, `kind` is "shot" or "receiver".
  if not setKind: return
  if kind == "shot": result.clear = JobCountClear(setKind: true, kind: jgkShot)
  elif kind == "receiver": result.clear = JobCountClear(setKind: true, kind: jgkReceiver)
  else: result.why = "the gather kind is neither shot nor receiver"

proc runAdd*(plan: JobCountPlan; ask: FileAsk; stop: StopAsk): JobCountRun {.gcsafe.} =
  ## Asks each readable file, in order, unless `plan` is refused or a cancel
  ## arrives before that file's ask. An unreadable file is recorded and skipped.
  ## A raise from `ask` does not mark that file applied.
  let why = refuse(plan)
  if why.len > 0: return JobCountRun(why: why)
  if plan.holdBefore:
    while not stop(): sleep 1
    return JobCountRun(why: "cancelled before the ask")
  var sent = false
  for m in plan.members:
    if not m.readable:
      result.outcomes.add FileOutcome(path: m.path, ordinal: m.commit.ordinal,
        why: "the file could not be read")
      continue
    if stop():
      result.why = if sent: "cancelled after a file was sent"
                   else: "cancelled before the ask"
      return
    var one: tuple[applied: bool, why: string]
    try:
      one = ask(m.commit)
    except CatchableError as e:
      one = (false, e.msg)
    sent = true
    result.outcomes.add FileOutcome(path: m.path, ordinal: m.commit.ordinal,
      applied: one.applied, why: one.why)
    if one.applied: result.applied = true
    if plan.holdAfter:
      while not stop(): sleep 1
      return

proc runClear*(clear: JobCountClear; ask: ClearAsk; stop: StopAsk;
    holdBefore, holdAfter: bool): JobCountRun {.gcsafe.} =
  ## Asks one clear, unless cancelled first. A raise does not mark it applied.
  if holdBefore:
    while not stop(): sleep 1
    return JobCountRun(why: "cancelled before the ask")
  if stop(): return JobCountRun(why: "cancelled before the ask")
  var one: tuple[applied: bool, generation: int64, kind, why: string]
  try:
    one = ask(clear)
  except CatchableError as e:
    return JobCountRun(why: e.msg)
  result.applied = one.applied
  result.generation = one.generation
  result.kind = one.kind
  result.why = one.why
  if holdAfter:
    while not stop(): sleep 1

proc fileAsk*(access: RecordsAccess): FileAsk =
  ## The ask a worker hands to the store thread. Unavailable was not sent.
  result = proc (file: JobFileCommit): tuple[applied: bool, why: string] {.gcsafe.} =
    if access.isNone:
      return (false, "the records database is not open")
    let a = access.link.ask(jobRequest(access.store, commitFilePayload(file)), jobAskMs)
    let wrote = a.kind == akOk and a.jobFile.status == jfsApplied
    if askApplied(a.kind, wrote):
      let why = if a.kind == akTimeout: "the ask was sent and the deadline came first" else: ""
      return (true, why)
    if a.kind == akUnavailable:
      return (false, if a.why.len > 0: a.why else: "the records database is not open")
    if a.kind == akFailed:
      return (false, a.why)
    (false, if a.jobFile.why.len > 0: a.jobFile.why else: a.why)

proc clearAsk*(access: RecordsAccess): ClearAsk =
  ## The clear a worker hands to the store thread.
  result = proc (clear: JobCountClear): tuple[applied: bool, generation: int64,
      kind, why: string] {.gcsafe.} =
    if access.isNone:
      return (false, 0, "", "the records database is not open")
    let a = access.link.ask(jobRequest(access.store, clearCountsPayload(clear)), jobAskMs)
    if askApplied(a.kind, a.kind == akOk):
      let why = if a.kind == akTimeout: "the ask was sent and the deadline came first" else: ""
      return (true, a.jobClear.generation, a.jobClear.kind, why)
    if a.kind == akUnavailable:
      return (false, 0, "", if a.why.len > 0: a.why else: "the records database is not open")
    (false, 0, "", a.why)

proc addOnWorker(ctx: JobContext; plan: JobCountPlan;
    access: RecordsAccess): JobCountRun {.gcsafe.} =
  ## Runs the add on the worker. The stop callback lives only for this call, so
  ## the job closure does not carry it beside the store link.
  proc stopped(): bool {.gcsafe.} = ctx.cancelled
  try:
    ctx.setPhase("committing the job counts")
    result = runAdd(plan, fileAsk(access), stopped)
  except CatchableError as e:
    if not result.applied and result.why.len == 0: result.why = e.msg

proc clearOnWorker(ctx: JobContext; clear: JobCountClear; access: RecordsAccess;
    holdBefore, holdAfter: bool): JobCountRun {.gcsafe.} =
  proc stopped(): bool {.gcsafe.} = ctx.cancelled
  try:
    ctx.setPhase("clearing the job counts")
    result = runClear(clear, clearAsk(access), stopped, holdBefore, holdAfter)
  except CatchableError as e:
    if not result.applied and result.why.len == 0: result.why = e.msg

proc addWork*(plan: JobCountPlan; ask: FileAsk; sink: CountSink): JobWork =
  ## The job that runs `runAdd` against a test ask. The sink is filled before the
  ## job ends. Locals, not the parameters: a closure that names a parameter sees
  ## it cleared once this proc returns.
  let kept = plan
  let asking = ask
  let box = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    proc stopped(): bool {.gcsafe.} = ctx.cancelled
    var run = JobCountRun()
    try:
      ctx.setPhase("committing the job counts")
      run = runAdd(kept, asking, stopped)
    except CatchableError as e:
      if not run.applied and run.why.len == 0: run.why = e.msg
    box.run = run

proc addWork*(plan: JobCountPlan; access: RecordsAccess; sink: CountSink): JobWork =
  ## The job that runs `runAdd` against the records database. The ask is built on
  ## the worker; this closure carries the link the way a shot-log import does,
  ## not a copy of it and not a nested ask.
  result = proc (ctx: JobContext) {.gcsafe.} =
    sink.run = addOnWorker(ctx, plan, access)

proc clearWork*(clear: JobCountClear; ask: ClearAsk; sink: CountSink;
    holdBefore, holdAfter: bool): JobWork =
  ## The job that runs `runClear` against a test ask.
  let clearing = clear
  let asking = ask
  let before = holdBefore
  let after = holdAfter
  let box = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    proc stopped(): bool {.gcsafe.} = ctx.cancelled
    var run = JobCountRun()
    try:
      ctx.setPhase("clearing the job counts")
      run = runClear(clearing, asking, stopped, before, after)
    except CatchableError as e:
      if not run.applied and run.why.len == 0: run.why = e.msg
    box.run = run

proc clearWork*(clear: JobCountClear; access: RecordsAccess; sink: CountSink;
    holdBefore, holdAfter: bool): JobWork =
  ## The job that runs `runClear` against the records database.
  result = proc (ctx: JobContext) {.gcsafe.} =
    sink.run = clearOnWorker(ctx, clear, access, holdBefore, holdAfter)

func named(o: FileOutcome): string =
  if o.path.len > 0: o.path else: "file " & $o.ordinal

func outcome*(run: JobCountRun; clearing: bool): string =
  ## The sentence a finished commit or clear says, including each file.
  if clearing:
    if run.applied:
      result = "The job counts were cleared"
      if run.kind.len > 0: result.add " and the project now counts " & run.kind & " files"
      result.add "."
    else:
      let why = if run.why.len > 0: run.why else: "the clear was not applied"
      result = "The job counts were not cleared: " & why.strip(chars = {'.'}) & "."
  else:
    var n = 0
    for o in run.outcomes:
      if o.applied: inc n
    if run.applied:
      result = $n & (if n == 1: " file was added." else: " files were added.")
    else:
      let why = if run.why.len > 0: run.why else: "nothing was added"
      result = "The job counts were not added: " & why.strip(chars = {'.'}) & "."
  if run.outcomes.len > 0:
    var bits: seq[string]
    for o in run.outcomes:
      if o.applied: bits.add named(o) & " added"
      elif o.why.len > 0: bits.add named(o) & " not added (" & o.why.strip(chars = {'.'}) & ")"
      else: bits.add named(o) & " not added"
    result.add " " & bits.join("; ") & "."
