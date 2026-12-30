## Draws the first-break overlay (`view/breakbars`) over a Seismic plot: the
## model's bar and the pick's, each with a thin halo in the plot's background
## colour so it reads over the waveform and over density, and, in the Seismic
## window's strip beside the overlay's button, a small key naming the two
## colours and what the overlay cannot show (never over the traces).
## The bars are marked ("plot.first break model N", "plot.first break pick N",
## "plot.first break link N"; "plot.first break kept N", `refused`, `unjudged` and
## `override` name an agent's marks, `by hand` and `hand dot` a hand pick's): the first few
## in view, for tests. The key adds the
## stored marks' swatch and their count when the record has some, with "stale" when any
## is stale. The count is named "plot.first break key marked".

import std/[algorithm, math, strutils, tables]
import imguin/cimgui
from explainmenu import setWrappedTooltip
from fittext import shortenEnd, textWidth
import ../../core/seismicdocs
import ../../core/[breakmodel, firstbreaks, geometry, geophonefix, join, orientation, panels]
import ../../view/[areabands, breakbars, plotink, strip, theme]
import icons, marks, style

const
  MarkedBars = 400 ## the marks of one frame that are named, at most
  KeyMarks* = ["plot.first break key", "plot.first break note"]
    ## the key and the note beside it
  KeyToggleMarks* = ["plot.first break key model", "plot.first break key pick"]
    ## the key's two parts that hide or show the model bars and the pick bars
  KeyWheelMark* = "plot.first break key settings" ## the wheel at the key's end that opens the popover

func mix(c: Rgba; a: float32): Rgba =
  Rgba(r: c.r, g: c.g, b: c.b, a: uint8(clamp(a, 0, 1) * 255))

proc onTime(v: Vec2; time: ScreenAxis): ImVec2_c {.inline.} =
  ## `v` for `AddLine`, which draws a line half a pixel late (it adds 0.5 to both ends): moved
  ## half a pixel back along the time axis `time`, so a bar is centred on its time.
  if time == saX: ImVec2_c(x: v.x - 0.5, y: v.y) else: ImVec2_c(x: v.x, y: v.y - 0.5)

