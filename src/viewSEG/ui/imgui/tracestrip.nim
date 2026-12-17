## The trace panel's control strip and its popovers. The panel passes in the
## current viewport and receives commands and view requests from the controls.

import std/[math, strutils]
import imguin/cimgui
import ../../core/[components, geometry, state, wiggle]
from ../../core/numbertext import toFloatGuarded
import ../../view/[plotink, strip, theme]
import breakdraw, chrome, dpi, icons, paneloutput, plotfilters, plotgain, plotgear, plotsort,
  style, symbols

const
  modeSymbols: array[DisplayMode, Symbol] = [syDensity, syWiggle, syWiggleDensity]
  fillSymbols: array[WiggleFill, Symbol] = [syWigglePositive, syWiggleNegative]
  gotoId = "Go to record##goto"

type
  ScaleTexts* = object ## What the trace and time scale boxes hold.
    traceText*: string ## the trace scale box's text
    timeText*: string  ## the time scale box's text

  GatherPlace* = object ## The record (gather) a trace panel shows, and how many its file has.
    current*: int       ## the record's index from 0; 0 when the panel shows none
    count*: int         ## the number of records in its file; 0 when it shows none

  GoToUi = object
    ## The "Go to record" popup.
    open: bool                ## open it this frame (Ctrl+G, or the record's number clicked)
    position: array[16, char] ## a place in the file, from 1
    ffid: array[16, char]     ## a field record number
    problem: string           ## why the last number typed went nowhere

  TraceStripUi* = object                    ## Keeps the strip's inputs and layout between
                                            ## frames, and the gear and Go to popups' state.
    traceBox, timeBox: ScaleBox
    gainBox: GainBox
    openSort: bool                          ## open the custom sort keys next frame
    sortShown: string                       ## the sort drop-down's label, as drawn (for tests)
    sortKeys: SortKeysUi
    stripWidths: array[StripGroup, float32] ## the strip's groups as drawn last frame
    gearWidth: float32                      ## the gear button's width as drawn last frame
    goto: GoToUi
    gear: PlotGearUi                        ## the gear popover's own state
    moreSize: ImVec2_c                      ## the gear popover's size, as drawn last

func sortShown*(s: TraceStripUi): string {.inline.} = s.sortShown
  ## The sort drop-down's label, as drawn last (for tests).

func scaleTexts*(s: TraceStripUi): ScaleTexts {.inline.} =
  ## What the trace and time scale boxes hold (for tests).
  ScaleTexts(traceText: s.traceBox.typed, timeText: s.timeBox.typed)

proc askGoTo*(s: var TraceStripUi) {.inline.} =
  ## Opens the Go to record popup the next time it is drawn.
  s.goto.open = true

proc drawSortPopup*(s: var TraceStripUi; p: Panel; st: AppState; marks: var Marks;
    commands: var seq[Command]) {.inline.} =
  ## Draws the custom sort-keys popover and collects any sort command it issues.
  s.sortKeys.drawSortKeys(p, st, marks, commands)

proc button(label: string; t: Theme; marks: var Marks; mark: string): bool =
  ## A push button of the strip, recorded in `marks` as `mark`; true when clicked.
  result = igButton(label.cstring, ImVec2_c(x: 0, y: 0))
  marks.mark(mark)

template stripGroup(s: var TraceStripUi; g: StripGroup; firstEdge, fullEdge, spacing,
    lift: float32; started, onFirst: var bool; body: untyped) =
  ## Group `g` of the strip, its controls `lift` below the top of its line.
  ## On the first line a group wraps when it would pass `firstEdge` (the
  ## gear's place, kept free at the right of that line); later lines use
  ## `fullEdge`. A group that does not fit goes to a new line, whole: the
  ## strip wraps, so the window never needs to scroll.
  let edge = if onFirst: firstEdge else: fullEdge
  if started and igGetItemRectMax().x + spacing + s.stripWidths[g] <= edge:
    igSameLine(0, spacing)
  elif started:
    onFirst = false
  started = true
  igBeginGroup()
  if lift > 0: # a gap item, so every control of the group starts below it
    igPushStyleVar_Vec2(ImGui_StyleVar_ItemSpacing.cint,
      ImVec2_c(x: igGetStyle().ItemSpacing.x, y: 0))
    igDummy(ImVec2_c(x: 0, y: lift))
    igPopStyleVar(1)
  body
  igEndGroup()
  s.stripWidths[g] = igGetItemRectSize().x

