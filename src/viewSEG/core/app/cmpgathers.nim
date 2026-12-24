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

const
  Source = "CMP gather"                                  ## Of its lines in Messages.
  GatherRunning* = "a gather is already being collected" ## A gather of either kind runs.

type
  CmpGatherSurvey* = tuple[refusal: string, unit: SurveyUnit, grid: Option[Binning]]
    ## Why the survey cannot supply a gather (empty if ready), the offset unit, and
    ## the grid when a gather has already laid it.

  Basis = object
    ## What a grid is laid from.
    signature: string      ## Of the survey files (`surveySignature`).
    along, across: float64 ## Bin sizes; 0 is the natural size.

  Bin = object
    ## A bin by its labels on the fold map.
    inline, crossline: int

  CmpGathers* = object
    ## One pending gather and the grid kept for requests on the same survey and bin sizes.
    basis: Basis          ## Of `grid` and `job`.
    grid: Option[Binning] ## None until a job has laid it.
    job: JobId = NoJob    ## The gather being collected.

func pending*(c: CmpGathers): bool {.inline.} =
  ## Whether a CMP gather is being collected. One the user cancelled counts until it has ended.
  c.job != NoJob

func basisOf(survey: Survey; along, across: float64): Basis {.inline.} =
  Basis(signature: surveySignature(survey), along: along, across: across)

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
  if c.pending: discard jobs.cancel(c.job)
  c = CmpGathers()

func gridFor*(c: CmpGathers; survey: Survey; along, across: float64): Option[Binning] =
  ## The grid already laid by a gather for these survey files and bin sizes.
  if c.basis == basisOf(survey, along, across): c.grid else: none(Binning)

func cmpSurveyRefusal*(inProject: bool; survey: Survey; unit: SurveyUnit): string =
  ## Why the survey cannot supply CMP bins, or an empty string when ready.
  let missing = foldReason(survey)
  if not inProject or surveySignature(survey).len == 0:
    result = "Open a project with a survey to gather a CMP bin."
  elif unit in {suDegrees, suArcSeconds, suDms}:
    result = "CMP gathers need a project coordinate system in length units."
  elif missing == NoRelations:
    result = "Import the survey (relations) to lay the bins."
  else:
    result = missing

proc prepare*(c: CmpGathers; cmd: Command; inProject: bool; survey: Survey; unit: SurveyUnit;
    ask: var CmpGatherAsk): string =
  ## Sets the sensor, title and unit, returning an empty string on success or the refusal.
  ## The caller checks whether a gather is pending. The job checks the bin against the grid.
  result = cmpSurveyRefusal(inProject, survey, unit)
  if result.len == 0:
    if cmd.cmpComponent notin AnyComponent..255:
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

proc start*(c: var CmpGathers; jobs: Jobs; inbox: Inbox; cmd: Command;
    survey: Survey; along, across: float64; ask: sink CmpGatherAsk):
    tuple[job: JobId; source: FoldSurvey] =
  ## Submits a prepared request, reusing only a grid laid on this survey with these bin
  ## sizes. None may be `pending`. Pin the returned source until the job's work is back.
  assert not c.pending, "a CMP gather is already pending"
  let basis = basisOf(survey, along, across)
  if basis != c.basis:
    c.grid = none(Binning)
  c.basis = basis
  let source = foldSurvey(survey)
  let spec = cmpGatherSpec(ask)
  c.job = jobs.submit(spec, gatherWork(ask, Bin(inline: cmd.cmpInline,
    crossline: cmd.cmpCrossline), c.basis, c.grid, addr source[], inbox.poster))
  result = (c.job, source)

proc takeGrid*(c: var CmpGathers; m: Msg) =
  ## Keeps the grid that the pending job laid.
  if m.job == c.job: c.grid = some(m.cmpGrid)

proc accepts*(c: CmpGathers; job: JobId; survey: Survey; along, across: float64;
    log: var MessageLog): bool =
  ## Accepts only the pending job's answer. Reports a change of survey or bin sizes
  ## when it prevents that answer from opening.
  result = job == c.job
  if result and c.basis != basisOf(survey, along, across):
    result = false
    log.add(sevInfo, Source, "The CMP gather was not opened because the survey or its " &
      "bin sizes changed.")

proc finish*(c: var CmpGathers; log: var MessageLog; job: JobInfo): bool =
  ## Clears a pending job and reports its failure, refusal or cancellation once.
  ## Returns false for other jobs.
  result = job.id == c.job
  if result:
    c.job = NoJob
    case job.state
    of jsFailed:
      let why = job.error.splitLines()[0]
      log.add(sevWarning, Source, if job.refused: why
        else: "The CMP gather could not be made: " & why)
    of jsCancelled: log.add(sevInfo, Source, "The CMP gather was cancelled.")
    else: discard
