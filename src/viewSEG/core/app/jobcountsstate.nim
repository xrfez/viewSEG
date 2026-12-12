## The job counts' previews: one scan of a selection whose result both the Missing traces and the
## Trace quality report read (D326), and the handles that keep it. Each File and Folder tab of
## the two reports is a reader of its own (`JobCountConsumer`) and reads one preview at a time.
## A reader asks for the preview of its selection (`requestPreview`); a request with the key of
## a preview in force joins it, any other starts a scan. A reader's move or close
## (`closePreview`) leaves the other readers' previews alone: a preview is retired when its
## last reader leaves, when its scan is cancelled and when the project is left
## (`leavePreview`); a retired scan's late result is never published. The Database tabs' pages
## of the stored counts are kept here too (`core/app/jobcounttabs`). An add, or a clear, is
## asked of the store thread on a job (`startAdd`, `commitClear`); `ended` is the one place a
## finished add or clear is taken, so a map refresh of stored counts hooks there. A preview
## remembers the selection it was asked with; the add is built from that when it is pressed.
## The R and S switches chosen for the adds to come are here too (`chooseSwitches`).
## Session only, not saved.

import std/options
import ../jobs, jobcounttabs
import ../records/[jobcountswitches, jobcountwrite, storethread]
import jobcountcommit

export CountSink, JobCountRun, jobCountQuestion, clearRefusal, switchWords, byFilesWords
export JobSwitch, JobSwitchChoice, JobGatherKind, defaultSwitches, chosenSwitches
export ownerSwitch, destinationSwitch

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
    paths*: seq[string] ## the files the preview was asked with; empty for a folder
    folder*: string
    subfolders*: bool
    inputs*: RootRef ## the inputs the preview scanned with; the add does not write them

  Preview = object
    gen: uint64
    key: string
    job: JobId
    status: PreviewStatus
    sink: RootRef
    why: string ## a failed scan's reason
    consumers: set[JobCountConsumer]
    paths: seq[string]
    folder: string
    subfolders: bool
    inputs: RootRef

  JobCountsState* = object
    ## The previews in force with their readers, the Database tabs, and a commit.
    gen: uint64                          ## bumps at each new preview
    previews: seq[Preview]               ## each has a reader
    inputs: RootRef                      ## the job inputs captured last (`keepInputs`)
    inputsKey: string
    tabs*: array[CountReport, CountView] ## the Database tab of each report
    job*: CountView                      ## the Project window's look at the job (`metaOnly`)
    chosen: JobSwitchChoice              ## the R and S switches of the adds to come
    commitJob: JobId = NoJob
    commitOn: bool
    commitClearing: bool
    commitSetsKind: bool                 ## the clear under way changes the gathers counted
    commitSink: CountSink
    lastRun: JobCountRun
    heldSpec: JobGridSpec                ## the grid the last add binned on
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
  ## Whether an add or a clear is queued or still running.
  j.commitOn

func commitJob*(j: JobCountsState): JobId {.inline.} =
  ## The commit or clear while it runs; `NoJob` otherwise.
  if j.commitOn: j.commitJob else: NoJob

func commitPin*(j: JobCountsState): CountSink {.inline.} =
  ## The sink the commit or clear fills, while one runs; nil otherwise.
  if j.commitOn: j.commitSink else: nil

func addJobCountsWhy*(inProject: bool; readOnlyWhy: string; writing, ready: bool): string =
  ## Why Add is dimmed, or "" when a press may ask. The button and a test share it.
  if not inProject: return "no project is open"
  if readOnlyWhy.len > 0: return "the project is open read-only (" & readOnlyWhy & ")"
  if writing: return "job counts are being committed"
  if not ready: return "the preview is not ready"
  ""

func switchChoice*(j: JobCountsState): JobSwitchChoice {.inline.} =
  ## The R and S switches chosen for the adds to come.
  j.chosen

proc chooseSwitches*(j: var JobCountsState; inProject: bool; receivers, sources: string): string =
  ## Chooses the switches named, "append" or "overwrite"; "" leaves a side as it is and
  ## "default" gives it back to the gathers' default. Returns why nothing was changed.
  if not inProject: return "no project is open"
  var next = j.chosen
  proc take(word: string; side: var Option[JobSwitch]): bool =
    result = true
    case word
    of "": discard
    of "default": side = none(JobSwitch)
    of "append": side = some(jswAppend)
    of "overwrite": side = some(jswOverwrite)
    else: result = false
  if not take(receivers, next.receivers) or not take(sources, next.sources):
    return "a switch is append, overwrite or default"
  j.chosen = next
  ""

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
        for p in j.previews.mitems:
          if p.gen == gen:
            p.paths = request.paths
            p.folder = request.folder
            p.subfolders = request.subfolders
            if not request.inputs.isNil: p.inputs = request.inputs
        return NoJob
  j.closePreview(jobs, consumer)
  if request.key.len == 0: return NoJob
  inc j.gen
  result = jobs.submit(request.spec, request.work)
  j.previews.add Preview(gen: j.gen, key: request.key, job: result, status: psRunning,
    sink: request.sink, consumers: {consumer}, paths: request.paths, folder: request.folder,
    subfolders: request.subfolders, inputs: request.inputs)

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
  j.job = CountView()
  j.chosen = JobSwitchChoice()
  j.commitSetsKind = false # its end must not take the next project's choice
  if j.commitOn and j.commitJob != NoJob: discard jobs.cancel(j.commitJob)