proc drawBreakMarks*(g: BreakGeometry; ink: PlotInk; d: DisplaySettings; marks: var Marks) =
  ## The marks of `g` in the current plot's clip rectangle: halos first, then the marks in
  ## their colours; a hand pick's bar has none, so a run of them hides no more of the data than
  ## its ink. `d.breakSize` sets the thickness and the two
  ## `d.breakShow...` switches hide a kind (`shows`). A stored mark is in `ink.breakKept`,
  ## dimmed by `markOpacity` when stale. It is named "plot.first break kept N" (or
  ## `refused`, `unjudged`, `override`, `by hand`) in either mode. A hand-pick dot is named
  ## "plot.first break hand dot N".
  if g.marks.len == 0: return
  let size = d.breakSize
  let dl = igGetWindowDrawList()
  let time = d.turn.along[axTime]
  let u = max(1'f32, igGetFontSize() / 15)
  ImPlot_PushPlotClipRect(0)
  let halo = mix(ink.background, 0.85)
  var drawn = 0
  for pass in 0 .. 1: # halos first, so no bar is covered by another's halo
    for mk in g.marks:
      if not mk.kind.shows(d.breakShowPicks, d.breakShowModel): continue
      let thick = barThickness(size, mk.kind, mk.heavy, g.lines) * u
      let colour = case mk.kind
        of bmModel: ink.breakModel
        of bmPick: ink.breakPick
        of bmLink: ink.breakPick
        of bmKept .. bmHandDot: ink.breakKept
      if pass == 0:
        if mk.kind notin {bmLink, bmHand}:
          if mk.kind == bmHandDot:
            ImDrawList_AddCircleFilled(dl, mk.a.onTime(time), thick + u, u32(halo), 0)
          else:
            ImDrawList_AddLine(dl, mk.a.onTime(time), mk.b.onTime(time), u32(halo),
              thick + 2.4 * u)
      else:
        let rgba = u32(mix(colour, mk.markOpacity))
        if mk.kind == bmHandDot:
          ImDrawList_AddCircleFilled(dl, mk.a.onTime(time), thick, rgba, 0)
        else:
          ImDrawList_AddLine(dl, mk.a.onTime(time), mk.b.onTime(time), rgba, thick)
        if (not g.lines or mk.kind.isStored) and drawn < MarkedBars:
          let (lo, hi) = (ImVec2_c(x: min(mk.a.x, mk.b.x) - 1, y: min(mk.a.y, mk.b.y) - 1),
            ImVec2_c(x: max(mk.a.x, mk.b.x) + 1, y: max(mk.a.y, mk.b.y) + 1))
          let name = case mk.kind
            of bmModel: "plot.first break model "
            of bmPick: "plot.first break pick "
            of bmLink: "plot.first break link "
            of bmKept: "plot.first break kept "
            of bmRefused: "plot.first break refused "
            of bmUnjudged: "plot.first break unjudged "
            of bmOverride: "plot.first break override "
            of bmHand: "plot.first break by hand "
            of bmHandDot: "plot.first break hand dot "
          marks.markRect(name & $mk.position, lo, hi)
          inc drawn
  ImPlot_PopPlotClipRect()

const BreakPopup = "##breakModel"

var typedBoxes: Table[string, float64] ## what a box being edited holds, until it is applied

proc numberBox(id: string; value: float64; format: string; typed: var float64): bool =
  ## A box for a number that is applied when Enter is pressed or the box loses focus, not as
  ## each key is typed (a given model starts a new picking when it changes): true then, the
  ## value in `typed`. Escape puts the value back and applies nothing.
  var v = cdouble(value)
  igSetNextItemWidth(round(igCalcTextSize("00000000.0", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x))
  if igInputDouble(id.cstring, addr v, 0, 0, format.cstring, 0): typedBoxes[id] = float64(v)
  if igIsItemDeactivated():
    # (ImGui may say "deactivated after an edit" for a box left with Escape: its edits count)
    if id in typedBoxes and not igIsKeyPressed_Bool(ImGui_Key_Escape, false):
      typed = typedBoxes[id]
      result = true
    typedBoxes.del id

func medianOffset(b: FirstBreaks): float64 =
  ## The median of the record's offsets: where a second layer is first put; 1000 without any.
  var xs: seq[float64]
  for x in b.offsetAbs:
    if x == x and x < Inf: xs.add x
  if xs.len == 0: 1000.0 else: (xs.sort(); round(xs[xs.len div 2]))

proc colourChoice(id, label: string; chosen: Rgba; drawn: Rgba; marks: var Marks;
    markName: string): tuple[changed: bool; colour: Rgba] =
  ## A colour box (it opens a picker) and its name; `drawn` is what shows while none is chosen.
  let shown = if chosen.a != 0: chosen else: drawn
  var col: array[3, cfloat] = [cfloat(shown.r) / 255, cfloat(shown.g) / 255,
    cfloat(shown.b) / 255]
  result = (false, chosen)
  if igColorEdit3(id.cstring, col, (ImGui_ColorEditFlags_NoInputs.cint or
      ImGui_ColorEditFlags_NoLabel.cint).ImGuiColorEditFlags):
    func byte(v: cfloat): uint8 = uint8(clamp(round(v * 255), 0, 255))
    result = (true, Rgba(r: byte(col[0]), g: byte(col[1]), b: byte(col[2]), a: 255))
  marks.mark(markName)
  igSameLine(0, -1)
  igTextUnformatted(label.cstring, nil)

proc drawLookChoice(d: var DisplaySettings; ink: PlotInk; marks: var Marks): bool =
  ## The overlay's colours and size. True when `d` changed.
  igSeparatorText("Colours and size")
  if igCheckbox(seismicWords(soShowPicks).label.cstring, addr d.breakShowPicks): result = true
  marks.mark("plot.first break show picks")
  igSameLine(0, -1)
  if igCheckbox(seismicWords(soShowModel).label.cstring, addr d.breakShowModel): result = true
  marks.mark("plot.first break show model")
  if igCheckbox(seismicWords(soShowWeak).label.cstring, addr d.breakShowWeak): result = true
  marks.mark("plot.first break show weak")
  if igIsItemHovered(0):
    setWrappedTooltip(seismicWords(soShowWeak).explain.cstring)
  var c = colourChoice("##breakPickColour", seismicWords(soPickColour).label, d.breakPickColour,
      ink.breakPick,
    marks, "plot.first break pick colour")
  if c.changed:
    d.breakPickColour = c.colour
    result = true
  c = colourChoice("##breakModelColour", seismicWords(soModelColour).label, d.breakModelColour,
      ink.breakModel,
    marks, "plot.first break model colour")
  if c.changed:
    d.breakModelColour = c.colour
    result = true
  igBeginDisabled(d.breakPickColour.a == 0 and d.breakModelColour.a == 0)
  if igButton(seismicWords(soResetBreakColours).label.cstring, ImVec2_c(x: 0, y: 0)):
    d.breakPickColour = Rgba()
    d.breakModelColour = Rgba()
    result = true
  igEndDisabled()
  marks.mark("plot.first break reset colours")
  igTextUnformatted("Size", nil)
  for sz in BreakSize:
    igSameLine(0, -1)
    if igRadioButton_Bool(capitalizeAscii($sz).cstring, d.breakSize == sz) and
        d.breakSize != sz:
      d.breakSize = sz
      result = true
    marks.mark("plot.first break size " & $sz)

proc drawPickChoice(b: FirstBreaks; d: var DisplaySettings; t: Theme; marks: var Marks): bool =
  ## What the guided picking reads (`PickBasis`): true when `d` changed.
  igSeparatorText("Picking")
  igTextUnformatted("Pick on", nil)
  for basis in PickBasis:
    igSameLine(0, -1)
    let label = breakBasisLabel(basis, b)
    if igRadioButton_Bool(label.cstring, d.breakPickOn == basis) and d.breakPickOn != basis:
      d.breakPickOn = basis
      result = true
    marks.mark("plot.first break pick on " & (if basis == pbSmoothed: "smoothed" else: "recorded"))
    if igIsItemHovered(0):
      setWrappedTooltip(breakBasisTip().cstring)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("Smoothed: the picker reads a zero-phase high-cut copy of each trace, so a " &
    "break that builds slowly is found nearer its start. The samples shown are not changed.")
  igPopStyleColor(1)
  if b.pickNote.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextWrapped(b.pickNote.cstring)
    igPopStyleColor(1)

proc drawModelChoice(b: FirstBreaks; unit: SurveyUnit; m: var BreakModel; t: Theme;
    marks: var Marks): bool =
  ## The popover's content: where the model comes from, the given one's numbers, and the
  ## button that keeps this record's fit as the given model. True when `m` changed.
  igTextUnformatted("Where the first-break model comes from", nil)
  for src in BreakModelSource:
    if igRadioButton_Bool(($src).cstring, m.source == src) and m.source != src:
      m.source = src
      result = true
    marks.mark("plot.first break model " & (if src == bmFitted: "fitted" else: "given"))
  if m.source == bmFitted:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igTextWrapped("A straight-line refraction fit to this record's own picks. It follows " &
      "the record, so it cannot show a source at the wrong place: give a model for that.")
    igPopStyleColor(1)
  else:
    let v = unit.velocityShort
    var typed = 0.0
    if numberBox("##breakV1", m.v1, "%.1f", typed):
      m.v1 = typed
      result = true
    marks.mark("plot.first break model v1")
    igSameLine(0, -1)
    igTextUnformatted(velocityLabel(soV1, v).cstring, nil)
    if numberBox("##breakA", m.interceptMs, "%.1f", typed):
      m.interceptMs = typed
      result = true
    marks.mark("plot.first break model intercept")
    igSameLine(0, -1)
    igTextUnformatted(seismicWords(soIntercept).label.cstring, nil)
    var two = m.segments == 2
    igBeginDisabled(m.v1 <= 0)
    if igCheckbox(seismicWords(soTwoLayers).label.cstring, addr two):
      if two:
        m.crossover = medianOffset(b)
        m.v2 = round(m.v1 * 1.5)
      else:
        (m.v2, m.crossover) = (0.0, 0.0)
      result = true
    igEndDisabled()
    marks.mark("plot.first break model two layers")
    if two:
      if numberBox("##breakV2", m.v2, "%.1f", typed):
        m.v2 = typed
        result = true
      marks.mark("plot.first break model v2")
      igSameLine(0, -1)
      igTextUnformatted(velocityLabel(soV2, v).cstring, nil)
      if numberBox("##breakXc", m.crossover, "%.1f", typed):
        m.crossover = typed
        result = true
      marks.mark("plot.first break model crossover")
      igSameLine(0, -1)
      igTextUnformatted(seismicWords(soCrossover).label.cstring, nil)
    if m.v1 <= 0:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igTextWrapped(NoVelocityWarning.cstring)
      igPopStyleColor(1)
  let fit = b.fitAsModel
  let refused = b.fitRefusal(unit)
  igBeginDisabled(fit.v1 <= 0)
  if igButton(seismicWords(soUseFit).label.cstring, ImVec2_c(x: 0, y: 0)):
    m = fit
    result = true
  igEndDisabled()
  marks.mark("plot.first break model use fit")
  if refused.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextWrapped(refused.cstring)
    igPopStyleColor(1)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("%s", seismicWords(soUseFit).explain.cstring)
  igPopStyleColor(1)
  m = m.bounded

type BreakKeyResult* = object
  ## The display settings and extra width after drawing the first-break key.
  changed*: bool
    ## Whether the display settings changed.
  display*: DisplaySettings
    ## The settings to use after the key's controls.
  extra*: float32
    ## The extra width taken by a note that exceeds its slot, in pixels.

proc drawBreakKey*(b: FirstBreaks; unit: SurveyUnit; fromSurvey: bool; d: DisplaySettings;
    ink: PlotInk; t: Theme; height: float32; marks: var Marks; stored = 0; stale = false;
    gatherAgain = false; restored = false; hand = 0; steady = false; edge = 0'f32;
    reserve = 0'f32; later: openArray[float32] = []): BreakKeyResult =
  ## The key, in the strip right of the overlay's button (never over the
  ## traces), one width whatever the model: a swatch and a word for each bar ("model",
  ## "pick"), then a small "given" when the model is the given one and, in the warning
  ## colour, "358 off" when some traces are off it (`keyParts`). While the overlay is working,
  ## failed or has no model, its own words follow (`keyNote`). With `steady` they have a slot
  ## that stays when they are gone, so the strip never wraps anew when picking ends; words
  ## longer than the slot also take the `freeRoom` the `later` groups leave before `edge`.
  ## `extra` of the result is that part of the key's width.
  ## One item `height` high. Hovering the key gives its full status and the model's velocity,
  ## intercept, median, counts and offsets (`modelWords`), and the record's median
  ## signal-to-noise ratio (`summaryWords`); `unit` is the offset unit and `fromSurvey` says
  ## the survey gave it. The two swatches toggle their bars. A click elsewhere on the key
  ## or on its wheel opens the popover for the model and the bars' colours and size.
  ## The result says whether
  ## `d` changed. With picks shown and `stored` above zero, the key
  ## adds a swatch in their ink and "marked N", with the count `hand` and a stale note when needed.
  ## With `restored` (the plot's traces have their low end restored, and the picks are of the
  ## traces as recorded) the key ends in `PickedAsRecorded`.
  ## With picks shown, `gatherAgain` draws the changed-source warning in the warning colour.
  result = BreakKeyResult(display: d)
  let dl = igGetWindowDrawList()
  let u = max(1'f32, igGetFontSize() / 15)
  let words = [seismicWords(soKeyModel).label, seismicWords(soKeyPicks).label]
  let parts = b.keyParts
  let swatch = 18 * u
  let h = igGetTextLineHeight()
  let keyNote = b.keyNote
  let scaleWarning = keyNote.len == 0 and b.scaleWords(unit).len > 0
  let note = if scaleWarning: ScaleNote else: keyNote
  const GatherWarning = "gather again (source changed, marks unknown)  "
  let warningW =
    if gatherAgain and d.breakShowPicks: igCalcTextSize(GatherWarning, nil, false, -1).x
    else: 0'f32
  let givenW = igCalcTextSize("given", nil, false, -1).x + 10 * u
  let offW = igCalcTextSize("0000 off", nil, false, -1).x
  var partW: array[2, float32]
  for i, w in words:
    partW[i] = swatch + 4 * u + igCalcTextSize(w.cstring, nil, false, -1).x + 10 * u
  let wheelW = igGetFontSize() + 6 * u
  var storedWords = ""
  var storedW = 0'f32
  if stored > 0 and d.breakShowPicks:
    storedWords = "marked " & $stored
    if hand > 0: storedWords.add ", " & $hand & " by hand"
    let widest = storedWords & (if stale or (steady and stored > hand): ", stale" else: "")
    storedW = swatch / 2 + 4 * u + textWidth(widest) + 10 * u
    if stale: storedWords = widest
  let keyWidth = partW[0] + partW[1] + givenW + offW + storedW
  let recorded = if restored: PickedAsRecorded & "  " else: ""
  let recordedW = if restored: textWidth(recorded) + 6 * u else: 0'f32
  igSameLine(0, 12 * u)
  let controlsW = keyWidth + warningW + recordedW
  let top = igGetCursorScreenPos()
  var noteW = if note.len > 0: textWidth(note) else: 0'f32
  if steady:
    # The slot's minimum lets the strip wrap the group if the note itself would have no room
    # on this line.
    let slot = clamp(igGetContentRegionAvail().x - controlsW - wheelW, textWidth("First…"),
      textWidth(FirstBreaks(state: bkComputing).statusWords))
    result.extra = clamp(noteW - slot, 0,
      freeRoom(top.x + controlsW + slot + wheelW, edge, reserve, later))
    noteW = slot + result.extra
  let width = controlsW + noteW
  var what = b.modelWords(unit, fromSurvey)
  if what.len == 0: what = b.statusWords
  elif b.statusWords.len > 0 and not b.isGiven: what.add "\n" & b.statusWords
  let snr = b.snr.summaryWords # the record's median signal-to-noise ratio
  if snr.len > 0 and b.state == bkDone: what.add (if what.len > 0: "\n" else: "") & snr
  let shown = [d.breakShowModel, d.breakShowPicks]
  var nd = d
  var x = top.x
  for i in 0 .. 1:
    igSetCursorScreenPos(ImVec2_c(x: x, y: top.y))
    if igInvisibleButton(("##breakKey" & words[i]).cstring, ImVec2_c(x: partW[i], y: height), 0):
      if i == 0: nd.breakShowModel = not d.breakShowModel
      else: nd.breakShowPicks = not d.breakShowPicks
      result = BreakKeyResult(changed: true, display: nd, extra: result.extra)
    marks.markRect(KeyToggleMarks[i], ImVec2_c(x: x, y: top.y),
      ImVec2_c(x: x + partW[i], y: top.y + height))
    if igIsItemHovered(0) and not igIsPopupOpen_Str(BreakPopup, 0):
      setWrappedTooltip(breakKeyTip(shown[i], i == 0, what).cstring)
    x += partW[i]
  igSetCursorScreenPos(ImVec2_c(x: x, y: top.y))
  if igInvisibleButton("##breakKey", ImVec2_c(x: width - (x - top.x), y: height), 0):
    igOpenPopup_Str(BreakPopup, 0)
  if what.len > 0 and igIsItemHovered(0) and not igIsPopupOpen_Str(BreakPopup, 0):
    setWrappedTooltip(what.cstring)
  igSetCursorScreenPos(ImVec2_c(x: top.x + width, y: top.y))
  if igInvisibleButton("##breakKeySettings", ImVec2_c(x: wheelW, y: height), 0):
    igOpenPopup_Str(BreakPopup, 0)
  let wheelHovered = igIsItemHovered(0)
  if wheelHovered and not igIsPopupOpen_Str(BreakPopup, 0):
    setWrappedTooltip(seismicWords(soBreakGear).explain.cstring)
  marks.markRect(KeyWheelMark, ImVec2_c(x: top.x + width, y: top.y),
    ImVec2_c(x: top.x + width + wheelW, y: top.y + height))
  var m = d.breakModel
  igSetNextWindowPos(ImVec2_c(x: top.x, y: top.y + height), ImGuiCond_Appearing.cint,
    ImVec2_c(x: 0, y: 0))
  if igBeginPopup(BreakPopup, 0):
    igPushTextWrapPos(igGetCursorPosX() + 28 * igGetFontSize())
    nd = result.display
    if drawModelChoice(b, unit, m, t, marks):
      nd.breakModel = m
      result = BreakKeyResult(changed: true, display: nd, extra: result.extra)
    if fromSurvey:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
      igTextWrapped(UnitFromSurvey.cstring)
      igPopStyleColor(1)
    if drawPickChoice(b, nd, t, marks):
      nd.breakModel = m
      result = BreakKeyResult(changed: true, display: nd, extra: result.extra)
    if drawLookChoice(nd, ink, marks):
      nd.breakModel = m
      result = BreakKeyResult(changed: true, display: nd, extra: result.extra)
    igPopTextWrapPos()
    igEndPopup()
  let y = top.y + (height - h) / 2
  x = top.x
  let dim = Rgba(r: t.roles[rlText].r, g: t.roles[rlText].g, b: t.roles[rlText].b, a: 100)
  for i, w in words:
    let chosen = if i == 0: d.breakModelColour else: d.breakPickColour
    let role = if i == 0: rlBreakModel else: rlBreakPick
    var colour = if chosen.a != 0: chosen else: readableOn(t.roles[role], t.roles[rlWindow])
    let wordW = igCalcTextSize(w.cstring, nil, false, -1).x
    if shown[i]:
      ImDrawList_AddLine(dl, ImVec2_c(x: x, y: y + h / 2), ImVec2_c(x: x + swatch, y: y + h / 2),
        u32(colour), 3 * u)
      ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x + swatch + 4 * u, y: y), u32(t.roles[rlText]),
        w.cstring, nil)
    else:
      # hidden: a hollow swatch and the word dimmed and struck through
      colour.a = 110
      ImDrawList_AddRect(dl, ImVec2_c(x: x, y: y + h / 2 - 2 * u),
        ImVec2_c(x: x + swatch, y: y + h / 2 + 2 * u), u32(colour), 0, 1.2 * u, 0)
      let wx = x + swatch + 4 * u
      ImDrawList_AddText_Vec2(dl, ImVec2_c(x: wx, y: y), u32(dim), w.cstring, nil)
      ImDrawList_AddLine(dl, ImVec2_c(x: wx, y: y + h / 2), ImVec2_c(x: wx + wordW, y: y + h / 2),
        u32(dim), u)
    x += partW[i]
  if parts.given:
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: y), u32(t.roles[rlTextDim]), "given", nil)
  x += givenW
  if parts.off.len > 0:
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: y), u32(t.roles[rlWarning]),
      parts.off.cstring, nil)
  x += offW
  if storedW > 0:
    let kx = x + swatch / 4
    ImDrawList_AddLine(dl, ImVec2_c(x: kx, y: y + h / 2 - 4 * u),
      ImVec2_c(x: kx, y: y + h / 2 + 4 * u), u32(ink.breakKept), 3 * u)
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x + swatch / 2 + 4 * u, y: y), u32(t.roles[rlText]),
      storedWords.cstring, nil)
    let lo = ImVec2_c(x: x, y: top.y)
    let hi = ImVec2_c(x: x + storedW, y: top.y + height)
    marks.markRect("plot.first break key marked", lo, hi)
    marks.markRect("plot.first break key " & storedWords, lo, hi)
    x += storedW
  marks.markRect(KeyMarks[0], top, ImVec2_c(x: top.x + keyWidth, y: top.y + height))
  let noteLeft = ImVec2_c(x: x, y: top.y)
  if warningW > 0:
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: y), u32(t.roles[rlWarning]),
      GatherWarning, nil)
    x += warningW
    marks.markRect("plot.first break key gather again", noteLeft,
      ImVec2_c(x: x, y: top.y + height))
  if note.len > 0:
    let shown = shortenEnd(note, noteW)
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: y),
      u32(t.roles[if scaleWarning: rlWarning else: rlTextDim]), shown.cstring, nil)
  if noteW > 0: x += noteW + 6 * u
  if restored:
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: y), u32(t.roles[rlTextDim]),
      recorded.cstring, nil)
    marks.markRect("plot.first break key " & PickedAsRecorded, ImVec2_c(x: x, y: top.y),
      ImVec2_c(x: top.x + width, y: top.y + height))
  if note.len > 0 or warningW > 0:
    marks.markRect(KeyMarks[1], noteLeft,
      ImVec2_c(x: top.x + width, y: top.y + height))
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: top.x + width + 3 * u, y: y),
    u32(if wheelHovered: t.roles[rlText] else: t.roles[rlTextDim]), IconSettings.cstring, nil)

