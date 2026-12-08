## The fold a shot-table write moves, asked on the worker, not the UI thread.
##
## The UI holds only the relation records (`shotCallSource`). The worker reads the job's
## stored grid (`countedGrid`) and the survey files' station positions, the first listed
## of a line and point, a station move replacing that position, and places each call at
## the midpoint as the add does (D440, D445).

import std/[math, tables]
import parseSEG
import processSEG/stack/binning
import ../[stationmoves, survey]
import ../records/[foldread, jobcountstatus, storeprotocol, storethread]

proc putFirst(into: var Table[(float64, float64), Coordinates]; line, point, x, y: float64) =
  if line != line or point != point or abs(x) >= Inf or abs(y) >= Inf: return
  let k = stationKey(line, point, 0)
  let key = (k.line, k.point)
  if key notin into: into[key] = Coordinates(x: x, y: y)

proc applyMoves(into: var Table[(float64, float64), Coordinates]; moves: StationMoves) =
  if moves.len == 0: return
  for key, pos in into.mpairs:
    let moved = moves.movedPosition(stationKey(key[0], key[1], 0), NaN)
    if moved.isSome and abs(moved.get.x) < Inf and abs(moved.get.y) < Inf:
      pos = Coordinates(x: moved.get.x, y: moved.get.y)

proc joinPositions*(s: ptr Survey; moves: StationMoves):
    tuple[sources, receivers: Table[(float64, float64), Coordinates]] =
  ## Survey-file stations, index dropped, first listed kept, then a station move.
  ## Nil survey: empty tables (a write that already named positions keeps those).
  result.sources = initTable[(float64, float64), Coordinates]()
  result.receivers = initTable[(float64, float64), Coordinates]()
  if s == nil: return
  let layers = s[].layers
  for i in 0 ..< layers.len:
    if layers[i].origin == loSurveyFile:
      let sources = layers[i].points[prSource]
      for k in 0 ..< sources.len:
        if sources.station[k].known:
          result.sources.putFirst(sources.station[k].line, sources.station[k].point,
            sources.index.x(k), sources.index.y(k))
      let receivers = layers[i].points[prReceiver]
      for k in 0 ..< receivers.len:
        let code = if layers[i].receiverCode.len > 0: layers[i].receiverCode[k] else: 0'u16
        if receivers.station[k].known and code != SeveralCodes:
          result.receivers.putFirst(receivers.station[k].line, receivers.station[k].point,
            receivers.index.x(k), receivers.index.y(k))
      for row in layers[i].codedRows:
        result.receivers.putFirst(row.station.line, row.station.point, row.x, row.y)
  result.sources.applyMoves(moves)
  result.receivers.applyMoves(moves)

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
    survey: ptr Survey; moves: StationMoves): ShotCallSet {.gcsafe.} =
  ## `callsFor` with the stored grid and the survey join's positions when `src` has none.
  let g = access.countedGrid
  let pos = joinPositions(survey, moves)
  callsFor(src, flips, g.id, g.binning, pos.sources, pos.receivers)
