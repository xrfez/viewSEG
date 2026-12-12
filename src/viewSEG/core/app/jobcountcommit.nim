## Commits an add of job counts, or clears them, through the store thread. The
## add is fed one file at a time (`AddFeed`): a cancel before that file's ask
## sends nothing, and an unreadable file is recorded and not asked. After an ask
## is handed, a timeout counts as applied: the store still runs a request it was
## given. A failure of one file is recorded and the later files are still asked.
## The worker names its phase before the first ask (`CommitPhase`, `ClearPhase`)
## and after each file's (`FileSentPhase`), so a job hook can hold it there.

import std/[options, strutils]
import ../jobs
import ../records/[jobcountswitches, jobcountwrite, storeprotocol, storethread]

type
  AddStep* = object
    ## One file of an add, as the producer yields it. `readable` false is recorded
    ## and not asked; it is not numbered.
    path*: string
    readable*: bool
    commit*: JobFileCommit

  AddFeed* = proc (): tuple[step: AddStep, done: bool] {.gcsafe.}
    ## The next file, or `done` when the selection is finished. Called once per file.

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
  AddFeedObj* {.acyclic.} = object of RootObj
    ## An add's feed, given to the job by address. The submitter keeps it until the
    ## work is back; the work calls it and does not change it.
    call*: AddFeed
  AddFeedPin* = ref AddFeedObj
  FileAskObj* {.acyclic.} = object of RootObj
    ## An add's ask, given to the job by address. The submitter keeps it until the
    ## work is back; the work calls it and does not change it.
    call*: FileAsk
  FileAskPin* = ref FileAskObj
  ClearAskObj* {.acyclic.} = object of RootObj
    ## A clear's ask, given to the job by address. The submitter keeps it until the
    ## work is back; the work calls it and does not change it.
    call*: ClearAsk
  ClearAskPin* = ref ClearAskObj
  StopAsk* = proc (): bool {.gcsafe.}
  SentNote* = proc () {.gcsafe.}

  CountSinkObj* {.acyclic.} = object of RootObj
    ## What the worker fills. The UI thread reads it after the job has ended.
    ## `usedSpec` is the grid the add binned on, when it had one. The submitter
    ## keeps it alive until that job's work is back (`holdRef`).
    run*: JobCountRun
    usedSpec*: JobGridSpec
  CountSink* = ref CountSinkObj

const
  AddJobCountsTitle* = "Add the job counts"
  ClearJobCountsTitle* = "Clear the job counts"
  CommitPhase* = "committing the job counts" ## the add's phase before its first ask
  FileSentPhase* = "a file was sent"         ## the add's phase after each file's ask
  ClearPhase* = "clearing the job counts"    ## the clear's phase before its ask

func word(switch: JobSwitch): string {.inline.} =
  if switch == jswAppend: "append" else: "overwrite"

func byFilesWords*(receivers: bool): string =
  ## What an add gives a side that was not chosen (the receivers, else the sources): the
  ## default of the gathers its files are, which the add reads from those files.
  let (shot, sliced) = (defaultSwitches(jgkShot), defaultSwitches(jgkReceiver))
  word(if receivers: shot.receivers else: shot.sources) & " with shot gathers, " &
    word(if receivers: sliced.receivers else: sliced.sources) & " with receiver gathers"

func switchWords*(choice: JobSwitchChoice): array[2, string] =
  ## The switches an add will use, a sentence for the receivers and one for the sources: a
  ## side the user chose by its word, any other by what the gathers of the add's files
  ## give it (`byFilesWords`). True whatever gathers the project counts, or none yet.
  for i, (side, pick) in [("Receivers", choice.receivers), ("Sources", choice.sources)]:
    result[i] = side & ": " & (if pick.isSome: word(pick.get) else: byFilesWords(i == 0)) & "."

