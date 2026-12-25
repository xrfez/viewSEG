## Fits a suggested receiver position from the first breaks of a shown receiver gather.

import std/[hashes, math, options, strutils, tables]
from parseSEG import StationKey, TraceKeys, `==`, stationKey
from processSEG/qc/breakfit import lineFit
import processSEG/qc/stationfit
import ../[breakmodel, firstbreaks, jobs, mapview, panels, stationmoves, surveyunit]
from ../recordtime import shotTime
from ../records/pickstore import PickMark, pvBad, pvCannotJudge

const PositionErrorBoundM = 50.0 # Margin past the crossover and threshold for refitting.

type
  SuggestSite* = object
    ## The receiver position now in force and the units of the shown gather.
    current: TraceKeys
    positionUnit, offsetUnit: SurveyUnit
    capped: bool

  Omission = enum
    soNone, soReplaced, soBad, soCannotJudge, soOtherPosition, soUnit, soNoPosition,
      soNoPick, soNear

  SuggestRow = object
    time: float64
    index: int16
    omission: Omission
    sameReceiver: bool

  SuggestInput = object
    farX, farY, times: seq[float64]
    rows: seq[SuggestRow]
    site: SuggestSite
    moves: StationMoves
    recorded: MapPoint
    active: Option[StationMove]
    crossoverM, guideMs: float64
    modelAvailable, headerDiffers: bool

  SuggestProblem = enum
    spNone, spAngles, spUnits, spReceiver, spModel

  StationSuggestion* = object
    ## The latest fit or refusal, with the evidence used by `suggestWords`.
    fit: StationFit
    unit: SurveyUnit
    excluded: array[Omission, int]
    problem: SuggestProblem
    offsetM: float64
    slopeMsPerKm, slopeBearing: float64 = NaN # positive, toward the shots with later times
    capped, headerDiffers, refit: bool

  SuggestKey = object
    file, gather, breaks, keys, marks, moves: int
    positions: Hash
    model: BreakModel
    positionUnit, offsetUnit: SurveyUnit
    receiver: Option[MapPoint]
    station: StationKey
    fromTime: Option[float64]
    capped: bool

  SuggestResult = object of RootObj
    answer: StationSuggestion

  SuggestEntry = object
    key: SuggestKey
    job: JobId = NoJob
    slot: ref SuggestResult
    answer: Option[StationSuggestion]

  SuggestState* = object
    ## Latest input key and answer for each panel showing a receiver gather.
    panels: Table[int, SuggestEntry]
    pending: Table[int, int] # job to panel, including superseded jobs until their end arrives

func initSuggestSite*(current: TraceKeys; positionUnit, offsetUnit: SurveyUnit;
    capped = false): SuggestSite =
  ## Uses the station identity and time in `current`. When there is no move in force,
  ## `current` also supplies the receiver coordinates.
  ## Projected coordinates are easting and northing.
  ## `offsetUnit` is the shown model's offset unit. Set `capped` when collection hit its limit.
  SuggestSite(current: current, positionUnit: positionUnit, offsetUnit: offsetUnit, capped: capped)

func finite(x: float64): bool {.inline.} =
  x.classify in {fcNormal, fcSubnormal, fcZero, fcNegZero}

func finite(p: MapPoint): bool {.inline.} =
  p.x.finite and p.y.finite

func station(k: TraceKeys): StationKey {.inline.} =
  stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex)

func receiver(k: TraceKeys): MapPoint {.inline.} =
  MapPoint(x: k.rcvX, y: k.rcvY)

func fromTime(m: Option[StationMove]): Option[float64] {.inline.} =
  if m.isSome: m.get.fromTime else: none(float64)

func shownModel(b: FirstBreaks): BreakModel =
  if b.isGiven: b.given
  elif b.hasFit: b.fit.fitModel
  else: BreakModel()

