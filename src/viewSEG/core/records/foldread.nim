## Stored fold bins read as bounded pages (`schema` step 4). The database keeps the
## recorded fold only; the planned fold is the survey's (the map's pre-plot fold). The
## grid is `job_meta.shown_grid_id`, or `grid_id` when that is unset. `countedGrid`
## asks for `grid_id` even before counts have started (the page stays empty). A page is at most
## `MaxFoldPage` occupied bins, continued from a `FoldCursor`, bound to the
## revision it was read at. Counts are checked 64-bit integers and scaled into
## `int32` by one scale for the whole grid (`StoredGrid.scale`, 1 when every
## count fits). A negative count fails the read. A grid of
## more than `MaxFoldCells` bins is refused: the map does not build a dense copy
## of it. Not called on the UI thread (`rqFoldTiles`).
##
## `job_bin.inline` and `crossline` are the survey numbers. Index 0 is
## `first_inline` / `first_crossline` (step 1). The first bin's centre is the
## grid's `(x0, y0)`.

import std/[math, options]
import ../store/db
import ./jobcountread

const
  MaxFoldPage* = 8192       ## the most occupied bins one page holds
  MaxFoldCells* = 4_000_000 ## the most bins a dense copy may hold

type
  FoldCursor* = object
    ## Where the next page starts: after the bin given last. The default is the first page.
    ## It carries what the first page found of the whole grid, so a later page reads only
    ## its own bins.
    started*: bool
    revision*: CountRevision
    inline*, crossline*: int64 ## the last bin's survey numbers
    grid*: int64 ## the grid the first page read
    scale*: int64 ## the first page's scale, of the whole grid

  FoldTile* = object
    ## One occupied bin, counts already scaled into `int32`.
    inline*, crossline*: int ## the bin's place in the grid, from 0
    fold*: int32
    error*: float64          ## `error_fold`, in its own units

  StoredGrid* = object
    ## The grid the page was read from. `id` 0: none is shown.
    id*: int64
    x0*, y0*: float64    ## the centre of the first bin
    azimuthDeg*: float64 ## degrees clockwise from north: the crossline axis
    binAlong*, binAcross*: float64
    firstInline*, firstCrossline*: float64
    inlines*, crosslines*: int
    scale*: int64        ## display count = stored count div `scale`; 1 when every count fits

  FoldTilePage* = object
    ## One page of occupied bins, bound to `revision`. `generation` is
    ## `job_meta.generation` (Clear advances it) in the same snapshot.
    state*: CountState
    revision*: CountRevision
    generation*: int64
    grid*: StoredGrid
    rows*: seq[FoldTile]
    next*: Option[FoldCursor]

  FoldTileAsk* = object
    ## A page of stored bins to read. `countedGrid` asks for `job_meta.grid_id`,
    ## not the grid the map is showing, and returns it even when counts have not
    ## started (the page is still `cpEmpty`).
    limit*: int = 2000
    after*: FoldCursor
    countedGrid*: bool

proc scaleOf(maxv: int64): int64 =
  ## The integer every count of a grid is divided by so the largest fits in `int32`.
  if maxv <= int64(high(int32)): 1
  else: (maxv + int64(high(int32)) - 1) div int64(high(int32))

proc placeOf(number: int64; first: float64; count: int; what: string): int =
  let i = number - int64(round(first))
  if i < 0 or i >= int64(count):
    raise newException(StoreError, "a stored bin is outside the grid (" & what & ")")
  int(i)

proc loadGrid(db: Database; gridId: int64): StoredGrid =
  let g = db.prepare("SELECT x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines FROM job_grid WHERE id = ?1")
  g.bindInt(1, gridId)
  if not g.step():
    raise newException(StoreError, "the stored fold grid is missing")
  let (inlines, crosslines) = (g.columnInt(7), g.columnInt(8))
  if inlines < 0 or crosslines < 0 or inlines > int64(high(int)) or
      crosslines > int64(high(int)):
    raise newException(StoreError, "the stored fold grid is not a size a map can draw")
  if inlines > 0 and crosslines > MaxFoldCells div inlines:
    raise newException(StoreError, "the stored grid has more bins than a map may draw")
  StoredGrid(id: gridId, x0: g.columnFloat(0), y0: g.columnFloat(1),
    azimuthDeg: g.columnFloat(2), binAlong: g.columnFloat(3), binAcross: g.columnFloat(4),
    firstInline: g.columnFloat(5), firstCrossline: g.columnFloat(6),
    inlines: int(inlines), crosslines: int(crosslines), scale: 1)

