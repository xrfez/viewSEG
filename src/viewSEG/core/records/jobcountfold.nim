## Reduce one file's joined job observations to sparse fold counts on a survey grid.

import std/tables
import parseSEG
import processSEG/stack/binning
import ../store/db

const
  Unseen = -3
  MissingCoordinates = -2
  OutsideGrid = -1
  InMemoryIdentities = 16_384

type
  JobFoldObservation* = object
    ## One observed trace with its resolved job match and selected survey positions.
    shot*: int64 ## Resolved timed shot identity. Reshoots have distinct identities.
    receiver*: StationKey ## Resolved receiver station. Only line and point identify duplicates.
    sourcePosition*: Coordinates = Coordinates(x: NaN, y: NaN)           ## Joined survey source.
    receiverPosition*: Coordinates = Coordinates(x: NaN, y: NaN)         ## Joined survey receiver.
    receiverRow*: int
      ## Where the survey record the join chose for the receiver is listed in the survey
      ## files (lower: listed first). Of two in-grid copies of one identity, the record
      ## listed first decides the bin (D387, D445); equal rows keep the copy added first.
    component*: uint16 ## Normalized component identity, with distinct codes for unknowns.
    status*: TraceStatus
      ## The trace's header status: an auxiliary trace adds no fold; a header-dead
      ## seismic trace does (only an effective kill removes it).
    called*, valid*, killed*: bool ## Job membership, shot validity and effective trace kill.

  JobFoldCounts* = object    ## One file's provisional deltas in the active survey grid.
    bins*: Table[int, int64] ## Eligible identities placed at survey midpoints by row-major bin.
    noCoordinates*: int64    ## Eligible identities without a copy with both survey endpoints.
    outside*: int64          ## Eligible identities with a midpoint, but none in the grid.

  TraceIdentity = object
    shot: int64
    receiver: StationKey
    component: uint16

  Placement = object
    bin: int ## the grid bin, or `OutsideGrid`, `MissingCoordinates`, `Unseen`
    row: int ## the receiver's survey record (`JobFoldObservation.receiverRow`)

  JobFoldReducer* = object
    ## Worker-owned accumulator for all gathers of one file. Its temporary deduplication
    ## data is released when the reducer goes out of scope.
    grid: Binning
    scratchDir: string ## where the spill database's file goes
    seen: Table[TraceIdentity, Placement]
    spill: Database
    readPlacement, writePlacement: Statement
      ## after `spill`: fields are destroyed last first, so the statements are finalised
      ## before the connection closes and its file can be removed
    counts: JobFoldCounts

func initJobFoldReducer*(grid: Binning; scratchDir: string): JobFoldReducer =
  ## Start an empty reduction on the active survey grid. Past the in-memory workspace the
  ## identities spill to a scratch database file in `scratchDir`: the open project's cache
  ## folder, the program's cache folder when no project is open; never a data folder.
  JobFoldReducer(grid: grid, scratchDir: scratchDir)

func foldCounts*(r: JobFoldReducer): lent JobFoldCounts {.inline.} =
  ## Borrow the current file's counts. Further observations can revise the diagnostics.
  r.counts

func hasPosition(c: Coordinates): bool {.inline.} =
  abs(c.x) < Inf and abs(c.y) < Inf

proc bindIdentity(s: Statement; id: TraceIdentity) =
  s.bindInt(1, id.shot)
  s.bindFloat(2, id.receiver.line)
  s.bindFloat(3, id.receiver.point)
  s.bindInt(4, id.component.int64)

proc savePlacement(s: Statement; id: TraceIdentity; placement: Placement) =
  defer: s.reset()
  s.bindIdentity(id)
  s.bindInt(5, placement.bin.int64)
  s.bindInt(6, placement.row.int64)
  discard s.step()

