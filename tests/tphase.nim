## Phase pictures (`core/phasepicture`): the unwrapped line, the absolute value, the signed
## value, and that line with its delay taken off.
##
## - known phases: a straight line, a parabola, and a line with a gap, each
##   unwrapped back to what it was; the unwrap starts again after the gap
##   from the last drawn value, and does not follow a jump that sits in the
##   gap;
## - magnitude stays in 0 to 180; signed is the wrapped value, with the
##   gaps; the default picture is unwrapped;
## - a straight-line phase with its delay taken off is flat, and the delay it reports is the
##   line's slope.
##
## Seen to fail: with `unwrapPhase` adjusting a bin but not keeping the
## offset for the next, "parabola at 15: 180.0".

import std/[assertions, math]
import viewSEG/core/phasepicture

func near(a, b, tol: float64): bool = abs(a - b) <= tol

func wrap(p: float64): float64 =
  result = p
  while result > 180: result -= 360
  while result <= -180: result += 360

proc main*() =
  block unwrapKnown:
    # A line that crosses 180 once, and a parabola that crosses it many times.
    var line, shown = newSeq[float64](8)
    var on = newSeq[bool](8)
    for k in 0 ..< 8:
      line[k] = wrap(20.0 * float64(k))
      on[k] = true
    let got = unwrapPhase(line, on)
    for k in 0 ..< 8:
      doAssert near(got[k], 20.0 * float64(k), 1e-9), "unwrapped " & $got[k] &
        ", want " & $(20.0 * float64(k))
    var quad = newSeq[float64](30)
    var qOn = newSeq[bool](30)
    for k in 0 ..< 30:
      quad[k] = wrap(-0.8 * float64(k * k))
      qOn[k] = true
    let q = unwrapPhase(quad, qOn)
    for k in 0 ..< 30:
      doAssert near(q[k], -0.8 * float64(k * k), 1e-6), "parabola at " & $k & ": " & $q[k]

  block unwrapGap:
    # 0, a hidden 179, then -179. Continuing from 0, -179 stays -179. Drawing
    # the hidden bin carries the offset on, and -179 becomes 181.
    let wrapped = [0.0, 179.0, -179.0]
    let got = unwrapPhase(wrapped, [true, false, true])
    doAssert got[1].isNaN, "the gap was drawn"
    doAssert near(got[0], 0, 1e-9)
    doAssert near(got[2], -179, 1e-6), "after the gap: " & $got[2] & ", want -179.0"
    let through = unwrapPhase(wrapped, [true, true, true])
    doAssert near(through[1], 179, 1e-6) and near(through[2], 181, 1e-6), $through

  block pictures:
    let wrapped = [10.0, 170.0, -170.0, -20.0, 5.0]
    let shown = [true, true, false, true, true]
    let hz = [0.0, 1.0, 2.0, 3.0, 4.0]
    let mag = drawnPhase(wrapped, shown, hz, ppMagnitude)
    for y in mag.ys:
      doAssert y.isNaN or (y >= -1e-6 and y <= 180 + 1e-4), "magnitude " & $y &
        " is outside 0..180"
    doAssert mag.ys[2].isNaN and near(mag.ys[1], 170, 1e-9) and near(mag.ys[3], 20, 1e-9)
    let signed = drawnPhase(wrapped, shown, hz, ppSigned)
    doAssert near(signed.ys[1], 170, 1e-9) and signed.ys[2].isNaN and
      near(signed.ys[3], -20, 1e-9)
    let unwrapped = drawnPhase(wrapped, shown, hz, ppUnwrapped)
    doAssert unwrapped.ys[2].isNaN
    doAssert near(unwrapped.ys[3], -20, 1e-6) or near(unwrapped.ys[3], 340, 1e-6)
    doAssert PhasePicture(0) == ppUnwrapped, "the default is not unwrapped"

  block delayTakenOff:
    var hz, line: seq[float64] = @[]
    var shown: seq[bool] = @[]
    for k in 0 ..< 40:
      hz.add 5.0 * float64(k)
      line.add wrap(-360 * hz[k] * 0.08) # 80 ms
      shown.add true
    let got = drawnPhase(line, shown, hz, ppDelayRemoved)
    doAssert near(got.delayMs, 80, 1e-6), "the delay: " & $got.delayMs
    for y in got.ys:
      doAssert near(y, 0, 1e-6), "left after the delay: " & $y

  echo "tphase: ok"

when isMainModule:
  main()
