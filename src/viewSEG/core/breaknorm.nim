## Normalising each trace on a window around its expected first break, so that a weak
## first arrival stays visible when stronger energy follows later on the trace.
##
## The statistic (RMS, peak or a percentile of `|x|`, as the display's `normStat` says) is
## taken over `[centre - before, centre + after]` instead of the whole trace, and the trace
## is scaled so that statistic is 1, as the plain "each trace" normalisation does for the
## whole trace. The window's centre is the *model's* expected first-break time, never the
## pick: a trace that has a pick and its neighbour that has none are scaled alike.
##
## - **The centre of a trace** (`centresAround`): its own model time, drawn where the
##   first-break overlay draws the model bar (the caller adds the header alignment); else,
##   for a trace the model cannot place (no offset, an auxiliary trace), the model times of
##   its nearest modelled neighbours in the order shown, interpolated by position, when both
##   lie within `MaxNeighbourGap` places; else none: the trace is scaled on the whole trace.
## - **The window** (`windowSpan`): clamped to the samples the reader holds of the trace; one
##   that holds fewer than `MinWindowSamples` samples gives none (the whole trace).
## - **The scale** (`scaleToWindow`): a window whose statistic is zero or not finite leaves
##   the trace as it is (the whole trace's scale).
##
## The reader first scales the trace on the whole trace (the display pipeline), then
## `scaleToWindow` takes the window's statistic of that scaled trace and brings it to 1: a
## scale is linear, so the result is the trace over its window's statistic, and where no
## window can be made the whole trace's scale stays. Nothing here reads a file or draws.

import std/[algorithm, math]
import processSEG/core/workspace
import processSEG/gain/[gain, stats]

const
  MinWindowSamples* = 8 ## a window with fewer samples falls back to the whole trace
  MaxNeighbourGap* = 5  ## a trace with no model time is placed from neighbours this near

type
  AroundMode* = enum
    ## What the display does with the scope "each trace, around the first break".
    amOn = "on"            ## traces are scaled on windows around their expected first breaks
    amWaiting = "waiting"  ## the record's first-break model is being made: each trace meanwhile
    amNoModel = "no model" ## the record has no model time for any trace: each trace
    amNoWindow = "no window"
      ## the model places traces, but no trace has a usable window: each trace

  AroundInfo* = object
    ## What the scope "around the first break" does for the record shown.
    mode*: AroundMode
    traces*: int       ## the traces of the record shown
    whole*: int
      ## of them, those scaled on the whole trace for want of a window: no expected time, near
      ## or far, or a window with fewer than `MinWindowSamples` samples on the record
    flat*: int
      ## and those whose window the reader found flat (a level of zero), reported by the
      ## newest tile; 0 until it comes
    interpolated*: int ## of them, those whose time is interpolated from their neighbours

  WindowEntry* = object
    ## The centre of one trace's window.
    trace*: int        ## the trace's number in the file, from 0
    centreMs*: float64 ## on the plot's time axis (where the model bar is drawn)

  AroundSpec* = object
    ## What a request asks the reader for: the traces with a window, ascending, and the
    ## window's size and statistic. No entries: no window anywhere.
    entries*: seq[WindowEntry]
    t0Ms*: float64 ## the plot's time at sample 0
    beforeMs*, afterMs*: float64
    stat*: NormStat
    percentile*: float64

func finite(x: float64): bool {.inline.} = x - x == 0

func wholeCount*(a: AroundInfo): int =
  ## The traces scaled on the whole trace, whatever the reason.
  min(a.traces, a.whole + a.flat)

func effective*(a: AroundInfo): AroundMode =
  ## What the display does: `a.mode`, but `amNoWindow` when the windows are on and every
  ## trace falls back to the whole trace.
  if a.mode == amOn and a.traces > 0 and a.wholeCount >= a.traces: amNoWindow else: a.mode

