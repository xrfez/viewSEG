## The plot window's gain controls, in its strip: the gain type, with its
## own settings in the same drop-down, and the gain amount in dB, which
## every type has (a box, - and + buttons, and keys). When the amount would
## pass the strip line's right, it starts on the next line, under the type.
##
## The amount only scales the drawing (`displayScale`), so it acts at once
## and reads nothing again; so does a change between the types that are a
## scale alone. A type whose gain runs on the samples (AGC, Exponential,
## Normalized per trace) reads the view again when it or its settings
## change (`core/panels`, "Display gain"). The clip percentile, the
## drop-down's last setting, never reads the file: the reader takes the
## level again from the samples it holds.

import std/math
import imguin/cimgui
from explainmenu import TipWidth, setWrappedTooltip
import ../../core/seismicdocs
import ../../core/[gainlabel, readout, state]
import ../../view/theme
from ../../view/strip import parseGainDb
import chrome, style

const
  labelCap = "Gain: normalized, around first break (-20/+40 ms)"
    ## The space reserved for gain around the first break in every picker state.
    ## Longer labels are clipped and shown in full on hover.
proc plotControlTip*(text: string) =
  ## Shows a wrapped tooltip above or below the hovered plot control's full rectangle.
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint):
    let a = igGetItemRectMin()
    let b = igGetItemRectMax()
    let bounds = igGetPopupAllowedExtentRect(igGetCurrentWindowRead())
    let fontSize = igGetFontSize()
    let size = igCalcTextSize(text.cstring, nil, false, fontSize * TipWidth)
    let pad = igGetStyle().WindowPadding
    let x = clamp(a.x, bounds.Min.x, max(bounds.Min.x, bounds.Max.x - size.x - 2 * pad.x))
    let gap = fontSize / 4
    let above = bounds.Max.y - b.y < a.y - bounds.Min.y
    let y = if above: a.y - gap else: b.y + gap
    # The pivot anchors the tooltip's bottom edge when it sits above the control.
    igSetNextWindowPos(ImVec2_c(x: x, y: y), 0, ImVec2_c(y: float32(ord(above))))
    setWrappedTooltip(text.cstring)

proc tip(text: string) {.inline.} = plotControlTip(text)

proc send(p: Panel; d: DisplaySettings; cmds: var seq[Command]) =
  cmds.add Command(kind: ckDisplay, panel: p.id, display: d)

proc numberBox(id: string; value: float64; format: string; width: float32;
    typed: var float64): bool =
  ## A box for a number: true once the user has finished typing into it
  ## (Enter, or clicking away), the value in `typed`.
  var v = cdouble(value)
  igSetNextItemWidth(width)
  discard igInputDouble(id.cstring, addr v, 0, 0, format.cstring, 0)
  typed = float64(v)
  igIsItemDeactivatedAfterEdit()

func clipSource(p: Panel; d: DisplaySettings): string =
  ## What the clip percentile is taken of, under the type `d` shows `p`'s
  ## gather with; "" when the type does not use it.
  case d.effectiveGain(p.kind)
  of dgFloat: "of the data in view"
  of dgNormalized:
    if d.normStat != normPercentile: ""
    elif d.normScope == perTrace:
      (if d.normAround: "of each trace's window" else: "of each trace")
    else: "of the record"
  of dgFixed: "of the record, for From this record"
  else: "of the record"

