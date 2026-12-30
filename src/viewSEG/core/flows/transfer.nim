## Queues recording slices, shot-table SPS exports and records database transfers.
## Records the outcomes of slice and SPS export jobs.

import std/importutils
from std/os import extractFilename, parentDir
from std/strutils import endsWith
import ../[appstate, command, cutgather, cutgatherjobs, inbox, jobs, log, session, shotspsjobs]
from ../app/shotimport import drop
from ../app/shottable import ShotTablePath
from ../panels import MainPanel
from ../projectjobs/dbtransfer import backupDatabaseWork, importDatabaseWork
from ../reads/files import backupRunning, canonical, importRunning, recordsAccess, recordsOn,
  treatInForce
from ../reads/panels import shotSpsWhy, shotTableView, unitsInForce
from ../records/travelnames import isProjectId
from ../shotlogsps import ShotSpsResult
from base import busyJobCounts, diskIo, holdRef, ignore
from files import refuseSurveyWork

privateAccess(AppState)

proc finishCut*(state: var AppState; job: JobInfo) =
  ## The slice by shot log ended: its sentences go to the log, and the dialog
  ## has its outcome line and, when a file was written, the file's path.
  let res = if state.cutSink.isNil: CutResult() else: state.cutSink.result
  state.cutJob = NoJob
  state.cutSink = nil
  state.cutPath = ""
  let name = res.path.extractFilename
  if job.state == jsDone and res.ok:
    for line in res.lines: state.log.add(sevInfo, "slice by shot log", line)
    state.cutPath = res.path
    state.cutOutcome = (if res.lines.len > 0: res.lines[0] else: "Sliced.") & " Written to " &
      name & "."
  elif job.state == jsCancelled:
    state.cutOutcome = "The slice was cancelled" &
      (if res.removed: "; the partial file was removed." else: ".")
    state.log.add(sevWarning, "slice by shot log", state.cutOutcome)
  else:
    let why = if res.reason.len > 0: res.reason
              elif job.error.len > 0: job.error
              else: "the slice did not finish"
    state.cutOutcome = "The slice failed: " & why
    state.log.add(sevError, "slice by shot log", state.cutOutcome)

proc finishSps*(state: var AppState; job: JobInfo) =
  ## The SPS export ended: the Messages say what was written and what was left
  ## out, and the shot log window has the outcome and the file's path.
  let res = if state.spsSink.isNil: ShotSpsResult() else: state.spsSink.result
  let dest = if state.spsSink.isNil: "" else: state.spsSink.dest
  state.spsJob = NoJob
  state.spsSink = nil
  state.spsPath = ""
  let name = dest.extractFilename
  if job.state == jsDone and res.error.len == 0:
    state.spsPath = dest
    state.spsOutcome = spsSentences(res, name)
    state.log.add(sevInfo, "export SPS", state.spsOutcome)
  elif job.state == jsCancelled:
    state.spsOutcome = "The SPS export was cancelled."
    state.log.add(sevWarning, "export SPS", state.spsOutcome)
  else:
    let why = if res.error.len > 0: res.error
              elif job.error.len > 0: job.error
              else: "the export did not finish"
    state.spsOutcome = "The SPS export failed: " & (if why.endsWith('.'): why else: why & ".")
    state.log.add(sevError, "export SPS", state.spsOutcome)

