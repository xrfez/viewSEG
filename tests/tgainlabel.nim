## The gain bar's label and the drop-down's "now:" line (`core/gainlabel`).
## Automatic is a rule that picks a type, not a label of its own: the bar
## says "Gain: auto (AGC 200 ms)" or "Gain: auto (none)" when viewSEG chose,
## and "Gain: AGC 200 ms" when the user did. "now:" names the type the rule
## picks for this record.
##
## Seen to fail: with the bar still saying "automatic (auto)" for a shot,
## "auto AGC"; with stacked data's "now:" line saying "now: none" and not
## "stacked data".

import std/[math, strutils]
import viewSEG/core/[gainlabel, panels]

proc shot(window = 200.0; gain = dgAuto): DisplaySettings =
  DisplaySettings(gain: gain, agcWindowMs: window)

proc main*() =

  block autoShot:
    let d = shot()
    doAssert gainBarLabel(d, gkShot) == "Gain: auto (AGC 200 ms)", "auto AGC"
    doAssert gainNow(d, gkShot) == "now: AGC 200 ms"
    doAssert gainBarLabel(d, gkReceiver) == "Gain: auto (AGC 200 ms)"
    doAssert gainNow(d, gkOffset) == "now: AGC 200 ms"

  block autoStacked:
    let d = shot()
    doAssert gainBarLabel(d, gkCmp) == "Gain: auto (AGC 200 ms)", gainBarLabel(d, gkCmp)
    doAssert gainNow(d, gkCmp) == "now: AGC 200 ms", gainNow(d, gkCmp)
    doAssert gainBarLabel(d, gkStack) == "Gain: auto (none)", gainBarLabel(d, gkStack)
    doAssert gainNow(d, gkStack) == "now: none, stacked data", gainNow(d, gkStack)
    doAssert gainBarLabel(d, gkUnknown) == "Gain: auto (none)"
    doAssert gainNow(d, gkUnknown) == "now: none"

  block chosen:
    doAssert gainBarLabel(shot(gain = dgAgc), gkShot) == "Gain: AGC 200 ms"
    doAssert gainBarLabel(shot(gain = dgNone), gkCmp) == "Gain: none"
    doAssert gainBarLabel(shot(gain = dgFixed), gkShot) == "Gain: fixed"
    doAssert gainBarLabel(shot(gain = dgFloat), gkShot) == "Gain: float"
    # the rule's pick is still said, beside the box, after the user picks
    doAssert gainNow(shot(gain = dgFixed), gkShot) == "now: AGC 200 ms"
    doAssert gainNow(shot(gain = dgNone), gkCmp) == "now: AGC 200 ms"
    var n = shot(gain = dgNormalized)
    n.normScope = perPanel
    doAssert gainBarLabel(n, gkShot) == "Gain: normalized, record"
    var e = shot(gain = dgExponential)
    e.dbPerS = 6
    e.untilMs = 2000
    doAssert gainBarLabel(e, gkShot) == "Gain: exponential, 6 dB/s to 2000 ms"

  block aroundTheFirstBreak:
    # the scope's label says its window, and says in words when it falls back to each trace
    var a = shot(gain = dgNormalized)
    a.normAround = true
    let on = AroundInfo(mode: amOn, traces: 60, whole: 1, interpolated: 3)
    doAssert gainBarLabel(a, gkShot, on) == "Gain: normalized, around first break (-20/+40 ms)"
    doAssert gainBarLabel(a, gkShot, AroundInfo(mode: amWaiting)) ==
      "Gain: normalized, each trace (the first-break model is being made)"
    doAssert gainBarLabel(a, gkShot, AroundInfo(mode: amNoModel)) ==
      "Gain: normalized, each trace (no first-break model for this record)"
    a.normBeforeMs = 5.5
    a.normAfterMs = 250
    doAssert gainBarLabel(a, gkShot, on) == "Gain: normalized, around first break (-5.5/+250 ms)"
    a.normScope = perPanel
    doAssert gainBarLabel(a, gkShot, on) == "Gain: normalized, record"
    a.normScope = perTrace
    let words = aroundWords(a, on)
    doAssert "5.5 ms before to 250 ms after" in words and
      "scaled on the whole trace: 1 of 60 here" in words, words
    doAssert not (shot(gain = dgNormalized).normAround), "off by default"
    doAssert "a later arrival" in words and "not the first break" in words, words
    # with no traces counted (the scope not chosen) the count is not said
    doAssert " of 0 here" notin aroundWords(a, AroundInfo()), aroundWords(a, AroundInfo())
    # every trace falling back is said in words, never "around first break"
    let none = AroundInfo(mode: amOn, traces: 60, whole: 60)
    doAssert gainBarLabel(a, gkShot, none) ==
      "Gain: normalized, each trace (no trace has a usable first-break window)"
    let flat = AroundInfo(mode: amOn, traces: 60, whole: 10, flat: 50)
    doAssert gainBarLabel(a, gkShot, flat) ==
      "Gain: normalized, each trace (no trace has a usable first-break window)"
    doAssert "No trace has a usable window" in aroundWords(a, none)

  echo "tgainlabel: ok"

when isMainModule:
  main()