proc drawAreaBands*(bands: openArray[AreaBand]; ink: PlotInk; marks: var Marks) =
  ## The exclusion area of the record's noisy-trace test in the current plot's
  ## clip rectangle: a quiet grey band behind the traces not judged, with a thin
  ## line at each end, so the data stays readable through it. Each is marked
  ## ("plot.noise area N", N from 1) for tests.
  if bands.len == 0: return
  let dl = igGetWindowDrawList()
  let u = max(1'f32, igGetFontSize() / 15)
  ImPlot_PushPlotClipRect(0)
  let fill = u32(Rgba(r: 128, g: 128, b: 128, a: 70))
  let edge = u32(Rgba(r: 150, g: 150, b: 150, a: 210))
  for i, bd in bands:
    let (lo, hi) = (ImVec2_c(x: min(bd.a.x, bd.b.x), y: min(bd.a.y, bd.b.y)),
      ImVec2_c(x: max(bd.a.x, bd.b.x), y: max(bd.a.y, bd.b.y)))
    ImDrawList_AddRectFilled(dl, lo, hi, fill, 0, 0)
    # the two ends across the traces' axis: the long sides of the band
    if hi.x - lo.x >= hi.y - lo.y:
      ImDrawList_AddLine(dl, ImVec2_c(x: lo.x, y: lo.y), ImVec2_c(x: lo.x, y: hi.y), edge, u)
      ImDrawList_AddLine(dl, ImVec2_c(x: hi.x, y: lo.y), ImVec2_c(x: hi.x, y: hi.y), edge, u)
    else:
      ImDrawList_AddLine(dl, ImVec2_c(x: lo.x, y: lo.y), ImVec2_c(x: hi.x, y: lo.y), edge, u)
      ImDrawList_AddLine(dl, ImVec2_c(x: lo.x, y: hi.y), ImVec2_c(x: hi.x, y: hi.y), edge, u)
    marks.markRect("plot.noise area " & $(i + 1), lo, hi)
  ImPlot_PopPlotClipRect()