func hasAux(st: AppState; p: Panel): bool =
  ## Whether the record `p` shows holds auxiliary traces (the record list's
  ## count, from the index).
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = st.findSession(p.layers[0].source.file)
    let g = p.layers[0].source.gather
    result = i >= 0 and g in 0 ..< st.sessions[i].records.len and
      st.sessions[i].records[g].aux > 0

func shownSignature*(st: AppState; p: Panel): bool =
  ## Whether `p` shows a vibrator signature file (one record: the Page keys step to the next
  ## file instead).
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = st.findSession(p.layers[0].source.file)
    result = i >= 0 and st.sessions[i].isSignature

func recordOf*(st: AppState; p: Panel): GatherPlace =
  ## The record (gather) `p` shows and how many its file has; zeros for
  ## none.
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = st.findSession(p.layers[0].source.file)
    if i >= 0:
      result = GatherPlace(current: max(p.layers[0].source.gather, 0),
        count: st.sessions[i].gathers.len)

proc drawGoTo*(s: var TraceStripUi; st: AppState; p: Panel; marks: var Marks;
    res: var PanelOutput) =
  ## The "Go to record" popup: a place in the file, or a field record
  ## number (FFID); Enter or Go shows it.
  let rec = recordOf(st, p)
  if s.goto.open:
    igOpenPopup_Str(gotoId, 0)
    s.goto.open = false
    s.goto.problem = ""
    let text = $(rec.current + 1)
    zeroMem(addr s.goto.position[0], s.goto.position.len)
    copyMem(addr s.goto.position[0], text.cstring, min(text.len, s.goto.position.len - 1))
  if igBeginPopup(gotoId, 0):
    marks.markWindow("goto")
    igTextUnformatted(("Go to a record of " & $rec.count).cstring, nil)
    const flags = ImGui_InputTextFlags_EnterReturnsTrue.cint or
      ImGui_InputTextFlags_CharsDecimal.cint or ImGui_InputTextFlags_AutoSelectAll.cint
    if igIsWindowAppearing(): igSetKeyboardFocusHere(0)
    igSetNextItemWidth(igGetFontSize() * 8)
    var go = igInputText("Place in the file##gotoposition", cast[cstring](
      addr s.goto.position[0]), csize_t(s.goto.position.len), flags, nil, nil)
    var byFfid = false
    marks.mark("goto.position")
    igSetNextItemWidth(igGetFontSize() * 8)
    if igInputText("or FFID##gotoffid", cast[cstring](addr s.goto.ffid[0]),
        csize_t(s.goto.ffid.len), flags, nil, nil):
      (go, byFfid) = (true, true)
    marks.mark("goto.ffid")
    if igButton("Go", ImVec2_c(x: 0, y: 0)): go = true
    marks.mark("goto.go")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
    if go:
      let i = st.findSession(p.layers[0].source.file)
      let typed = if byFfid: strip($cast[cstring](addr s.goto.ffid[0]))
                  else: strip($cast[cstring](addr s.goto.position[0]))
      var to = -1
      try:
        if byFfid:
          if i >= 0: to = findRecord(st.sessions[i].records, toFloatGuarded(typed))
          if to < 0: s.goto.problem = "No record has FFID " & typed & "."
        else:
          let n = parseInt(typed)
          if n in 1 .. rec.count: to = n - 1
          else: s.goto.problem = "Type a place from 1 to " & $rec.count & "."
      except ValueError:
        s.goto.problem = "Type a number."
      if to >= 0:
        if to != rec.current: res.commands.add Command(kind: ckGather, panel: p.id, gather: to)
        igCloseCurrentPopup()
    if s.goto.problem.len > 0:
      igTextDisabled("%s", s.goto.problem.cstring)
    igEndPopup()

