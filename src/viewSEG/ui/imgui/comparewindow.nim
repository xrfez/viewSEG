## The compare window: two traces, A and B, overlaid for QC. One window.
## Stacked panels, not tabs: a field QC comparison wants the signal and the
## phase on screen together, the same way the live Spectrum panel stacks
## its phase under the amplitude. The window reads the state and issues commands.

import std/[math, strutils]
import imguin/cimgui
import ../../core/[comparedocs, explain, geophonefix, phasepicture, state]
import ../../view/[compareview, curveplot, theme]
import curveplot as curves, explainmenu, icons, marks, placement, style

type
  CompareUi* = object
    signal, spec, phase, corr: CurvePlotUi
    fromMs, toMs, shiftMs: float64
    typedShift: bool
    synced: int

proc chip(label, text: string; ink: Rgba; markName: string; marks: var Marks) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(ink))
  igTextUnformatted(label.cstring, nil)
  igPopStyleColor(1)
  igSameLine(0, -1)
  igTextUnformatted(text.cstring, nil)
  marks.mark(markName)

proc tip(text: string; marks: var Marks) =
  ## The last item's tooltip, wrapped; marked "compare.tip:<text>" while open.
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    marks.markRect("compare.tip:" & text, igGetItemRectMin(), igGetItemRectMax())
    igEndTooltip()

proc boundBox(label: string; ms: var float64; unset: bool): bool =
  ## Draws a From or To box showing `ms`, blank for NaN. Returns true when typing changed
  ## `ms`, or when the box was emptied and its bound is not `unset`: `ms` is NaN then. An
  ## emptied box of an `unset` bound changes nothing: over filled slots the box takes the
  ## span's time with each picture, and an open, empty box would ask for one every frame.
  var typed = cdouble(ms)
  var empty = cdouble(NaN)
  let format: cstring = if ms.isNaN: "" else: "%.1f"
  igSetNextItemWidth(90)
  igSetNextItemRefVal(ImGui_DataType_Double.cint, addr empty)
  if igInputDouble(label.cstring, addr typed, 0, 0, format,
      ImGui_InputTextFlags_ParseEmptyRefVal.cint):
    if not (unset and typed.isNaN):
      ms = typed
      result = true

