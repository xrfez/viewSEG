## The stored fold as the map draws it (`StoredFold`): a `FoldResult` made from the
## finished copy of `app/mapfold` on a background job, never on the UI thread. The
## job lays the copy's occupied bins into the dense grid and makes the zoom levels
## (`makeLevels`), up to `MaxFoldCells` bins. The map drawn stays until the next one
## is made, also while the copy is read again; it goes when the stored fold is turned
## off or the copy has no grid. Not imported by `state`: that would cycle through the
## fold job.

import std/[algorithm, options, strutils]
import ../[foldjobs, jobs]
import ../records/foldread
import ./mapfold

type
  StoredKey = object
    ## What a stored map is made from: the copy, the layer and the level width.
    gen: int
    kind: FoldKind
    cells: int

  StoredPins = object
    ## What a job's work reads or fills, kept on the UI thread until the work is back.
    job: JobId = NoJob
    tiles: ref seq[FoldTile] ## the copy's bins it reads
    sink: ref FoldResult     ## what it fills

  StoredFold* = object
    ## Follows the stored-fold copy and makes the map of it on a job.
    shown: ref FoldResult
    shownTiles: ref seq[FoldTile] ## the bins `shown` was made from
    shownFor: StoredKey
    revision: int
    job: JobId = NoJob
    jobFor: StoredKey
    pins: StoredPins
    retired: seq[StoredPins]
    failed: string

func storedSpec(): JobSpec =
  JobSpec(title: "Draw the stored fold on the map", lane: jlBackground, auto: true)

proc storedWork(tiles: ptr seq[FoldTile]; grid: StoredGrid; kind: FoldKind; cells: int;
    into: ptr FoldResult): JobWork =
  ## The work that lays `tiles` into `grid` as layer `kind` and makes its levels. It
  ## holds `tiles` and `into` by address: the caller keeps them until the work is back.
  ## A cancel raises `JobCancelledError` and leaves `into` as it was.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    var r = FoldResult(ok: true, kind: kind, x0: grid.x0, y0: grid.y0,
      azimuthDeg: grid.azimuthDeg, binAlong: grid.binAlong, binAcross: grid.binAcross,
      firstInline: grid.firstInline, firstCrossline: grid.firstCrossline,
      inlines: grid.inlines, crosslines: grid.crosslines, maxCells: cells)
    let n = grid.inlines * grid.crosslines
    r.counts = newSeq[int32](n)
    r.planned = newSeq[int32](n)
    {.cast(gcsafe).}:
      for t in tiles[]:
        let at = t.inline * grid.crosslines + t.crossline
        r.planned[at] = t.planned
        r.counts[at] =
          case kind
          of fkPreplot: t.planned
          of fkActual: t.fold
          of fkDifference: t.planned - t.fold
      ctx.checkCancelled()
      for v in r.counts:
        r.maxFold = max(r.maxFold, if kind == fkDifference: int32(abs(int64(v))) else: v)
      r.levels = makeLevels(r, ctx, cells)
    into[] = move r

func shown*(v: StoredFold): ref FoldResult {.inline.} =
  ## The stored map to draw; nil for none.
  v.shown

func revision*(v: StoredFold): int {.inline.} =
  ## Bumped whenever `shown` changes.
  v.revision

func running*(v: StoredFold): JobId {.inline.} =
  ## The job making a map now, `NoJob` for none.
  v.job

func failed*(v: StoredFold): string {.inline.} =
  ## Why the last map could not be made; "" when it was.
  v.failed

proc show(v: var StoredFold; r: ref FoldResult; tiles: ref seq[FoldTile]; key: StoredKey) =
  v.shown = r
  v.shownTiles = tiles
  v.shownFor = key
  inc v.revision

proc unpin(v: var StoredFold; jobs: Jobs) =
  if v.pins.job != NoJob and jobs.workingOn(v.pins.job): v.retired.add move v.pins
  v.pins = StoredPins()

proc retire(v: var StoredFold; jobs: Jobs) =
  ## Cancels the running job. What it was given stays held until its work has ended.
  if v.job != NoJob:
    discard jobs.cancel(v.job)
    v.unpin(jobs)
  v.job = NoJob