proc cutGatherCmd*(state: var AppState; cmd: Command;
    cutProblem: proc(state: AppState): string {.nimcall.}) =
  ## Starts slicing the shown recording at shots from the shot table.
  ## Checks the recording and shot table with `cutProblem`, then the requested start
  ## before queuing the job so the caller gets the reason for a refusal.
  var why = state.cutProblem()
  if why.len == 0: why = cmd.cutOptions.startProblem
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if cmd.cutDest.len == 0:
    state.ignore(cmd, "no file name was given")
    return
  let shots = shotsInTime(shotTableView(state).view.rows)
  if shots.shots.len == 0:
    state.ignore(cmd, "the shot log has no shot with a time")
    return
  let s = state.sessions[state.shownFile(state.findPanel(MainPanel))]
  let dest = canonical(cmd.cutDest)
  var others: seq[string] = @[]
  for x in state.sessions: others.add x.diskPath
  state.cutSink = CutSink()
  state.cutOutcome = ""
  state.cutPath = ""
  var opts = cmd.cutOptions
  opts.units = state.unitsInForce
  opts.treatKind = state.treatInForce(s.path).kind # what the user forced for the file
  opts.logName = ShotTablePath
  state.cutJob = state.jobs.submit(cutGatherSpec(s.diskPath, dest),
    cutGatherWork(s.filePtr, s.diskPath, dest, shots, opts, addr state.cutSink[], others))
  state.holdRef(state.cutJob, state.cutSink)

proc exportShotSpsCmd*(state: var AppState; cmd: Command) =
  ## Starts the write of the shot table's source points as an SPS file, its cell edits
  ## with them. The job refuses a destination that exists.
  let why = state.shotSpsWhy(cmd.spsDest.len > 0)
  if why.len > 0:
    state.ignore(cmd, why)
    return
  let table = state.shotTableView
  let dest = canonical(cmd.spsDest)
  state.spsSink = SpsSink(dest: dest)
  state.spsRevision = table.revision
  state.spsOutcome = ""
  state.spsPath = ""
  state.spsJob = state.jobs.submit(spsExportSpec(dest),
    spsExportWork(table.view, cmd.spsOptions, dest, addr state.spsSink[]))
  state.holdRef(state.spsJob, state.spsSink)

proc importDatabase*(state: var AppState; cmd: Command) =
  ## Queues replacement of the local records database with the project folder's copy.
  ## Survey work can block the import. Unconfirmed window commands are ignored silently,
  ## and commands from agent control need prior confirmation.
  if (not state.importRunning and state.refuseSurveyWork()) or state.busyJobCounts(cmd): return
  if cmd.origin != coAgent and not cmd.confirmed: return
  if cmd.origin == coAgent and state.askPass <= 0:
    state.ignore(cmd, "an import is asked first")
  elif not state.inProject:
    state.ignore(cmd, "no project is open")
  elif not isProjectId(state.project.doc.id):
    state.ignore(cmd, "the project's id cannot be read")
  elif state.backupRunning:
    state.ignore(cmd, "a backup is already running")
  elif state.importRunning:
    state.ignore(cmd, "an import is already running")
  elif not state.recordsOn:
    state.ignore(cmd, "the records database is not open")
  else:
    state.importHold = true
    state.importFolder = state.project.dir
    state.importPath = state.recordsPath
    state.shotImport.drop(state.jobs)
    discard state.diskIo
    state.importJob = state.jobs.submit(
      JobSpec(title: "Import the records database", lane: jlBackground, userWrite: true),
      importDatabaseWork(state.importFolder, state.importPath, state.project.doc.id,
        state.recordsAccess, addr state.disk, state.inbox.poster))

proc backupDatabase*(state: var AppState; cmd: Command) =
  ## `ckBackupDatabase`: a background job copies the open project's records database into
  ## the project folder as `records.vsdb`. The folder and the database are the ones open
  ## now; a later close does not retarget the copy.
  if not state.inProject:
    state.ignore(cmd, "no project is open")
  elif state.backupRunning:
    state.ignore(cmd, "a backup is already running")
  elif state.importRunning:
    state.ignore(cmd, "an import is already running")
  elif not state.recordsOn:
    state.ignore(cmd, "the records database is not open")
  else:
    let folder = state.project.dir
    let local = state.recordsPath.parentDir
    discard state.diskIo
    state.backupJob = state.jobs.submit(
      JobSpec(title: "Backup the records database", lane: jlBackground, userWrite: true),
      backupDatabaseWork(folder, local, state.project.doc.id, state.recordsAccess,
        addr state.disk, state.inbox.poster))