proc componentToggle(label: string; on: bool; colour: Rgba; t: Theme): bool =
  ## A short letter on the component's colour. Off: the colour washed toward
  ## the button, so it stays recognisable and clearly not on.
  let face = if on: colour else: mix(colour, t.roles[rlFrame], 0.72)
  let ink = if luminance(face) > 0.45: Black else: White
  igPushStyleColor_Vec4(ImGui_Col_Button.cint, vec4(face))
  igPushStyleColor_Vec4(ImGui_Col_ButtonHovered.cint, vec4(mix(face, ink, 0.12)))
  igPushStyleColor_Vec4(ImGui_Col_ButtonActive.cint, vec4(mix(face, ink, 0.22)))
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(ink))
  result = igButton(label.cstring, ImVec2_c(x: 0, y: 0))
  igPopStyleColor(4)

func breakTip(on: bool; b: FirstBreaks): string =
  ## The overlay button's tooltip after its name: what the two bars are,
  ## whether it is on, and what it lacks.
  result = (if on: " (on)" else: " (off)") &
    "\nA bar across each trace at the time a refraction model fitted to the picks" &
    "\nexpects its first break (the cool colour), and another where the first" &
    "\nbreak was picked (the warm one; a pick low in confidence is shown only with" &
    "\nShow weak picks, in the overlay's settings)." &
    "\nA line joins them where the fit finds the pick off the model: further from" &
    "\nits neighbours' residuals than its threshold (12 ms or more)." &
    "\nThe model needs source-receiver offsets: a survey, or coordinates in the file." &
    "\nA record with several components is fitted from one kind of sensor."
  if on and b.statusWords.len > 0: result.add "\n" & b.statusWords

func templateTip*(v: TemplateView; on: bool): string =
  ## The tooltip of the "Only traces in the template" button.
  if not v.available:
    return "Needs a relation file in the project: it says which traces each shot's " &
      "template holds."
  let count = if v.known: " (" & $v.shown & " of " & $v.total & ")" else: ""
  result = "Show only the traces in this shot's template" & count
  if on and v.waiting: result.add "\nChecking the record against the template."
  elif on and not v.known:
    result.add "\nThis record has no template: every trace is shown."

func templateCaption*(v: TemplateView): string =
  ## What the Seismic window's title adds while the template's traces only are asked for.
  if not (v.on and v.available): ""
  elif v.known: "template only: " & $v.shown & " of " & $v.total
  elif v.waiting: "template only: checking"
  else: "no template for this record: every trace shown"

