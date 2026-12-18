## Wording for the measured shapes of a planned and a recorded sweep.

import std/strutils
import processSEG/vibroseis/sweepshape
from processSEG/vibroseis/sweeptrack import TrackParams
from ../vibjudge import plain, refWords

func shapeReasonWords(reason: ShapeReason): string =
  case reason
  of srNone: ""
  of srNoSweep: "its envelope is nowhere within " & $TrackParams().minReferenceDb &
      " dB of its peak"
  of srFewPoints: "too few points of it could be tracked"
  of srNoHalfPeak: "its envelope does not rise to half its peak"
  of srNoPhase: "its frequency could not be read off its phase"

func shapeWords(s: SweepShape; hzDigits, sDigits: int): string =
  plain(s.startHz, hzDigits) & "-" & plain(s.endHz, hzDigits) & " Hz in " &
    formatFloat(s.lengthMs / 1000, ffDecimal, sDigits) & " s"

func sweepDifference*(plan, pilot: SweepShape; aux = false): tuple[same: bool; words, readAs,
    planIs, pilotIs: string] =
  ## Whether the recorded pilot's sweep `pilot` is the stored reference's `plan`: the same
  ## start and end frequencies (within `SweepHzSteps` of a step's change, `SweepHzFloor` and
  ## `SweepBandShare` of the band, whichever is the most) and length (within one tracked
  ## step, `SweepLengthShare` and `SweepLengthFloorMs`, the most of them). When not, both
  ## sweeps in words, each number with the decimals that tell the two apart (`words`: "the
  ## project reference sweeps 8-80 Hz in 12.0 s; the recorded pilot sweeps 8-80 Hz in 10.0 s";
  ## `readAs`, for a note: "sweeps read as 8-80 Hz in 12.0 s (the project reference) and 8-80
  ## Hz in 10.0 s (the recorded pilot)"; `planIs` and `pilotIs` each alone, "8-80 Hz in
  ## 12.0 s"); when either cannot be read, "sweeps not compared" and why, never the same.
  if plan.why != srNone:
    return (false, "sweeps not compared: the project's reference's sweep cannot be read (" &
      shapeReasonWords(plan.why) & ")", "", "", "")
  if pilot.why != srNone:
    return (false, "sweeps not compared: " & refWords(aux) & "'s sweep cannot be read (" &
      shapeReasonWords(pilot.why) & ")", "", "", "")
  # The explanation uses the three tolerance flags even when a sweep's end is cut.
  let diff: ShapeDiff = compareShapes(plan, pilot, Inf)
  if not (diff.lengthOff or diff.startOff or diff.endOff):
    return (true, "", "", "", "")
  var hzDigits = 1
  while hzDigits < 3 and ((diff.startOff and plain(plan.startHz, hzDigits) ==
      plain(pilot.startHz, hzDigits)) or (diff.endOff and plain(plan.endHz, hzDigits) ==
      plain(pilot.endHz, hzDigits))):
    inc hzDigits
  var sDigits = 1
  while sDigits < 3 and diff.lengthOff and formatFloat(plan.lengthMs / 1000, ffDecimal, sDigits) ==
      formatFloat(pilot.lengthMs / 1000, ffDecimal, sDigits):
    inc sDigits
  let (a, b) = (shapeWords(plan, hzDigits, sDigits), shapeWords(pilot, hzDigits, sDigits))
  (false, "the project's reference sweeps " & a & "; " & refWords(aux) & " sweeps " & b,
    "sweeps read as " & a & " (the project's reference) and " & b & " (" & refWords(aux) & ")",
    a, b)