proc readySelection*(j: JobCountsState; consumer: int): tuple[paths: seq[string];
    folder: string; subfolders: bool; inputs: RootRef; found: bool] =
  ## The selection a ready preview was asked with. `consumer` 0 is any ready preview;
  ## otherwise `ord` of the reader plus one. `found` false when none is ready.
  proc take(i: int): auto =
    let p = j.previews[i]
    (p.paths, p.folder, p.subfolders, p.inputs, true)
  if consumer > 0:
    if consumer > ord(JobCountConsumer.high) + 1: return
    let i = j.find(JobCountConsumer(consumer - 1))
    if i >= 0 and j.previews[i].status == psReady: return take(i)
    return
  for i, p in j.previews:
    if p.status == psReady: return take(i)

proc start(j: var JobCountsState; jobs: Jobs; held, title: string; work: sink JobWork;
    sink: CountSink; clearing: bool; setsKind = false): string =
  ## Retires every preview and submits `work`, which fills `sink`. The exclusive hold
  ## is the records file. `setsKind`: a clear that changes the gathers counted.
  for p in j.previews:
    if p.status == psRunning: discard jobs.cancel(p.job)
  j.previews.setLen 0
  j.commitSink = sink
  j.commitClearing = clearing
  j.commitSetsKind = setsKind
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

proc startAdd*(j: var JobCountsState; jobs: Jobs; access: RecordsAccess; held: string;
    fromAgent, confirmed: bool; askPass: int; inProject: bool; readOnlyWhy: string;
    work: sink JobWork; sink: CountSink): string =
  ## Starts `work`, the add built at the press, or says why not. An unconfirmed press
  ## from a window returns "" and starts nothing. An agent's confirmation is ignored.
  ## No `work` (nothing selected) is refused with `NothingSelected`.
  if j.commitOn: return "job counts are being committed"
  if fromAgent and askPass <= 0: return "an add is asked first"
  if not fromAgent and not confirmed: return ""
  if not inProject: return "no project is open"
  if readOnlyWhy.len > 0: return "the project is open read-only (" & readOnlyWhy & ")"
  if access.isNone: return "the records database is not open"
  if work.isNil: return NothingSelected
  j.start(jobs, held, AddJobCountsTitle, work, sink, clearing = false)

proc commitClear*(j: var JobCountsState; jobs: Jobs; access: RecordsAccess; held: string;
    fromAgent, confirmed: bool; askPass: int; inProject: bool; readOnlyWhy: string;
    setKind: bool; kind: string): string =
  ## Starts a clear, or says why not. Unconfirmed from a window returns "" and
  ## starts nothing. An agent's confirmation is ignored. With `setKind` the switches
  ## chosen stay until the change has taken effect (`ended`).
  if j.commitOn: return clearRefusal(true, inProject, readOnlyWhy)
  if fromAgent and askPass <= 0: return "a clear is asked first"
  if not fromAgent and not confirmed: return ""
  let why = clearRefusal(false, inProject, readOnlyWhy)
  if why.len > 0: return why
  let prepared = preparedClear(setKind, kind)
  if prepared.why.len > 0: return prepared.why
  if access.isNone: return "the records database is not open"
  let sink = CountSink()
  j.start(jobs, held, ClearJobCountsTitle, clearWork(prepared.clear, access, addr sink[]), sink,
    clearing = true, setsKind = setKind)

proc ended*(j: var JobCountsState; job: JobInfo; jobs: Jobs): string =
  ## A finished job. A preview's scan makes the preview ready, or failed with its reason; a
  ## cancelled one retires it. An add or a clear is taken here, and only here: the sentence
  ## says what it came to, and an add that binned on a grid keeps that grid for later scans.
  ## A change of the gathers counted that took effect gives the switches back to the new
  ## gathers' defaults; one that was cancelled or failed keeps the kind and the choice.
  ## Any other job, a retired scan's included, changes nothing and returns "".
  discard jobs
  if j.commitOn and job.id != NoJob and job.id == j.commitJob:
    let clearing = j.commitClearing
    var run = if j.commitSink == nil: JobCountRun() else: j.commitSink.run
    let spec = if j.commitSink == nil: JobGridSpec() else: j.commitSink.usedSpec
    if job.state == jsCancelled and not run.applied and run.why.len == 0:
      run.why = "cancelled before the ask"
    elif job.state == jsFailed and run.why.len == 0:
      run.why = if job.error.len > 0: job.error else: "the job failed"
    if not clearing and spec.on and run.applied:
      j.heldSpec = spec
      j.hasHeld = true
    # a choice made for the other gathers does not carry over to these
    if clearing and j.commitSetsKind and run.applied: j.chosen = JobSwitchChoice()
    j.commitSetsKind = false
    j.commitOn = false
    j.commitJob = NoJob
    j.commitSink = nil
    j.lastRun = run
    j.job = CountView() # the Project window reads the job again at once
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
