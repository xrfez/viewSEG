## The job counts' previews: one scan of a selection whose result both the Missing traces and the
## Trace quality report read (D326), and the handles that keep it. Each File and Folder tab of
## the two reports is a reader of its own (`JobCountConsumer`) and reads one preview at a time.
## A reader asks for the preview of its selection (`requestPreview`); a request with the key of
## a preview in force joins it, any other starts a scan. A reader's move or close
## (`closePreview`) leaves the other readers' previews alone: a preview is retired when its
## last reader leaves, when its scan is cancelled and when the project is left
## (`leavePreview`); a retired scan's late result is never published. The Database tabs' pages
## of the stored counts are kept here too (`core/app/jobcounttabs`). A commit of a staged
## selection, or a clear, is asked of the store thread on a job (`commitAdd`, `commitClear`);
## `ended` is the one place a finished commit or clear is taken, so a map refresh of stored
## counts hooks there. `beginAdd` commits a staged selection, or captures a ready preview and
## leaves `ended` to stage and commit it. Session only, not saved.

import ../jobs, jobcounttabs
import ../records/[jobcountwrite, storethread]
import jobcountcommit

export JobCountPlan, JobCountRun, jobCountQuestion

type
  JobCountConsumer* = enum
    ## A reader of a preview: a report's File tab, or its Folder tab.
    jcMissing, jcQuality, jcMissingFolder, jcQualityFolder

  PreviewStatus* = enum
    ## Where a preview is: none, its scan running, its result ready, or failed.
    psNone, psRunning, psReady, psFailed

  JobCountRequest* = object
    ## A reader's ask: the selection and every input its figures depend on, named by `key`, and
    ## the scan to run when no preview of that key can be joined. `sink` is what the scan fills;
    ## the caller keeps what the work reads in place alive until the work is back. `fresh`
    ## (the user asked for a run) joins a scan still running but not a finished one.
    key*: string
    spec*: JobSpec
    work*: JobWork
    sink*: RootRef
    fresh*: bool
    capture*: JobWork ## stashed with the preview; `beginAdd` runs it when nothing is staged
    box*: CaptureBox

  CaptureBox* = ref object
    ## What a preview's capture fills, and what the add that started it needs to commit.
    ## The worker writes `plan` and `why`; the UI thread fills the rest before submit.
    plan*: JobCountPlan
    why*: string
    previewKey*: string
    inputsNow*: string
    access*: RecordsAccess
    held*: string
    fromAgent*, confirmed*, inProject*: bool
    askPass*: int
    readOnlyWhy*: string
    usedSpec*: JobGridSpec ## the grid the capture binned on; `on` when it had one

  Preview = object
    gen: uint64
    key: string
    job: JobId
    status: PreviewStatus
    sink: RootRef
    why: string ## a failed scan's reason
    consumers: set[JobCountConsumer]
    capture: JobWork
    box: CaptureBox

  JobCountsState* = object
    ## The previews in force with their readers, the Database tabs, and a staged commit.
    gen: uint64                          ## bumps at each new preview
    previews: seq[Preview]               ## each has a reader
    inputs: RootRef                      ## the job inputs captured last (`keepInputs`)
    inputsKey: string
    tabs*: array[CountReport, CountView] ## the Database tab of each report
    commitJob: JobId = NoJob
    commitOn: bool
    captureOn: bool
    captureJob: JobId = NoJob
    captureBox: CaptureBox
    commitClearing: bool
    commitSink: CountSink
    staged: JobCountPlan
    hasStaged: bool
    lastRun: JobCountRun
    heldSpec: JobGridSpec                ## the grid the last capture binned on
    hasHeld: bool

func find(j: JobCountsState; consumer: JobCountConsumer): int =
  for i, p in j.previews:
    if consumer in p.consumers: return i
  -1

func previewGen*(j: JobCountsState; consumer: JobCountConsumer): uint64 =
  ## The generation of the preview `consumer` reads (a new preview takes a new one); 0 for none.
  let i = j.find(consumer)
  if i < 0: 0'u64 else: j.previews[i].gen

func previewStatus*(j: JobCountsState; consumer: JobCountConsumer): PreviewStatus =
  ## Whether `consumer` reads a preview, and whether it is running, ready or failed.
  let i = j.find(consumer)
  if i < 0: psNone else: j.previews[i].status

func previewJob*(j: JobCountsState; consumer: JobCountConsumer): JobId =
  ## The scan of the preview `consumer` reads while it runs; `NoJob` otherwise.
  let i = j.find(consumer)
  if i >= 0 and j.previews[i].status == psRunning: j.previews[i].job else: NoJob

