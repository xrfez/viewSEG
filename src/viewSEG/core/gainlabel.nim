## The words of the gain bar and of the drop-down's "now:" line. The stored
## setting stays `dgAuto` or one of the six types; only what is drawn changes.
## `dgAuto` is a rule that picks a type, not a type of its own.

import std/[math, strutils]
import panels, readout

func pickedGain*(kind: GatherKind): DisplayGain =
  ## The type Automatic picks for a gather of `kind`: AGC on a shot,
  ## receiver, offset or other record, none on a stacked section (`gkStack`),
  ## a CMP gather and a record whose kind is not known.
  if kind in {gkShot, gkReceiver, gkOffset, gkOther}: dgAgc else: dgNone

func aroundWindow*(d: DisplaySettings): string =
  ## The window around the expected first break, as the bar writes it: "-20/+100 ms".
  "-" & significant(d.normBeforeMs, 3) & "/+" & significant(d.normAfterMs, 3) & " ms"

func aroundWords*(d: DisplaySettings; around: AroundInfo): string =
  ## What "each trace, around the first break" does now, in two plain sentences: where the
  ## level is taken, and which traces fall back to the whole trace and why.
  let fallback = if around.traces == 0: ""
    else: " Traces without an expected first-break time (or a usable window) are scaled " &
      "on the whole trace: " & $around.wholeCount & " of " & $around.traces & " here."
  const follows = " The window follows the model's expected time (the model bar): if the " &
    "model sits on a later arrival, this shows that arrival, not the first break."
  case around.effective
  of amOn:
    "Each trace is scaled on the part of it from " & significant(d.normBeforeMs, 3) &
      " ms before to " & significant(d.normAfterMs, 3) & " ms after the time the first-break " &
      "model expects its first break (not on the pick, so a trace with no pick is scaled like " &
      "its neighbours)." & fallback & follows
  of amWaiting:
    "The first-break model of this record is being made: each trace is scaled on the whole " &
      "trace meanwhile."
  of amNoModel:
    "This record has no first-break model (no trace has an offset, or too few picks were " &
      "confident), so each trace is scaled on the whole trace."
  of amNoWindow:
    "No trace has a usable window (the expected times lie off the record, or the window holds " &
      "too few samples or only zeros), so each trace is scaled on the whole trace."

func gainSetting*(d: DisplaySettings; g: DisplayGain; around = AroundInfo()): string =
  ## `g` with its main setting, as the bar writes it: "AGC 200 ms", "none",
  ## "exponential, 6 dB/s to 2000 ms". `around`: what the scope "around the first break"
  ## does (it says in words when it falls back to each trace).
  case g
  of dgAgc: "AGC " & $int(round(d.agcWindowMs)) & " ms"
  of dgNone: "none"
  of dgFixed: "fixed"
  of dgNormalized:
    if d.normScope == perPanel: "normalized, record"
    elif not d.normAround: "normalized, each trace"
    else:
      case around.effective
      of amOn: "normalized, around first break (" & d.aroundWindow & ")"
      of amWaiting: "normalized, each trace (the first-break model is being made)"
      of amNoModel: "normalized, each trace (no first-break model for this record)"
      of amNoWindow: "normalized, each trace (no trace has a usable first-break window)"
  of dgExponential:
    let shape = if d.timeGain == tgDbPerSecond: significant(d.dbPerS, 3) & " dB/s"
                else: "t^" & significant(d.power, 3)
    "exponential, " & shape & " to " & $int(round(d.untilMs)) & " ms"
  of dgFloat: "float"
  of dgAuto: "automatic"

func gainBarLabel*(d: DisplaySettings; kind: GatherKind; around = AroundInfo()): string =
  ## The gain control's label: "Gain: AGC 200 ms" when the user chose it,
  ## "Gain: auto (AGC 200 ms)" or "Gain: auto (none)" when viewSEG chose.
  let g = if d.gain == dgAuto: d.effectiveGain(kind) else: d.gain
  if d.gain == dgAuto: "Gain: auto (" & gainSetting(d, g, around) & ")"
  else: "Gain: " & gainSetting(d, g, around)

func gainNow*(d: DisplaySettings; kind: GatherKind): string =
  ## What Automatic picks for this record, with its main setting: "now: AGC
  ## 200 ms", "now: none, stacked data".
  let g = pickedGain(kind)
  if g == dgNone and kind in {gkCmp, gkStack}: "now: none, stacked data"
  elif g == dgNone: "now: none"
  else: "now: " & gainSetting(d, g)

func gainDbText*(db: float64): string =
  ## The gain box's text, the unit in the box: "+0.0 dB".
  let n = formatFloat(abs(db), ffDecimal, 1)
  (if db < 0: "-" else: "+") & n & " dB"
