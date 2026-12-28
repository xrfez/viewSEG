## The plot window's filters, in its strip: a button one icon wide, lit while
## they are applied or a geophone's low end is restored (drawn in the warning
## colour when filters are set but reach none of the traces shown: auxiliary
## traces alone with the Aux box off; they do not light it then), whose
## drop-down says what the traces go through and holds every setting (DC
## removal, the pass band's corners, the group "Geophone" (`geophonegroup`),
## the notches, typed in Hz, the Aux traces), and a Raw toggle beside it that
## shows the traces without the filters and as the geophones recorded them
## (`P`), with what the low end is restored from beside it. Every change goes to `core` as it
## is made (`ckProcessing`): a number typed sends its command when it is taken
## (Enter, Tab or a click away), the panel's reader filters the samples it holds again off this thread, and
## the plot keeps what it drew until the new tile comes (`core/processing`).

import std/[math, strutils]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/seismicdocs
import ../../core/[edits, geophonefix, state]
import ../../view/theme
import chrome, geophonegroup, icons, mapoutput, mapstrip, plotsort, shortcutkeys, style

export reachText

func label*(pr: Processing): string =
  ## The filters in the words of the strip's drop-down.
  filterLabel(pr)

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc send(p: Panel; pr: Processing; cmds: var seq[Command]) =
  cmds.add Command(kind: ckProcessing, panel: p.id, processing: pr)

proc toggleRaw(p: Panel; cmds: var seq[Command]) =
  cmds.add Command(kind: ckProcessing, panel: p.id, processingToggleRaw: true)

var
  hzNote: string
  hzWarn = ImVec4_c(x: 1, y: 0.75, z: 0.25, w: 1) ## the theme's warning colour

proc hzSay() =
  ## The refused number's line, in the warning colour, under the popup's first line.
  if hzNote.len == 0: return
  igPushTextWrapPos(igGetFontSize() * 40)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, hzWarn)
  igTextWrapped("%s", hzNote.cstring)
  igPopStyleColor(1)
  igPopTextWrapPos()
  ## What the last refused number said (a corner or notch that cannot be where it
  ## was typed); "" once a number is taken or the drop-down closes.

const CornerRule = " (low-cut start <= its end <= high-cut start <= its end <= Nyquist)"

proc hertz(id, what: string; value: var float64; lo, hi: float64; width: float32;
    unit = "Hz"; rule = CornerRule; orZero = false; flags = 0.cint): bool =
  ## A box for a frequency in Hz that the user types into: it applies on
  ## Enter, Tab or a click away (the digits kept as typed, up to nine
  ## significant ones), true then. A number outside `lo .. hi` is refused
  ## with a line saying so (`hzNote`) and the value stays. `unit` is the value's, `rule`
  ## ends the line; with `orZero`, 0 is taken too (nothing typed).
  var v = cdouble(value)
  igSetNextItemWidth(width)
  discard igInputDouble(id.cstring, addr v, 0, 0, "%.9g", flags)
  if igIsItemDeactivatedAfterEdit():
    let hiOk = max(hi, lo)
    if v.classify in {fcNormal, fcZero, fcSubnormal} and
        ((v >= lo and v <= hiOk) or (orZero and v == 0)):
      value = float64(v)
      hzNote = ""
      result = true
    else:
      hzNote = what & ": " & formatFloat(float64(v), ffDefault, 9) & " " & unit &
        " is not possible here, it must be " & (if orZero: "0 or " else: "") & "from " &
        formatFloat(lo, ffDefault, 9) & " to " & formatFloat(hiOk, ffDefault, 9) & " " & unit &
        rule

proc harmonicsBox(value: var int; width: float32): bool =
  ## A box for how many multiples of a notch's frequency are notched, typed
  ## (Enter, Tab or a click away); one outside 1 .. `MaxHarmonics` is refused with a line.
  var v = cint(value)
  igSetNextItemWidth(width)
  discard igInputInt("##harmonics", addr v, 0, 0, 0)
  if igIsItemDeactivatedAfterEdit():
    if v in 1 .. cint(MaxHarmonics):
      value = int(v)
      hzNote = ""
      result = true
    else:
      hzNote = "Notch harmonics: " & $v & " is not possible here, it must be from 1 to " &
        $MaxHarmonics

