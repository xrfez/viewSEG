## The map's copy of the stored fold (`readFoldTiles`), filled by asks to the store
## thread and never by a read on the UI thread. It keeps the occupied bins as read; the
## map's drawing of them is made on a job (`app/foldcopy`).
## A change of store drops it and asks again. A commit to the job tables
## (`noteChanged`), another connection's or one of this program's own job-table
## writes, reads it again; the copy stays until the new read is complete, so the map
## does not go blank meanwhile. The folder, the bin size and the azimuth do not.

import std/options
import ../records/[foldread, jobcountread, storeprotocol, storethread]

type
  MapFold* = ref object
    on: bool
    store: StoreId
    grid: StoredGrid
    tiles: ref seq[FoldTile]
      ## the finished copy's bins, in order of inline then crossline; a new `ref` each
      ## read, never changed once set (a job may read it)
    reading: seq[FoldTile] ## the pages of the read in hand
    gen: int
    complete: bool ## no read is in hand: `tiles` is the newest
    pending: RequestId
    cursor: FoldCursor
    dirty, again: bool
    failed: string

func finished*(c: MapFold): bool =
  ## The copy is on, the last page has been read, the read did not fail, and no other
  ## read is in hand.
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
  if c.tiles.isNil: return "reading the stored fold..."
  if c.grid.id == 0: result = "No stored fold grid."
  else:
    result = "Stored fold, " & $c.grid.inlines & " x " & $c.grid.crosslines & " bins"
    if c.grid.scale > 1: result.add ", counts divided by " & $c.grid.scale
    result.add "."
  if not c.complete: result.add " Reading it again..."

func gridOf*(c: MapFold): StoredGrid =
  ## The grid the copy was read from (the copy kept while it is read again). `id` 0
  ## when none is shown.
  if c.isNil: StoredGrid() else: c.grid

func tiles*(c: MapFold): ref seq[FoldTile] =
  ## The finished copy's occupied bins, in order of inline then crossline; nil before
  ## the first read is complete. Kept while the copy is read again. Never changed once
  ## given: a newer read gives another.
  if c.isNil: nil else: c.tiles

proc restart(c: MapFold) =
  ## Reads again from the first page. The copy stays until that read is complete.
  c.reading = @[]
  c.complete = false
  c.cursor = FoldCursor()
  c.failed = ""

proc clearCopy(c: MapFold) =
  c.tiles = nil
  c.reading = @[]
  c.grid = StoredGrid()
  c.complete = false
  c.cursor = FoldCursor()
  c.failed = ""
  inc c.gen

proc finish(c: MapFold; page: FoldTilePage) =
  ## The last page is in: the bins read become the copy.
  c.grid = page.grid
  c.complete = true
  c.cursor = FoldCursor()
  let tiles = new seq[FoldTile]
  if page.grid.id != 0 and page.grid.inlines > 0 and page.grid.crosslines > 0:
    tiles[] = move c.reading
  c.reading = @[]
  c.tiles = tiles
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
  ## the job tables changed (`noteChanged`). Does not wait. Off, or no project store,
  ## drops it.
  if c.isNil: return
  if not on or th.isNone or store == NoStore:
    if c.on or c.complete or not c.tiles.isNil: c.noteClosed()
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
    c.restart()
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
    c.restart()
    return
  if ans.kind != akOk:
    if ans.kind == akFailed:
      c.clearCopy()
      c.failed = ans.why
    return
  let page = ans.foldPage
  if page.state == cpStale:
    c.restart()
    return
  if page.state == cpEmpty:
    c.tiles = new seq[FoldTile]
    c.reading = @[]
    c.grid = StoredGrid()
    c.complete = true
    inc c.gen
    return
  c.reading.add page.rows
  if page.next.isSome: c.cursor = page.next.get
  else: c.finish(page)