proc drawClip(p: Panel; d: DisplaySettings; marks: var Marks; cmds: var seq[Command];
    notes: var seq[string]) =
  ## The clip percentile: a box, what it is taken of, and the amplitude it
  ## gives now (drawn at full scale at 0 dB: the colour map's ends, a
  ## wiggle's full swing).
  igSeparatorText("Clip")
  let source = clipSource(p, d)
  igTextUnformatted(seismicWords(soClip).label.cstring, nil)
  igSameLine(0, -1)
  var typed = 0.0
  let w = round(igCalcTextSize("000.00", nil, false, -1).x + 2 * igGetStyle().FramePadding.x)
  if numberBox("##clippercentile", d.clipPercentile, "%.4g", w, typed) and
      typed != d.clipPercentile:
    if typed >= MinClipPercentile and typed <= 100:
      var nd = d
      nd.clipPercentile = typed
      p.send(nd, cmds)
    else:
      notes.add "The clip percentile needs " & significant(MinClipPercentile) & " to 100, not " &
        significant(typed) & "."
  marks.mark("plot.gain clip percentile")
  tip(seismicWords(soClip).explain)
  igSameLine(0, -1)
  let what = if source.len == 0: "th percentile of |x| (not used: the " &
                 (if d.normStat == normRms: "RMS" else: "peak") & " is)"
             else: "th percentile of |x| " & source
  igTextUnformatted(what.cstring, nil)
  let r = p.reference
  if source.len > 0 and not (d.effectiveGain(p.kind) == dgNormalized and
      d.normScope == perTrace) and d.effectiveGain(p.kind) != dgFixed:
    let now = if r > 0 and r < Inf: "|x| = " & significant(r, 4) else: "not known yet"
    let over = p.levelSampling
    igTextUnformatted(("Now: " & now & (if over.len > 0: ", over " & over else: "")).cstring,
      nil)
    marks.mark("plot.gain clip amplitude")
    if over.len > 0:
      tip("Taken over " & over & " of the record, as a plot of all of it reads them: a " &
        "trace louder than its neighbours between them is not counted")

proc dimText(text: string; t: Theme) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextUnformatted(text.cstring, nil)
  igPopStyleColor(1)