func previewWhy*(j: JobCountsState; consumer: JobCountConsumer): string =
  ## Why the scan of `consumer`'s preview failed ("" unless `psFailed`).
  let i = j.find(consumer)
  if i < 0: "" else: j.previews[i].why

func previewSink*(j: JobCountsState; consumer: JobCountConsumer): RootRef =
  ## What the scan of `consumer`'s preview fills, readable when `psReady`; nil for none.
  let i = j.find(consumer)
  if i < 0: nil else: j.previews[i].sink

func previewConsumers*(j: JobCountsState;
    consumer: JobCountConsumer): set[JobCountConsumer] =
  ## The readers of the preview `consumer` reads, itself included; empty for none.
  let i = j.find(consumer)
  if i < 0: {} else: j.previews[i].consumers

func writing*(j: JobCountsState): bool {.inline.} =
  ## Whether a capture, a commit or a clear is queued or still running.
  j.commitOn or j.captureOn

func commitJob*(j: JobCountsState): JobId {.inline.} =
  ## The commit or clear while it runs; `NoJob` otherwise.
  if j.commitOn: j.commitJob else: NoJob

func needsConfirm*(j: JobCountsState): bool {.inline.} =
  ## Whether the staged selection overwrites, and so must be confirmed.
  j.hasStaged and j.staged.needsConfirm

func commitRun*(j: JobCountsState): lent JobCountRun {.inline.} =
  ## The last finished commit or clear.
  j.lastRun

func hasHeldGrid*(j: JobCountsState): bool {.inline.} =
  ## Whether a capture this session binned on a grid (`heldGrid`).
  j.hasHeld

func heldGrid*(j: JobCountsState): JobGridSpec {.inline.} =
  ## The grid the last capture binned on. Meaningful when `hasHeldGrid`.
  j.heldSpec

func keptInputs*(j: JobCountsState; key: string): RootRef =
  ## The job inputs kept under `key` (`keepInputs`); nil when none are.
  if j.inputsKey == key: j.inputs else: nil

proc keepInputs*(j: var JobCountsState; key: string; inputs: sink RootRef) =
  ## Keeps job inputs captured from the program, so that the next preview of the same shot
  ## logs and survey does not copy them again.
  j.inputsKey = key
  j.inputs = inputs

proc closePreview*(j: var JobCountsState; jobs: Jobs; consumer: JobCountConsumer) =
  ## `consumer` no longer reads its preview; the last reader's close retires it: its scan is
  ## cancelled and its result, also a late one, is not published. The caller's hold on what
  ## the scan reads stays until the work is back.
  let i = j.find(consumer)
  if i < 0: return
  j.previews[i].consumers.excl consumer
  if j.previews[i].consumers == {}:
    if j.previews[i].status == psRunning: discard jobs.cancel(j.previews[i].job)
    j.previews.delete(i)

proc requestPreview*(j: var JobCountsState; jobs: Jobs; consumer: JobCountConsumer;
    request: sink JobCountRequest): JobId =
  ## `consumer` reads the preview of `request.key`. When one with that key is running, or is
  ## ready and the request is not `fresh`, it joins it and nothing is submitted (`NoJob`);
  ## otherwise `request`'s scan is submitted (its id, for the caller's holds). Either way
  ## `consumer` leaves the preview it read before. An empty key asks for nothing: the consumer
  ## stops reading, as `closePreview`.
  if request.key.len > 0:
    for i in countdown(j.previews.high, 0): # the newest of a key
      if j.previews[i].key == request.key and (j.previews[i].status == psRunning or
          j.previews[i].status == psReady and not request.fresh):
        let gen = j.previews[i].gen
        if consumer notin j.previews[i].consumers:
          j.closePreview(jobs, consumer)
          for p in j.previews.mitems:
            if p.gen == gen: p.consumers.incl consumer
        if not request.capture.isNil:
          for p in j.previews.mitems:
            if p.gen == gen:
              p.capture = request.capture
              p.box = request.box
        return NoJob
  j.closePreview(jobs, consumer)
  if request.key.len == 0: return NoJob
  inc j.gen
  result = jobs.submit(request.spec, request.work)
  j.previews.add Preview(gen: j.gen, key: request.key, job: result, status: psRunning,
    sink: request.sink, consumers: {consumer}, capture: request.capture, box: request.box)

