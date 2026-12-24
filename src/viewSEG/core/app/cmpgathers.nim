## A project's CMP gather job and the fold grid kept for the next one.
##
## The grid is laid by the first gather job after the survey or the bin sizes changed, as the
## map's fold job lays it, and is all that stays when the job ends. The job reads the survey
## files' stations and relations where the map holds them, and frees the geometry it joins
## from them.

import std/[math, options, strutils]
import parseSEG
import processSEG/qc/fold
import processSEG/stack/binning
import ../[cmpgather, command, components, inbox, jobs, joinedsurvey, log,
  receivergather, survey, surveyunit]

const Source = "CMP gather" ## Of its lines in Messages.

type
  Basis = object
    ## What a grid is laid from.
    signature: string      ## Of the survey files (`surveySignature`).
    along, across: float64 ## Bin sizes; 0 is the natural size.

  Bin = object
    ## A bin by its labels on the fold map.
    inline, crossline: int

  CmpGathers* = object
    ## The newest request's job and the grid of the survey it is made from.
    basis: Basis           ## Of `grid` and `job`.
    revision: int          ## The survey's when `basis` was last compared with it.
    grid: Option[Binning]  ## None until a job has laid it.
    job: JobId = NoJob     ## The gather being collected.
    told: seq[JobId] = @[] ## Jobs given up whose end Messages has already said.

proc place(ask: var CmpGatherAsk; grid: Binning; bin: Bin): string =
  ## Sets the grid and the bin of `ask`. Returns why not when the grid has no such bin.
  result = ""
  let origin = grid.location(0)
  let (inline, crossline) = (int(origin.inline), int(origin.crossline))
  let (lastInline, lastCrossline) = (inline + grid.inlines - 1, crossline + grid.crosslines - 1)
  if bin.inline in inline..lastInline and bin.crossline in crossline..lastCrossline:
    ask.grid = grid
    ask.inline = bin.inline - inline
    ask.crossline = bin.crossline - crossline
  else:
    result = "Choose a bin in the survey grid (inline " & $inline & " to " & $lastInline &
      ", crossline " & $crossline & " to " & $lastCrossline & ")."

proc layGrid(geometry: SurveyGeometry; basis: Basis): Binning =
  ## The grid of the map's pre-plot fold. Raises `RefusedJobError` when it cannot be laid.
  template size(v: float64): float64 = (if v > 0: v else: NaN)
  try:
    result = surveyGrid(geometry, binInline = size(basis.along), binCrossline = size(basis.across))
  except ValueError as e:
    raise newException(RefusedJobError, foldSentence(e.msg))

proc joined(survey: ptr FoldSurveyObj): SurveyGeometry =
  geometryOf(survey[].foldRelations, foldStations(survey[].foldLayers))

proc publish(target: pointer; job: JobId; answer: sink CmpGatherResult) {.nimcall, gcsafe.} =
  let to = cast[ptr Poster](target)
  to[].post Msg(kind: mkCmpGathered, job: job, gathered: answer.session,
    gatherSaid: answer.said, gatherLooks: answer.looks)

