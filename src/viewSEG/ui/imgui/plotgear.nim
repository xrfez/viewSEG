## The gear popover of the plot window (`tracepanel`), in tabs: Look (the
## cursor's time line, time across, the display presets, the colours,
## density's colour map, the component colours), Traces (the trace overlap,
## killed traces, the display header's fields) and Scales (the scale boxes,
## the scale units, the calibration of the monitor). The display header's
## fields are also drawn in the header's own menu (`drawHeaderChoice`).
##
## The window opens and places the popover (`moreId`) from its gear button
## and holds what it shares with it: the view, the two scale boxes and the
## popover's size. Everything else the popover keeps is `PlotGearUi`. As in
## the rest of the window, nothing here changes the state: it issues
## `Command`s.

import std/[math, options, strutils]
from ../../core/numbertext import toFloatGuarded
import imguin/cimgui
import ../../core/[optiondocs, seismicdocs]
import ../../core/[components, geometry, state, wiggle]
import ../../view/[plotink, theme, vendorfieldmenu]
import chrome, dpi, paneloutput, style

const
  moreId* = "##plotmore" ## the popover's ImGui ID
  compPickerId = "##compcolour"

type
  ScaleBox* = object
    ## One of the two scale boxes. The plot window holds both: it fills them
    ## while the popover is closed (`refreshScaleText`).
    text: array[24, char] ## what the box holds while it is edited
    editing: bool

  CalibrationUi = object
    ## The calibration controls' values between frames.
    diagonal: cdouble = 24    ## inches
    rulerPx: cfloat           ## the bar's length in framebuffer pixels; 0 until shown
    rulerLength: cdouble = 10 ## what the bar measures on a ruler
    rulerUnit: LengthUnit = luCm

  PresetRename = object
    sourceIndex, previousTargetIndex: int
    name: string

  PlotGearUi* = object
    ## The gear popover's own state between frames.
    tab: string                ## The active tab after the last draw.
    picking: int               ## the colour whose picker is open (as `colourKeys` lists them)
    hex: array[12, char]       ## what the picker's `#rrggbb` box holds
    componentPicking: int      ## the component colour whose picker is open (0..3)
    componentHex: array[12, char]
    presetBox: array[4 * MaxPresetName + 1, char]
      ## the Display presets section's name box: UTF-8, up to 4 bytes a character
    presetMenu: string         ## The preset whose right-click menu was drawn.
    renameBox: array[4 * MaxPresetName + 1, char]
      ## a preset's right-click menu's name box: its new name
    presetPicked: string       # The preset Rename and Delete act on.
    presetRename: PresetRename # The rename to check against the next live list.
    calib: CalibrationUi

var vendorFilter: array[64, char] # the filter box of the vendor fields submenu

proc drawVendorFields(p: Panel; st: AppState; marks: var Marks; prefix: string;
    res: var PanelOutput) =
  ## The "Vendor fields" submenu: the shown file's numeric vendor fields, ticked when a
  ## line of the display header (`vendorFieldMenu` makes the list).
  let shown = p.shownFields
  let at = st.findPanel(p.id)
  let file = if at >= 0: st.shownFile(at) else: -1
  let list = if file < 0: some(VendorFieldList())
             else: st.vendorFields(st.sessions[file].id)
  igSeparator()
  let open = igBeginMenu(seismicWords(soVendor).label.cstring, true)
  marks.mark(prefix & "vendor")
  tip(seismicWords(soVendor).explain, submenuOpen = open)
  if open:
    let first = vendorFieldMenu(list, shown, "")
    if first.filtered:
      igSetNextItemWidth(igGetFontSize() * 16)
      discard igInputTextWithHint("##vendorfilter", seismicWords(soVendorFilter).label.cstring,
        cast[cstring](addr vendorFilter[0]), csize_t(vendorFilter.len), 0, nil, nil)
      marks.mark(prefix & "vendor filter")
      tip(seismicWords(soVendorFilter).explain)
    let menu = vendorFieldMenu(list, shown,
      if first.filtered: ($cast[cstring](addr vendorFilter[0])).strip else: "")
    case menu.kind
    of vmReading, vmNone, vmNoMatch:
      let (words, why) = case menu.kind
        of vmReading: (ReadingWords, ReadingTip)
        of vmNone: (NoFieldsWords, NoFieldsTip)
        else: (NoMatchWords, "Change the filter to see more fields")
      igBeginDisabled(true)
      discard igMenuItem_Bool(words.cstring, nil, false, false)
      igEndDisabled()
      tipAlways(why)
    of vmItems:
      for item in menu.items:
        var on = item.ticked
        igBeginDisabled(not item.enabled)
        let clicked = igCheckbox(item.label.cstring, addr on)
        igEndDisabled()
        marks.mark(prefix & "vendor " & item.name)
        tipAlways(item.tip)
        if clicked:
          res.commands.add Command(kind: ckHeader, panel: p.id,
            header: HeaderChoice(auto: false, fields: shown.withVendorLine(item.name, on)))
    igEndMenu()