proc release(v: var StoredFold; jobs: Jobs) =
  ## Lets go of the retired jobs whose work is back.
  var kept: seq[StoredPins] = @[]
  for p in v.retired.mitems:
    if jobs.workingOn(p.job): kept.add move p
  v.retired = move kept

proc poll(v: var StoredFold; jobs: Jobs) =
  ## Takes the job's map once it ended.
  if v.job == NoJob: return
  let info = jobs.info(v.job)
  if info.isNone and jobs.workingOn(v.job): return
  let state = if info.isNone: jsDone else: info.get.state
  if state notin {jsDone, jsFailed, jsCancelled}: return
  v.job = NoJob
  if state == jsDone and not v.pins.sink.isNil and v.pins.sink.ok:
    v.failed = ""
    v.show(v.pins.sink, v.pins.tiles, v.jobFor)
  elif state == jsFailed:
    v.failed = "The stored fold could not be drawn: " & info.get.error & "."
    v.show(nil, nil, StoredKey())
  elif state == jsCancelled:
    v.failed = "Drawing the stored fold was cancelled. Turn Stored fold off and on to " &
      "draw it again."
  v.unpin(jobs)

proc follow*(v: var StoredFold; jobs: Jobs; c: MapFold; on: bool; kind: FoldKind;
    maxCells: int) =
  ## Called each frame: takes a finished map, and starts one when the copy is newer or
  ## another layer or level width is wanted. Off, a failed read or a copy with no grid
  ## drops the map; a copy being read keeps it. Cheap while nothing changed.
  if v.retired.len > 0: v.release(jobs)
  v.poll(jobs)
  if not on or c.isNil or c.failed.len > 0 or (c.finished and not c.hasGrid):
    v.retire(jobs)
    v.failed = ""
    if not v.shown.isNil: v.show(nil, nil, StoredKey())
    return
  if not c.finished: return
  let key = StoredKey(gen: c.generation, kind: kind, cells: cellsOf(maxCells))
  if key == v.shownFor and not v.shown.isNil: return
  if v.job != NoJob and key == v.jobFor: return
  if v.failed.len > 0 and key == v.jobFor: return # (said; not started again by itself)
  v.retire(jobs)
  v.failed = ""
  v.pins = StoredPins(tiles: c.tiles, sink: new FoldResult)
  v.jobFor = key
  v.job = jobs.submit(storedSpec(),
    storedWork(addr v.pins.tiles[], c.gridOf, kind, key.cells, addr v.pins.sink[]))
  v.pins.job = v.job

func trimFloat(x: float64): string =
  result = formatFloat(x, ffDecimal, 4)
  while result.len > 1 and result[^1] == '0': result.setLen(result.len - 1)
  if result[^1] == '.': result.setLen(result.len - 1)

func errorAt*(v: StoredFold; bin: int): float64 =
  ## `error_fold` of bin `bin` of the map shown, or 0 when that bin is not occupied.
  if v.shown.isNil or v.shownTiles.isNil or v.shown.crosslines <= 0 or bin < 0: return 0
  let (il, xl) = (bin div v.shown.crosslines, bin mod v.shown.crosslines)
  let at = v.shownTiles[].lowerBound((il, xl), proc (t: FoldTile; k: (int, int)): int =
    cmp((t.inline, t.crossline), k))
  if at < v.shownTiles[].len and v.shownTiles[at].inline == il and
      v.shownTiles[at].crossline == xl: v.shownTiles[at].error
  else: 0

func errorText*(v: StoredFold; bin: int): string =
  ## " (error 0.5)" for a bin whose stored error is not 0; "" otherwise.
  let e = v.errorAt(bin)
  if e == 0: "" else: " (error " & trimFloat(e) & ")"

proc keepForStragglers*(v: StoredFold) =
  ## A job still working at the quit may read its bins and fill its sink: they stay, to
  ## the end of the process.
  template keep(p: StoredPins) =
    if p.job != NoJob:
      if not p.tiles.isNil: GC_ref(p.tiles)
      if not p.sink.isNil: GC_ref(p.sink)
  keep(v.pins)
  for p in v.retired: keep(p)