proc drawLowEnd(p: Panel; pr: Processing; v: LowEndView; correlated: bool; t: Theme;
    width: float32; marks: var Marks; cmds: var seq[Command]; askSensors: var bool) =
  ## The group "Geophone": the tick, the lowest frequency and the limit, and under them what
  ## it does or why it cannot run. One that is on can always be turned off.
  var n = pr
  igSeparatorText("Geophone")
  var on = pr.geophone.on
  igBeginDisabled(not on and v.why.len > 0)
  if igCheckbox(seismicWords(soLowEnd).label.cstring, addr on):
    n.geophone.on = on
    p.send(n, cmds)
  igEndDisabled()
  marks.mark("plot.filters lowend on")
  tip(seismicWords(soLowEnd).explain)
  let box = round(igGetFontSize() * 4)
  igAlignTextToFramePadding()
  igTextUnformatted(seismicWords(soLowEndHz).label.cstring, nil)
  igSameLine(0, -1)
  var lowest = v.shownLowestHz(pr.geophone.lowestHz)
  # emptied, it is 0: the reference's start again
  if hertz("##lowfrom", seismicWords(soLowEndHz).label, lowest, MinLowestHz, MaxLowestHz, box,
      rule = " (0: the reference's start)", orZero = true,
      flags = (ImGui_InputTextFlags_ParseEmptyRefVal.int or
        ImGui_InputTextFlags_DisplayEmptyRefVal.int).cint):
    n.geophone.lowestHz = lowest
    p.send(n, cmds)
  marks.mark("plot.filters lowend from")
  tip(seismicWords(soLowEndHz).explain)
  igSameLine(0, -1)
  igTextUnformatted("Hz", nil)
  if pr.geophone.lowestHz == 0 and v.fromReference:
    igSameLine(0, -1)
    igTextDisabled("the reference's start")
    marks.mark("plot.filters lowend reference")
  igSameLine(0, -1)
  igTextUnformatted(seismicWords(soLowEndLimit).label.cstring, nil)
  igSameLine(0, -1)
  var limit = pr.geophone.limitDb
  if hertz("##lowlimit", seismicWords(soLowEndLimit).label, limit, 0, MaxGeophoneLimitDb, box,
      unit = "dB", rule = ""):
    n.geophone.limitDb = limit
    p.send(n, cmds)
  marks.mark("plot.filters lowend limit")
  tip(seismicWords(soLowEndLimit).explain)
  igSameLine(0, -1)
  igTextUnformatted("dB", nil)
  v.drawTail(t, width, correlated, on, marks, askSensors)

