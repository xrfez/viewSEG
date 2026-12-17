## A single dropped path is classified on a job before a browse can replace Files.

import std/[options, os]
import ../[command, filesystem, inbox, jobs, project]

type BrowseDrop* = object
  ## The drop whose classification can still be acted on.
  job: JobId = NoJob
  browse: Command

proc cancel*(drop: var BrowseDrop; jobs: Jobs) =
  ## A newer browse supersedes this one, including results already in the inbox.
  discard jobs.cancel(drop.job)
  drop = BrowseDrop()

proc classify*(drop: var BrowseDrop; path: string; cmd: Command; jobs: Jobs; to: Poster;
    refusal: SurveyRefusal) =
  ## Classifies a drop with a single path. The original browse waits for the result.
  ## The browse retains the reason survey work was refused when the path was dropped.
  ## A named project document goes to Open so it can report a refusal.
  var browse = cmd
  browse.projectDrop = false
  browse.surveyRefusalAtDrop = refusal
  drop.browse = move browse
  drop.job = jobs.submit(JobSpec(title: "Check " & path.extractFilename, lane: jlBackground),
    proc (ctx: JobContext) {.gcsafe.} =
    let project =
      if fs.dirExists(path):
        if fs.fileExists(path / ProjectFileName): path else: ""
      elif path.extractFilename == ProjectFileName:
        path.parentDir
      else:
        ""
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    to.post Msg(kind: mkDropped, job: ctx.id, droppedProject: project))

proc take*(drop: var BrowseDrop; job: JobId): Option[Command] =
  ## Takes the waiting browse if it belongs to this job, forgetting it in the process.
  if drop.job == job:
    drop.job = NoJob
    result = some(move drop.browse)