proc drawHeaderChoice*(p: Panel; st: AppState; marks: var Marks; prefix: string;
    res: var PanelOutput) =
  ## The display header's fields: automatic, or the ones ticked; each box
  ## marked `prefix` and "auto" or the field's name.
  var auto = p.header.auto
  if igCheckbox(seismicWords(soAutoFields).label.cstring, addr auto):
    res.commands.add Command(kind: ckHeader, panel: p.id,
      header: HeaderChoice(auto: auto, fields: p.shownFields))
  marks.mark(prefix & "auto")
  igBeginDisabled(p.header.auto)
  let shown = p.shownFields
  for f in HeaderField:
    if f == hfVendor: continue # a vendor line is chosen by name, not from this list
    var on = f in shown
    let have = f in p.known
    let label = headerFieldLabel(f, have)
    let clicked = igCheckbox(label.cstring, addr on)
    marks.mark(prefix & $f)
    if clicked:
      var fields: seq[HeaderRef]
      for g in HeaderField:
        if g != hfVendor and ((g == f and on) or (g != f and g in shown)): fields.add g
      for g in shown: # the vendor lines already chosen stay, after the built-in ones
        if g.field == hfVendor: fields.add g
      if fields.len > 0:
        res.commands.add Command(kind: ckHeader, panel: p.id,
          header: HeaderChoice(auto: false, fields: fields))
  p.drawVendorFields(st, marks, prefix, res)
  igEndDisabled()

const
  colourKeys = ["background", "line", "positive", "negative", "hover", "selected"]
    ## each of the plot's colours, as its swatch is marked
  pickerId = "##colourpicker"

func colourOf(ink: PlotInk; i: int): Rgba =
  ## The plot's colour `i` (as `colourKeys` lists them).
  case i
  of 0: ink.background
  of 1: ink.wiggle.line
  of 2: ink.wiggle.positive
  of 3: ink.wiggle.negative
  of 4: ink.wiggle.hover
  else: ink.wiggle.selected

proc setColour(c: var CustomColours; i: int; v: Rgba) =
  case i
  of 0: c.background = v
  of 1: c.line = v
  of 2: c.positive = v
  of 3: c.negative = v
  of 4: c.hover = v
  else: c.selected = v

func chosen(c: CustomColours): bool =
  ## Whether the user has chosen colours of their own (`plotInk` takes a
  ## colour with no alpha for one not chosen).
  c.background.a != 0 or c.line.a != 0 or c.positive.a != 0 or c.negative.a != 0 or
    c.hover.a != 0 or c.selected.a != 0

proc fillHex(gear: var PlotGearUi; c: Rgba) =
  let text = toHex(Rgba(r: c.r, g: c.g, b: c.b, a: 255))
  zeroMem(addr gear.hex[0], gear.hex.len)
  copyMem(addr gear.hex[0], text.cstring, min(text.len, gear.hex.len - 1))