proc drawControls*(s: var TraceStripUi; st: AppState; p: Panel; t: Theme; marks: var Marks;
    res: var PanelOutput; ask: var ViewAsk; ppi: float64; mon: MonitorInfo; view: Viewport) =
  ## The strip at the top of the window, in groups that wrap onto more lines
  ## when the window is narrow. The gear stays at the right end of the first
  ## line: a group on that line wraps when it would reach the gear's place,
  ## and the gear does not move when other groups wrap. `view` is the plot's
  ## viewport, which the scale boxes describe.
  let icon = round(igGetFontSize() * IconScale + 2 * igGetStyle().FramePadding.y)
  let lift = round((icon - igGetFrameHeight()) / 2) # centres a text control on the symbols
  let origin = igGetCursorScreenPos()
  let fullRight = origin.x + igGetContentRegionAvail().x
  let gearReserve = max(s.gearWidth, igGetFrameHeight() + igGetStyle().FramePadding.x)
  let firstEdge = fullRight - gearReserve - 14 # a group gap before the gear
  var started = false
  var onFirst = true
  let caps = p.caps
  let d = p.layers[0].display
  let turn = d.turn
  let turned = d.orientation == orTimeAcross # the plot's symbols turn with it
  let f = p.layers[0].filter
  let rec = recordOf(st, p)
  let u = st.settings.scale
  refreshScaleText(s.traceBox, s.timeBox, view, u, ppi)
  if s.openSort:
    s.openSort = false
    s.sortKeys.openSortKeys(p, st.settings)
  let compCols = drawnComponentColours(st.settings.componentColours, plotInk(t, d).background)
  const MaxStripLines = 8
  var lineTop, lineRight, lineEdge: array[MaxStripLines, float32]
  var nLines = 0
  for g in stripGroups(showTraceToggles(hasAux(st, p), f.seismic, f.auxiliary),
      showComponentToggles(p.componentCodes.len), caps):
    case g
    of sgRecord:
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        igBeginDisabled(rec.current <= 0)
        if button(IconRecordBack & "##prevrecord", t, marks, "plot.previous record"):
          res.commands.add Command(kind: ckGather, panel: p.id, gather: rec.current - 1)
        igEndDisabled()
        tipAlways("Previous record (Page Up; Home: the first)")
        igSameLine(0, 2)
        if button($(rec.current + 1) & " / " & $rec.count & "##record", t, marks, "plot.record"):
          s.goto.open = true
        tip("Record " & $(rec.current + 1) & " of " & $rec.count &
          " in the file: click to go to another (Ctrl+G)")
        igSameLine(0, 2)
        igBeginDisabled(rec.current >= rec.count - 1)
        if button(IconRecordNext & "##nextrecord", t, marks, "plot.next record"):
          res.commands.add Command(kind: ckGather, panel: p.id, gather: rec.current + 1)
        igEndDisabled()
        tipAlways("Next record (Page Down; End: the last)")
    of sgZoom:
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        if button(IconZoomOut & "##zoomout", t, marks, "plot.zoom out"):
          ask = ViewAsk(kind: vaZoomOut)
        tip("Zoom out (-, or the wheel)")
        igSameLine(0, 2)
        if button(IconZoomIn & "##zoomin", t, marks, "plot.zoom in"):
          ask = ViewAsk(kind: vaZoomIn)
        tip("Zoom in (+, or the wheel; Ctrl: " & $turn.axisAlong(saY) & " only, Shift: " &
          $turn.axisAlong(saX) & " only)")
        igSameLine(0, 2)
        if button(IconFit & "##fit", t, marks, "plot.fit"): ask = ViewAsk(kind: vaFit)
        tip("Fit all: every trace and the whole record (Ctrl+0)")
        igSameLine(0, 2)
        igBeginDisabled(p.back.len == 0)
        if button(IconPrevious & "##back", t, marks, "plot.back"):
          res.commands.add Command(kind: ckBack, panel: p.id)
        igEndDisabled()
        if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
            ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
          igTextUnformatted("Back to the view before (Backspace)", nil)
          igEndTooltip()
    of sgDisplay:
      s.stripGroup(g, firstEdge, fullRight, 14, 0, started, onFirst):
        var first = true
        template gap() =
          if not first: igSameLine(0, 2)
          first = false
        if caps.modes.card > 1:
          for m in caps.modes:
            gap()
            if symbolButton(modeSymbols[m], icon, t, marks, selected = m == d.mode,
                markPrefix = "plot.", turned = turned) and m != d.mode:
              var nd = d
              nd.mode = m
              res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
        if showFills(d.mode):
          for wf in WiggleFill:
            gap()
            if symbolButton(fillSymbols[wf], icon, t, marks, selected = wf in d.fills,
                markPrefix = "plot.", turned = turned):
              var nd = d
              if wf in nd.fills: nd.fills.excl wf else: nd.fills.incl wf
              res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
        let pk = st.findPanel(p.id)
        if caps.templateButton:
          gap()
          let tv = st.templateView(pk)
          if iconButton(IconTable, "Only traces in the template", "", icon, t, marks,
              selected = f.templateOnly, tipText = templateTip(tv, f.templateOnly),
              enabled = tv.available, markName = "plot.template only"):
            var nf = f
            nf.templateOnly = not f.templateOnly
            res.commands.add Command(kind: ckFilter, panel: p.id, filter: nf)
        if caps.breaks:
          gap()
          let shownBreaks = st.shownBreaks(pk)
          if symbolButton(syFirstBreaks, icon, t, marks, selected = d.firstBreaks,
              markPrefix = "plot.", turned = turned, note = breakTip(d.firstBreaks,
              shownBreaks)):
            var nd = d
            nd.firstBreaks = not d.firstBreaks
            res.commands.add Command(kind: ckDisplay, panel: p.id, display: nd)
          if d.firstBreaks:
            let unit = st.breakOffsetUnit(pk)
            let chosen = drawBreakKey(shownBreaks, unit, st.breakUnitFromSurvey(pk), d,
              plotInk(t, d), t, icon, marks)
            if chosen.changed:
              res.commands.add Command(kind: ckDisplay, panel: p.id, display: chosen.display)
    of sgGain:
      var needed = 0'f32
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        needed = drawGainControls(p, s.gainBox, t, marks, res.commands, res.notes,
          if onFirst: firstEdge else: fullRight)
      s.stripWidths[g] = max(s.stripWidths[g], needed)
    of sgFilters:
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        var named = st.ownLine(p)
        let rev = st.reverseLine(p)
        if rev.len > 0:
          if named.len > 0: named.add "\n"
          named.add rev
        let shifted = st.shiftLine(p)
        if shifted.len > 0:
          if named.len > 0: named.add "\n"
          named.add shifted
        drawFilterControls(p, hasAux(st, p), st.filterReach(p), t, marks, res.commands,
          named)
    of sgSort:
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        s.sortShown = sortLabel(p.layers[0].order, st.settings.sortPresets)
        if drawSortCombo(p, st.settings, marks, res.commands):
          s.openSort = true # next frame, in the window's ID scope
    of sgTraces:
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        for (aux, name, what) in [(false, "Seismic", "seismic"), (true, "Aux", "auxiliary")]:
          let shown = if aux: f.auxiliary else: f.seismic
          let other = if aux: f.seismic else: f.auxiliary
          if toggle(name & "##traces", shown, t) and (not shown or other):
            var nf = f
            if aux: nf.auxiliary = not shown else: nf.seismic = not shown
            res.commands.add Command(kind: ckFilter, panel: p.id, filter: nf)
          marks.mark("plot.traces." & name)
          tip("Show the record's " & what & " traces" & (if shown: " (on)" else: " (off)") &
            (if shown and not other: ": the plot shows them alone, so this one stays on" else: "") &
            ". With both, the auxiliary traces stand in the file's order among the seismic ones.")
          if not aux: igSameLine(0, 2)
    of sgComponents:
      s.stripGroup(g, firstEdge, fullRight, 14, lift, started, onFirst):
        var compFirst = true
        let lineInk = plotInk(t, d).wiggle.line
        let faces = buttonFaces(p.componentCodes, p.componentSensors, p.componentCounts)
        for face in faces:
          if not compFirst: igSameLine(0, 2)
          compFirst = false
          let colour = if face.slot == 0: lineInk else: compCols[face.slot - 1]
          let on = componentShown(f.components, face.code)
          if componentToggle(face.letter & "##c" & $face.code, on, colour, t) and
              toggled(p.componentCodes, f.components, face.code) != f.components:
            var nf = f
            nf.components = toggled(p.componentCodes, f.components, face.code)
            res.commands.add Command(kind: ckFilter, panel: p.id, filter: nf)
          marks.mark("plot.component." & $face.code)
          marks.mark("plot.component.letter." & face.letter)
          tip(face.name & ", " & $face.count & " traces" & (if on: " (on)" else: " (off)") &
            (if on and toggled(p.componentCodes, f.components, face.code) == f.components:
              ": the plot shows it alone, so this one stays on" else: ""))
    let mn = igGetItemRectMin()
    let mx = igGetItemRectMax()
    let edge = if mn.y < origin.y + icon: firstEdge else: fullRight
    if nLines == 0 or mn.y > lineTop[nLines - 1] + icon * 0.5:
      if nLines < MaxStripLines:
        lineTop[nLines] = mn.y
        lineRight[nLines] = mx.x
        lineEdge[nLines] = edge
        inc nLines
    else:
      if mn.y < lineTop[nLines - 1]: lineTop[nLines - 1] = mn.y
      if mx.x > lineRight[nLines - 1]: lineRight[nLines - 1] = mx.x
  if caps.filters and nLines > 0:
    var slot = -1
    var gap = 2.0'f32
    for i in 0 ..< nLines:
      let spare = lineEdge[i] - lineRight[i]
      if spare >= icon + 14:
        slot = i
        gap = 14
        break
      elif slot < 0 and spare >= icon + 2:
        slot = i
        gap = 2
    if slot >= 0:
      let back = igGetCursorScreenPos()
      igSetCursorScreenPos(ImVec2_c(x: lineRight[slot] + gap, y: lineTop[slot]))
      let hasRef = st.chosenReference.len > 0
      let hint = st.auxHint(st.findPanel(p.id))
      let corrTip = if not hasRef: NoReferenceChosen
                    elif st.correlateOn: "Correlate with the selected reference (on)"
                    elif hint.len > 0: "Correlate with the selected reference\n" & hint
                    else: "Correlate with the selected reference"
      if iconButton(IconCorrelation, "Correlate", "C", icon, t, marks,
          selected = st.correlateOn, tipText = corrTip, enabled = hasRef,
          markName = "plot.correlate"):
        res.commands.add Command(kind: ckCorrelate, panel: p.id,
          correlate: not st.correlateOn)
      igSetCursorScreenPos(back)
  # the gear: the right end of the first line, whatever wrapped below it
  let resume = igGetCursorScreenPos()
  igSetCursorScreenPos(ImVec2_c(x: fullRight - gearReserve, y: origin.y + lift))
  if button(IconSettings & "##more", t, marks, "plot.more"):
    igOpenPopup_Str(moreId, 0)
  tip(if caps.settingsTabs == {stLook, stTraces, stScales}:
        "Display presets, colours, component colours, density's colour map, the cursor " &
        "time line, time across, killed traces, trace overlap, display header, the scale " &
        "boxes, scale units and screen calibration"
      else: "Colours, the cursor time line, time across, killed traces, trace overlap and " &
        "the display header")
  s.gearWidth = igGetItemRectSize().x
  let gearMax = igGetItemRectMax()
  if igIsPopupOpen_Str(moreId, 0):
    # below the gear, its right edge at the gear's, moved as far as needed to
    # stay inside the main window: past its edge the popover would be a
    # window of the desktop's own
    let vp = igGetMainViewport()
    let pop = s.moreSize
    let x = max(vp.WorkPos.x, min(gearMax.x - pop.x, vp.WorkPos.x + vp.WorkSize.x - pop.x))
    let y = max(vp.WorkPos.y, min(gearMax.y, vp.WorkPos.y + vp.WorkSize.y - pop.y))
    igSetNextWindowPos(ImVec2_c(x: x, y: y), ImGui_Cond_Always.cint, ImVec2_c(x: 0, y: 0))
    # never larger than the window: a tab taller than it scrolls
    igSetNextWindowSizeConstraints(ImVec2_c(x: 0, y: 0), vp.WorkSize, nil, nil)
  s.gear.drawGear(st, p, t, marks, res, ask, ppi, mon, view, s.traceBox, s.timeBox,
    s.moreSize)
  igSetCursorScreenPos(ImVec2_c(x: origin.x,
    y: max(resume.y, gearMax.y + igGetStyle().ItemSpacing.y)))
  igDummy(ImVec2_c(x: 0, y: 0)) # the cursor jump above must submit an item