proc settings(p: Panel; d: DisplaySettings; t: Theme; marks: var Marks;
    cmds: var seq[Command]; notes: var seq[string]) =
  ## The settings of the type in use, under the list of types; each control
  ## is marked "plot.gain <what>" for tests.
  let w = round(igCalcTextSize("000000.00", nil, false, -1).x + 2 * igGetStyle().FramePadding.x)
  let pct = significant(d.clipPercentile, 3) & "th percentile"
  var typed = 0.0
  var nd = d
  case d.effectiveGain(p.kind)
  of dgAgc:
    igTextUnformatted(seismicWords(soAgcWindow).label.cstring, nil)
    igSameLine(0, -1)
    if numberBox("##agcwindow", d.agcWindowMs, "%.0f", w, typed):
      if typed >= 10 and typed <= 20_000:
        nd.agcWindowMs = typed
        p.send(nd, cmds)
      else: notes.add "The AGC window needs 10 to 20 000 ms, not " & significant(typed) & "."
    marks.mark("plot.gain agc window")
    tip(seismicWords(soAgcWindow).explain)
    igSameLine(0, -1)
    igTextUnformatted("ms", nil)
    if d.gain == dgAuto:
      igTextUnformatted("Stacked data is shown with no gain.", nil)
  of dgNone:
    igTextUnformatted("No gain, whatever the amount: it is applied again under another type.",
      nil)
    igTextUnformatted(("Amplitudes past the record's " & pct & " of |x|\n" &
      "are drawn at full scale (the colour map's ends).").cstring, nil)
  of dgFixed:
    igTextUnformatted(seismicWords(soFixed).label.cstring, nil)
    igSameLine(0, -1)
    if numberBox("##fixedclip", d.fixedClip, "%.4g", w, typed):
      if typed > 0 and typed < Inf:
        nd.fixedClip = typed
        p.send(nd, cmds)
      else: notes.add "The fixed gain needs a positive amplitude, not " & significant(typed) & "."
    marks.mark("plot.gain fixed amplitude")
    tip(seismicWords(soFixed).explain)
    igSameLine(0, -1)
    if igButton(seismicWords(soFromRecord).label.cstring, ImVec2_c(x: 0, y: 0)):
      nd.fixedClip = NaN # core takes it from the record shown
      p.send(nd, cmds)
    marks.mark("plot.gain from this record")
    tip(fromRecordTip(d.clipPercentile))
    igTextUnformatted("Kept for every record and file until changed.", nil)
  of dgNormalized:
    let around = d.normScope == perTrace and d.normAround
    for (scope, text) in [(perTrace, seismicWords(soNormTrace).label), (perPanel, seismicWords(
        soNormPanel).label)]:
      let on = d.normScope == scope and not (scope == perTrace and around)
      if igRadioButton_Bool(text.cstring, on) and not on:
        nd.normScope = scope
        nd.normAround = false
        p.send(nd, cmds)
      marks.mark("plot.gain " & $scope)
      tip(seismicWords(if scope == perTrace: soNormTrace else: soNormPanel).explain)
      if scope == perTrace: igSameLine(0, -1)
    if igRadioButton_Bool(seismicWords(soNormAround).label.cstring, around) and not around:
      nd.normScope = perTrace
      nd.normAround = true
      p.send(nd, cmds)
    marks.mark("plot.gain around")
    tip(normAroundTip(d, if around: p.around else: AroundInfo()))
    if around:
      igTextUnformatted(seismicWords(soNormBefore).label.cstring, nil)
      igSameLine(0, -1)
      if numberBox("##aroundbefore", d.normBeforeMs, "%.0f", w, typed):
        if typed >= 0 and typed <= MaxAroundMs:
          nd.normBeforeMs = typed
          p.send(nd, cmds)
        else: notes.add "The window needs 0 to " & significant(MaxAroundMs) & " ms, not " &
          significant(typed) & "."
      marks.mark("plot.gain around before")
      tip(seismicWords(soNormBefore).explain)
      igSameLine(0, -1)
      igTextUnformatted(seismicWords(soNormAfter).label.cstring, nil)
      igSameLine(0, -1)
      if numberBox("##aroundafter", d.normAfterMs, "%.0f", w, typed):
        if typed >= 0 and typed <= MaxAroundMs:
          nd.normAfterMs = typed
          p.send(nd, cmds)
        else: notes.add "The window needs 0 to " & significant(MaxAroundMs) & " ms, not " &
          significant(typed) & "."
      marks.mark("plot.gain around after")
      tip(seismicWords(soNormAfter).explain)
      igSameLine(0, -1)
      igTextUnformatted("ms after the expected first break", nil)
      let say = case p.around.effective
        of amOn: $p.around.wholeCount & " of " & $p.around.traces &
          " traces have no usable window here: scaled on the whole trace"
        of amWaiting: "The first-break model is being made: each trace meanwhile"
        of amNoModel: "No first-break model for this record: each trace"
        of amNoWindow: "No trace has a usable first-break window: each trace"
      dimText(say, t)
      marks.mark("plot.gain around state")
    igTextUnformatted("to its", nil)
    for (stat, text) in [(normRms, seismicWords(soNormRms).label), (normMax, seismicWords(
        soNormPeak).label), (normPercentile, pct)]:
      igSameLine(0, -1)
      if igRadioButton_Bool(text.cstring, d.normStat == stat) and d.normStat != stat:
        nd.normStat = stat
        p.send(nd, cmds)
      marks.mark("plot.gain " & $stat)
      let words = case stat
        of normRms: soNormRms
        of normMax: soNormPeak
        of normPercentile: soNormPercentile
      tip(seismicWords(words).explain)
    igTextUnformatted("drawn at full scale at 0 dB.", nil)
  of dgExponential:
    if igRadioButton_Bool(seismicWords(soDbPerS).label.cstring, d.timeGain == tgDbPerSecond) and
        d.timeGain != tgDbPerSecond:
      nd.timeGain = tgDbPerSecond
      p.send(nd, cmds)
    marks.mark("plot.gain " & $tgDbPerSecond)
    tip(seismicWords(soDbPerS).explain)
    igSameLine(0, -1)
    if numberBox("##dbpers", d.dbPerS, "%.1f", w, typed):
      if abs(typed) <= 60:
        nd.dbPerS = typed
        nd.timeGain = tgDbPerSecond
        p.send(nd, cmds)
      else: notes.add "The exponential gain needs -60 to 60 dB/s, not " & significant(typed) & "."
    marks.mark("plot.gain dB per second box")
    tip(seismicWords(soDbPerSValue).explain)
    if igRadioButton_Bool(seismicWords(soPower).label.cstring, d.timeGain == tgPower) and
        d.timeGain != tgPower:
      nd.timeGain = tgPower
      p.send(nd, cmds)
    marks.mark("plot.gain " & $tgPower)
    tip(seismicWords(soPower).explain)
    igSameLine(0, -1)
    if numberBox("##power", d.power, "%.2f", w, typed):
      if abs(typed) <= 5:
        nd.power = typed
        nd.timeGain = tgPower
        p.send(nd, cmds)
      else: notes.add "The power of time needs -5 to 5, not " & significant(typed) & "."
    marks.mark("plot.gain power box")
    tip(seismicWords(soPowerValue).explain)
    igTextUnformatted(seismicWords(soUntil).label.cstring, nil)
    igSameLine(0, -1)
    if numberBox("##until", d.untilMs, "%.0f", w, typed):
      if typed >= MinUntilMs and typed <= MaxUntilMs:
        nd.untilMs = typed
        p.send(nd, cmds)
      else:
        notes.add "The exponential gain's cutoff needs " & significant(MinUntilMs) & " to " &
          significant(MaxUntilMs) & " ms, not " & significant(typed) & "."
    marks.mark("plot.gain until")
    tip(seismicWords(soUntil).explain)
    igSameLine(0, -1)
    igTextUnformatted("ms, then held", nil)
  of dgFloat:
    igTextUnformatted(("Amplitudes past the " & pct & " of |x| of the data in view\n" &
      "are drawn at full scale at 0 dB, so the scale changes as you pan " &
      "and zoom.").cstring, nil)
  of dgAuto: discard # effectiveGain never gives it
  drawClip(p, d, marks, cmds, notes)