func positionsHash(positions: openArray[TraceKeys]): Hash =
  # What `snapshot` reads of each trace. An unknown position (NaN) hashes the same each time.
  result = 0
  for k in positions:
    result = result !& hash(k.srcX) !& hash(k.srcY) !& hash(k.rcvX) !& hash(k.rcvY) !&
      hash(k.rcvLine) !& hash(k.rcvPoint) !& hash(k.rcvIndex) !& hash(k.shotTime)
  result = !$result

func snapshot(b: FirstBreaks; positions: openArray[TraceKeys]; marks: openArray[PickMark];
    moves: StationMoves; site: SuggestSite; model: BreakModel; recorded: MapPoint;
    active: Option[StationMove]): SuggestInput =
  let n = b.pickMs.len
  let metres = site.positionUnit.metresPerUnit
  let station = site.current.station
  result = SuggestInput(farX: newSeq[float64](n), farY: newSeq[float64](n),
    times: newSeq[float64](n), rows: newSeq[SuggestRow](n), site: site, moves: moves,
    recorded: recorded, active: active,
    # `passNote` speaks of the automatic fit, not of a model the user gave.
    modelAvailable: model.segments > 0 and (b.isGiven or b.passNote.len == 0),
    guideMs: b.rule.guideWindowMs, headerDiffers: b.headerDiffers)
  if model.segments == 2:
    result.crossoverM = model.crossover * site.offsetUnit.metresPerUnit
  var m = 0
  for i, row in result.rows.mpairs:
    let trace = b.first + i
    let skipped = if i < b.skipped.len: b.skipped[i] else: srNone
    result.times[i] = b.pickOf(trace)
    if skipped == srUnit:
      row.omission = soUnit
    elif not result.times[i].finite or not (b.confidenceOf(trace) >= ConfidentPick):
      row.omission = soNoPick
    elif i < positions.len:
      let k {.cursor.} = positions[i]
      let shot = MapPoint(x: k.srcX, y: k.srcY)
      let receiver = k.receiver
      if shot.finite and receiver.finite:
        let key = stationKey(k.rcvLine, k.rcvPoint, k.rcvIndex)
        row.sameReceiver = receiver == recorded and key.line == station.line and
          key.point == station.point
        row.index = key.index
        row.time = k.shotTime
        result.farX[i] = shot.x * metres
        result.farY[i] = shot.y * metres
      else:
        row.omission = soNoPosition
    else:
      row.omission = soNoPosition
    while m < marks.len:
      let mark {.cursor.} = marks[m]
      if mark.trace > trace: break
      if mark.trace == trace:
        # An override takes precedence over a verdict, even across the two sources.
        let reason = if mark.pickMs.isSome: soReplaced
                     elif mark.verdict == pvBad: soBad
                     elif mark.verdict == pvCannotJudge: soCannotJudge
                     else: soNone
        if reason != soNone and (row.omission notin {soReplaced, soBad, soCannotJudge} or
            reason < row.omission):
          row.omission = reason
      inc m

func samePosition(row: SuggestRow; station: StationKey; moves: StationMoves;
    active: Option[StationMove]): bool =
  let key = StationKey(line: station.line, point: station.point, index: row.index)
  let other = moves.moveInForce(key, row.time)
  result = row.sameReceiver and other.isSome == active.isSome and
    other.fromTime == active.fromTime
  if result and active.isSome:
    result = other.get.station == active.get.station

func selectOffsets(farX, farY: openArray[float64]; eligible: openArray[bool]; origin: MapPoint;
    minOffset: float64; use: var seq[bool]): int =
  result = 0
  for i, allowed in eligible:
    use[i] = allowed and distance(origin, MapPoint(x: farX[i], y: farY[i])) > minOffset
    if allowed and not use[i]: inc result