proc drawSettings(p: Panel; pr: Processing; hasAux: bool; reach: FilterReach;
    lowEnd: LowEndView; correlated: bool; t: Theme; marks: var Marks; cmds: var seq[Command];
    askSensors: var bool) =
  ## The settings in the drop-down; each control is marked "plot.filters
  ## <what>" for tests.
  let dt = p.layout.dtMs
  let nyq = seismicNyquist(dt)
  let w = round(igGetFontSize() * 16)
  var n = pr
  igSeparatorText(seismicWords(soDc).label.cstring)
  for dc in DcRemoval:
    if dc != DcRemoval.low: igSameLine(0, -1)
    if igRadioButton_Bool((filterDcLabel(dc) & "##dc").cstring, pr.dc == dc) and pr.dc != dc:
      n.dc = dc
      p.send(n, cmds)
    marks.mark("plot.filters dc " & $dc)
    tip(seismicWords(soDc).explain)
  igSeparatorText(seismicWords(soBand).label.cstring)
  for b in PassBand:
    if b != PassBand.low: igSameLine(0, -1)
    if igRadioButton_Bool((filterBandLabel(b) & "##band").cstring, pr.band == b) and pr.band != b:
      n.band = b
      p.send(n, cmds)
    marks.mark("plot.filters band " & $b)
    tip(filterBandTip(b))
  let half = round(w / 2)
  let lead = round(igCalcTextSize("High-cut", nil, false, -1).x + 2 * igGetStyle().ItemSpacing.x)
  template rampLabel(text: string) =
    igAlignTextToFramePadding()
    igTextUnformatted(text, nil)
    igSameLine(lead, -1)
  if pr.band.hasLow:
    rampLabel("Low-cut")
    if hertz("##f1", seismicWords(soF1).label, n.f1, 0, min(pr.f2, nyq) - MinRampHz, half): p.send(
        n, cmds)
    marks.mark("plot.filters f1")
    tip(seismicWords(soF1).explain)
    igSameLine(0, -1)
    igTextUnformatted("to", nil)
    igSameLine(0, -1)
    if hertz("##f2", seismicWords(soF2).label, n.f2, pr.f1 + MinRampHz, if pr.band.hasHigh: min(
        pr.f3, nyq) else: nyq, half):
      p.send(n, cmds)
    marks.mark("plot.filters f2")
    tip(seismicWords(soF2).explain)
  if pr.band.hasHigh:
    rampLabel("High-cut")
    if hertz("##f3", seismicWords(soF3).label, n.f3, if pr.band.hasLow: pr.f2 else: MinRampHz,
        min(pr.f4, nyq) - MinRampHz, half):
      p.send(n, cmds)
    marks.mark("plot.filters f3")
    tip(seismicWords(soF3).explain)
    igSameLine(0, -1)
    igTextUnformatted("to", nil)
    igSameLine(0, -1)
    if hertz("##f4", seismicWords(soF4).label, n.f4, pr.f3 + MinRampHz, nyq, half): p.send(n, cmds)
    marks.mark("plot.filters f4")
    tip(filterF4Tip(nyq))
  drawLowEnd(p, pr, lowEnd, correlated, t, w * 1.6, marks, cmds, askSensors)
  igSeparatorText("Notches")
  for i, notch in pr.notches:
    igPushID_Int(cint(i))
    var on = notch.on
    if igCheckbox("##on", addr on):
      n.notches[i].on = on
      p.send(n, cmds)
    marks.mark("plot.filters notch " & $i & " on")
    tip(seismicWords(soNotchOn).explain)
    igSameLine(0, -1)
    igTextUnformatted("at", nil)
    igSameLine(0, -1)
    if hertz("##hz", seismicWords(soNotchHz).label, n.notches[i].hz, 1, nyq, round(w *
        0.5)): p.send(n, cmds)
    marks.mark("plot.filters notch " & $i & " hz")
    tip(seismicWords(soNotchHz).explain)
    igSameLine(0, -1)
    igTextUnformatted("width", nil)
    igSameLine(0, -1)
    if hertz("##width", seismicWords(soNotchWidth).label, n.notches[i].widthHz, MinNotchWidthHz,
        MaxNotchWidthHz, round(w * 0.4)):
      # taken, but a width the record cannot resolve is warned of, in the refusals' line
      hzNote = narrowNotchWarning(n.notches[i].widthHz, p.layout.samples, dt)
      p.send(n, cmds)
    marks.mark("plot.filters notch " & $i & " width")
    tip(seismicWords(soNotchWidth).explain)
    igSameLine(0, -1)
    if harmonicsBox(n.notches[i].harmonics, round(w * 0.3)):
      p.send(n, cmds)
    marks.mark("plot.filters notch " & $i & " harmonics")
    tip(seismicWords(soHarmonics).explain)
    igSameLine(0, -1)
    if igSmallButton(seismicWords(soNotchRemove).label.cstring):
      n.notches.delete(i)
      p.send(n, cmds)
    marks.mark("plot.filters notch " & $i & " remove")
    tip(seismicWords(soNotchRemove).explain)
    igPopID()
  igBeginDisabled(pr.notches.len >= MaxNotches)
  for hz in NotchPresets:
    if igButton((notchPresetLabel(hz)).cstring, ImVec2_c(x: 0, y: 0)):
      n.notches.add NotchFilter(hz: hz, harmonics: 3)
      p.send(n, cmds)
    marks.mark("plot.filters notch add " & $int(hz))
    tip(notchPresetTip(hz))
    igSameLine(0, -1)
  if igButton(seismicWords(soNotchAdd).label.cstring, ImVec2_c(x: 0, y: 0)):
    n.notches.add NotchFilter()
    p.send(n, cmds)
  marks.mark("plot.filters notch add")
  tip(seismicWords(soNotchAdd).explain)
  igEndDisabled()
  igSeparatorText(seismicWords(soTracesTab).label.cstring)
  var aux = pr.aux
  igBeginDisabled(not hasAux)
  if igCheckbox(seismicWords(soAuxFilter).label.cstring, addr aux):
    n.aux = aux
    p.send(n, cmds)
  igEndDisabled()
  marks.mark("plot.filters aux")
  tip(filterAuxTip(hasAux))
  let unreached = reachText(reach)
  if unreached.len > 0:
    igPushTextWrapPos(w * 2.5)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextWrapped("%s", unreached.cstring)
    igPopStyleColor(1)
    igPopTextWrapPos()
    marks.mark("plot.filters reach")
  let note = pr.filterNote(p.layout)
  if note.len > 0:
    igPushTextWrapPos(w * 2.5)
    igTextDisabled("%s", note.cstring)
    igPopTextWrapPos()
  if igButton(seismicWords(soNoFilters).label.cstring, ImVec2_c(x: 0, y: 0)):
    p.send(Processing(aux: pr.aux), cmds)
  marks.mark("plot.filters none")
  tip(seismicWords(soNoFilters).explain)

