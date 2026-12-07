## The job counts' shared preview: one scan of a selection whose result both the Missing traces
## and the Trace quality report read (D326), and the handles that keep it. A report asks for the
## preview of its selection (`requestPreview`); a request with the key of the preview in force
## joins it, any other replaces it. The preview is retired when it is replaced, when its scan is
## cancelled or fails, when the last report reading it closes (`closePreview`) and when the
## project is left (`leavePreview`); a retired scan's late result is never published. Nothing
## here writes the project's database. Session only, not saved.

import ../jobs

type
  JobCountConsumer* = enum
    ## A report that reads the preview.
    jcMissing, jcQuality

  PreviewStatus* = enum
    ## Where the preview in force is: none, its scan running, its result ready, or failed.
    psNone, psRunning, psReady, psFailed

  JobCountRequest* = object
    ## A report's ask: the selection and every input its figures depend on, named by `key`, and
    ## the scan to run when no preview of that key is in force. `sink` is what the scan fills;
    ## the caller keeps what the work reads in place alive until the work is back.
    key*: string
    spec*: JobSpec
    work*: JobWork
    sink*: RootRef

  JobCountsState* = object
    ## The preview in force and its readers.
    gen: uint64   ## bumps at each new preview; a scan of an older one is never published
    key: string
    job: JobId = NoJob
    status: PreviewStatus
    sink: RootRef ## nil while none is in force
    why: string   ## a failed scan's reason
    consumers: set[JobCountConsumer]

func previewGen*(j: JobCountsState): uint64 {.inline.} =
  ## The generation of the preview in force; a new preview takes a new one.
  j.gen

func previewKey*(j: JobCountsState): lent string {.inline.} =
  ## The key of the preview in force ("" for none).
  j.key

func previewStatus*(j: JobCountsState): PreviewStatus {.inline.} =
  ## Whether a preview is in force, running, ready or failed.
  j.status

func previewJob*(j: JobCountsState): JobId {.inline.} =
  ## The scan of the preview in force while it runs; `NoJob` otherwise.
  if j.status == psRunning: j.job else: NoJob

func previewWhy*(j: JobCountsState): lent string {.inline.} =
  ## Why the preview's scan failed ("" unless `psFailed`).
  j.why

func previewSink*(j: JobCountsState): RootRef {.inline.} =
  ## What the preview's scan fills, readable when `psReady`; nil when none is in force.
  j.sink

func previewConsumers*(j: JobCountsState): set[JobCountConsumer] {.inline.} =
  ## The reports reading the preview in force.
  j.consumers

proc drop(j: var JobCountsState) =
  inc j.gen
  j.key = ""
  j.job = NoJob
  j.status = psNone
  j.sink = nil
  j.why = ""
  j.consumers = {}

proc retire(j: var JobCountsState; jobs: Jobs) =
  ## Drops the preview in force: its scan is cancelled and its result, also a late one, is not
  ## published. The caller's hold on what the scan reads stays until the work is back.
  if j.status == psRunning and j.job != NoJob: discard jobs.cancel(j.job)
  j.drop()

proc closePreview*(j: var JobCountsState; jobs: Jobs; consumer: JobCountConsumer) =
  ## `consumer` no longer reads the preview; the last reader's close retires it.
  j.consumers.excl consumer
  if j.consumers == {} and j.status != psNone: j.retire(jobs)

proc requestPreview*(j: var JobCountsState; jobs: Jobs; consumer: JobCountConsumer;
    request: sink JobCountRequest): JobId =
  ## `consumer` reads the preview of `request.key`. With that key in force (running or ready),
  ## it joins it and nothing is submitted (`NoJob`); otherwise the preview in force is retired
  ## and `request`'s scan is submitted (its id, for the caller's holds). An empty key asks for
  ## nothing: the consumer stops reading, as `closePreview`.
  if request.key.len == 0:
    j.closePreview(jobs, consumer)
    return NoJob
  if request.key == j.key and j.status in {psRunning, psReady}:
    j.consumers.incl consumer
    return NoJob
  j.retire(jobs)
  j.key = request.key
  j.sink = request.sink
  j.status = psRunning
  j.consumers = {consumer}
  j.job = jobs.submit(request.spec, request.work)
  result = j.job

proc leavePreview*(j: var JobCountsState; jobs: Jobs) =
  ## The project is left: the preview is retired, whoever reads it.
  if j.status != psNone: j.retire(jobs)

proc ended*(j: var JobCountsState; job: JobInfo) =
  ## A finished job: the preview's scan makes the preview ready, or failed with its reason; a
  ## cancelled one retires it. Any other job, a retired scan's included, changes nothing.
  if job.id == NoJob or job.id != j.job or j.status != psRunning: return
  case job.state
  of jsDone:
    j.status = psReady
  of jsFailed:
    j.status = psFailed
    j.why = job.error
  of jsCancelled:
    j.drop()
  else:
    discard