func equivalentSlope(farX, farY: openArray[float64]; use: openArray[bool]; origin: MapPoint;
    fit: StationFit): float64 =
  # Fit the time change of the move against distance along the direction of later picks.
  let position = MapPoint(x: fit.x, y: fit.y)
  let dx = (origin.x - position.x) / fit.moveBy
  let dy = (origin.y - position.y) / fit.moveBy
  var alongKm = newSeq[float64](use.len)
  var delayMs = newSeq[float64](use.len)
  for i, allowed in use:
    if allowed:
      let shot = MapPoint(x: farX[i], y: farY[i])
      alongKm[i] = ((shot.x - origin.x) * dx + (shot.y - origin.y) * dy) / 1000
      delayMs[i] = 1000 * (shot.distance(position) - shot.distance(origin)) / fit.velocity
  let slope = lineFit(alongKm, delayMs, use)
  if slope.ok: slope.msPerUnit else: NaN

func fitSuggestion(input: SuggestInput): StationSuggestion =
  let site = input.site
  let metres = site.positionUnit.metresPerUnit
  let n = input.rows.len
  let recorded = input.recorded
  result = StationSuggestion(unit: site.positionUnit,
    offsetM: input.crossoverM + PositionErrorBoundM, capped: site.capped,
    headerDiffers: input.headerDiffers, fit: StationFit(leftOut: n))
  if site.positionUnit in {suDegrees, suArcSeconds, suDms}:
    result.problem = spAngles
  elif metres.isNaN or site.offsetUnit.metresPerUnit.isNaN:
    result.problem = spUnits
  elif not recorded.finite:
    result.problem = spReceiver
  elif not input.modelAvailable:
    result.problem = spModel
  else:
    let origin = MapPoint(x: recorded.x * metres, y: recorded.y * metres)
    let station = site.current.station
    let active {.cursor.} = input.active
    let farX {.cursor.} = input.farX
    let farY {.cursor.} = input.farY
    var eligible = newSeq[bool](n)
    var use = newSeq[bool](n)
    for i, row in input.rows:
      var reason = row.omission
      if reason == soNone and not samePosition(row, station, input.moves, active):
        reason = soOtherPosition
      inc result.excluded[reason]
      eligible[i] = reason == soNone

    result.excluded[soNear] = selectOffsets(farX, farY, eligible, origin, result.offsetM, use)
    let params = StationFitParams(guideHalfWindowMs: input.guideMs)
    result.fit = fitStation(farX, farY, input.times, use, origin.x, origin.y, params)
    if result.fit.why == sfSuggested and result.fit.moveBy > PositionErrorBoundM:
      let first = MapPoint(x: result.fit.x, y: result.fit.y)
      result.refit = true
      result.excluded[soNear] = selectOffsets(farX, farY, eligible, first, result.offsetM, use)
      result.fit = fitStation(farX, farY, input.times, use, first.x, first.y, params)
      if result.fit.why in {sfSuggested, sfInPlace}:
        let final = MapPoint(x: result.fit.x, y: result.fit.y)
        result.fit.why = sfSuggested
        result.fit.moveBy = origin.distance(final)
        result.fit.bearing = origin.bearing(final)
    if result.fit.why == sfSuggested:
      result.slopeMsPerKm = equivalentSlope(farX, farY, use, origin, result.fit)
      result.slopeBearing = MapPoint(x: result.fit.x, y: result.fit.y).bearing(origin)

func fit*(answer: StationSuggestion): StationFit {.inline.} =
  ## The fit in metres and milliseconds. A refusal may have no position or ellipse.
  ## On a refit, the starting residuals and reach are relative to the first suggestion.
  answer.fit

func suggestedPosition*(answer: StationSuggestion): Option[MapPoint] =
  ## Fitted coordinates in the project's unit when the displacement is resolved.
  if answer.problem == spNone and answer.fit.why == sfSuggested:
    let metres = answer.unit.metresPerUnit
    result = some(MapPoint(x: answer.fit.x / metres, y: answer.fit.y / metres))