proc leavePreview*(j: var JobCountsState; jobs: Jobs) =
  ## The project is left: every preview is retired, whoever reads it, what was read of the
  ## project is dropped, and a commit still running is cancelled.
  for p in j.previews:
    if p.status == psRunning: discard jobs.cancel(p.job)
  j.previews.setLen 0
  j.inputs = nil
  j.inputsKey = ""
  j.hasHeld = false
  j.heldSpec = JobGridSpec()
  j.tabs = default(array[CountReport, CountView])
  if j.captureOn and j.captureJob != NoJob: discard jobs.cancel(j.captureJob)
  j.captureOn = false
  j.captureJob = NoJob
  j.captureBox = nil
  if j.commitOn and j.commitJob != NoJob: discard jobs.cancel(j.commitJob)

proc noteCapture*(j: var JobCountsState; consumer: JobCountConsumer; work: JobWork;
    box: CaptureBox) =
  ## Stashes the capture of the preview `consumer` reads, run by `beginAdd` when nothing
  ## is staged. A join of a preview already in force replaces the stashed work with this one.
  let i = j.find(consumer)
  if i < 0 or box == nil: return
  j.previews[i].capture = work
  j.previews[i].box = box

proc readyAt(j: JobCountsState; consumer: int): int =
  if consumer > 0:
    if consumer > ord(JobCountConsumer.high) + 1: return -1
    let i = j.find(JobCountConsumer(consumer - 1))
    if i >= 0 and j.previews[i].status == psReady and not j.previews[i].capture.isNil:
      return i
    return -1
  for i, p in j.previews:
    if p.status == psReady and not p.capture.isNil: return i
  -1

proc dropStaged*(j: var JobCountsState) =
  ## Drops a staged selection that is not being committed, so the next add captures
  ## the preview again. A commit or a capture in progress is left alone.
  if j.commitOn or j.captureOn: return
  j.hasStaged = false
  j.staged = JobCountPlan()

proc stage*(j: var JobCountsState; plan: sink JobCountPlan): string =
  ## Captures `plan` for the next add. Refused, and the capture kept, while a commit runs.
  if j.commitOn: return "job counts are being committed"
  j.staged = plan
  j.hasStaged = true
  ""

proc start(j: var JobCountsState; jobs: Jobs; held, title: string; work: sink JobWork;
    sink: CountSink; clearing: bool): string =
  ## Retires every preview and submits `work`, which fills `sink`. The exclusive hold
  ## is the records file.
  for p in j.previews:
    if p.status == psRunning: discard jobs.cancel(p.job)
  j.previews.setLen 0
  j.commitSink = sink
  j.commitClearing = clearing
  j.commitOn = true
  var spec = JobSpec(title: title, lane: jlBackground, userWrite: true, auto: true)
  if held.len > 0: spec.exclusive = @[held]
  try:
    j.commitJob = jobs.submit(spec, work)
  except CatchableError as e:
    j.commitOn = false
    j.commitSink = nil
    return e.msg
  ""

proc commitAdd*(j: var JobCountsState; jobs: Jobs; access: RecordsAccess; held: string;
    fromAgent, confirmed: bool; askPass: int; inProject: bool; readOnlyWhy: string): string =
  ## Starts the staged add, or says why not. An unconfirmed overwrite from a window
  ## returns "" and starts nothing. An agent's confirmation is ignored.
  if j.commitOn: return "job counts are being committed"
  let ask = j.needsConfirm
  if fromAgent and ask and askPass <= 0: return "an add is asked first"
  if not fromAgent and ask and not confirmed: return ""
  if not inProject: return "no project is open"
  if readOnlyWhy.len > 0: return "the project is open read-only (" & readOnlyWhy & ")"
  if not j.hasStaged: return "no selection is staged"
  let why = refuse(j.staged)
  if why.len > 0: return why
  if access.isNone: return "the records database is not open"
  let sink = CountSink()
  j.start(jobs, held, AddJobCountsTitle, addWork(j.staged, access, sink),
    sink, clearing = false)

