## Prepares the current survey's fold grid and tracks pending CMP gather jobs.

import std/[math, options, strutils]
import parseSEG
import processSEG/stack/binning
import ../[cmpgather, command, components, inbox, jobs, joinedsurvey, log,
  receivergather, survey, surveyunit]

type
  CmpGathers* = object
    ## A project's prepared grid and current CMP gather request.
    signature: string
    along, across: float64
    grid: Option[Binning]
    geometry: ref SurveyGeometry
    gridJob, gatherJob: JobId = NoJob

proc gridWork(survey: ptr FoldSurveyObj; along, across: float64;
    to: Poster): JobWork {.jobMaker.} =
  result = proc(ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "laying out the CMP bins"
    ctx.checkCancelled()
    let geometry = new SurveyGeometry
    geometry[] = geometryOf(survey[].foldRelations, foldStations(survey[].foldLayers))
    let grid = surveyFoldGrid(geometry[], along, across)
    ctx.setPhase "publishing the CMP grid"
    ctx.checkCancelled()
    to.post Msg(kind: mkCmpGrid, job: ctx.id, cmpGrid: grid, cmpGeometry: geometry)

proc publish(target: pointer; job: JobId; answer: sink CmpGatherResult) {.nimcall, gcsafe.} =
  let to = cast[ptr Poster](target)
  to[].post Msg(kind: mkCmpGathered, job: job, gathered: answer.session,
    gatherSaid: answer.said, gatherLooks: answer.looks)

proc gatherWork(ask: sink CmpGatherAsk; to: Poster): JobWork {.jobMaker.} =
  var request = ask
  result = proc(ctx: JobContext) {.gcsafe.} =
    var target = to
    let work = cmpGatherWork(move request, addr target, publish)
    work(ctx)

proc cancel*(c: var CmpGathers; jobs: Jobs) =
  ## Cancels in-flight work and forgets the grid and any unpublished gather.
  for job in [c.gridJob, c.gatherJob]:
    if job != NoJob: discard jobs.cancel(job)
  c = CmpGathers()

proc follow*(c: var CmpGathers; jobs: Jobs; inbox: Inbox; survey: Survey;
    along, across: float64): tuple[job: JobId; source: FoldSurvey] =
  ## Prepares a fresh grid when the loaded survey files or the bin sizes change.
  ## Pin the returned source until its job's work is back.
  result.job = NoJob
  let signature = surveySignature(survey)
  if signature != c.signature or along != c.along or across != c.across:
    c.cancel(jobs)
    (c.signature, c.along, c.across) = (signature, along, across)
    let source = foldSurvey(survey)
    if source[].foldRelations != nil:
      let work = gridWork(addr source[], (if along > 0: along else: NaN),
        (if across > 0: across else: NaN), inbox.poster)
      c.gridJob = jobs.submit(JobSpec(title: "Lay out the CMP bins", lane: jlBackground,
        auto: true), work)
      result = (c.gridJob, source)

proc takeGrid*(c: var CmpGathers; m: sink Msg) =
  ## Keeps the grid and geometry only from the latest preparation.
  if m.job == c.gridJob:
    c.grid = m.cmpGrid
    c.geometry = move m.cmpGeometry

proc prepare*(c: CmpGathers; cmd: Command; inProject: bool; signature: string;
    along, across: float64; unit: SurveyUnit; ask: var CmpGatherAsk): string =
  ## Checks the labelled bin and sensor before a gather job starts. On success, fills their
  ## job inputs. The caller pins the geometry through the job's end.
  result = ""
  if not inProject or signature.len == 0:
    result = "Open a project with a survey to gather a CMP bin."
  elif unit in {suDegrees, suArcSeconds, suDms}:
    result = "CMP gathers need a project coordinate system in length units."
  elif c.gridJob != NoJob or signature != c.signature or along != c.along or across != c.across:
    result = "The survey fold grid is still being prepared."
  elif c.grid.isNone:
    result = "Import the survey (relations) to lay the bins."
  else:
    let grid = c.grid.get
    let origin = grid.location(0)
    let firstInline = int(origin.inline)
    let firstCrossline = int(origin.crossline)
    let inlineRange = firstInline .. firstInline + grid.inlines - 1
    let crosslineRange = firstCrossline .. firstCrossline + grid.crosslines - 1
    if cmd.cmpInline notin inlineRange or cmd.cmpCrossline notin crosslineRange:
      result = "Choose a bin in the survey grid (inline " & $inlineRange.a & " to " &
        $inlineRange.b & ", crossline " & $crosslineRange.a & " to " & $crosslineRange.b & ")."
    elif cmd.cmpComponent notin AnyComponent..255:
      result = "A component is a number from 0 to 255, or -1 for any."
    elif cmd.cmpComponent != AnyComponent and cmd.cmpFamily == sfNotGiven and
        cmd.cmpKind == ckOther:
      result = "A component number names no sensor without the trace it is from: name " &
        "the sensor in cmpKind (hydrophone, vertical, inline or crossline), or ask for any " &
        "component (-1)."
    else:
      ask.grid = grid
      ask.inline = cmd.cmpInline - firstInline
      ask.crossline = cmd.cmpCrossline - firstCrossline
      ask.title = "CMP gather " & $cmd.cmpInline & "/" & $cmd.cmpCrossline
      ask.survey = addr c.geometry[]
      ask.projectUnit = unit
      if cmd.cmpKind != ckOther or cmd.cmpComponent != AnyComponent:
        ask.component = some(TraceSensor(family: cmd.cmpFamily, kind: cmd.cmpKind,
          component: cmd.cmpComponent))

func geometry*(c: CmpGathers): ref SurveyGeometry {.inline.} =
  ## The geometry the prepared grid and validated requests use. Pin through each job's end.
  c.geometry

proc start*(c: var CmpGathers; jobs: Jobs; inbox: Inbox; log: var MessageLog;
    ask: sink CmpGatherAsk): JobId =
  ## Replaces an earlier pending ask and submits the validated bin.
  if c.gatherJob != NoJob:
    discard jobs.cancel(c.gatherJob)
    log.add(sevInfo, "CMP gather", "The previous CMP gather request was replaced.")
  let spec = cmpGatherSpec(ask)
  c.gatherJob = jobs.submit(spec, gatherWork(ask, inbox.poster))
  result = c.gatherJob

func current*(c: CmpGathers; job: JobId): bool {.inline.} =
  ## Whether the job may publish its gather to the panel.
  job == c.gatherJob

proc finish*(c: var CmpGathers; log: var MessageLog; job: JobInfo) =
  ## Clears the pending job and reports a failed or cancelled current gather.
  if job.id == c.gridJob: c.gridJob = NoJob
  if job.id == c.gatherJob:
    c.gatherJob = NoJob
    case job.state
    of jsFailed:
      log.add(sevWarning, "CMP gather", "The CMP gather could not be made: " &
        job.error.splitLines()[0])
    of jsCancelled: log.add(sevInfo, "CMP gather", "The CMP gather was cancelled.")
    else: discard