func suggestWords*(answer: StationSuggestion): string =
  ## The verdict, pick evidence, and assumptions on the source positions and shot delays.
  let f = answer.fit
  let unit = answer.unit.abbreviation
  let metres = answer.unit.metresPerUnit
  func number(x: float64): string = formatFloat(x, ffDecimal, 1)
  func length(x: float64): string = number(x / metres) & " " & unit
  func counted(n: int; noun: string): string = $n & " " & noun & (if n == 1: "" else: "s")

  case answer.problem
  of spAngles:
    result = "No suggestion. The positions are angles, not lengths."
  of spUnits:
    result = "No suggestion. A known length unit is needed for the positions and model offsets."
  of spReceiver:
    result = "No suggestion. The receiver position in force is missing."
  of spModel:
    result = "No suggestion. The shown first breaks have no trusted model."
  of spNone:
    case f.why
    of sfSuggested:
      result = "Suggested receiver position if the shots' delays do not slope across the spread " &
        "(the sources are taken as placed right). Easting " & length(f.x) &
        ", northing " & length(f.y) & ", " & length(f.moveBy) & " from the position in force " &
        "at bearing " & number(f.bearing) & " degrees clockwise from grid north. " &
        "The picks' scatter gives an ellipse with semi-axes " & length(f.semiMajorM) & " and " &
        length(f.semiMinorM) & " at " & number(f.ellipseBearing) &
        " degrees clockwise from grid north."
      if answer.slopeMsPerKm.finite:
        result.add " A shot-delay slope of about " & number(answer.slopeMsPerKm) &
          " ms per km, later toward bearing " & number(answer.slopeBearing) &
          " degrees clockwise from grid north, across these shots would explain the same lean."
    of sfInPlace:
      result = "No resolved move. The position is within " &
        length(StationFitParams().minMoveM) & " of the fit or inside the picks' scatter ellipse."
    of sfTooFew:
      result = "No suggestion. Too few usable picks with directions from the receiver. " &
        $LeanMinTraces & " are needed."
    of sfOneSided:
      result = "No suggestion. Shots are on one side only. The distance along that direction " &
        "is unknown."
    of sfAlongLine:
      result = "No suggestion. The shots lie along a line or give too little spread to resolve " &
        "the position across it."
    of sfNoBetter:
      result = if f.bent: "No suggestion. The picks still bend with offset."
               else: "No suggestion. The fit could not resolve a better position."
    of sfBeyondReach:
      let fromPosition = if answer.refit: "the first suggestion" else: "the position in force"
      result = "No suggestion. The picks fit no position within " & length(f.reachM) &
        " of " & fromPosition & "."
    if f.spanDeg.finite:
      result.add " The shots span " & number(f.spanDeg) & " degrees."
    if f.sigmaAfterMs.finite:
      result.add " RMS residuals are " & number(f.sigmaBeforeMs) & " ms " &
        (if answer.refit: "at the first suggestion" else: "at the position in force") &
        " and " & number(f.sigmaAfterMs) & " ms at the fitted position."
    let start = length(answer.offsetM) & " offset" &
      (if answer.refit: " from the first suggestion" else: "")
    result.add " " & counted(f.used, "pick") & " used"
    case f.used
    of 0: discard
    of 1: result.add ", beyond " & start
    else: result.add ", all beyond " & start
    result.add ". " & counted(f.leftOut, "trace") & " left out."
    const reasons: array[Omission, string] = ["", "replaced pick", "marked bad",
      "marked cannot judge",
      "under another receiver position", "with an offset in another unit", "with missing positions",
      "without a confident pick", "at or inside the starting offset"]
    var left: seq[string] = @[]
    var trimmed = f.leftOut
    for reason in soReplaced .. soNear:
      let count = answer.excluded[reason]
      if count > 0:
        left.add if reason == soReplaced: counted(count, reasons[reason])
                 elif reason == soNear and f.used == 0: $count & " at or inside " & start
                 else: $count & " " & reasons[reason]
        trimmed -= count
    if trimmed > 0: left.add $trimmed & " rejected by the fit"
    if left.len > 0: result.add " Left out were " & left.join(", ") & "."
  if answer.problem != spNone:
    result.add " 0 picks used. " & counted(f.leftOut, "trace") & " left out."
  if answer.headerDiffers:
    result.add " The header offsets differ from the survey's positions."
  if answer.capped:
    result.add " The gather reached its cap. The fit only considers the traces shown."

