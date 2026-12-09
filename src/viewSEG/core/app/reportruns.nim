## The folder runs of the three folder reports: Missing traces, Trace quality and Vibrator QC.
## A run is started by its window's Run button or by an agent's run command (`core/reportrun`);
## both are the same job, recorded here, so the window shows what an agent started and an
## agent reads what the user started. A record holds the run's job, what it fills (`sink`, read
## by whoever knows its type) and how it ended: its stage stays after the job leaves the Jobs
## window's history. A Vibrator QC run that an agent starts lists its folder first (`listJob`)
## and judges what was listed when the listing ends (`ended`). Cancelling the listing's id, the
## one `run vibrator qc` answers, stops that run: judging does not start, and a judging job
## already stored is cancelled with it (`stopAnswered`). Session only, not saved.

import ../jobs

type
  FolderReport* = enum
    ## A report that runs over a folder.
    frMissing = "missing"     ## Missing traces
    frQuality = "quality"     ## Trace quality
    frVibrator = "vibratorQc" ## Vibrator QC of a folder

  RunStage* = enum
    ## Where a report's latest run is.
    rsNone = "none"           ## not run in this session
    rsListing = "listing"     ## Vibrator QC: its files are being listed
    rsRunning = "running"     ## its job waits or runs
    rsDone = "done"           ## its job ended; the sink holds the result
    rsCancelled = "cancelled" ## stopped before the end
    rsFailed = "failed"       ## its job failed (`why`)

  FolderRun* = object
    ## A report's latest run.
    serial*: int            ## bumps at each run; 0 before the first
    job*: JobId = NoJob     ## the job that runs or ran; NoJob while listing
    listJob*: JobId = NoJob ## Vibrator QC run by an agent: the listing before it
    stage*: RunStage
    folder*: string         ## the folder run
    subfolders*: bool       ## its subfolders were run too
    sink*: RootRef          ## what the job fills; read after it ended
    listSink*: RootRef      ## what the listing fills
    why*: string            ## a failed run's reason

  ReportRuns* = object
    ## The latest run of each folder report.
    runs: array[FolderReport, FolderRun]

  AnsweredStop* = object
    ## What cancelling the id `run vibrator qc` answered does to that run.
    held*: bool          ## that id was its listing, and the run was going: it is stopped
    also*: JobId = NoJob ## the judging job to cancel too, when it is another id

func run*(r: ReportRuns; report: FolderReport): lent FolderRun {.inline.} =
  ## The latest run of `report`.
  r.runs[report]

func running*(r: ReportRuns; report: FolderReport): bool {.inline.} =
  ## Whether `report` is listing or running now.
  r.runs[report].stage in {rsListing, rsRunning}

proc started*(r: var ReportRuns; report: FolderReport; job: JobId; folder: string;
    subfolders: bool; sink: RootRef) =
  ## Records a new run of `report` on `job`. A run with no job (nothing to scan) is done.
  let serial = r.runs[report].serial + 1
  r.runs[report] = FolderRun(serial: serial, job: job, folder: folder, subfolders: subfolders,
    sink: sink, stage: (if job == NoJob: rsDone else: rsRunning))

proc listing*(r: var ReportRuns; report: FolderReport; listJob: JobId; folder: string;
    subfolders: bool; listSink: RootRef) =
  ## Records a new run of `report` that lists `folder` on `listJob` before it judges.
  let serial = r.runs[report].serial + 1
  r.runs[report] = FolderRun(serial: serial, listJob: listJob, folder: folder,
    subfolders: subfolders, listSink: listSink, stage: rsListing)

proc stopAnswered*(r: var ReportRuns; jobs: Jobs; id: JobId): AnsweredStop =
  ## `id` is the job `run vibrator qc` answered (its listing). Stops that run, so a listing
  ## that has already ended does not go on to judge. `also` is the judging job when it is a
  ## different id and has not finished; a judging job that has already finished is left for
  ## `ended` to record.
  template run: untyped = r.runs[frVibrator]
  if run.listJob == NoJob or id != run.listJob: return
  if run.stage notin {rsListing, rsRunning}: return
  if run.job != NoJob and run.job != id:
    let info = jobs.info(run.job)
    if info.isSome and info.get.state in {jsDone, jsFailed, jsCancelled}: return
    result.also = run.job
  result.held = true
  run.stage = rsCancelled

proc judging*(r: var ReportRuns; report: FolderReport; job: JobId; sink: RootRef) =
  ## The listed run of `report` judges on `job` now; the same run, so its serial stays.
  r.runs[report].job = job
  r.runs[report].sink = sink
  r.runs[report].stage = rsRunning

proc refused*(r: var ReportRuns; report: FolderReport; why: string) =
  ## The listed run of `report` could not judge: it failed with `why`.
  r.runs[report].stage = rsFailed
  r.runs[report].why = why

func stageOf(state: JobState): RunStage =
  case state
  of jsQueued, jsRunning: rsRunning
  of jsDone: rsDone
  of jsCancelled: rsCancelled
  of jsFailed: rsFailed

proc ended*(r: var ReportRuns; job: JobInfo): bool =
  ## Takes the end of `job` when it is a run's. True when it is a listing that ended done, so
  ## its run judges now (`judging`, or `refused` when it cannot).
  result = false
  for report in FolderReport:
    template x: untyped = r.runs[report]
    if x.stage == rsRunning and job.id == x.job:
      x.stage = stageOf(job.state)
      x.why = job.error
    elif x.stage == rsListing and job.id == x.listJob:
      if job.state == jsDone: result = true
      else:
        x.stage = stageOf(job.state)
        x.why = job.error