proc drawColours(gear: var PlotGearUi; p: Panel; t: Theme; marks: var Marks;
    res: var PanelOutput) =
  ## The plot's colours: the two ready-made schemes (paper, the theme's),
  ## which also reset them, or the user's own; then each of the six colours
  ## of the scheme in use, a swatch with its name. A click on a swatch opens
  ## a colour picker with a box for `#rrggbb`; changing a colour makes the
  ## scheme the user's own, starting from the colours shown.
  let d = p.layers[0].display
  let ink = plotInk(t, d)
  for c in PlotColours:
    if c == pcRedPaper: continue # the Aux window's start, not a scheme to pick
    let words = colourSchemeWords(c)
    if c != pcPaper: igSameLine(0, -1)
    if igRadioButton_Bool(words.label.cstring, d.colours == c) and d.colours != c:
      var nd = d
      nd.colours = c
      if c == pcCustom and not d.custom.chosen:
        nd.custom = customOf(ink) # none chosen yet: start from what is shown
      res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
    marks.mark("plot.colours." & $c)
    tip(words.explain)
  let size = igGetFrameHeight()
  for i in 0 ..< colourKeys.len:
    let shown = ink.colourOf(i)
    if igColorButton(("##colour" & colourKeys[i]).cstring, vec4(shown),
        ImGui_ColorEditFlags_NoAlpha.ImGuiColorEditFlags, ImVec2_c(x: size, y: size)):
      gear.picking = i
      gear.fillHex(shown)
      igOpenPopup_Str(pickerId, 0)
    marks.mark("plot.colour." & colourKeys[i])
    igSameLine(0, -1)
    igTextUnformatted(seismicColourName(i, d.turn).cstring, nil)
  if igBeginPopup(pickerId, 0):
    marks.markWindow("plot.colour picker")
    let i = clamp(gear.picking, 0, colourKeys.high)
    let was = ink.colourOf(i)
    igTextUnformatted(seismicColourName(i, d.turn).cstring, nil)
    var col: array[3, cfloat] = [cfloat(was.r) / 255, cfloat(was.g) / 255, cfloat(was.b) / 255]
    var picked = was
    var changed = false
    if igColorPicker3("##picker", col, (ImGui_ColorEditFlags_NoInputs.cint or
        ImGui_ColorEditFlags_NoSidePreview.cint).ImGuiColorEditFlags):
      func byte(v: cfloat): uint8 = uint8(clamp(round(v * 255), 0, 255))
      picked = Rgba(r: byte(col[0]), g: byte(col[1]), b: byte(col[2]), a: 255)
      changed = true
    igSetNextItemWidth(round(igCalcTextSize("#0000000", nil, false, -1).x +
      2 * igGetStyle().FramePadding.x))
    let hexActive = igInputText("##hex", cast[cstring](addr gear.hex[0]), csize_t(gear.hex.len),
      ImGui_InputTextFlags_EnterReturnsTrue.cint or ImGui_InputTextFlags_AutoSelectAll.cint,
      nil, nil) or igIsItemDeactivatedAfterEdit()
    let typing = igIsItemActive()
    marks.mark("plot.colour hex")
    tip(seismicWords(soColourHex).explain)
    if hexActive:
      var c: Rgba
      let text = $cast[cstring](addr gear.hex[0])
      if parseColor(text.strip, c):
        picked = Rgba(r: c.r, g: c.g, b: c.b, a: 255)
        changed = true
      else:
        res.notes.add "A colour is written #rrggbb (as #ff8000), not \"" & text.strip & "\"."
    if changed and picked != was:
      var nd = d
      if d.colours != pcCustom: nd.custom = customOf(ink) # from the colours shown
      nd.custom.setColour(i, picked)
      nd.colours = pcCustom
      res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
    if not typing and not hexActive: gear.fillHex(if changed: picked else: was)
    igEndPopup()

proc fillComponentHex(gear: var PlotGearUi; c: Rgba) =
  let text = toHex(Rgba(r: c.r, g: c.g, b: c.b, a: 255))
  zeroMem(addr gear.componentHex[0], gear.componentHex.len)
  copyMem(addr gear.componentHex[0], text.cstring, min(text.len, gear.componentHex.len - 1))

proc drawComponentColours(gear: var PlotGearUi; st: AppState; t: Theme; marks: var Marks;
    res: var PanelOutput) =
  ## The four component colours, stored with the settings, and Reset.
  const keys = ["hydrophone", "vertical", "inline", "crossline"]
  let stored = st.settings.componentColours
  let docs = componentColourDocs(stored)
  let size = igGetFrameHeight()
  # One row, so the Look tab still fits the default window with the colour maps.
  for i in 0 ..< docs.len:
    if i > 0: igSameLine(0, 8)
    let shown = stored[i]
    if igColorButton(("##compcolour" & keys[i]).cstring, vec4(shown),
        ImGui_ColorEditFlags_NoAlpha.ImGuiColorEditFlags, ImVec2_c(x: size, y: size)):
      gear.componentPicking = i
      gear.fillComponentHex(shown)
      igOpenPopup_Str(compPickerId, 0)
    marks.mark("plot.component colour." & keys[i])
    igSameLine(0, 4)
    igTextUnformatted(docs[i].label.cstring, nil)
    tip(seismicComponentColourTip(docs[i]))
  igSameLine(0, 12)
  if igButton((seismicWords(soComponentReset).label & "##compcolours").cstring, ImVec2_c(x: 0, y: 0)):
    var s = st.settings
    s.componentColours = DefaultComponentColours
    res.commands.add Command(kind: ckSettings, settings: s)
  marks.mark("plot.component colour.reset")
  tip(seismicWords(soComponentReset).explain)
  if igBeginPopup(compPickerId, 0):
    marks.markWindow("plot.component colour picker")
    let i = clamp(gear.componentPicking, 0, docs.high)
    let was = stored[i]
    igTextUnformatted(docs[i].label.cstring, nil)
    var col: array[3, cfloat] = [cfloat(was.r) / 255, cfloat(was.g) / 255, cfloat(was.b) / 255]
    var picked = was
    var changed = false
    if igColorPicker3("##comppicker", col, (ImGui_ColorEditFlags_NoInputs.cint or
        ImGui_ColorEditFlags_NoSidePreview.cint).ImGuiColorEditFlags):
      func byte(v: cfloat): uint8 = uint8(clamp(round(v * 255), 0, 255))
      picked = Rgba(r: byte(col[0]), g: byte(col[1]), b: byte(col[2]), a: 255)
      changed = true
    igSetNextItemWidth(round(igCalcTextSize("#0000000", nil, false, -1).x +
      2 * igGetStyle().FramePadding.x))
    let hexActive = igInputText("##comphex", cast[cstring](addr gear.componentHex[0]),
      csize_t(gear.componentHex.len), ImGui_InputTextFlags_EnterReturnsTrue.cint or
      ImGui_InputTextFlags_AutoSelectAll.cint, nil, nil) or igIsItemDeactivatedAfterEdit()
    let typing = igIsItemActive()
    marks.mark("plot.component colour hex")
    tip(seismicWords(soComponentHex).explain)
    if hexActive:
      var c: Rgba
      let text = $cast[cstring](addr gear.componentHex[0])
      if parseColor(text.strip, c):
        picked = Rgba(r: c.r, g: c.g, b: c.b, a: 255)
        changed = true
      else:
        res.notes.add "A colour is written #rrggbb (as #ff8000), not \"" & text.strip & "\"."
    if changed and picked != was:
      var s = st.settings
      s.componentColours[i] = picked
      res.commands.add Command(kind: ckSettings, settings: s)
    if not typing and not hexActive: gear.fillComponentHex(if changed: picked else: was)
    igEndPopup()