func centresAround*(own: openArray[float64]): tuple[centres: seq[float64]; interpolated: int] =
  ## The window centres of the positions shown, from `own` (the model's time at each
  ## position, NaN where it has none): `own` where it has one; else a linear interpolation
  ## by position between the nearest positions that have one on each side, when both are
  ## within `MaxNeighbourGap`; else NaN.
  let n = own.len
  result.centres = newSeq[float64](n)
  var before = newSeq[int](n) # the nearest position at or before i with a time; -1 for none
  var last = -1
  for i in 0 ..< n:
    if finite(own[i]): last = i
    before[i] = last
  var after = n # the nearest position at or after i
  for i in countdown(n - 1, 0):
    if finite(own[i]): after = i
    if finite(own[i]): result.centres[i] = own[i]
    else:
      let a = before[i]
      result.centres[i] = NaN
      if a >= 0 and after < n and i - a <= MaxNeighbourGap and after - i <= MaxNeighbourGap:
        result.centres[i] = own[a] + (own[after] - own[a]) * float64(i - a) / float64(after - a)
        inc result.interpolated

func entriesAround*(shown: openArray[int]; centres: openArray[float64]): seq[WindowEntry] =
  ## The entries of the positions of `shown` (file traces) that have a centre, ascending by
  ## trace.
  for i, t in shown:
    if i < centres.len and finite(centres[i]):
      result.add WindowEntry(trace: t, centreMs: centres[i])
  result.sort(proc (a, b: WindowEntry): int = cmp(a.trace, b.trace))

func centreOf*(entries: openArray[WindowEntry]; trace: int): float64 =
  ## The window centre of file trace `trace`; NaN when it has none.
  let at = entries.binarySearch(trace, proc (e: WindowEntry; t: int): int = cmp(e.trace, t))
  if at >= 0: entries[at].centreMs else: NaN

func windowSpan*(centreMs, beforeMs, afterMs, t0Ms, dtMs: float64; firstSample, cols: int):
    Slice[int] =
  ## The columns of a block of `cols` samples (column 0 is the trace's sample `firstSample`,
  ## sample 0 at `t0Ms`, `dtMs` apart) that lie within `beforeMs` before `centreMs` and
  ## `afterMs` after it, clamped to the block; empty (`1 .. 0`) for a window of fewer than
  ## `MinWindowSamples` columns, or when a number is not usable.
  result = 1 .. 0
  if not (finite(centreMs) and finite(beforeMs) and finite(afterMs) and finite(t0Ms) and
      dtMs > 0 and dtMs < Inf) or cols <= 0:
    return
  let lo = ceil((centreMs - max(beforeMs, 0.0) - t0Ms) / dtMs) - float64(firstSample)
  let hi = floor((centreMs + max(afterMs, 0.0) - t0Ms) / dtMs) - float64(firstSample)
  let a = int(clamp(lo, 0.0, float64(cols)))
  let b = int(clamp(hi, -1.0, float64(cols - 1)))
  if b - a + 1 >= MinWindowSamples: result = a .. b

proc scaleToWindow*(x: var openArray[float32]; win: Slice[int]; stat: NormStat;
    percentile: float64; ws: var Workspace; target = 1.0): bool =
  ## Scales the whole of `x` so that `stat` of its samples in `win` becomes `target`; false,
  ## and `x` as it was, when that statistic is zero or not finite (or the scale would not
  ## fit a `float32`), or `win` is empty or not inside `x`.
  if win.a < 0 or win.b >= x.len or win.b - win.a + 1 < 1: return false
  template w: untyped = x.toOpenArray(win.a, win.b)
  var level = 0.0
  case stat
  of normMax: level = traceStats(w).maxAbs
  of normRms: level = traceStats(w).rms
  of normPercentile:
    ws.reserve(percentileWorkspace(w.len))
    try:
      level = percentileAbs(w, percentile, ws)
    except ValueError:
      return false # a percentile outside 0 .. 100
  if not (level > 0 and level < Inf): return false
  let f = target / level
  let f32 = float32(f)
  if not (f > 0 and f < Inf and f32 > 0 and f32 < Inf): return false
  for v in x.mitems: v *= f32
  true
