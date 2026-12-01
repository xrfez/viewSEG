## Where a stored reference lies against the unit's recorded reference trace, found by
## cross-correlation: the vibrator signature measures the unit's force against the
## stored reference, and a sweep that began a lead-in after the record's first sample
## (or before it) is misread by the whole lead-in unless the two are put in step.
##
## - `alignStored` correlates the recorded reference with the stored one and takes the
##   envelope's peak (`matchOf`, the way the Cross-correlation window reads it) as the
##   shift: positive when the recorded trace comes after the stored one starts. A peak
##   that is not clear, or that lies at an end of the lags, gives no shift (the two are
##   taken to start together). It looks no further than `MaxAlignShiftMs` either way.
##   `found` is that peak. Callers shift only when `delayMeasured` says so: a peak inside
##   the search at least `NoClearMatch`. A ratio-clear sidelobe is `found` and is not a delay.
## - Without a recorded reference there is nothing to align to: `startedAt` places the
##   stored window at its own `timeStart` (`placedWhole`), which the archive keeps.
##   A recorded one is placed by `placedSinc`.
##
## `alignStored` does not raise. `startedAt` raises `ValueError` only when that start
## is past the range of a sample count.

import std/math
import processSEG/vibroseis/crosscorrelate
import processSEG/core/workspace
from processSEG/core/shift import placedWhole
import matchpeak

const
  MaxAlignShiftMs* = 2000.0 ## the largest lead-in or lag looked for, either way

type
  Alignment* = object
    found*: bool      ## a clear peak: `shiftMs` is the shift
    pastRange*: bool  ## the peak is at an end of the lags: the delay is larger than them
    shiftMs*: float64 ## the recorded reference's lead over the stored one's start; NaN: none
    match*: float64   ## the envelope's peak, 1 for identical shapes; NaN: none
    words*: string    ## "the project's reference aligned to the recorded reference: +115 ms"

func searchRangeMs*(dtMs: float64; n: int): float64 =
  ## The lead-in or lag looked through, either way, for traces of `n` samples at `dtMs`.
  ## No further than `MaxAlignShiftMs`. A trace too short to have a lag, or a sample
  ## interval that is not a length, is that full search.
  if not (dtMs > 0 and dtMs < Inf) or n < 2: return MaxAlignShiftMs
  clamp(MaxAlignShiftMs, dtMs, float64(n - 1) * dtMs)

func delayMeasured*(al: Alignment): bool =
  ## Whether `al` is a delay, not only a peak. `found` is a ratio-clear sidelobe as well
  ## as a real lead-in: a delay is a peak inside the search (`not pastRange`) of at least
  ## `NoClearMatch`. A match that is not a number is not one.
  al.found and not al.pastRange and al.match >= NoClearMatch

func shiftWords*(shiftMs: float64): string =
  ## "+115 ms", "-17 ms", "0 ms": the shift to a whole millisecond (the signs shown).
  let w = int64(round(shiftMs))
  if w > 0: "+" & $w & " ms" elif w < 0: $w & " ms" else: "0 ms"

proc alignStored*(recorded, stored: openArray[float32];
    dtMs: float64; own = "the recorded reference"): Alignment =
  ## The shift of `stored` (a reference as the archive holds it) against `recorded` (the
  ## unit's own reference trace), both at `dtMs`. Not found for traces too short to
  ## correlate, or with no clear peak. `own` names the unit's reference in the words ("the
  ## recorded reference", or "the aux reference" on a seismic record).
  result = Alignment(found: false, shiftMs: NaN, match: NaN,
    words: "the project's reference and " & own & " could not be aligned (no " &
    "clear correlation peak): the two are taken to start together")
  let n = max(recorded.len, stored.len)
  if recorded.len < 8 or stored.len < 8 or not (dtMs > 0 and dtMs < Inf):
    return
  try:
    let lag = searchRangeMs(dtMs, n)
    let cp = initCrossCorrelationPlan(float32, lag, dtMs, n)
    var ws = initWorkspace()
    ws.reserve(cp.workspaceSize)
    var c, e = newSeq[float32](cp.lags)
    cp.crossCorrelateInto(recorded, stored, c, e, ws)
    var envelope, lagsMs = newSeq[float64](cp.lags)
    for i in 0 ..< cp.lags:
      envelope[i] = float64(e[i])
      lagsMs[i] = cp.lagMs(i)
    let m = matchOf(envelope, lagsMs)
    result.match = m.match
    result.pastRange = m.verdict == mvNoPeak
    if m.verdict == mvClear:
      result.found = true
      result.shiftMs = m.shiftMs
      result.words = "the project's reference aligned to " & own & ": " &
        shiftWords(m.shiftMs)
  except ValueError, AssertionDefect:
    discard

func startedAt*(stored: openArray[float32]; startMs, dtMs: float64): seq[float32] =
  ## `stored` placed at its own start time (an archive window's From), no alignment.
  ## Raises `ValueError` when that start is past the range of a sample count.
  if startMs.isNaN or not (dtMs > 0): return @stored
  placedWhole(stored, int(round(startMs / dtMs)))

func startsTogether*(startMs: float64; own = "recorded reference"): string =
  ## What the note says when there is no recorded reference (`own`: "aux reference" on a
  ## seismic record) to align to.
  if startMs.isNaN or abs(startMs) < 1e-9:
    "no " & own & " to align the project's reference to: the project's reference and the " &
      "traces are taken to start together"
  else:
    "no " & own & " to align the project's reference to: the project's reference starts at " &
      "its own stored time, " & shiftWords(startMs) &
          ", and the traces and it are " &
      "taken to share the record's first sample"