type GainBox* = object
  ## The gain amount's box between frames: what it holds while it is edited.
  text*: array[32, char]
  editing*: bool

proc fill(box: var GainBox; text: string) =
  let n = min(text.len, box.text.high)
  for i in 0 ..< n: box.text[i] = text[i]
  box.text[n] = '\0'

func typed(box: GainBox): string =
  for c in box.text:
    if c == '\0': break
    result.add c

proc drawGainControls*(p: Panel; box: var GainBox; t: Theme; marks: var Marks;
    cmds: var seq[Command]; notes: var seq[string]; edge: float32): float32 =
  ## The gain drop-down (a checkbox for letting viewSEG choose, then the six
  ## types, then the type's settings), then the gain amount: -, a box in dB, +.
  ## When that amount would pass `edge`, it starts under the drop-down. Returns
  ## the width the controls need on one line, wrapped or not: the strip places the
  ## group by it, so a long label moves the whole group to the next line instead of
  ## stranding the amount under the drop-down (and making the strip a row taller).
  ## The scope around the first break needs the same width throughout picking.
  let caps = p.caps
  let d = p.layers[0].display
  let text = gainBarLabel(d, p.kind, p.around)
  let style = igGetStyle()
  let textW = igCalcTextSize(text.cstring, nil, false, -1).x
  let capW = igCalcTextSize(labelCap, nil, false, -1).x
  let shownW = if d.normalizesAround(p.kind): capW else: min(textW, capW)
  let comboW = round(shownW + igGetFrameHeight() + 3 * style.FramePadding.x)
  igSetNextItemWidth(comboW)
  if igBeginCombo("##gain", text.cstring, ImGui_ComboFlags_HeightLargest.cint):
    if caps.chooseGain:
      var choose = d.gain == dgAuto
      if igCheckbox(seismicWords(soGainChoose).label.cstring, addr choose):
        var nd = d
        nd.gain = if choose: dgAuto else: d.effectiveGain(p.kind)
        p.send(nd, cmds)
      marks.mark("plot.gain choose")
      tip(seismicWords(soGainChoose).explain)
      igSameLine(0, -1)
      dimText(gainNow(d, p.kind), t)
      marks.mark("plot.gain now")
      igSeparator()
    # the radio of the type in use (the one viewSEG picked, while the box is
    # ticked). Clicking one unticks the box and sets that type. The list stays
    # open, so the type's settings can be set at once.
    let shown = if d.gain == dgAuto: d.effectiveGain(p.kind) else: d.gain
    # each explanation starts in one column, past the widest radio
    var nameW = 0'f32
    for gt in SeismicGainTypes:
      if gt in caps.gains:
        nameW = max(nameW, igCalcTextSize(gainChoiceWords(gt).label.cstring, nil, false, -1).x)
    let explainX = round(nameW + igGetFrameHeight() + style.ItemInnerSpacing.x +
      2 * style.ItemSpacing.x)
    for gt in SeismicGainTypes:
      if gt in caps.gains:
        let picked = igRadioButton_Bool(gainChoiceWords(gt).label.cstring, shown == gt)
        marks.mark("plot.gain type " & $gt)
        tip(gainChoiceTip(gt, d))
        igSameLine(explainX, -1)
        dimText(gainChoiceTip(gt, d), t)
        # a click on the explanation picks the type, as a click on the radio does
        let clicked = igIsItemClicked(0)
        marks.mark("plot.gain explain " & $gt)
        if (picked or clicked) and d.gain != gt:
          var nd = d
          nd.gain = gt
          p.send(nd, cmds)
    igSeparatorText(seismicWords(soGear).label.cstring)
    settings(p, d, t, marks, cmds, notes)
    igEndCombo()
  marks.mark("plot.gain")
  let cut = if textW > shownW: text & "\n" else: ""
  tip(cut & gainTypeTip(caps.chooseGain))
  # the amount: the buttons repeat while held, 12 dB a step with Shift.
  # The unit is in the box ("+0.0 dB"); a bare number still applies. On a narrow
  # strip the amount starts under the drop-down instead of running past `edge`.
  let step = if igGetIO_Nil().KeyShift: GainShiftStepDb else: GainStepDb
  # the type none applies no gain: the amount is kept for the other types, shown as 0 and
  # greyed
  let none = d.effectiveGain(p.kind) == dgNone
  let pad = 2 * style.FramePadding.x
  let lessW = igCalcTextSize("-".cstring, nil, false, -1).x + pad
  let moreW = igCalcTextSize("+".cstring, nil, false, -1).x + pad
  let dbW = round(igCalcTextSize("+000.0 dB".cstring, nil, false, -1).x + pad)
  let amountW = lessW + dbW + moreW + 4 # two 2px gaps, not ItemSpacing
  result = comboW + 2 + amountW
  igBeginDisabled(none)
  if igGetItemRectMax().x + amountW <= edge: igSameLine(0, 2)
  igPushItemFlag(ImGui_ItemFlags_ButtonRepeat.cint, true)
  if igButton((seismicWords(soGainLess).label & "##gainless").cstring, ImVec2_c(x: 0, y: 0)):
    p.send(d.withGainDb(d.gainDb - step), cmds)
  marks.mark("plot.gain less")
  tip(gainAmountTip(soGainLess, none))
  igSameLine(0, 2)
  if none: box.fill("0.0 dB")
  elif not box.editing: box.fill(gainDbText(d.gainDb))
  igSetNextItemWidth(round(igCalcTextSize("+000.0 dB", nil, false, -1).x +
    2 * style.FramePadding.x))
  discard igInputText("##gaindb", cast[cstring](addr box.text[0]), csize_t(box.text.len),
    ImGui_InputTextFlags_AutoSelectAll.cint, nil, nil)
  box.editing = igIsItemActive()
  if igIsItemDeactivatedAfterEdit():
    let typed = parseGainDb(box.typed)
    if typed.isNaN:
      notes.add "The gain amount needs a number of dB, not \"" & box.typed & "\"."
    elif typed != d.gainDb:
      p.send(d.withGainDb(typed), cmds) # a scale only, nothing is read
  marks.mark("plot.gain dB")
  tip(gainAmountTip(soGainDb, none))
  igSameLine(0, 2)
  if igButton((seismicWords(soGainMore).label & "##gainmore").cstring, ImVec2_c(x: 0, y: 0)):
    p.send(d.withGainDb(d.gainDb + step), cmds)
  marks.mark("plot.gain more")
  tip(gainAmountTip(soGainMore, none))
  igPopItemFlag()
  igEndDisabled()

proc gainKeys*(p: Panel; over: bool; cmds: var seq[Command]) =
  ## The gain amount's keys, while the plot window has the focus, or the
  ## pointer is over it: `]` or keypad `*` for more, `[` or keypad `/` for
  ## less, repeating while held; with Shift, 12 dB a step.
  let route = if over and not igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint):
      ImGui_InputFlags_RouteGlobal.cint or ImGui_InputFlags_RouteOverFocused.cint
    else: 0
  template pressed(key: untyped; mods = 0): bool =
    igShortcut_Nil(cint(mods) or key.cint, ImGui_InputFlags_Repeat.cint or route)
  let d = p.layers[0].display
  if d.effectiveGain(p.kind) == dgNone: return # no gain: the amount is not applied
  var db = 0.0
  for (mods, step) in [(0, GainStepDb), (ImGui_Mod_Shift.int, GainShiftStepDb)]:
    if pressed(ImGui_Key_RightBracket, mods) or pressed(ImGui_Key_KeypadMultiply, mods):
      db += step
    if pressed(ImGui_Key_LeftBracket, mods) or pressed(ImGui_Key_KeypadDivide, mods):
      db -= step
  if db != 0:
    p.send(d.withGainDb(d.gainDb + db), cmds)