proc drawColourMaps(p: Panel; t: Theme; marks: var Marks; res: var PanelOutput) =
  ## Density's colour maps, each its colour bar (the most negative amplitude
  ## at the left) and its name; a click on either draws density in it.
  let d = p.layers[0].display
  let h = igGetFrameHeight()
  let barWidth = round(8 * h)
  for m in ColourMap:
    let pos = igGetCursorScreenPos()
    let clicked = igInvisibleButton(("##colourmap" & $m).cstring,
      ImVec2_c(x: barWidth, y: h), 0)
    marks.mark("plot.colour map." & $m)
    tip(colourMapWords(m).explain)
    let dl = igGetWindowDrawList()
    let lut = lutOf(m)
    const bands = 64
    for b in 0 ..< bands:
      let c = lut[(b * 255 + (bands - 1) div 2) div (bands - 1)]
      let x0 = pos.x + float32(b) * barWidth / bands
      ImDrawList_AddRectFilled(dl, ImVec2_c(x: x0, y: pos.y + 2),
        ImVec2_c(x: pos.x + float32(b + 1) * barWidth / bands, y: pos.y + h - 2), u32(c), 0, 0)
    let edge = if m == d.colourMap: t.roles[rlAccent] else: t.roles[rlBorder]
    ImDrawList_AddRect(dl, ImVec2_c(x: pos.x, y: pos.y + 1),
      ImVec2_c(x: pos.x + barWidth, y: pos.y + h - 1), u32(edge), 0,
      (if m == d.colourMap: 2'f32 else: 1'f32), 0)
    igSameLine(0, -1)
    let name = colourMapWords(m).label
    let picked = igRadioButton_Bool((name & "##colourmapname").cstring, m == d.colourMap)
    marks.mark("plot.colour map name." & $m)
    tip(colourMapWords(m).explain)
    if (clicked or picked) and m != d.colourMap:
      var nd = d
      nd.colourMap = m
      res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)