const
  filtersId = "##filterspopup"
  recordFlagsId = "##recordflagfilters"

proc drawFilterControls*(st: AppState; p: Panel; lowEnd: var LowEndView;
    flags: var MapStripUi; hasAux: bool; reach: FilterReach; t: Theme; marks: var Marks;
    cmds: var seq[Command]; askSensors: var bool; ownLine = "") =
  ## The filters' button, lit while they are applied, which opens their
  ## drop-down (what they are, then their settings), then the Raw toggle.
  ## The button is one icon wide whatever the filters are, so the strip
  ## keeps its lines: what they are is in its tooltip and the drop-down. Seismic also
  ## opens the map's record flag controls from this drop-down.
  ## Filters set but reaching none of the traces shown (`reach`) do not light it: it is
  ## drawn in the warning colour, and both say why. A low end lights it while it runs; while
  ## that is not known (`silent`) it does not, and the strip keeps the room of its words.
  let pr = p.layers[0].processing
  let on = pr.geophone.on
  let text = filterLabel(pr, if on: lowEnd.label else: "")
  let unreached = reach == frNoTrace
  # lit while something is applied: a filter that reaches a trace, or a low end that runs
  let applied = (pr.hasFilters and not unreached) or (on and lowEnd.why.len == 0 and
    not lowEnd.silent)
  if unreached: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
  if toggle(IconFilter & "##filters", applied and not pr.raw, t):
    igOpenPopup_Str(filtersId, 0)
  if unreached: igPopStyleColor(1)
  if applied and not pr.raw: marks.mark("plot.filters lit")
  let below = ImVec2_c(x: igGetItemRectMin().x, y: igGetItemRectMax().y)
  marks.mark("plot.filters")
  tip(filtersTip(pr, ownLine, reach, if on: lowEnd.label else: "",
    if on: lowEnd.why else: ""))
  var openFlags = false
  igSetNextWindowPos(below, ImGui_Cond_Appearing.cint, ImVec2_c(x: 0, y: 0))
  if igBeginPopup(filtersId, 0):
    marks.markWindow("plot.filters popup")
    igTextUnformatted(text.cstring, nil)
    if ownLine.len > 0: igTextUnformatted(ownLine.cstring, nil)
    marks.mark("plot.filters says")
    hzWarn = vec4(t.roles[rlWarning])
    if hzNote.len > 0:
      hzSay()
      marks.mark("plot.filters refused")
    # the boxes stand out from the popup they are on
    let raised = vec4(mix(t.roles[rlFrame], t.roles[rlText], 0.12))
    igPushStyleColor_Vec4(ImGui_Col_FrameBg.cint, raised)
    igPushStyleColor_Vec4(ImGui_Col_Button.cint, raised)
    lowEnd.refresh(st, p)
    let file = st.findSession(p.layers[0].source.file)
    let correlated = file >= 0 and
      st.sessions[file].openKind in {okCorrelatedView, okCorrelatedCopy}
    drawSettings(p, pr, hasAux, reach, lowEnd, correlated, t, marks, cmds, askSensors)
    igPopStyleColor(2)
    openFlags = igSelectable_Bool("Flags of this record...", false, 0, ImVec2_c())
    marks.mark("plot.flags filter")
    igEndPopup()
  else:
    hzNote = ""
  if openFlags:
    igOpenPopup_Str(recordFlagsId, 0)
    igSetNextWindowPos(below, ImGui_Cond_Appearing.cint, ImVec2_c(x: 0, y: 0))
  if igBeginPopup(recordFlagsId, 0):
    var output: MapOutput
    flags.drawFilters(st, st.filterHits, t, marks, output)
    cmds.add output.commands
    igEndPopup()
  igSameLine(0, 2)
  igBeginDisabled(not pr.changesPlot)
  if toggle(seismicWords(soRaw).label & "##filtersraw", pr.raw and pr.changesPlot, t):
    p.toggleRaw(cmds)
  igEndDisabled()
  marks.mark("plot.filters raw")
  tip(filterRawTip(pr))
  let words = lowEnd.stripText
  let room = lowEnd.roomText
  if on and words.len > 0:
    igSameLine(0, -1)
    igAlignTextToFramePadding()
    if pr.raw: igTextDisabled("%s", words.cstring)
    else: igTextUnformatted(words.cstring, nil)
    marks.mark("plot.filters lowend strip")
    marks.mark("plot.filters lowend strip " & words & (if pr.raw: " (dim)" else: ""))
    tip(text)
  elif on and room.len > 0:
    igSameLine(0, -1)
    igDummy(igCalcTextSize(room.cstring, nil, false, -1))
    marks.mark("plot.filters lowend room")

