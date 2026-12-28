## Draws phase differences for the Envelope, Cross-correlation and Vibrator windows.
## A difference is known modulo a turn. Followed starts within 180° of zero and takes
## the shortest step from the last drawn point. Absolute shows the size within 180°.
## Signed shows each point within 180° of the curve's circular mean.

import std/[math, strutils]
import processSEG/fft/spectrum

type
  PhaseShow* = enum
    ## How a phase difference is drawn, with Followed first and as the default.
    psFollowed = "Followed"
    psAbsolute = "Absolute"
    psSigned = "Signed"

const
  FollowedGapTip* = "Followed resumes at the nearest turn to the last drawn point. " &
    "A turn of more than 180 degrees inside a gap cannot be recovered."
    ## Shared warning for phase display controls and plot explanations.
  PhaseShowTip* = "Followed unwraps from the first point within 180 degrees of zero. " &
    FollowedGapTip & " Absolute shows how far out of phase, 0 to 180 degrees. " &
    "Signed: the phase around its own mean, so a reversed trace is a flat line at 180 " &
    "and not a jump between -180 and 180."
  PhaseShowWords*: array[PhaseShow, string] = [
    psFollowed: "followed (the bracketed value is within 180 degrees of zero)",
    psAbsolute: "absolute (0 to 180 degrees; the bracketed value is the signed one)",
    psSigned: "signed, within 180 degrees either side of its circular mean"]

func wrapTurn*(deg: float64): float64 =
  ## `deg` wrapped to (-180, 180]; NaN stays NaN.
  if deg.isNaN: return deg
  let r = floorMod(deg, 360.0)
  if r > 180: r - 360 else: r

func centreOf*(deg: openArray[float64]): float64 =
  ## The circular mean of the finite values, degrees; 0 when there is none
  ## (or when they cancel).
  let m = circularMeanDeg(deg).meanDeg
  if m.isNaN: 0.0 else: m

func signedAround*(deg: openArray[float64]; centre: float64): seq[float64] =
  ## Each value within ±180 of `centre` (the same angle, a turn or two off).
  result = newSeq[float64](deg.len)
  for k, v in deg:
    result[k] = if v.isNaN: v else: centre + wrapTurn(v - centre)

func shownPhase*(deg: openArray[float64]; mode: PhaseShow):
    tuple[ys, signed: seq[float64]; centre: float64] =
  ## `ys` is `deg` drawn as `mode`. `signed` is the same angle within (-180, 180]
  ## for the readout. `centre` is the circular mean for Signed and zero otherwise.
  ## Followed starts at the first signed value and steps at most 180° from the last drawn
  ## point. NaN points leave gaps and do not advance it.
  result.signed = newSeq[float64](deg.len)
  for k, v in deg: result.signed[k] = wrapTurn(v)
  case mode
  of psFollowed:
    result.ys = newSeq[float64](deg.len)
    var last = 0.0
    for k, v in result.signed:
      result.ys[k] = v
      if not v.isNaN:
        last += wrapTurn(v - last)
        result.ys[k] = last
  of psAbsolute:
    result.ys = newSeq[float64](deg.len)
    for k, v in result.signed: result.ys[k] = abs(v)
  of psSigned:
    result.centre = centreOf(deg)
    result.ys = signedAround(deg, result.centre)

func meanOfPhase*(deg: openArray[float64]; mode: PhaseShow): float64 =
  ## The mean of the wrapped sizes for Absolute and Followed, or the circular mean for
  ## Signed. NaN when there is no mean.
  case mode
  of psSigned:
    result = circularMeanDeg(deg).meanDeg
  of psAbsolute, psFollowed:
    var sum = 0.0
    var n = 0
    for v in deg:
      if not v.isNaN and v.classify != fcInf and v.classify != fcNegInf:
        sum += abs(wrapTurn(v))
        inc n
    result = if n == 0: NaN else: sum / float64(n)

func meanText*(deg: openArray[float64]; mode: PhaseShow): string =
  ## "mean 12.3°", "mean \|phase\| 12.3°"; "" when there is none.
  let m = meanOfPhase(deg, mode)
  if m.isNaN: return ""
  (if mode == psSigned: "mean " else: "mean |phase| ") & formatFloat(m, ffDecimal, 1) & "°"
