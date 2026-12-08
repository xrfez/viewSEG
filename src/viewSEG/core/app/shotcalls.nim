## The calls and the fold a shot-table write moves, found on the worker, not the UI thread.
##
## The UI thread gives the write a `ShotCallSource`: the relation records and the survey
## join a job-count Add places its traces with (`joinedsurvey`), each a `ref` it keeps
## until the job's work is back. The worker reads them in place (`reader`) and nothing else of the
## survey: a layer that comes or goes while it runs changes nothing. It finds each moved
## shot's calls (`jobcountstatus.callsFor`), reads the job's stored grid (`countedGrid`)
## and gives each call its bin as the add does (D440, D445): the join places a key of the
## shot's stored line, point and index and the receiver's line and point, and the bin is
## the midpoint's (`placeCalls`). There is no other position step: a station move is not
## applied, as the add's fold applies none.

import std/math
import parseSEG
import processSEG/stack/binning
import ../[jobs, joinedsurvey]
import ../records/[foldread, jobcountstatus, storeprotocol, storethread]

type
  ShotCallSource* = object
    ## What a write's worker finds and places calls with, held on the UI thread until the
    ## job's work is back: the project's relation records (`x`, `o`; nil: none) and the survey join
    ## (`join`; nil: no call gets a bin), shared and not changed. A job reads it through
    ## `reader`, so it shares no `ref` with the UI thread.
    x*, o*: ref SurveyGeometry
    join*: JoinedSurvey

  ShotCallReader* = object
    ## A `ShotCallSource` as a job reads it: by address.
    x, o: ptr SurveyGeometry
    join: ptr JoinedSurveyObj

func reader*(src: ShotCallSource): ShotCallReader =
  ## `src` for a job; the caller keeps `src` alive until the job's work is back.
  ShotCallReader(x: (if src.x.isNil: nil else: addr src.x[]),
    o: (if src.o.isNil: nil else: addr src.o[]),
    join: (if src.join.isNil: nil else: addr src.join[]))

proc binOf(survey: SurveyGeometry; binning: Binning; flip: ShotFlip; call: CalledStation): int =
  ## The bin of `flip`'s trace at `call`, at the survey's positions alone; -1 for none.
  var k = TraceKeys(srcLine: flip.line, srcPoint: flip.point, srcIndex: flip.index,
    rcvLine: call.line, rcvPoint: call.point, status: tsLive, srcX: NaN, srcY: NaN,
    rcvX: NaN, rcvY: NaN)
  discard k.applySurvey(survey)
  if abs(k.srcX) < Inf and abs(k.srcY) < Inf and abs(k.rcvX) < Inf and abs(k.rcvY) < Inf:
    binning.binAt(k.srcX * 0.5 + k.rcvX * 0.5, k.srcY * 0.5 + k.rcvY * 0.5)
  else: -1

proc placeCalls*(calls: var ShotCallSet; flips: openArray[ShotFlip]; grid: int64;
    binning: Binning; survey: SurveyGeometry) =
  ## Names `grid` (a `job_grid.id` above 0, laid as `binning`) on `calls` and gives each
  ## call of `calls.shots[i]`, the calls of `flips[i]` (`callsFor`), its bin: the midpoint of
  ## the positions `survey` gives the shot's station at its stored index and the receiver's
  ## line and point, as the add places a trace. A call the survey does not place, or places
  ## outside the grid, keeps no bin.
  doAssert calls.shots.len == flips.len, "calls that are not those of the flips"
  calls.grid = grid
  for i, flip in flips:
    for c in calls.shots[i].viaX.mitems: c.bin = binOf(survey, binning, flip, c)
    for c in calls.shots[i].viaO.mitems: c.bin = binOf(survey, binning, flip, c)

proc countedGrid*(access: RecordsAccess): tuple[id: int64; binning: Binning] =
  ## The job's stored grid, or id 0 when the store has none or does not answer.
  if access.isNone: return
  let answer = access.link.ask(foldTileRequest(access.store,
    FoldTileAsk(countedGrid: true, limit: 1)), jobAskMs)
  if answer.kind != akOk: return
  let g = answer.foldPage.grid
  if g.id <= 0 or g.inlines <= 0 or g.crosslines <= 0 or g.binAlong <= 0 or
      g.binAcross <= 0: return
  result.id = g.id
  result.binning = gridBinning(g.x0, g.y0, g.azimuthDeg, crosslineSpacing = g.binAlong,
    inlineSpacing = g.binAcross, inlines = g.inlines, crosslines = g.crosslines,
    firstInline = g.firstInline, firstCrossline = g.firstCrossline)

proc callsWithFold*(access: RecordsAccess; src: ShotCallReader; flips: openArray[ShotFlip];
    ctx: JobContext): ShotCallSet {.gcsafe.} =
  ## The calls of `flips` in `src`'s relation records, each with its bin on the job's stored
  ## grid when the store has one and `src` holds a join with relations (`placeCalls`). The
  ## join's geometry is made here once for every job of the same survey (`joinedGeometry`); a
  ## cancel while it is made raises. Names this part "placing the calls" before any read.
  ctx.setPhase("placing the calls")
  result = callsFor(src.x, src.o, flips)
  if src.join == nil: return
  let g = access.countedGrid
  if g.id <= 0: return
  let survey = joinedGeometry(src.join, ctx)
  if survey != nil:
    {.cast(gcsafe).}:
      result.placeCalls(flips, g.id, g.binning, survey[])