func jobCountQuestion*(clearing: bool; project = ""; kind = "";
    choice = JobSwitchChoice()): string =
  ## What a clear, or an add, asks first. Every add is asked, an append as an overwrite,
  ## and names the switches it will use, chosen or not (`switchWords`). A clear names
  ## `project`; with a `kind` ("shot" or "receiver") it is that change of the gathers counted.
  if not clearing:
    return "Add the job counts over what the project already holds? " &
      switchWords(choice).join(" ")
  let named = if project.len > 0: "project " & project else: "the project"
  result = if kind.len == 0: "Clear the job counts of " & named & "?"
    else: "Set " & named & " to count " & kind & " gathers? Mixing shot and receiver " &
      "gathers is not supported: the change clears every job count."
  result.add " Survey stations, the shot log and the preplots stay."

func askApplied*(kind: AnswerKind; wrote: bool): bool =
  ## A handed ask counts as applied when the store wrote it, or when the deadline
  ## came after it was handed and the store still runs it.
  kind == akTimeout or (kind == akOk and wrote)

func overwrites*(kind: JobGatherKind; switches: JobSwitches): bool =
  ## Whether `switches` replace the side `kind` owns.
  let own = if kind == jgkReceiver: switches.receivers else: switches.sources
  own == jswOverwrite

const
  MixedFiles* = "the selection mixes shot and receiver files"
  NeitherKind* = "the project counts neither shot nor receiver files"
  NoFileStaged* = "no file is staged"
  NothingSelected* = "nothing is selected to add" ## no preview of the press's tab is ready

func refuseAdd*(kind: string; mixed: bool; files: int): string =
  ## Why an add of `files` files of `kind` must not be asked, or "" when it may.
  ## No file is asked. A kind the project does not count, a mix, and an empty
  ## selection are refused in words.
  if mixed: return MixedFiles
  if kind notin ["shot", "receiver"]: return NeitherKind
  if files <= 0: return NoFileStaged
  ""

const NeitherGather = "the gather kind is neither shot nor receiver"

func clearRefusal*(writing, inProject: bool; readOnlyWhy: string; setKind = false;
    kind = ""): string =
  ## Why a clear, or a change of the gathers counted, cannot run; "" when it may. The
  ## window, the menu and an agent are refused in these words.
  if writing: return "job counts are being committed"
  if not inProject: return "no project is open"
  if readOnlyWhy.len > 0: return "the project is open read-only (" & readOnlyWhy & ")"
  if setKind and kind notin ["shot", "receiver"]: return NeitherGather
  ""

proc preparedClear*(setKind: bool; kind: string): tuple[clear: JobCountClear, why: string] =
  ## The clear to ask. With `setKind`, `kind` is "shot" or "receiver".
  if not setKind: return
  if kind == "shot": result.clear = JobCountClear(setKind: true, kind: jgkShot)
  elif kind == "receiver": result.clear = JobCountClear(setKind: true, kind: jgkReceiver)
  else: result.why = NeitherGather

proc runAdd*(kind: string; generation, shotRevision: int64; mixed: bool;
    feed: AddFeed; ask: FileAsk; stop: StopAsk;
    sentNote: SentNote = nil): JobCountRun {.gcsafe.} =
  ## Asks each readable file `feed` yields, in that order, unless the add is
  ## refused or a cancel arrives before that file's ask. An unreadable file is
  ## recorded and skipped, and not numbered. A raise from `ask` does not mark
  ## that file applied. `sentNote` is called after each file's ask. `kind` is
  ## "shot" or "receiver"; `generation` and `shotRevision` are what every asked
  ## file was read at.
  let why = refuseAdd(kind, mixed, 1)
  if mixed or kind notin ["shot", "receiver"]: return JobCountRun(why: why)
  var sent = false
  var any = false
  while true:
    if feed.isNil: break
    let next = feed()
    if next.done: break
    any = true
    let step = next.step
    if not step.readable:
      result.outcomes.add FileOutcome(path: step.path, ordinal: -1,
        why: "the file could not be read")
      continue
    if step.commit.generation != generation:
      result.why = "a file was read at another generation"
      return
    if step.commit.shotRevision != shotRevision:
      result.why = "a file was keyed against another shot table"
      return
    if kind == "shot" and step.commit.kind != jgkShot:
      result.why = "a file is not a shot gather"
      return
    if kind == "receiver" and step.commit.kind != jgkReceiver:
      result.why = "a file is not a receiver gather"
      return
    if stop():
      result.why = if sent: "cancelled after a file was sent"
                   else: "cancelled before the ask"
      return
    var one: tuple[applied: bool, why: string]
    try:
      one = ask(step.commit)
    except CatchableError as e:
      one = (false, e.msg)
    sent = true
    result.outcomes.add FileOutcome(path: step.path, ordinal: step.commit.ordinal,
      applied: one.applied, why: one.why)
    if one.applied: result.applied = true
    if sentNote != nil: sentNote()
  if not any and result.why.len == 0: result.why = NoFileStaged