func suggestSpec(): JobSpec =
  JobSpec(title: "Suggest a receiver position", lane: jlBackground, auto: true)

proc suggestWork(input: sink SuggestInput; slot: ptr SuggestResult): JobWork {.jobMaker.} =
  result = proc(ctx: JobContext) {.gcsafe.} =
    ctx.setPhase("fitting the receiver position")
    let answer = fitSuggestion(input)
    ctx.checkCancelled()
    slot.answer = answer

proc clearSuggestion*(state: var SuggestState; jobs: Jobs; panel: PanelId) =
  ## Drops the panel's result and cancels its running fit when the gather stops showing.
  var prior: SuggestEntry
  if state.panels.pop(int(panel), prior):
    if prior.job != NoJob:
      discard jobs.cancel(prior.job)

proc followSuggestion*(state: var SuggestState; jobs: Jobs; panel: PanelId; b: FirstBreaks;
    positions: openArray[TraceKeys]; marks: openArray[PickMark]; moves: StationMoves;
    site: SuggestSite; marksRevision, movesRevision: int): JobHeld =
  ## Queues a fit when the shown receiver gather's inputs change. Pass positions in the
  ## project's grid in pick-array order, with unknown or incompatible positions set to NaN.
  ## Marks contain the gather's file-trace ordinals in order, including both sources' marks.
  ## Advance the supplied revisions when marks or moves change. Changed positions need no
  ## revision: every call reads them all, so call it when an input may have changed, not on
  ## every frame. Hold the returned pin using the runner's normal pin lifetime, then pass
  ## job ends to `finishSuggestion`.
  if b.receiverGather and b.state == bkDone and b.guided == gdOwn:
    let model = b.shownModel
    let k = site.current.station
    let active = moves.moveInForce(k, site.current.shotTime)
    let recorded = if active.isSome:
      let m {.cursor.} = active.get
      MapPoint(x: m.x, y: m.y)
    else:
      site.current.receiver
    let key = SuggestKey(file: int(b.key.file), gather: b.key.gather, breaks: b.revision,
      keys: b.key.keys, marks: marksRevision, moves: movesRevision,
      positions: positionsHash(positions), model: model,
      receiver: (if recorded.finite: some(recorded) else: none(MapPoint)),
      station: k, fromTime: active.fromTime,
      positionUnit: site.positionUnit, offsetUnit: site.offsetUnit, capped: site.capped)
    let id = int(panel)
    let already = if id in state.panels: state.panels[id].key == key else: false
    if not already:
      state.clearSuggestion(jobs, panel)
      let slot = new SuggestResult
      let input = snapshot(b, positions, marks, moves, site, model, recorded, active)
      let job = jobs.submit(suggestSpec(), suggestWork(input, addr slot[]))
      state.panels[id] = SuggestEntry(key: key, job: job, slot: slot)
      state.pending[int(job)] = id
      result = JobHeld(job: job, pin: slot)
    else:
      result = JobHeld()
  else:
    state.clearSuggestion(jobs, panel)
    result = JobHeld()

proc finishSuggestion*(state: var SuggestState; job: JobInfo) =
  ## Receives an end from `takeFinished`. Only the current successful job can publish.
  var panel: int
  if state.pending.pop(int(job.id), panel):
    if panel in state.panels:
      let entry = addr state.panels[panel]
      if entry.job == job.id:
        if job.state == jsDone:
          entry.answer = some(entry.slot.answer)
        entry.job = NoJob
        entry.slot = nil

func suggestion*(state: SuggestState; panel: PanelId): Option[StationSuggestion] =
  ## The latest answer for the panel's current input key, if its job has finished.
  if int(panel) in state.panels: state.panels[int(panel)].answer else: none(StationSuggestion)