const ownId = "##ownfilter"

proc drawOwnFilter*(draft: var OwnFilter; mixed: bool; n: int; dtMs: float64;
    pos: ImVec2_c; marks: var Marks): bool =
  ## The popover that sets a trace's own filter: the plot's filter controls,
  ## in the same order and words, then whether it runs after the plot's
  ## filters or instead of them, then Apply. True when Apply is clicked.
  ## Aux and Raw are the plot's switches, not a trace's, so they are not here.
  if not igBeginPopup(ownId, 0):
    hzNote = ""
    return false
  marks.markWindow("plot.ownfilter popup")
  let title = if n == 1: "Filter this trace" else: "Filter " & $n & " traces"
  igTextUnformatted(title.cstring, nil)
  if mixed:
    igTextDisabled("the selected traces have different filters")
    marks.mark("plot.ownfilter mixed")
    marks.mark("plot.ownfilter mixed the selected traces have different filters")
  let dt = dtMs
  let nyq = if dt > 0 and dt < Inf: 500 / dt else: MaxFilterHz
  let w = round(igGetFontSize() * 16)
  var pr = draft.spec
  if hzNote.len > 0:
    hzSay()
    marks.mark("plot.ownfilter refused")
  igSeparatorText(seismicWords(soDc).label.cstring)
  for dc in DcRemoval:
    if dc != DcRemoval.low: igSameLine(0, -1)
    if igRadioButton_Bool((filterDcLabel(dc) & "##odc").cstring, pr.dc == dc) and pr.dc != dc:
      pr.dc = dc
    marks.mark("plot.ownfilter dc " & $dc)
    tip(seismicWords(soDc).explain)
  igSeparatorText(seismicWords(soBand).label.cstring)
  for b in PassBand:
    if b != PassBand.low: igSameLine(0, -1)
    if igRadioButton_Bool((filterBandLabel(b) & "##oband").cstring, pr.band == b) and pr.band != b:
      pr.band = b
    marks.mark("plot.ownfilter band " & $b)
    tip(filterBandTip(b))
  let half = round(w / 2)
  let lead = round(igCalcTextSize("High-cut", nil, false, -1).x + 2 * igGetStyle().ItemSpacing.x)
  template rampLabel(text: string) =
    igAlignTextToFramePadding()
    igTextUnformatted(text, nil)
    igSameLine(lead, -1)
  if pr.band.hasLow:
    rampLabel("Low-cut")
    discard hertz("##of1", seismicWords(soF1).label, pr.f1, 0, min(pr.f2, nyq) - MinRampHz, half)
    marks.mark("plot.ownfilter f1")
    tip(seismicWords(soF1).explain)
    igSameLine(0, -1)
    igTextUnformatted("to", nil)
    igSameLine(0, -1)
    discard hertz("##of2", seismicWords(soF2).label, pr.f2, pr.f1 + MinRampHz,
        if pr.band.hasHigh: min(pr.f3, nyq) else: nyq,
      half)
    marks.mark("plot.ownfilter f2")
    tip(seismicWords(soF2).explain)
  if pr.band.hasHigh:
    rampLabel("High-cut")
    discard hertz("##of3", seismicWords(soF3).label, pr.f3,
        if pr.band.hasLow: pr.f2 else: MinRampHz,
      min(pr.f4, nyq) - MinRampHz, half)
    marks.mark("plot.ownfilter f3")
    tip(seismicWords(soF3).explain)
    igSameLine(0, -1)
    igTextUnformatted("to", nil)
    igSameLine(0, -1)
    discard hertz("##of4", seismicWords(soF4).label, pr.f4, pr.f3 + MinRampHz, nyq, half)
    marks.mark("plot.ownfilter f4")
    tip(filterF4Tip(nyq))
  igSeparatorText("Notches")
  var drop = -1
  for i, notch in pr.notches:
    igPushID_Int(cint(i))
    var on = notch.on
    if igCheckbox("##on", addr on): pr.notches[i].on = on
    marks.mark("plot.ownfilter notch " & $i & " on")
    tip(seismicWords(soNotchOn).explain)
    igSameLine(0, -1)
    igTextUnformatted("at", nil)
    igSameLine(0, -1)
    discard hertz("##hz", seismicWords(soNotchHz).label, pr.notches[i].hz, 1, nyq, round(w * 0.5))
    marks.mark("plot.ownfilter notch " & $i & " hz")
    tip(seismicWords(soNotchHz).explain)
    igSameLine(0, -1)
    igTextUnformatted("width", nil)
    igSameLine(0, -1)
    discard hertz("##width", seismicWords(soNotchWidth).label, pr.notches[i].widthHz,
        MinNotchWidthHz, 20, round(w * 0.4))
    marks.mark("plot.ownfilter notch " & $i & " width")
    tip(seismicWords(soNotchWidth).explain)
    igSameLine(0, -1)
    discard harmonicsBox(pr.notches[i].harmonics, round(w * 0.3))
    marks.mark("plot.ownfilter notch " & $i & " harmonics")
    tip(seismicWords(soHarmonics).explain)
    igSameLine(0, -1)
    if igSmallButton(seismicWords(soNotchRemove).label.cstring): drop = i
    tip(seismicWords(soNotchRemove).explain)
    igPopID()
  if drop >= 0: pr.notches.delete(drop)
  igBeginDisabled(pr.notches.len >= MaxNotches)
  for hz in NotchPresets:
    if igButton(notchPresetLabel(hz).cstring, ImVec2_c(x: 0, y: 0)):
      pr.notches.add NotchFilter(hz: hz, harmonics: 3)
    tip(notchPresetTip(hz))
    igSameLine(0, -1)
  if igButton(seismicWords(soNotchAdd).label.cstring, ImVec2_c(x: 0,
      y: 0)): pr.notches.add NotchFilter()
  tip(seismicWords(soNotchAdd).explain)
  igEndDisabled()
  if igButton(seismicWords(soOwnClear).label.cstring, ImVec2_c(x: 0, y: 0)):
    pr = Processing()
    draft.place = fpAfter
  marks.mark("plot.ownfilter clear")
  tip(seismicWords(soOwnClear).explain)
  igSeparatorText("When")
  if igRadioButton_Bool(seismicWords(soOwnAfter).label.cstring, draft.place == fpAfter):
    draft.place = fpAfter
  marks.mark("plot.ownfilter after")
  tip(seismicWords(soOwnAfter).explain)
  if igRadioButton_Bool(seismicWords(soOwnInstead).label.cstring, draft.place == fpInstead):
    draft.place = fpInstead
  marks.mark("plot.ownfilter instead")
  tip(seismicWords(soOwnInstead).explain)
  draft.spec = pr
  igSeparator()
  if igButton(seismicWords(soOwnCancel).label.cstring, ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
  marks.mark("plot.ownfilter cancel")
  tip(seismicWords(soOwnCancel).explain)
  igSameLine(0, -1)
  result = igButton(seismicWords(soOwnApply).label.cstring, ImVec2_c(x: 0, y: 0))
  marks.mark("plot.ownfilter apply")
  tip(seismicWords(soOwnApply).explain)
  if result: igCloseCurrentPopup()
  igEndPopup()

proc openOwnFilter*() =
  ## Opens the trace-filter popover. Called the frame after the menu item.
  igOpenPopup_Str(ownId, 0)

const shiftId = "##timeshift"

var shiftFieldAt: array[2, ImVec2_c]
var shiftFieldLive = false

proc mouseOnShiftField(): bool =
  ## The pointer is inside the field as it was drawn last frame.
  if not shiftFieldLive: return false
  let p = igGetMousePos()
  let a = shiftFieldAt[0]
  let b = shiftFieldAt[1]
  p.x >= a.x and p.x < b.x and p.y >= a.y and p.y < b.y

proc rememberShiftField() =
  shiftFieldAt[0] = igGetItemRectMin()
  shiftFieldAt[1] = igGetItemRectMax()
  shiftFieldLive = true

type
  ShiftChoice* = enum
    scNone, scApply, scClear

proc ownFilterOpen*(): bool =
  ## Whether the trace filter popover is open in the current panel.
  igIsPopupOpen_Str(ownId, 0)

proc timeShiftOpen*(): bool =
  ## Whether the time shift popover is open in the current panel.
  igIsPopupOpen_Str(shiftId, 0)

proc drawTimeShift*(text: var array[32, char]; mixed: bool; n: int; dtMs: float64;
    marks: var Marks; applied: var float64): ShiftChoice =
  ## The popover that sets a trace's time shift, in milliseconds (positive
  ## later). Under the field, the value that will be applied after snapping.
  ## `scApply` when Apply or Enter takes a value the command will keep;
  ## `scClear` when Clear takes the shift away. Escape and Cancel close it
  ## and return `scNone`.
  if not igBeginPopup(shiftId, 0):
    shiftFieldLive = false
    return scNone
  marks.markWindow("plot.timeshift popup")
  let title = if n == 1: "Time shift" else: "Time shift of " & $n & " traces"
  igTextUnformatted(title.cstring, nil)
  if mixed:
    igTextDisabled("the selected traces have different shifts")
    marks.mark("plot.timeshift mixed")
    marks.mark("plot.timeshift mixed the selected traces have different shifts")
  if igIsWindowAppearing(): igSetKeyboardFocusHere(0)
  # The popover already focused the field. A click then only moves the caret,
  # so typing appends to the shown 0. Dropping the focus makes this click the
  # one that focuses it, and AutoSelectAll selects the text.
  if igIsMouseClicked_Bool(ImGui_MouseButton_Left.cint, false) and mouseOnShiftField():
    igClearActiveID()
  let w = round(igGetFontSize() * 8)
  igSetNextItemWidth(w)
  const flags = ImGui_InputTextFlags_EnterReturnsTrue.cint or
    ImGui_InputTextFlags_AutoSelectAll.cint
  let entered = igInputText(seismicWords(soShiftMs).label.cstring, cast[cstring](addr text[0]),
      csize_t(text.len), flags, nil, nil)
  rememberShiftField()
  marks.mark("plot.timeshift field")
  tip(seismicWords(soShiftMs).explain)
  let typed = ($cast[cstring](addr text[0])).strip
  marks.mark("plot.timeshift typed " & typed)
  let (ms, line, refused) = seismicShift(typed, dtMs)
  if line.len > 0:
    igTextDisabled("%s", line.cstring)
    marks.mark("plot.timeshift applies")
    marks.mark("plot.timeshift applies " & line)
  if refused.len > 0:
    igPushTextWrapPos(igGetFontSize() * 28)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, hzWarn)
    igTextWrapped("%s", refused.cstring)
    igPopStyleColor(1)
    igPopTextWrapPos()
    marks.mark("plot.timeshift refused")
    marks.mark("plot.timeshift refused " & refused)
  if igButton(seismicWords(soShiftLater).label.cstring, ImVec2_c(x: 0, y: 0)):
    zeroMem(addr text[0], text.len)
    const preset = "+500"
    copyMem(addr text[0], preset.cstring, preset.len)
    igClearActiveID()
  marks.mark("plot.timeshift +500")
  tip(seismicWords(soShiftLater).explain)
  igSameLine(0, -1)
  if igButton(seismicWords(soShiftZero).label.cstring, ImVec2_c(x: 0, y: 0)):
    zeroMem(addr text[0], text.len)
    text[0] = '0'
    igClearActiveID()
  marks.mark("plot.timeshift 0")
  tip(seismicWords(soShiftZero).explain)
  igSeparator()
  if igButton(seismicWords(soShiftCancel).label.cstring, ImVec2_c(x: 0, y: 0)) or
      igIsKeyPressed_Bool(ImGui_Key_Escape, false):
    igCloseCurrentPopup()
  marks.mark("plot.timeshift cancel")
  tip(seismicWords(soShiftCancel).explain)
  igSameLine(0, -1)
  if igButton(seismicWords(soShiftClear).label.cstring, ImVec2_c(x: 0, y: 0)):
    result = scClear
    igCloseCurrentPopup()
  marks.mark("plot.timeshift clear")
  tip(seismicWords(soShiftClear).explain)
  igSameLine(0, -1)
  let canApply = line.len > 0
  igBeginDisabled(not canApply)
  if igButton(seismicWords(soShiftApply).label.cstring, ImVec2_c(x: 0, y: 0)) or (entered and canApply):
    result = scApply
    applied = ms
    igCloseCurrentPopup()
  igEndDisabled()
  marks.mark("plot.timeshift apply")
  tip(seismicWords(soShiftApply).explain)
  igEndPopup()

proc openTimeShift*() =
  ## Opens the time-shift popover. Called the frame after the menu item.
  igOpenPopup_Str(shiftId, 0)

proc filterKeys*(p: Panel; over: bool; cmds: var seq[Command]) =
  ## `P`, while the plot window has the focus, or the pointer is over it:
  ## raw or processed.
  let pr = p.layers[0].processing
  if not igGetIO_Nil().WantTextInput and pr.changesPlot and plotPressed("plot.raw", over):
    p.toggleRaw(cmds)
