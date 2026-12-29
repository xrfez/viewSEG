## Starts the folder runs of Missing traces, Trace quality and Vibrator QC: the one place both
## a window's Run button and an agent's run command (`ckRunMissing`, `ckRunQuality`,
## `ckRunVibratorQc`) start them, so the two are the same job with the same options. Each run is
## recorded in `core/app/reportruns`, where the window and the agent's `state` read it.
##
## Missing traces and Trace quality run the folder the window keeps in the settings (`report
## options` sets it), with its subfolders and untold choices, on the job counts' shared preview
## (`requestJobCountPreview`, its Folder tab's reader). Vibrator QC judges files against the
## project's vibrator QC configuration: the window's ticked files (`judgeFiles`), or, for an
## agent, every listed signature file of a folder, listed first (`ckRunVibratorQc`); a listing
## with subfolders stops at `MaxTreeFiles`. A run is refused while the report's previous run is
## going, with the sentence the window's greyed button gives. Running writes no file.

{.used.}

import std/[options, os]
import jobs, missingjobs, qualityjobs, reportdocs, state, vibfolderconf, vibfolderjobs,
  vibfolderqc

export RunGoingWhy

const
  NeedVibFolderWhy* = "Name the folder whose signature files are judged (vibFolder)."
  NoSignatureFiles* = "The folder holds no vibrator signature file."

proc runMissing*(st: var AppState): string =
  ## Checks the Missing traces window's folder with its options; why not, or "".
  result = rwMissing.runWhy(st)
  if result.len > 0: return
  let (inputs, inputsKey) = st.appJobCountInputs
  let v = st.settings.missing
  let sink = st.requestJobCountPreview(jcMissingFolder, inputs, inputsKey, @[], v.folder,
    v.subfolders, some(v.untold), missingSpec(v.folder, @[v.folder]).title, fresh = true)
  st.reportRunsOf.started(frMissing, st.jobCounts.previewJob(jcMissingFolder), v.folder,
    v.subfolders, sink)

proc runQuality*(st: var AppState): string =
  ## Measures the Trace quality window's folder with its options; why not, or "".
  result = rwQuality.runWhy(st)
  if result.len > 0: return
  let (inputs, inputsKey) = st.appJobCountInputs
  let v = st.settings.quality
  let name = v.folder.extractFilename
  let sink = st.requestJobCountPreview(jcQualityFolder, inputs, inputsKey, @[], v.folder,
    v.subfolders, some(v.untold),
    (if name.len == 0: "Trace quality" else: "Trace quality in " & name), fresh = true)
  st.reportRunsOf.started(frQuality, st.jobCounts.previewJob(jcQualityFolder), v.folder,
    v.subfolders, sink)

func visibleJob*(st: AppState; job: JobInfo): JobInfo =
  ## Shows a successful Trace quality folder job as running until the inbox announces its end.
  result = job
  let run = st.folderRun(frQuality)
  if job.state == jsDone and job.id == run.job and run.stage == rsRunning:
    result.state = jsRunning

proc vibratorRunWhy*(st: AppState; config: VibQcConfig): string =
  ## Why Vibrator QC does not run now with `config` (`vibQcConfig`); "" when it can.
  let refusal = runRefusal(st)
  if refusal.len > 0: refusal
  elif config.blocked.len > 0: config.blocked
  elif st.folderRun(frVibrator).stage in {rsListing, rsRunning}: RunGoingWhy
  else: ""

proc submitJudge(st: AppState; config: VibQcConfig; files: seq[FolderListed]): (JobId,
    FolderQcSink) =
  let sink = FolderQcSink()
  let job = st.jobs.submit(folderQcSpec(files, config.reference.path),
    folderQcWork(config.ask, config.weights, files, addr sink[], st.settings.units,
      reference = config.reference, choices = folderChoices(st, files)))
  st.holdRef(job, sink)
  (job, sink)

proc judgeFiles*(st: var AppState; config: VibQcConfig; files: seq[FolderListed];
    choice: FolderChoice): FolderQcSink =
  ## Judges `files`, the window's ticked files of `choice`, with `config`: the Run button.
  ## The caller checked `vibratorRunWhy`.
  let (job, sink) = st.submitJudge(config, files)
  st.reportRunsOf.started(frVibrator, job, choice.folder, choice.subfolders, sink)
  sink

proc runVibrator(st: var AppState; cmd: Command): string =
  ## An agent's run: lists `cmd.vibFolder`, then judges every file listed (`judgeListed`).
  if cmd.vibFolder.len == 0: return NeedVibFolderWhy
  result = st.vibratorRunWhy(vibQcConfig(st))
  if result.len > 0: return
  let choice = FolderChoice(folder: cmd.vibFolder, subfolders: cmd.vibSubfolders)
  let listSink = FolderListSink()
  let job = st.jobs.submit(folderListSpec(choice), folderListWork(choice, addr listSink[]))
  st.holdRef(job, listSink)
  st.reportRunsOf.listing(frVibrator, job, choice.folder, choice.subfolders, listSink)

proc judgeListed(st: var AppState) =
  ## The listing of an agent's Vibrator QC run ended: judges what it listed, with the
  ## configuration in force now, or says why it cannot.
  let run = st.folderRun(frVibrator)
  let listed = FolderListSink(run.listSink)
  let files = if listed.isNil: @[] else: listed.files
  let config = vibQcConfig(st)
  var why = runRefusal(st)
  if why.len == 0:
    why = if config.blocked.len > 0: config.blocked
      elif files.len == 0: NoSignatureFiles
      else: ""
  if why.len > 0: st.reportRunsOf.refused(frVibrator, why)
  else:
    let (job, sink) = st.submitJudge(config, files)
    st.reportRunsOf.judging(frVibrator, job, sink)

proc startRun(st: var AppState; cmd: Command): string =
  case cmd.kind
  of ckRunMissing: st.runMissing
  of ckRunQuality: st.runQuality
  of ckRunVibratorQc: st.runVibrator(cmd)
  else: "not a folder report's run"

setReportRunHooks(startRun, judgeListed)
