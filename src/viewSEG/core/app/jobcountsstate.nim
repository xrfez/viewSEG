## The job counts' previews: one scan of a selection whose result both the Missing traces and the
## Trace quality report read (D326), and the handles that keep it. Each File and Folder tab of
## the two reports is a reader of its own (`JobCountConsumer`) and reads one preview at a time.
## A reader asks for the preview of its selection (`requestPreview`); a request with the key of
## a preview in force joins it, any other starts a scan. A reader's move or close
## (`closePreview`) leaves the other readers' previews alone: a preview is retired when its
## last reader leaves, when its scan is cancelled and when the project is left
## (`leavePreview`); a retired scan's late result is never published. The Database tabs' pages
## of the stored counts are kept here too (`core/app/jobcounttabs`). Nothing here writes the
## project's database. Session only, not saved.

import ../jobs, jobcounttabs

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

  Preview = object
    gen: uint64
    key: string
    job: JobId
    status: PreviewStatus
    sink: RootRef
    why: string ## a failed scan's reason
    consumers: set[JobCountConsumer]

  JobCountsState* = object
    ## The previews in force with their readers, and the Database tabs.
    gen: uint64                          ## bumps at each new preview
    previews: seq[Preview]               ## each has a reader
    inputs: RootRef                      ## the job inputs captured last (`keepInputs`)
    inputsKey: string
    tabs*: array[CountReport, CountView] ## the Database tab of each report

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
        if consumer notin j.previews[i].consumers:
          let gen = j.previews[i].gen
          j.closePreview(jobs, consumer)
          for p in j.previews.mitems:
            if p.gen == gen: p.consumers.incl consumer
        return NoJob
  j.closePreview(jobs, consumer)
  if request.key.len == 0: return NoJob
  inc j.gen
  result = jobs.submit(request.spec, request.work)
  j.previews.add Preview(gen: j.gen, key: request.key, job: result, status: psRunning,
    sink: request.sink, consumers: {consumer})

proc leavePreview*(j: var JobCountsState; jobs: Jobs) =
  ## The project is left: every preview is retired, whoever reads it, and what was read of
  ## the project is dropped.
  for p in j.previews:
    if p.status == psRunning: discard jobs.cancel(p.job)
  j.previews.setLen 0
  j.inputs = nil
  j.inputsKey = ""
  j.tabs = default(array[CountReport, CountView])

proc ended*(j: var JobCountsState; job: JobInfo) =
  ## A finished job: a preview's scan makes the preview ready, or failed with its reason; a
  ## cancelled one retires it. Any other job, a retired scan's included, changes nothing.
  if job.id == NoJob: return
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
      return
