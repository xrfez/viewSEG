## Reduce one file's joined job observations to sparse fold counts on a survey grid.

import std/[sets, tables]
import parseSEG
import processSEG/stack/binning

type
  JobFoldObservation* = object
    ## One observed trace with its job match and the exact survey keys selected by the join.
    shot*: int64                   ## Resolved timed shot identity. Reshoots have distinct identities.
    source*, receiver*: StationKey
    component*: uint16             ## Normalized component identity, with distinct codes for unknowns.
    status*: TraceStatus
    called*, valid*, killed*: bool ## Job membership, shot validity and effective trace kill.

  JobFoldCounts* = object
    bins*: Table[int, int64] ## Seen components by row-major grid bin.
    noCoordinates*: int64    ## Eligible components missing survey endpoint coordinates.
    outside*: int64          ## Eligible components whose survey midpoint falls outside the grid.

  TraceIdentity = object
    shot: int64
    receiver: StationKey
    component: uint16

  JobFoldReducer* = object
    ## Per-file accumulator shared by all gathers or gather parts of that file.
    grid: Binning
    seen: HashSet[TraceIdentity]
    counts: JobFoldCounts

func initJobFoldReducer*(grid: Binning): JobFoldReducer =
  ## Start an empty reduction on the active survey grid.
  JobFoldReducer(grid: grid)

func foldCounts*(r: JobFoldReducer): lent JobFoldCounts {.inline.} =
  ## The cumulative bin deltas and diagnostics for this file.
  r.counts

func hasPosition(c: Coordinates): bool {.inline.} =
  abs(c.x) < Inf and abs(c.y) < Inf

proc add*(r: var JobFoldReducer; survey: GeometryTable; trace: JobFoldObservation) =
  ## Accumulate a called seismic component from a valid shot after effective kills.
  ## Pass the survey tables that supplied the joined keys, in the grid's coordinate basis.
  ## The first eligible observation of each timed shot, receiver line and point, and
  ## component supplies the bin or diagnostic, regardless of the receiver point index.
  if not trace.called or not trace.valid or trace.killed or trace.status == tsAuxiliary:
    return
  let id = TraceIdentity(shot: trace.shot, component: trace.component,
    receiver: StationKey(line: trace.receiver.line, point: trace.receiver.point))
  if r.seen.containsOrIncl(id):
    return

  let missing = Coordinates(x: NaN, y: NaN)
  let source = survey.sources.getOrDefault(trace.source, missing)
  let receiver = survey.receivers.getOrDefault(trace.receiver, missing)
  if not (hasPosition(source) and hasPosition(receiver)):
    inc r.counts.noCoordinates
  else:
    let bin = r.grid.binAt(source.x * 0.5 + receiver.x * 0.5,
      source.y * 0.5 + receiver.y * 0.5)
    if bin < 0:
      inc r.counts.outside
    else:
      inc r.counts.bins.mgetOrPut(bin, 0'i64)