proc beginAdd*(j: var JobCountsState; jobs: Jobs; access: RecordsAccess; held: string;
    fromAgent, confirmed: bool; askPass: int; inProject: bool; readOnlyWhy: string;
    consumer: int): string =
  ## Commits the staged selection, or captures a ready preview and leaves `ended` to stage
  ## and commit it. `consumer` 0 is any ready preview; otherwise `ord` of the reader plus one.
  if j.commitOn or j.captureOn: return "job counts are being committed"
  if j.hasStaged:
    return j.commitAdd(jobs, access, held, fromAgent, confirmed, askPass, inProject,
      readOnlyWhy)
  let i = j.readyAt(consumer)
  if i < 0 or j.previews[i].box == nil: return "no selection is staged"
  if not inProject: return "no project is open"
  if readOnlyWhy.len > 0: return "the project is open read-only (" & readOnlyWhy & ")"
  if access.isNone: return "the records database is not open"
  let box = j.previews[i].box
  box.access = access
  box.held = held
  box.fromAgent = fromAgent
  box.confirmed = confirmed
  box.askPass = askPass
  box.inProject = inProject
  box.readOnlyWhy = readOnlyWhy
  if box.inputsNow.len == 0: box.inputsNow = box.previewKey
  j.captureBox = box
  j.captureOn = true
  var spec = JobSpec(title: "Capture the job counts", lane: jlBackground, userWrite: true,
    auto: true)
  if held.len > 0: spec.exclusive = @[held]
  try:
    j.captureJob = jobs.submit(spec, j.previews[i].capture)
  except CatchableError as e:
    j.captureOn = false
    j.captureBox = nil
    return e.msg
  ""

proc commitClear*(j: var JobCountsState; jobs: Jobs; access: RecordsAccess; held: string;
    fromAgent, confirmed: bool; askPass: int; inProject: bool; readOnlyWhy: string;
    setKind: bool; kind: string): string =
  ## Starts a clear, or says why not. Unconfirmed from a window returns "" and
  ## starts nothing. An agent's confirmation is ignored.
  if j.commitOn: return "job counts are being committed"
  if fromAgent and askPass <= 0: return "a clear is asked first"
  if not fromAgent and not confirmed: return ""
  if not inProject: return "no project is open"
  if readOnlyWhy.len > 0: return "the project is open read-only (" & readOnlyWhy & ")"
  let prepared = preparedClear(setKind, kind)
  if prepared.why.len > 0: return prepared.why
  if access.isNone: return "the records database is not open"
  let sink = CountSink()
  j.start(jobs, held, ClearJobCountsTitle, clearWork(prepared.clear, access, sink),
    sink, clearing = true)

proc ended*(j: var JobCountsState; job: JobInfo; jobs: Jobs): string =
  ## A finished job. A preview's scan makes the preview ready, or failed with its reason; a
  ## cancelled one retires it. A capture stages its plan and commits it. A commit or a clear
  ## is taken here, and only here: the sentence says what it came to, and a clear that was
  ## applied, or an add that asked every file, drops the staged selection. Any other job, a retired scan's included, changes
  ## nothing and returns "".
  if j.captureOn and job.id != NoJob and job.id == j.captureJob:
    j.captureOn = false
    j.captureJob = NoJob
    let box = j.captureBox
    j.captureBox = nil
    if job.state == jsCancelled:
      return "cancelled before the ask"
    if job.state == jsFailed:
      return if job.error.len > 0: job.error else: "the job failed"
    if box == nil: return "no selection is staged"
    if box.why.len > 0: return box.why
    if box.usedSpec.on:
      j.heldSpec = box.usedSpec
      j.hasHeld = true
    let staged = j.stage(box.plan)
    if staged.len > 0: return staged
    return j.commitAdd(jobs, box.access, box.held, box.fromAgent, box.confirmed, box.askPass,
      box.inProject, box.readOnlyWhy)
  if j.commitOn and job.id != NoJob and job.id == j.commitJob:
    let clearing = j.commitClearing
    var run = if j.commitSink == nil: JobCountRun() else: j.commitSink.run
    if job.state == jsCancelled and not run.applied and run.why.len == 0:
      run.why = "cancelled before the ask"
    elif job.state == jsFailed and run.why.len == 0:
      run.why = if job.error.len > 0: job.error else: "the job failed"
    # a clear that landed, or an add that asked every file, is done with the selection: the
    # next add captures a preview again. A cancelled add keeps it, so it can go on.
    if (clearing and run.applied) or (not clearing and job.state == jsDone and
        run.why.len == 0):
      j.hasStaged = false
      j.staged = JobCountPlan()
    j.commitOn = false
    j.commitJob = NoJob
    j.commitSink = nil
    j.lastRun = run
    return outcome(run, clearing)
  if job.id == NoJob: return ""
  for i in 0 ..< j.previews.len:
    if j.previews[i].job == job.id and j.previews[i].status == psRunning:
      case job.state
      of jsDone:
        j.previews[i].status = psReady
      of jsFailed:
        j.previews[i].status = psFailed
        j.previews[i].why = job.error
      of jsCancelled:
        j.previews.delete(i)
      else:
        discard
      return ""
  ""