proc readFoldTiles*(db: Database; ask: FoldTileAsk): FoldTilePage =
  ## One page of the stored fold, in one read snapshot. Not called inside a
  ## transaction. A cursor of another revision or grid is `cpStale`. Before the first
  ## add the page is `cpEmpty`. A negative fold count, or a grid of more
  ## than `MaxFoldCells` bins, is a `StoreError`. The first page checks and scales the
  ## whole grid in one pass; a later page takes the scale from the cursor and reads its
  ## own bins only, so a full read is linear in the bins.
  doAssert not db.inTransaction, "readFoldTiles: already in a transaction"
  db.exec "BEGIN"
  try:
    let meta = db.prepare("SELECT counts_started, count_revision, shot_revision, " &
      "grid_id, shown_grid_id, generation FROM job_meta WHERE id = 1")
    doAssert meta.step(), "job_meta has no row"
    result.revision = CountRevision(counts: meta.columnInt(1), shots: meta.columnInt(2))
    result.generation = meta.columnInt(5)
    if meta.columnInt(0) == 0:
      result.state = cpEmpty
      if ask.countedGrid and not meta.columnIsNull(3):
        result.grid = db.loadGrid(meta.columnInt(3))
    elif ask.after.started and ask.after.revision != result.revision:
      result.state = cpStale
    else:
      result.state = cpPage
      let shown = not meta.columnIsNull(4)
      let counted = not meta.columnIsNull(3)
      let gridId =
        if ask.countedGrid: (if meta.columnIsNull(3): 0'i64 else: meta.columnInt(3))
        elif shown: meta.columnInt(4)
        elif counted: meta.columnInt(3)
        else: 0'i64
      if gridId == 0: return
      result.grid = db.loadGrid(gridId)
      if ask.after.started:
        # the grid was checked and scaled by the first page, at this revision
        if ask.after.grid != gridId or ask.after.scale < 1:
          result.state = cpStale
          return
        result.grid.scale = ask.after.scale
      else:
        let peak = db.prepare("SELECT MIN(fold), MAX(fold) FROM job_bin WHERE grid_id = ?1")
        peak.bindInt(1, gridId)
        var maxv = 0'i64
        if peak.step():
          if not peak.columnIsNull(0) and peak.columnInt(0) < 0:
            raise newException(StoreError, "a stored fold count is negative")
          if not peak.columnIsNull(1): maxv = peak.columnInt(1)
        result.grid.scale = scaleOf(maxv)
      let limit = clamp(ask.limit, 1, MaxFoldPage)
      # (a later page names its start in the key's own terms, so it seeks there)
      const Cols = "SELECT inline, crossline, fold, error_fold FROM job_bin "
      let st =
        if ask.after.started:
          db.prepare(Cols & "WHERE grid_id = ?1 AND (inline, crossline) > (?2, ?3) " &
            "ORDER BY inline, crossline LIMIT ?4")
        else:
          db.prepare(Cols & "WHERE grid_id = ?1 ORDER BY inline, crossline LIMIT ?4")
      st.bindInt(1, gridId)
      if ask.after.started:
        st.bindInt(2, ask.after.inline)
        st.bindInt(3, ask.after.crossline)
      st.bindInt(4, limit + 1)
      var last = FoldCursor()
      while result.rows.len < limit and st.step():
        let (il, xl) = (st.columnInt(0), st.columnInt(1))
        if st.columnInt(2) < 0:
          raise newException(StoreError, "a stored fold count is negative")
        if st.columnInt(2) div result.grid.scale > int64(high(int32)):
          # larger than the first page found at this revision: read again from the start
          result.state = cpStale
          result.rows = @[]
          return
        result.rows.add FoldTile(
          inline: placeOf(il, result.grid.firstInline, result.grid.inlines, "inline"),
          crossline: placeOf(xl, result.grid.firstCrossline, result.grid.crosslines,
            "crossline"),
          fold: int32(st.columnInt(2) div result.grid.scale),
          error: st.columnFloat(3))
        last = FoldCursor(started: true, revision: result.revision, inline: il, crossline: xl,
          grid: gridId, scale: result.grid.scale)
      if result.rows.len == limit and st.step():
        result.next = some(last)
  finally:
    db.rollbackQuietly()
