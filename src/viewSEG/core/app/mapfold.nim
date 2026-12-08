## The map's copy of the stored fold (`readFoldTiles`), filled by asks to the store
## thread and never by a read on the UI thread. The map draws this bounded copy.
## A change of store drops it and asks again. A commit to the job tables
## (`noteChanged`), another connection's or one of this program's own job-table
## writes, asks again too. The folder, the bin size and the azimuth do not.

import std/[options, strutils]
import ../records/[foldread, jobcountread, storeprotocol, storethread]

type
  MapFold* = ref object
    on: bool
    store: StoreId
    grid: StoredGrid
    fold, planned: seq[int32]
    errors: seq[float64]
    tiles: seq[FoldTile]
    gen: int
    complete: bool
    pending: RequestId
    cursor: FoldCursor
    dirty, again: bool
    failed: string

func finished*(c: MapFold): bool =
  ## The copy is on, the last page has been read, and the read did not fail.
  not c.isNil and c.on and c.complete and c.failed.len == 0 and c.pending == NoRequest

func generation*(c: MapFold): int =
  ## Bumped whenever the copy the map draws from changes. 0 before the first.
  if c.isNil: 0 else: c.gen

func failed*(c: MapFold): string =
  ## Why the last read failed; "" when it did not.
  if c.isNil: "" else: c.failed

func hasGrid*(c: MapFold): bool =
  ## Whether a stored grid has been read and can be drawn.
  c.finished and c.grid.id != 0 and c.grid.inlines > 0 and c.grid.crosslines > 0

func status*(c: MapFold): string =
  ## What the Layers list says of the stored fold; "" when it is off.
  if c.isNil or not c.on: return ""
  if c.failed.len > 0: return c.failed
  if not c.complete: return "reading the stored fold..."
  if c.grid.id == 0: return "No stored fold grid."
  result = "Stored fold, " & $c.grid.inlines & " x " & $c.grid.crosslines & " bins"
  if c.grid.scale > 1: result.add ", counts divided by " & $c.grid.scale
  result.add "."

func gridOf*(c: MapFold): StoredGrid =
  ## The grid the copy was read from. `id` 0 when none is shown.
  if c.isNil: StoredGrid() else: c.grid

func recorded*(c: MapFold): seq[int32] =
  ## Recorded fold per bin, scaled. Empty until the copy is ready.
  if c.isNil: @[] else: c.fold

func planned*(c: MapFold): seq[int32] =
  ## Planned fold per bin, scaled the same way as `recorded`.
  if c.isNil: @[] else: c.planned

func errorAt*(c: MapFold; bin: int): float64 =
  ## `error_fold` of bin `bin`, or 0 when that bin was not occupied.
  if c.isNil or bin < 0 or bin >= c.errors.len: 0 else: c.errors[bin]

func trimFloat(x: float64): string =
  result = formatFloat(x, ffDecimal, 4)
  while result.len > 1 and result[^1] == '0': result.setLen(result.len - 1)
  if result[^1] == '.': result.setLen(result.len - 1)

func errorText*(c: MapFold; bin: int): string =
  ## " (error 0.5)" for a bin whose stored error is not 0; "" otherwise.
  let e = c.errorAt(bin)
  if e == 0: "" else: " (error " & trimFloat(e) & ")"

proc clearCopy(c: MapFold) =
  c.tiles = @[]
  c.fold = @[]
  c.planned = @[]
  c.errors = @[]
  c.grid = StoredGrid()
  c.complete = false
  c.cursor = FoldCursor()
  c.failed = ""
  inc c.gen

proc finish(c: MapFold; page: FoldTilePage) =
  c.grid = page.grid
  c.complete = true
  c.cursor = FoldCursor()
  if page.grid.id == 0 or page.grid.inlines <= 0 or page.grid.crosslines <= 0:
    c.tiles = @[]
    inc c.gen
    return
  let n = page.grid.inlines * page.grid.crosslines
  var fold = newSeq[int32](n)
  var planned = newSeq[int32](n)
  var errors = newSeq[float64](n)
  for t in c.tiles:
    let at = t.inline * page.grid.crosslines + t.crossline
    fold[at] = t.fold
    planned[at] = t.planned
    errors[at] = t.error
  c.tiles = @[]
  c.fold = fold
  c.planned = planned
  c.errors = errors
  inc c.gen

proc noteClosed*(c: MapFold) =
  ## The project store is gone: drop the copy and ask nothing.
  if c.isNil: return
  if c.on or c.gen > 0:
    c.on = false
    c.pending = NoRequest
    c.dirty = false
    c.again = false
    c.clearCopy()

proc noteChanged*(c: MapFold; store: StoreId) =
  ## The job tables of `store` changed: another connection committed, or one of this
  ## program's own job-table writes did. The next `follow` reads again when this is
  ## that store.
  if c.isNil or not c.on or store != c.store: return
  c.dirty = true
  if c.pending != NoRequest: c.again = true

proc follow*(c: MapFold; th: StoreThread; store: StoreId; on: bool) =
  ## Asks for the next page when the stored fold is on and the copy is not finished, or
  ## another connection has committed. Does not wait. Off, or no project store, drops it.
  if c.isNil: return
  if not on or th.isNone or store == NoStore:
    if c.on or c.complete or c.tiles.len > 0: c.noteClosed()
    return
  if c.store != store or not c.on:
    c.on = true
    c.store = store
    c.pending = NoRequest
    c.dirty = false
    c.again = false
    c.clearCopy()
  if c.dirty and c.pending == NoRequest:
    c.dirty = false
    c.again = false
    c.clearCopy()
  if c.complete or c.pending != NoRequest or c.failed.len > 0: return
  c.pending = th.send(foldTileRequest(store, FoldTileAsk(limit: MaxFoldPage, after: c.cursor)))

proc take*(c: MapFold; ans: Answer): bool =
  ## Folds a `mkRecordsPage` into the copy when it is the page asked for. False for
  ## another request.
  if c.isNil or ans.request == NoRequest or ans.request != c.pending: return false
  result = true
  c.pending = NoRequest
  if c.again or c.dirty:
    c.again = false
    c.dirty = false
    c.clearCopy()
    return
  if ans.kind != akOk:
    if ans.kind == akFailed:
      c.failed = ans.why
      inc c.gen
    return
  let page = ans.foldPage
  if page.state == cpStale:
    c.clearCopy()
    return
  if page.state == cpEmpty:
    c.tiles = @[]
    c.grid = StoredGrid()
    c.complete = true
    inc c.gen
    return
  c.tiles.add page.rows
  if page.next.isSome: c.cursor = page.next.get
  else: c.finish(page)