proc gatherWork(ask: sink CmpGatherAsk; bin: Bin; basis: Basis; grid: Option[Binning];
    survey: ptr FoldSurveyObj; to: Poster): JobWork {.jobMaker.} =
  ## Joins the survey, lays its grid when `grid` is none, and collects `bin`. The caller keeps
  ## `survey` alive until the work is back.
  var request = ask
  result = proc(ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "gathering the survey"
    var geometry = joined(survey)
    ctx.checkCancelled()
    var laid = grid
    if laid.isNone:
      ctx.setPhase "laying out the CMP bins"
      laid = some(layGrid(geometry, basis))
      to.post Msg(kind: mkCmpGrid, job: ctx.id, cmpGrid: laid.get)
    let why = request.place(laid.get, bin)
    if why.len > 0: raise newException(RefusedJobError, why)
    request.survey = addr geometry
    var target = to
    let work = cmpGatherWork(move request, addr target, publish)
    work(ctx)

proc cancel*(c: var CmpGathers; jobs: Jobs) =
  ## Cancels the gather being collected and forgets the grid.
  if c.job != NoJob: discard jobs.cancel(c.job)
  c = CmpGathers(told: move c.told)

proc follow*(c: var CmpGathers; jobs: Jobs; log: var MessageLog; survey: Survey;
    along, across: float64) =
  ## Forgets the grid when the survey files or the bin sizes are no longer those it was laid
  ## from, and cancels the gather being collected, which Messages says. Cheap while nothing
  ## changed and before the first request.
  if (c.job != NoJob or c.grid.isSome) and (survey.revision != c.revision or
      along != c.basis.along or across != c.basis.across):
    c.revision = survey.revision
    let basis = Basis(signature: surveySignature(survey), along: along, across: across)
    if basis != c.basis:
      if c.job != NoJob:
        discard jobs.cancel(c.job)
        c.told.add c.job
        log.add(sevInfo, Source, "The CMP gather was cancelled: the survey or its bin sizes " &
          "changed.")
      c.job = NoJob
      c.grid = none(Binning)

proc prepare*(c: CmpGathers; cmd: Command; inProject: bool; survey: Survey; unit: SurveyUnit;
    ask: var CmpGatherAsk): string =
  ## Why `cmd` is refused before a job starts, "" when it is not; then the sensor, title and
  ## unit of `ask` are set. A bin is checked here once the grid is kept (`follow`), else by
  ## the job that lays the grid.
  result = ""
  let missing = foldReason(survey)
  if not inProject or surveySignature(survey).len == 0:
    result = "Open a project with a survey to gather a CMP bin."
  elif unit in {suDegrees, suArcSeconds, suDms}:
    result = "CMP gathers need a project coordinate system in length units."
  elif missing == NoRelations:
    result = "Import the survey (relations) to lay the bins."
  elif missing.len > 0:
    result = missing
  else:
    if c.grid.isSome:
      result = ask.place(c.grid.get, Bin(inline: cmd.cmpInline, crossline: cmd.cmpCrossline))
    if result.len > 0: discard
    elif cmd.cmpComponent notin AnyComponent..255:
      result = "A component is a number from 0 to 255, or -1 for any."
    elif cmd.cmpComponent != AnyComponent and cmd.cmpFamily == sfNotGiven and
        cmd.cmpKind == ckOther:
      result = "A component number names no sensor without the trace it is from: name " &
        "the sensor in cmpKind (hydrophone, vertical, inline or crossline), or ask for any " &
        "component (-1)."
    else:
      ask.title = "CMP gather " & $cmd.cmpInline & "/" & $cmd.cmpCrossline
      ask.projectUnit = unit
      if cmd.cmpKind != ckOther or cmd.cmpComponent != AnyComponent:
        ask.component = some(TraceSensor(family: cmd.cmpFamily, kind: cmd.cmpKind,
          component: cmd.cmpComponent))

proc start*(c: var CmpGathers; jobs: Jobs; inbox: Inbox; log: var MessageLog; cmd: Command;
    survey: Survey; along, across: float64; ask: sink CmpGatherAsk):
    tuple[job: JobId; source: FoldSurvey] =
  ## Submits the request `prepare` passed, in place of one still being collected. Pin the
  ## returned source until the job's work is back.
  if c.job != NoJob:
    discard jobs.cancel(c.job)
    c.told.add c.job
    log.add(sevInfo, Source, "The previous CMP gather request was replaced.")
  c.basis = Basis(signature: surveySignature(survey), along: along, across: across)
  c.revision = survey.revision
  let source = foldSurvey(survey)
  let spec = cmpGatherSpec(ask)
  c.job = jobs.submit(spec, gatherWork(ask, Bin(inline: cmd.cmpInline,
    crossline: cmd.cmpCrossline), c.basis, c.grid, addr source[], inbox.poster))
  result = (c.job, source)

proc takeGrid*(c: var CmpGathers; m: Msg) =
  ## Keeps the grid that the newest request's job laid.
  if m.job == c.job: c.grid = some(m.cmpGrid)

func current*(c: CmpGathers; job: JobId): bool {.inline.} =
  ## Whether the job may publish its gather to the panel.
  job == c.job

proc finish*(c: var CmpGathers; log: var MessageLog; job: JobInfo): bool =
  ## Whether `job` was a gather whose end is said here: a failure, a refusal or a cancel of
  ## the newest request, once.
  let told = c.told.find(job.id)
  result = told >= 0 or job.id == c.job
  if told >= 0: c.told.del told
  elif result:
    c.job = NoJob
    case job.state
    of jsFailed:
      let why = job.error.splitLines()[0]
      log.add(sevWarning, Source, if job.refused: why
        else: "The CMP gather could not be made: " & why)
    of jsCancelled: log.add(sevInfo, Source, "The CMP gather was cancelled.")
    else: discard