proc drawWiggleSettings(p: Panel; marks: var Marks; res: var PanelOutput) =
  ## The trace overlap: -, a box, +, as the strip had them, greyed in density.
  let d = p.layers[0].display
  let o = d.effectiveOverlap
  template send(o: float64) =
    var nd = d
    nd.overlap = o
    res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
  igBeginDisabled(d.mode == dmDensity)
  igTextUnformatted(seismicWords(soOverlap).label.cstring, nil)
  tipAlways(overlapTip(d.mode))
  igSameLine(0, -1)
  if igButton("-##overlapless", ImVec2_c(x: 0, y: 0)) and o > MinOverlap:
    send(overlapStep(o, up = false))
  marks.mark("plot.overlap less")
  tipAlways(overlapStepTip(o, up = false))
  igSameLine(0, 2)
  var v = cdouble(o)
  igSetNextItemWidth(round(igCalcTextSize("000.00", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x))
  discard igInputDouble("##overlap", addr v, 0, 0, "%.2f", 0)
  if igIsItemDeactivatedAfterEdit() and float64(v) != o:
    if v >= MinOverlap and v <= MaxOverlap: send(float64(v))
    else:
      res.notes.add "The trace overlap needs " & significant(MinOverlap) & " to " &
        significant(MaxOverlap) & " trace spacings, not " & significant(float64(v)) & "."
  marks.mark("plot.overlap")
  tipAlways(overlapTip(d.mode))
  igSameLine(0, 2)
  if igButton("+##overlapmore", ImVec2_c(x: 0, y: 0)) and o < MaxOverlap:
    send(overlapStep(o, up = true))
  marks.mark("plot.overlap more")
  tipAlways(overlapStepTip(o, up = true))
  igSameLine(0, -1)
  igTextUnformatted("trace spacings", nil)
  tipAlways(overlapTip(d.mode))
  igEndDisabled()

proc fill(box: var ScaleBox; text: string) =
  let n = min(text.len, box.text.len - 1)
  for i in 0 ..< n: box.text[i] = text[i]
  box.text[n] = '\0'

func typed*(box: ScaleBox): string =
  ## The text the box holds.
  for c in box.text:
    if c == '\0': break
    result.add c

proc scaleBox(box: var ScaleBox; id, units, tipText: string; value: float64;
    marks: var Marks; mark: string): bool =
  ## A box showing `value`, its units after it. True when the user has just
  ## finished typing into it (Enter, or clicking away): `box.typed` holds
  ## what they typed.
  if not box.editing: box.fill(significant(value, 4))
  let style = igGetStyle()
  igSetNextItemWidth(round(igCalcTextSize("0000.00", nil, false, -1).x +
    2 * style.FramePadding.x))
  discard igInputText(id.cstring, cast[cstring](addr box.text[0]), csize_t(box.text.len),
    ImGui_InputTextFlags_CharsScientific.cint or ImGui_InputTextFlags_AutoSelectAll.cint,
    nil, nil)
  box.editing = igIsItemActive()
  result = igIsItemDeactivatedAfterEdit()
  marks.mark(mark)
  tip(tipText)
  igSameLine(0, 4)
  igTextUnformatted(units.cstring, nil)

proc askScale(box: ScaleBox; kind: ViewAskKind; what: string; ask: var ViewAsk;
    res: var PanelOutput) =
  ## The view asked for by a value typed into `box`, or a note why not.
  let text = box.typed.strip
  var v = NaN
  try:
    v = toFloatGuarded(text)
  except ValueError:
    discard
  if v > 0 and v < Inf:
    ask = ViewAsk(kind: kind, value: v)
  else:
    res.notes.add "The " & what & " needs a positive number, not \"" & text & "\"."

proc refreshScaleText*(traceBox, timeBox: var ScaleBox; cur: Viewport; u: ScaleUnits;
    ppi: float64) =
  ## What the scale boxes show, kept while the gear is closed so a test can
  ## read it.
  if not traceBox.editing:
    traceBox.fill(significant(traceScale(cur, ppi, u), 4))
  if not timeBox.editing:
    timeBox.fill(significant(timeScale(cur, ppi, u), 4))

proc drawScaleBoxes(traceBox, timeBox: var ScaleBox; cur: Viewport; u: ScaleUnits; ppi: float64;
    marks: var Marks; ask: var ViewAsk; res: var PanelOutput) =
  ## The two scale boxes: traces per inch or cm, and ms per inch or cm (or
  ## in/s). Enter applies.
  if traceBox.scaleBox("##tracescale", traceLabel(u), traceScaleTip(u), traceScale(cur, ppi, u),
      marks, "plot.trace scale"):
    askScale(traceBox, vaTraceScale, "trace scale", ask, res)
  igSameLine(0, 10)
  if timeBox.scaleBox("##timescale", timeLabel(u), timeScaleTip(u),
      timeScale(cur, ppi, u), marks, "plot.time scale"):
    askScale(timeBox, vaTimeScale, "time scale", ask, res)

proc drawScaleSettings(gear: var PlotGearUi; st: AppState; marks: var Marks;
    res: var PanelOutput; ppi: float64; mon: MonitorInfo; ask: var ViewAsk; cur: Viewport;
    traceBox, timeBox: var ScaleBox) =
  ## The scale boxes, then the scale units and the calibration of the monitor
  ## the window is on.
  drawScaleBoxes(traceBox, timeBox, cur, st.settings.scale, ppi, marks, ask, res)
  var s = st.settings
  igSeparatorText(seismicWords(soScalesTab).label.cstring)
  igTextUnformatted("Scales per", nil)
  for u in LengthUnit:
    igSameLine(0, -1)
    if igRadioButton_Bool(scaleLengthLabel(u).cstring, s.scale.length == u) and
        s.scale.length != u:
      s.scale.length = u
      res.commands.add Command(kind: ckSettings, settings: s)
    tip(scaleUnitTip(u))
  var speed = s.scale.speed
  if igCheckbox(scaleSpeedLabel(s.scale).cstring, addr speed):
    s.scale.speed = speed
    res.commands.add Command(kind: ckSettings, settings: s)
  tip(seismicWords(soSpeed).explain)
  igSeparatorText("Screen")
  let cal = s.calibration(mon.name)
  igTextUnformatted((mon.name & ": " & formatFloat(ppi, ffDecimal, 1) & " pixels per inch " &
    (if cal.isNaN: "(assumed: 96 x the display scale, " &
      $int(round(mon.displayScale * 100)) & " %)" else: "(calibrated)")).cstring, nil)
  let style = igGetStyle()
  let numberWidth = round(igCalcTextSize("00000.0", nil, false, -1).x + 2 * style.FramePadding.x)
  # from the monitor's diagonal
  igBeginDisabled(mon.widthPx <= 0 or mon.heightPx <= 0)
  igSetNextItemWidth(numberWidth)
  discard igInputDouble("##diagonal", addr gear.calib.diagonal, 0, 0, "%.1f", 0)
  tip(seismicWords(soDiagonal).explain)
  igSameLine(0, 4)
  igTextUnformatted(seismicWords(soDiagonal).label.cstring, nil)
  igSameLine(0, -1)
  if igButton(seismicWords(soUseDiagonal).label.cstring, ImVec2_c(x: 0, y: 0)):
    try:
      s.calibrate(mon.name, ppiFromDiagonal(mon.widthPx, mon.heightPx, gear.calib.diagonal))
      res.commands.add Command(kind: ckSettings, settings: s)
    except ValueError as e:
      res.notes.add "Cannot calibrate the screen: " & e.msg & "."
  tip(seismicWords(soUseDiagonal).explain)
  igEndDisabled()
  # by matching a bar to a ruler
  let fb = igGetIO_Nil().DisplayFramebufferScale.x
  if not (gear.calib.rulerPx > 0):
    gear.calib.rulerPx = cfloat(ppi * (if gear.calib.rulerUnit == luInch: gear.calib.rulerLength
      else: gear.calib.rulerLength / CmPerInch))
  igTextUnformatted("Or hold a ruler to the screen and make this bar", nil)
  igSetNextItemWidth(numberWidth)
  discard igInputDouble("##rulerlength", addr gear.calib.rulerLength, 0, 0, "%.1f", 0)
  tip(seismicWords(soRulerLength).explain)
  for u in LengthUnit:
    igSameLine(0, -1)
    if igRadioButton_Bool(($u & "##ruler").cstring, gear.calib.rulerUnit == u):
      gear.calib.rulerUnit = u
    tip(seismicWords(soRulerUnit).explain)
  igSameLine(0, -1)
  igTextUnformatted("long:", nil)
  igSetNextItemWidth(round(igGetFontSize() * 24))
  var px = cdouble(gear.calib.rulerPx)
  igSetNextItemWidth(numberWidth)
  discard igInputDouble("##rulerpx", addr px, 0, 0, "%.0f", 0)
  if igIsItemDeactivatedAfterEdit(): gear.calib.rulerPx = cfloat(clamp(px, 50.0, 2400.0))
  igSameLine(0, -1)
  igTextUnformatted(seismicWords(soRulerPx).label.cstring, nil)
  tip(seismicWords(soRulerPx).explain)
  let dl = igGetWindowDrawList()
  let at = igGetCursorScreenPos()
  let w = gear.calib.rulerPx / max(fb, 0.01)
  let h = round(igGetFontSize() * 0.6)
  let ink = igGetColorU32_Col(ImGui_Col_Text.cint, 1)
  ImDrawList_AddRectFilled(dl, ImVec2_c(x: at.x, y: at.y + h / 3),
    ImVec2_c(x: at.x + w, y: at.y + 2 * h / 3), ink, 0, 0)
  for x in [at.x, at.x + w]:
    ImDrawList_AddLine(dl, ImVec2_c(x: x, y: at.y), ImVec2_c(x: x, y: at.y + h), ink, 1)
  igDummy(ImVec2_c(x: w + 1, y: h))
  if igButton(seismicWords(soUseBar).label.cstring, ImVec2_c(x: 0, y: 0)):
    try:
      s.calibrate(mon.name, ppiFromRuler(gear.calib.rulerPx, gear.calib.rulerLength,
        gear.calib.rulerUnit))
      res.commands.add Command(kind: ckSettings, settings: s)
    except ValueError as e:
      res.notes.add "Cannot calibrate the screen: " & e.msg & "."
  tip(seismicWords(soUseBar).explain)
  if not cal.isNaN:
    igSameLine(0, -1)
    if igButton(seismicWords(soForgetCalibration).label.cstring, ImVec2_c(x: 0, y: 0)):
      s.calibrate(mon.name, NaN)
      gear.calib.rulerPx = 0
      res.commands.add Command(kind: ckSettings, settings: s)
    tip(seismicWords(soForgetCalibration).explain)

proc drawPresets(gear: var PlotGearUi; st: AppState; p: Panel; marks: var Marks;
    res: var PanelOutput) =
  ## The display presets: each a line to click, which draws the plot as it
  ## says (the one shown now drawn selected), or to right-click, for a menu
  ## that applies, renames or deletes it without drawing it first; a box for
  ## a name, Save (the display shown, under that name), Rename and Delete
  ## (the preset clicked or right-clicked last). Follow a rename once it takes effect.
  let presets {.cursor.} = st.livePresets
  let shown = presets.shownPreset(p.layers[0].display)
  template command(action: PresetAction; name: string; newName = "") =
    res.commands.add Command(kind: ckDisplayPreset, panel: p.id, presetAction: action,
      presetName: name, presetNewName: newName)
  template requestRename(index: int; oldName, newName: string) =
    gear.presetRename = PresetRename(sourceIndex: index, previousTargetIndex: presets.find(newName),
      name: newName)
    command(paRename, oldName, newName)
  let rename = move gear.presetRename
  let typed = ($cast[cstring](addr gear.presetBox[0])).strip
  if presets.len == 0:
    igTextUnformatted("None yet: name the display shown and Save it.", nil)
  for i, q in presets:
    # A rename stays in its slot. A conflicting row could later move into that slot.
    if i == rename.sourceIndex and rename.previousTargetIndex in [-1, i] and q.name == rename.name:
      gear.presetPicked = rename.name
    if igSelectable_Bool((q.name & "##preset" & $i).cstring, i == shown,
        ImGui_SelectableFlags_NoAutoClosePopups.cint, ImVec2_c(x: 0, y: 0)):
      gear.presetPicked = q.name
      zeroMem(addr gear.presetBox[0], gear.presetBox.len)
      copyMem(addr gear.presetBox[0], q.name.cstring, min(q.name.len, gear.presetBox.len - 1))
      command(paApply, q.name)
    marks.mark("plot.preset." & q.name)
    tip(displayPresetTip(q.name))
    if igBeginPopupContextItem(("##presetmenu" & $i).cstring,
        ImGui_PopupFlags_MouseButtonRight.cint):
      gear.presetPicked = q.name # the Rename and Delete buttons act on it too
      gear.presetMenu = q.name
      marks.markWindow("plot.preset menu")
      if igMenuItem_Bool(seismicWords(soPresetMenuApply).label.cstring, nil, false, true):
        command(paApply, q.name)
      marks.mark("plot.preset menu apply")
      # its new name typed in the menu itself: one trip
      if igIsWindowAppearing():
        zeroMem(addr gear.renameBox[0], gear.renameBox.len)
        copyMem(addr gear.renameBox[0], q.name.cstring, min(q.name.len, gear.renameBox.len - 1))
      igAlignTextToFramePadding()
      igTextUnformatted(seismicWords(soPresetMenuName).label.cstring, nil)
      igSameLine(0, -1)
      igSetNextItemWidth(round(igCalcTextSize("A preset's long name", nil, false, -1).x +
        2 * igGetStyle().FramePadding.x))
      let renamed = igInputText("##presetrename", cast[cstring](addr gear.renameBox[0]),
        csize_t(gear.renameBox.len), (ImGui_InputTextFlags_EnterReturnsTrue.cint or
        ImGui_InputTextFlags_AutoSelectAll.cint).ImGuiInputTextFlags, nil, nil)
      marks.mark("plot.preset menu name")
      let newName = ($cast[cstring](addr gear.renameBox[0])).strip
      igSameLine(0, -1)
      igBeginDisabled(newName.len == 0 or newName == q.name)
      let clicked = igButton((seismicWords(soPresetMenuRename).label & "##presetmenu").cstring,
          ImVec2_c(x: 0, y: 0))
      igEndDisabled()
      marks.mark("plot.preset menu rename")
      if (clicked or renamed) and newName.len > 0 and newName != q.name:
        requestRename(i, q.name, newName)
        igCloseCurrentPopup()
      if igMenuItem_Bool(presetMenuDeleteLabel(q.name).cstring, nil, false, true):
        command(paDelete, q.name)
        gear.presetPicked = ""
      marks.mark("plot.preset menu delete")
      igEndPopup()
  igSetNextItemWidth(round(igCalcTextSize("A preset's long name", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x))
  let entered = igInputTextWithHint("##presetname", seismicWords(soPresetName).label.cstring, cast[
      cstring](addr gear.presetBox[0]),
    csize_t(gear.presetBox.len), ImGui_InputTextFlags_EnterReturnsTrue.cint, nil, nil)
  marks.mark("plot.preset name")
  tip(seismicWords(soPresetName).explain)
  igSameLine(0, -1)
  igBeginDisabled(typed.len == 0)
  if igButton((seismicWords(soPresetSave).label & "##preset").cstring, ImVec2_c(x: 0, y: 0)) or (
      entered and typed.len > 0):
    command(paSave, typed)
    gear.presetPicked = typed
  igEndDisabled()
  marks.mark("plot.preset save")
  tipAlways(seismicWords(soPresetSave).explain)
  let picked = presets.find(gear.presetPicked)
  let known = picked >= 0
  igSameLine(0, -1)
  igBeginDisabled(not known or typed.len == 0 or typed == gear.presetPicked)
  if igButton((seismicWords(soPresetRename).label & "##preset").cstring, ImVec2_c(x: 0, y: 0)):
    requestRename(picked, gear.presetPicked, typed)
  igEndDisabled()
  marks.mark("plot.preset rename")
  tipAlways(presetRenameTip(gear.presetPicked, known))
  igSameLine(0, -1)
  igBeginDisabled(not known)
  if igButton((seismicWords(soPresetDelete).label & "##preset").cstring, ImVec2_c(x: 0, y: 0)):
    command(paDelete, gear.presetPicked)
    gear.presetPicked = ""
  igEndDisabled()
  marks.mark("plot.preset delete")
  tipAlways(presetDeleteTip(gear.presetPicked, known))

proc seismicInputs*(gear: PlotGearUi; mon: MonitorInfo): SeismicInputs =
  ## The current preset and calibration inputs of the gear.
  SeismicInputs(gearTab: gear.tab,
    plotHex: $cast[cstring](addr gear.hex[0]),
    componentHex: $cast[cstring](addr gear.componentHex[0]),
    monitor: mon.name, canUseDiagonal: mon.widthPx > 0 and mon.heightPx > 0,
    diagonal: gear.calib.diagonal, rulerLength: gear.calib.rulerLength,
    rulerPixels: gear.calib.rulerPx, rulerUnit: gear.calib.rulerUnit,
    presetMenu: gear.presetMenu, presetMenuName: strip($cast[cstring](addr gear.renameBox[0])),
    presetName: strip($cast[cstring](addr gear.presetBox[0])), presetPicked: gear.presetPicked,
    vendorFilter: strip($cast[cstring](addr vendorFilter[0])))

proc drawGear*(gear: var PlotGearUi; st: AppState; p: Panel; t: Theme; marks: var Marks;
    res: var PanelOutput; ask: var ViewAsk; ppi: float64; mon: MonitorInfo; cur: Viewport;
    traceBox, timeBox: var ScaleBox; moreSize: var ImVec2_c) =
  ## The gear popover of `p`, when it is open (`moreId`): the tabs its role
  ## has. `ppi` is that of `mon`, the monitor the window is on, `cur` the view
  ## the plot shows (the scale boxes state it); a scale typed is asked for in
  ## `ask`, and `moreSize` is left as the popover's size, to place it by.
  let caps = p.caps
  let d = p.layers[0].display
  let turn = d.turn
  let turned = d.orientation == orTimeAcross # the plot's symbols turn with it
  gear.presetMenu.setLen 0
  if igBeginPopup(moreId, 0):
    moreSize = igGetWindowSize()
    marks.markWindow("plot.more popover")
    # in tabs, so the popover fits a small window (1152 x 720 at 125 %):
    # how the traces look; the wiggles, killed traces and the header; the
    # scales (each tab as tall as its own content; the tab chosen is kept)
    if igBeginTabBar("##moretabs", 0):
      template tab(name, markName: string; body: untyped) =
        let open = igBeginTabItem(name, nil, 0)
        marks.mark(markName)
        if open:
          gear.tab = name
          body
          igEndTabItem()
      if stLook in caps.settingsTabs: tab(seismicWords(soLookTab).label, "plot.more tab look"):
        igSeparatorText("Plot")
        var line = st.settings.cursorLine
        if igCheckbox(seismicWords(soCursorLine).label.cstring, addr line):
          var s = st.settings
          s.cursorLine = line
          res.commands.add Command(kind: ckSettings, settings: s)
        marks.mark("plot.Cursor time line")
        tip(cursorLineTip(line, turn))
        var across = turned
        if igCheckbox(seismicWords(soAcross).label.cstring, addr across):
          var nd = d
          nd.orientation = if across: orTimeAcross else: orTimeDown
          res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
        marks.mark("plot.Time across")
        tip(timeAcrossTip(across))
        if caps.displayPresets:
          igSeparatorText("Display presets")
          gear.drawPresets(st, p, marks, res)
        igSeparatorText("Colours")
        gear.drawColours(p, t, marks, res)
        if caps.densityMap:
          igSeparatorText("Density colour map")
          drawColourMaps(p, t, marks, res)
        if caps.componentColours:
          igSeparatorText("Component colours")
          gear.drawComponentColours(st, t, marks, res)
      if stTraces in caps.settingsTabs: tab(seismicWords(soTracesTab).label,
          "plot.more tab traces"):
        igSeparatorText("Wiggles")
        drawWiggleSettings(p, marks, res)
        igSeparatorText("Killed traces")
        var hide = st.settings.hideKilled
        if igCheckbox(seismicWords(soHideKilled).label.cstring, addr hide):
          var s = st.settings
          s.hideKilled = hide
          res.commands.add Command(kind: ckSettings, settings: s)
        marks.mark("plot.more.hide killed")
        tip(seismicWords(soHideKilled).explain)
        igSeparatorText("Display header")
        drawHeaderChoice(p, st, marks, "plot.more.header.", res)
      if stScales in caps.settingsTabs: tab(seismicWords(soScalesTab).label,
          "plot.more tab scales"):
        gear.drawScaleSettings(st, marks, res, ppi, mon, ask, cur, traceBox, timeBox)
      igEndTabBar()
    igEndPopup()