proc startSpill(r: var JobFoldReducer) =
  var spill = openScratch(r.scratchDir, "jobfold")
  # The database lives for one reduction, so its pages can spill without a rollback journal.
  spill.exec "PRAGMA cache_size = -1024; PRAGMA journal_mode = OFF; " &
    "CREATE TABLE seen(shot INTEGER, line REAL, point REAL, component INTEGER, " &
    "placement INTEGER NOT NULL, row INTEGER NOT NULL, " &
    "PRIMARY KEY(shot, line, point, component)) WITHOUT ROWID; " &
    "BEGIN"
  var readPlacement = spill.prepare(
    "SELECT placement, row FROM seen " &
    "WHERE shot = ?1 AND line = ?2 AND point = ?3 AND component = ?4")
  var writePlacement = spill.prepare(
    "INSERT INTO seen VALUES (?1, ?2, ?3, ?4, ?5, ?6) " &
    "ON CONFLICT(shot, line, point, component) " &
    "DO UPDATE SET placement = excluded.placement, row = excluded.row")
  for id, placement in r.seen:
    writePlacement.savePlacement(id, placement)
  r.spill = move(spill)
  r.readPlacement = move(readPlacement)
  r.writePlacement = move(writePlacement)
  r.seen = default(typeof(r.seen))

proc previousPlacement(r: JobFoldReducer; id: TraceIdentity): Placement =
  if not r.spill.isOpen:
    return r.seen.getOrDefault(id, Placement(bin: Unseen))
  let s {.cursor.} = r.readPlacement
  defer: s.reset()
  s.bindIdentity(id)
  result = if s.step(): Placement(bin: s.columnInt(0).int, row: s.columnInt(1).int)
           else: Placement(bin: Unseen)

iterator placedBins*(r: JobFoldReducer): tuple[shot: int64; receiver: StationKey; bin: int] =
  ## Each identity the reduction placed in a grid bin, with that bin: one per count in
  ## `foldCounts.bins`. An identity outside the grid or without coordinates is not given.
  ## The order is not defined.
  if r.spill.isOpen:
    let s = r.spill.prepare("SELECT shot, line, point, placement FROM seen WHERE placement >= 0")
    while s.step():
      yield (s.columnInt(0), StationKey(line: s.columnFloat(1), point: s.columnFloat(2)),
        s.columnInt(3).int)
  else:
    for id, placement in r.seen:
      if placement.bin >= 0: yield (id.shot, id.receiver, placement.bin)

func better(a, b: Placement): bool =
  ## Whether placement `a` replaces `b`: a bin before a midpoint outside the grid, that
  ## before missing coordinates; of two bins, the receiver record listed first.
  if a.bin >= 0 and b.bin >= 0: a.row < b.row
  else: a.bin > b.bin

proc add*(r: var JobFoldReducer; trace: JobFoldObservation) =
  ## Accumulate a called seismic component from a valid shot after effective kills.
  ## Pass positions selected by the survey join in the grid's coordinate basis.
  ## A missing survey position has non-finite X or Y. The receiver identity must
  ## have a resolved line and point even when its position is missing.
  ## Of the copies of one identity, an in-grid one wins, the one whose receiver record is
  ## listed first (`receiverRow`) when they differ; until one arrives, an outside-grid
  ## midpoint wins over missing coordinates. A spill failure raises StoreError and the
  ## caller discards the file's provisional counts.
  if not trace.called or not trace.valid or trace.killed or trace.status == tsAuxiliary:
    return
  let id = TraceIdentity(shot: trace.shot, component: trace.component,
    receiver: StationKey(line: trace.receiver.line, point: trace.receiver.point))
  let previous = r.previousPlacement(id)
  let (source, receiver) = (trace.sourcePosition, trace.receiverPosition)
  let bin = if hasPosition(source) and hasPosition(receiver):
    r.grid.binAt(source.x * 0.5 + receiver.x * 0.5, source.y * 0.5 + receiver.y * 0.5)
  else: MissingCoordinates
  let placement = Placement(bin: bin, row: trace.receiverRow)
  if not placement.better(previous):
    return

  if previous.bin == Unseen and r.seen.len == InMemoryIdentities:
    r.startSpill()
  if r.spill.isOpen:
    r.writePlacement.savePlacement(id, placement)
  else:
    r.seen[id] = placement

  case previous.bin
  of Unseen: discard
  of MissingCoordinates: dec r.counts.noCoordinates
  of OutsideGrid: dec r.counts.outside
  else:
    r.counts.bins.withValue(previous.bin, n):
      dec n[]
      if n[] == 0: r.counts.bins.del(previous.bin)
  case placement.bin
  of MissingCoordinates: inc r.counts.noCoordinates
  of OutsideGrid: inc r.counts.outside
  else: inc r.counts.bins.mgetOrPut(placement.bin, 0'i64)