proc drawCompare*(ui: var CompareUi; st: AppState; t: Theme; scale: float32;
    marks: var Marks): seq[Command] =
  ## The compare window, when it is open. Closing it, or a control, is a command.
  if not st.compareOpen: return
  placeNext(3, (760'f32, 920'f32), scale)
  var open = true
  let title = IconCompare & "  Compare two traces###compare"
  if not igBegin(title.cstring, addr open, 0):
    igEnd()
    if not open: result.add Command(kind: ckCompareWindow, compareOpen: false)
    return
  marks.markWindow("compare")
  let pic {.cursor.} = st.comparePicture
  chip("A", st.compareChip(cwA), inkA(t), "compare.chip.A", marks)
  if st.compareA.recordText.len > 0 or st.compareA.channelText.len > 0 or
      st.compareA.stationText.len > 0:
    igTextDisabled("%s", (st.compareA.recordText & "  " & st.compareA.channelText & "  " &
      st.compareA.stationText).cstring)
  chip("B", st.compareChip(cwB), inkB(t), "compare.chip.B", marks)
  if st.compareB.recordText.len > 0 or st.compareB.channelText.len > 0 or
      st.compareB.stationText.len > 0:
    igTextDisabled("%s", (st.compareB.recordText & "  " & st.compareB.channelText & "  " &
      st.compareB.stationText).cstring)
  if st.compareA.filterWords.len > 0:
    igTextDisabled("%s", ("A, own filter: " & st.compareA.filterWords).cstring)
  if st.compareB.filterWords.len > 0:
    igTextDisabled("%s", ("B, own filter: " & st.compareB.filterWords).cstring)
  if st.compareA.shiftWords.len > 0:
    igTextDisabled("%s", ("A, " & st.compareA.shiftWords).cstring)
  if st.compareB.shiftWords.len > 0:
    igTextDisabled("%s", ("B, " & st.compareB.shiftWords).cstring)
  # the copies are of the traces as recorded, whatever their plot draws
  template restored(slot: CompareSlot): bool =
    slot.path.len > 0 and st.restoredInPlot(slot.path, slot.trace)
  if restored(st.compareA) or restored(st.compareB):
    igTextDisabled("%s", LowEndNotHere.cstring)
    marks.mark("compare.lowend")
  if igSmallButton(cpoSwap.compareLabel.cstring):
    result.add Command(kind: ckSwapCompare)
  marks.mark("compare.swap")
  tip(cpoSwap.compareTip, marks)
  igSameLine(0, -1)
  if igSmallButton(cpoClearA.compareLabel.cstring):
    result.add Command(kind: ckClearCompare, compareSlot: cwA)
  marks.mark("compare.clearA")
  tip(cpoClearA.compareTip, marks)
  igSameLine(0, -1)
  if igSmallButton(cpoClearB.compareLabel.cstring):
    result.add Command(kind: ckClearCompare, compareSlot: cwB)
  marks.mark("compare.clearB")
  tip(cpoClearB.compareTip, marks)
  igSameLine(0, -1)
  if igSmallButton(cpoClearBoth.compareLabel.cstring):
    result.add Command(kind: ckClearCompare, compareSlot: cwBoth)
  marks.mark("compare.clear")
  tip(cpoClearBoth.compareTip, marks)
  if pic.note.len > 0:
    igTextWrapped("%s", pic.note.cstring)
  var opt = st.compareOptions
  var changed = false
  if igCheckbox(cpoDifference.compareLabel.cstring, addr opt.difference): changed = true
  marks.mark("compare.difference")
  tip(cpoDifference.compareTip, marks)
  igSameLine(0, -1)
  if igCheckbox(cpoShiftPeak.compareLabel.cstring, addr opt.shiftPeak): changed = true
  marks.mark("compare.shiftPeak")
  tip(cpoShiftPeak.compareTip, marks)
  if ui.synced != st.compareRevision:
    ui.fromMs = pic.usedFromMs
    ui.toMs = pic.usedToMs
    ui.shiftMs = shiftBoxMs(opt.shiftMs, pic.appliedShiftMs, st.compareB.dtMs)
    ui.typedShift = not opt.shiftMs.isNaN
    ui.synced = st.compareRevision
  if igCheckbox(cpoTyped.compareLabel.cstring, addr ui.typedShift):
    if ui.typedShift: ui.shiftMs = appliedShiftMs(ui.shiftMs, st.compareB.dtMs)
    opt.shiftMs = if ui.typedShift: ui.shiftMs else: NaN
    changed = true
  marks.mark("compare.shiftTyped")
  tip(cpoTyped.compareTip, marks)
  igSameLine(0, -1)
  igSetNextItemWidth(90)
  if igInputDouble((cpoShiftMs.compareLabel & "##compare.shift").cstring, addr ui.shiftMs, 0, 0,
      "%.1f", 0) and ui.typedShift:
    ui.shiftMs = appliedShiftMs(ui.shiftMs, st.compareB.dtMs)
    opt.shiftMs = ui.shiftMs
    changed = true
  marks.mark("compare.shiftMs")
  tip(cpoShiftMs.compareTip, marks)
  if igCheckbox(cpoMatch.compareLabel.cstring, addr opt.matchRms): changed = true
  marks.mark("compare.matchRms")
  tip(cpoMatch.compareTip, marks)
  igSameLine(0, -1)
  if igCheckbox(cpoFlip.compareLabel.cstring, addr opt.flip): changed = true
  marks.mark("compare.flip")
  tip(cpoFlip.compareTip, marks)
  if boundBox(cpoFrom.compareLabel & "##compare.from", ui.fromMs, opt.fromMs.isNaN):
    opt.fromMs = ui.fromMs
    changed = true
  marks.mark("compare.from")
  tip(cpoFrom.compareTip, marks)
  igSameLine(0, -1)
  if boundBox(cpoTo.compareLabel & "##compare.to", ui.toMs, opt.toMs.isNaN):
    opt.toMs = ui.toMs
    changed = true
  marks.mark("compare.to")
  tip(cpoTo.compareTip, marks)
  igSameLine(0, -1)
  if igSmallButton(cpoWhole.compareLabel.cstring):
    opt.fromMs = NaN
    opt.toMs = NaN
    changed = true
  marks.mark("compare.whole")
  tip(cpoWhole.compareTip, marks)
  igSetNextItemWidth(160)
  if igBeginCombo("##compare.phasePicture", opt.phasePicture.compareOption.compareLabel.cstring, 0):
    for v in PhasePicture:
      let option = v.compareOption
      if igSelectable_Bool(option.compareLabel.cstring, v == opt.phasePicture, 0,
          ImVec2_c()) and v != opt.phasePicture:
        opt.phasePicture = v
        changed = true
      marks.mark("compare.phase.entry " & $v)
      tip(option.compareTip, marks)
    igEndCombo()
  marks.mark("compare.phasePicture")
  tip(cpoPhase.compareTip(opt.phasePicture), marks)
  if changed:
    result.add Command(kind: ckCompareDisplay, compareShow: opt)
  if pic.refusal.len > 0:
    igTextWrapped("%s", pic.refusal.cstring)
    marks.mark("compare.refusal")
  let h = igGetFontSize() * 11
  let key = $st.compareRevision
  let signal = ui.signal.drawCurvePlot("compare.signal", signalPlot(pic, t), t,
    ImVec2_c(x: -1, y: h), key, marks)
  explainMenu("compare.explain", signal.plotPos, t, marks, st.explainCompare(pkCompareSignal))
  let spectrum = ui.spec.drawCurvePlot("compare.spectrum", spectrumPlot(pic, t), t,
    ImVec2_c(x: -1, y: h), "s" & key, marks)
  explainMenu("compare.explain 2", spectrum.plotPos, t, marks,
    st.explainCompare(pkCompareSpectrum))
  let phase = ui.phase.drawCurvePlot("compare.phase", phasePlot(pic, t), t,
    ImVec2_c(x: -1, y: h), "p" & key & $opt.phasePicture, marks)
  explainMenu("compare.explain 3", phase.plotPos, t, marks, st.explainCompare(pkComparePhase))
  let corr = ui.corr.drawCurvePlot("compare.correlation", correlationPlot(pic, t), t,
    ImVec2_c(x: -1, y: h), "c" & key, marks)
  explainMenu("compare.explain 4", corr.plotPos, t, marks,
    st.explainCompare(pkCompareCorrelation))
  if pic.table.available:
    igTextWrapped("%s", ("A and B: " & pic.table.matchWords).cstring)
    marks.mark("compare.match")
    igTextUnformatted(("Largest correlation " & formatFloat(pic.table.peak, ffDecimal, 3) &
      " at " & formatFloat(pic.table.shiftMs, ffDecimal, 1) & " ms    polarity " &
      pic.table.polarity).cstring, nil)
    marks.mark("compare.table")
  elif pic.table.whyNot.len > 0:
    igTextWrapped("%s", pic.table.whyNot.cstring)
  igEnd()
  if not open: result.add Command(kind: ckCompareWindow, compareOpen: false)
