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
    component*: uint16 ## Normalized component identity, with distinct codes for unknowns.
    status*: TraceStatus
    called*, valid*, killed*: bool ## Job membership, shot validity and effective trace kill.

  JobFoldCounts* = object    ## One file's provisional deltas in the active survey grid.
    bins*: Table[int, int64] ## Eligible identities placed at survey midpoints by row-major bin.
    noCoordinates*: int64    ## Eligible identities without a copy with both survey endpoints.
    outside*: int64          ## Eligible identities with a midpoint, but none in the grid.

  TraceIdentity = object
    shot: int64
    receiver: StationKey
    component: uint16

  JobFoldReducer* = object
    ## Worker-owned accumulator for all gathers of one file. Its temporary deduplication
    ## data is released when the reducer goes out of scope.
    grid: Binning
    seen: Table[TraceIdentity, int]
    spill: Database
    readPlacement, writePlacement: Statement
    counts: JobFoldCounts

func initJobFoldReducer*(grid: Binning): JobFoldReducer =
  ## Start an empty reduction on the active survey grid.
  JobFoldReducer(grid: grid)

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

proc savePlacement(s: Statement; id: TraceIdentity; placement: int) =
  defer: s.reset()
  s.bindIdentity(id)
  s.bindInt(5, placement.int64)
  discard s.step()

proc startSpill(r: var JobFoldReducer) =
  var spill = openTemporary()
  # The database lives for one reduction, so its pages can spill without a rollback journal.
  spill.exec "PRAGMA cache_size = -1024; PRAGMA journal_mode = OFF; " &
    "CREATE TABLE seen(shot INTEGER, line REAL, point REAL, component INTEGER, " &
    "placement INTEGER NOT NULL, PRIMARY KEY(shot, line, point, component)) WITHOUT ROWID; " &
    "BEGIN"
  var readPlacement = spill.prepare(
    "SELECT placement FROM seen WHERE shot = ?1 AND line = ?2 AND point = ?3 AND component = ?4")
  var writePlacement = spill.prepare(
    "INSERT INTO seen VALUES (?1, ?2, ?3, ?4, ?5) " &
    "ON CONFLICT(shot, line, point, component) DO UPDATE SET placement = excluded.placement")
  for id, placement in r.seen:
    writePlacement.savePlacement(id, placement)
  r.spill = move(spill)
  r.readPlacement = move(readPlacement)
  r.writePlacement = move(writePlacement)
  r.seen = default(typeof(r.seen))

proc previousPlacement(r: JobFoldReducer; id: TraceIdentity): int =
  if not r.spill.isOpen:
    return r.seen.getOrDefault(id, Unseen)
  let s {.cursor.} = r.readPlacement
  defer: s.reset()
  s.bindIdentity(id)
  result = if s.step(): s.columnInt(0).int else: Unseen

proc add*(r: var JobFoldReducer; trace: JobFoldObservation) =
  ## Accumulate a called seismic component from a valid shot after effective kills.
  ## Pass positions selected by the survey join in the grid's coordinate basis.
  ## A missing survey position has non-finite X or Y. The receiver identity must
  ## have a resolved line and point even when its position is missing.
  ## Keep the first in-grid copy of each identity. Until one arrives, prefer an
  ## outside-grid midpoint over missing coordinates. A spill failure raises StoreError
  ## and the caller discards the file's provisional counts.
  if not trace.called or not trace.valid or trace.killed or trace.status == tsAuxiliary:
    return
  let id = TraceIdentity(shot: trace.shot, component: trace.component,
    receiver: StationKey(line: trace.receiver.line, point: trace.receiver.point))
  let previous = r.previousPlacement(id)
  if previous >= 0:
    return

  let (source, receiver) = (trace.sourcePosition, trace.receiverPosition)
  let placement = if hasPosition(source) and hasPosition(receiver):
    r.grid.binAt(source.x * 0.5 + receiver.x * 0.5, source.y * 0.5 + receiver.y * 0.5)
  else: MissingCoordinates
  if placement <= previous:
    return

  if previous == Unseen and r.seen.len == InMemoryIdentities:
    r.startSpill()
  if r.spill.isOpen:
    r.writePlacement.savePlacement(id, placement)
  else:
    r.seen[id] = placement

  case previous
  of MissingCoordinates: dec r.counts.noCoordinates
  of OutsideGrid: dec r.counts.outside
  else: discard
  case placement
  of MissingCoordinates: inc r.counts.noCoordinates
  of OutsideGrid: inc r.counts.outside
  else: inc r.counts.bins.mgetOrPut(placement, 0'i64)