proc runClear*(clear: JobCountClear; ask: ClearAsk; stop: StopAsk): JobCountRun {.gcsafe.} =
  ## Asks one clear, unless cancelled first. A raise does not mark it applied.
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

proc clearOnWorker(ctx: JobContext; clear: JobCountClear;
    access: RecordsAccess): JobCountRun {.gcsafe.} =
  proc stopped(): bool {.gcsafe.} = ctx.cancelled
  try:
    ctx.setPhase(ClearPhase)
    result = runClear(clear, clearAsk(access), stopped)
  except CatchableError as e:
    if not result.applied and result.why.len == 0: result.why = e.msg

proc addWork*(kind: string; generation, shotRevision: int64; mixed: bool;
    feed: ptr AddFeedObj; ask: ptr FileAskObj; sink: ptr CountSinkObj): JobWork {.jobMaker.} =
  ## The job that runs `runAdd` against a test ask, into `sink` (not nil). `feed` and
  ## `ask` (not nil) are addresses: the work calls them and does not change them. The
  ## caller keeps all three until the work is back (`holdRef` for what it may drop).
  ## The sink is filled before the job ends. Locals, not the parameters: a closure
  ## that names a parameter sees it cleared once this proc returns.
  let keptKind = kind
  let keptGen = generation
  let keptRev = shotRevision
  let keptMixed = mixed
  let feeding = feed
  let asking = ask
  let box = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    proc stopped(): bool {.gcsafe.} = ctx.cancelled
    proc sentNote() {.gcsafe.} = ctx.setPhase(FileSentPhase)
    proc next(): tuple[step: AddStep, done: bool] {.gcsafe.} = feeding.call()
    proc one(file: JobFileCommit): tuple[applied: bool, why: string] {.gcsafe.} =
      asking.call(file)
    var run = JobCountRun()
    try:
      ctx.setPhase(CommitPhase)
      run = runAdd(keptKind, keptGen, keptRev, keptMixed, next, one, stopped,
        sentNote)
    except CatchableError as e:
      if not run.applied and run.why.len == 0: run.why = e.msg
    box.run = run

proc clearWork*(clear: JobCountClear; ask: ptr ClearAskObj;
    sink: ptr CountSinkObj): JobWork {.jobMaker.} =
  ## The job that runs `runClear` against a test ask, into `sink` (not nil). `ask`
  ## (not nil) is that address: the work calls it and does not change it. The caller
  ## keeps both until the work is back (`holdRef` for what it may drop).
  let clearing = clear
  let asking = ask
  let box = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    proc stopped(): bool {.gcsafe.} = ctx.cancelled
    proc one(clear: JobCountClear): tuple[applied: bool, generation: int64,
        kind, why: string] {.gcsafe.} = asking.call(clear)
    var run = JobCountRun()
    try:
      ctx.setPhase(ClearPhase)
      run = runClear(clearing, one, stopped)
    except CatchableError as e:
      if not run.applied and run.why.len == 0: run.why = e.msg
    box.run = run

proc clearWork*(clear: JobCountClear; access: RecordsAccess;
    sink: ptr CountSinkObj): JobWork {.jobMaker.} =
  ## The job that runs `runClear` against the records database, into `sink` (not
  ## nil). The caller keeps `sink` alive until the work is back (`holdRef`).
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    into.run = clearOnWorker(ctx, clear, access)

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
