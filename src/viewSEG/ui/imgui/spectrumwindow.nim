## The spectrum windows: the FFT windows opened from the plot's menu (`F`),
## each a window of its own that docks, titled by what it shows, and the
## live Spectrum panel (View > Windows > Spectrum), which follows the Seismic
## window's view or selection while it is on screen.
##
## Each shows a line of controls in three groups (the scale: dB or linear and
## a logarithmic frequency axis; the curves: raw, processed, the filters'
## response; then the whole trace or the time the plot showed),
## with Freeze, a pin at the right of the first row. Then what the spectrum
## is of and what was left out, the plots, and what the pointer reads. The FFT
## places the recorded waveform above its amplitude spectrum. The live panel offers phase.
## The windows read `core` and issue `Command`s: `ckSpectrumDisplay` for a
## control, `ckCloseSpectrum` when an FFT window is closed,
## `ckSpectrumPanel` when the live panel comes on screen or leaves it (it
## works only while on screen).

import std/[math, sequtils, strutils, tables]
import imguin/cimgui
import ../../core/[explain, optiondocs, spectrumdocs, state]
export responseTip
import ../../view/[curveplot, spectrumview, theme]
import chrome, curveplot as curves, explainmenu, fftstrips, icons, marks, overflow,
    placement, style
from windows import awSpectrum, beginClosable

const
  SpectrumWindowTitle* = IconPulse & "  Spectrum###spectrum"
  FftSize = (720'f32, 600'f32) ## an FFT window's first size, at 100 %

type
  KeptPlot = object
    ## A plot kept between frames, made again when its key changes.
    key: PlotKey
    plot: CurvePlot
    made: int ## times it was made (tests)

  KeptPlots = object
    amplitude, phase: KeptPlot

  SpectrumPlotWork* = object
    ## Counts of how often the plots were built.
    amplitude*, phase*, trace*: int

  SpectraUi* = object
    ## The spectrum windows' state between frames.
    strips: Table[int, FftStripsUi]       ## only the floating FFT windows
    plots: Table[int, CurvePlotUi]        ## per window id
    phase: CurvePlotUi                    ## the live panel's phase plot
    kept: Table[int, KeptPlots]           ## per window id
    readout*: Table[int, string]          ## per window id: what the pointer read last frame (tests)
    readAt*: Table[int, int]              ## per window id: the bin it read; -1 for none (tests)
    widths: Table[int, array[4, float32]] ## per window id: the control groups, as drawn last frame
    front: int                            ## the live panel's `front` followed last

  SpectraOutput* = object
    commands*: seq[Command]
    bringForward*: bool ## the live panel is to be brought forward (an agent showed it)

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc lockedCheck(label: string; stored: var bool; enabled: bool; name: string;
    marks: var Marks): bool =
  ## The checkbox, drawn unticked while `enabled` is not, without writing
  ## that into `stored` (the choice shows again as soon as it is enabled).
  ## True when the stored choice changed.
  var shown = enabled and stored
  if not enabled: igBeginDisabled(true)
  let clicked = igCheckbox(label.cstring, addr shown)
  if not enabled: igEndDisabled()
  marks.mark(name)
  if shown: marks.mark(name & ".checked")
  if enabled and clicked and shown != stored:
    stored = shown
    return true
  false

func markName(w: SpectrumWindow): string =
  ## The window's mark (and screenshot target): "spectrum", "fft 1", ...
  if w.id == LiveSpectrum: "spectrum" else: "fft " & $w.id

func fftTitle*(w: SpectrumWindow): string =
  ## An FFT window's ImGui title: its name, then its identity, which a
  ## layout keeps ("###fft-2").
  IconPulse & "  " & w.title & "###fft-" & $w.id

const GroupGap = 14'f32 ## between the spectrum line's groups, as on the Seismic strip

proc drawControls(w: SpectrumWindow; name: string; t: Theme;
    widths: var array[4, float32]; marks: var Marks; res: var SpectraOutput) =
  ## The controls in groups that wrap as wholes (the scale, the curves,
  ## Visible time), before the Freeze pin; each change is a `ckSpectrumDisplay`.
  var d = w.display
  var frozen = w.frozen
  var changed = false
  let line = beginControlLine()
  template group(i: int; body: untyped) =
    if i > 0 and line.fitsBefore(widths[i], GroupGap):
      igSameLine(0, GroupGap)
    elif i == 0 and igGetCursorScreenPos().x + widths[0] > line.rowRight:
      # the first group is too wide for the row beside the pin: below it
      igSetCursorScreenPos(ImVec2_c(x: line.left,
        y: line.top + line.size + igGetStyle().ItemSpacing.y))
    igBeginGroup()
    body
    igEndGroup()
    widths[i] = igGetItemRectSize().x
  template row(o: SpectrumOption): OptionDoc = w.spectrumRow(o)
  group(0):
    let dbRow = row(soDb)
    if igRadioButton_Bool(dbRow.label.cstring, d.scale == ssDb):
      d.scale = ssDb
      changed = true
    marks.mark(name & ".db")
    tip(dbRow.explain)
    igSameLine(0, -1)
    let linearRow = row(soLinear)
    if igRadioButton_Bool(linearRow.label.cstring, d.scale == ssLinear):
      d.scale = ssLinear
      changed = true
    marks.mark(name & ".linear")
    tip(linearRow.explain)
    igSameLine(0, -1)
    let logRow = row(soLog)
    if igCheckbox(logRow.label.cstring, addr d.logFrequency): changed = true
    marks.mark(name & ".log")
    tip(logRow.explain)
  group(1):
    let rawRow = row(soRaw)
    if igCheckbox(rawRow.label.cstring, addr d.raw): changed = true
    marks.mark(name & ".raw")
    tip(rawRow.explain)
    igSameLine(0, -1)
    let processedRow = row(soProcessed)
    if lockedCheck(processedRow.label, d.processed, processedRow.available, name & ".processed",
        marks): changed = true
    tip(processedRow.explain)
    igSameLine(0, -1)
    let responseRow = row(soResponse)
    if lockedCheck(responseRow.label, d.response, responseRow.available, name & ".response",
        marks): changed = true
    tip(responseRow.explain)
    if w.id == LiveSpectrum:
      igSameLine(0, -1)
      let phaseRow = row(soPhase)
      if lockedCheck(phaseRow.label, d.phase, phaseRow.available, name & ".phase",
          marks): changed = true
      tip(phaseRow.explain)
      igSameLine(0, -1)
      let pictureW = round(igCalcTextSize("Magnitude 0-180", nil, false, -1).x +
        igGetFrameHeight() + 2 * igGetStyle().FramePadding.x)
      igSetNextItemWidth(pictureW)
      if igBeginCombo("##phase picture", ($d.phasePicture).cstring, 0):
        for v in PhasePicture:
          if igSelectable_Bool(($v).cstring, v == d.phasePicture, 0, ImVec2_c(x: 0, y: 0)) and
              v != d.phasePicture:
            (d.phasePicture, changed) = (v, true)
        igEndCombo()
      marks.mark(name & ".phase picture")
      tip(row(soPhasePicture).explain)
  group(2):
    let timeRow = row(soTime)
    var visible = d.time == stVisible
    if igCheckbox(timeRow.label.cstring, addr visible):
      d.time = if visible: stVisible else: stWhole
      changed = true
    marks.mark(name & ".time")
    tip(timeRow.explain)
  if w.id != LiveSpectrum:
    group(3):
      let resetRow = row(soReset)
      if igSmallButton((resetRow.label & "##reset").cstring):
        d = SpectrumDisplay()
        changed = true
      marks.mark(name & ".reset")
      tip(resetRow.explain)
  if line.drawFreeze(name, row(soFreeze).explain, name & ".freeze", frozen, t, marks):
    frozen = not frozen
    changed = true
  if changed:
    res.commands.add Command(kind: ckSpectrumDisplay, spectrum: w.id, spectrumShow: d,
      frozen: frozen)

proc drawFilterAux(st: AppState; w: SpectrumWindow; name: string; marks: var Marks;
    res: var SpectraOutput) =
  ## When auxiliary traces of the spectrum were not filtered (the plot's Aux
  ## toggle off) and the window follows the plot: a button that ticks the
  ## toggle on the plot (`ckProcessing`), which the window then follows.
  if not st.auxOffered(w): return # or ticked already: the answer is on its way
  var pr = st.panels[st.findPanel(w.panel)].layers[0].processing
  let auxRow = w.spectrumRow(soAux)
  if igSmallButton(auxRow.label.cstring):
    pr.aux = true
    res.commands.add Command(kind: ckProcessing, panel: w.panel, processing: pr,
      processingForSession: true)
  marks.mark(name & ".filter aux")
  tip(auxRow.explain)

const HeldNote* = "Held · "
  ## before the readout while the keys hold the cursor (its tooltip says how
  ## to let it go): first, so a narrow window does not cut it off

proc cursorKeys(w: SpectrumWindow; p: CurvePlot; o: CurveOutput; res: var SpectraOutput) =
  ## The window's keys, while it has the focus: Left / Right move the
  ## cursor a frequency bin, Home / End to the ends, Up / Down to another
  ## curve, each holding it (`ckSpectrumCursor`); Esc, or the pointer moved
  ## over the plot, lets it go; Alt + Left / Right select the previous or
  ## next trace of the record (`ckStepTrace`: an FFT window of one trace
  ## shows the new one).
  let io = igGetIO_Nil()
  if io.WantTextInput or not igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint):
    return
  template held(chord: cint): bool = igShortcut_Nil(chord, ImGui_InputFlags_Repeat.cint)
  template once(chord: cint): bool = igShortcut_Nil(chord, 0)
  const alt = ImGui_Mod_Alt.cint
  for (chord, by) in [(alt or ImGui_Key_LeftArrow.cint, -1), (alt or ImGui_Key_RightArrow.cint, 1)]:
    if held(chord):
      res.commands.add Command(kind: ckStepTrace, spectrum: w.id, stepBy: by)
  var move = cmNone
  if held(ImGui_Key_LeftArrow.cint): move = cmPrevious
  if held(ImGui_Key_RightArrow.cint): move = cmNext
  if once(ImGui_Key_Home.cint): move = cmFirst
  if once(ImGui_Key_End.cint): move = cmLast
  if held(ImGui_Key_UpArrow.cint): move = cmUp
  if held(ImGui_Key_DownArrow.cint): move = cmDown
  let counts = [p.xs.len, p.curves.len]
  if move != cmNone and counts[0] > 0 and counts[1] > 0:
    # from where it is held, else from under the pointer, else at the peak of
    # the curve drawn on top
    var start = if w.cursor.held: w.cursor
                elif o.under.x >= 0: o.under
                else: PlotCursor(x: max(w.spectrum.raw.peakBin, 0), y: counts[1] - 1)
    if start.y < 0: start.y = counts[1] - 1
    res.commands.add Command(kind: ckSpectrumCursor, spectrum: w.id,
      cursor: start.moved(move, counts))
  elif w.cursor.held and (once(ImGui_Key_Escape.cint) or (o.hovered and o.moved)):
    res.commands.add Command(kind: ckSpectrumCursor, spectrum: w.id) # let go

template keep(kept: var KeptPlot; current: PlotKey; make: CurvePlot) =
  ## Evaluates `make` only when `kept` was made from another key.
  if kept.key != current:
    kept.key = current
    kept.plot = make
    inc kept.made

proc drawBody(ui: var SpectraUi; st: AppState; w: SpectrumWindow; t: Theme; marks: var Marks;
    res: var SpectraOutput) =
  ## A window's contents: its controls, its words (with a click that
  ## filters the auxiliary traces when they were not), its plot and reading.
  let name = w.markName
  marks.markWindow(name)
  var widths = ui.widths.getOrDefault(w.id)
  drawControls(w, name, t, widths, marks, res)
  ui.widths[w.id] = widths
  # What it is of (the live panel's title does not say), and what was left out.
  let head = if w.frozen: "Frozen · " & w.label & " · "
             elif w.id == LiveSpectrum: w.label & " · "
             else: ""
  let words = head & w.summaryText &
    (if w.filterText.len > 0: " · " & w.filterText else: "")
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("%s", words.cstring)
  igPopStyleColor(1)
  marks.mark(name & ".summary")
  drawFilterAux(st, w, name, marks, res)
  let current = plotKey(w, t)
  discard ui.kept.hasKeyOrPut(w.id, KeptPlots())
  keep(ui.kept[w.id].amplitude, current, w.spectrumPlot(t))
  template p: untyped = ui.kept[w.id].amplitude.plot
  let lineH = igGetTextLineHeightWithSpacing()
  let avail = igGetContentRegionAvail()
  template sp: untyped = w.spectrum
  # Fitted again for other data: another scale, axis or bins (the linear
  # live panel at each answer, its range moves with the traces).
  # The live panel's view stays where the user left it for new data; an FFT
  # window's axes follow new data and every option (`view/axisfit`).
  let live = w.id == LiveSpectrum
  let key = (if live: $w.display.scale & $w.display.logFrequency & $w.display.phasePicture
    else: $w.display) & $p.isEmpty & $sp.nfft & $sp.binHz &
    (if w.display.scale == ssLinear and live: $sp.gen else: "")
  let phased = live and w.display.phase and w.hasPhase
  let gap = igGetStyle().ItemSpacing.y
  let h = max(80'f32, avail.y - lineH)
  const TraceMin = 118'f32
  const CurveMin = 110'f32
  let traceH = max(TraceMin, round((h - gap) * 0.4))
  let spectrumH = max(CurveMin, h - gap - traceH)
  let aligned = not live and ImPlot_BeginAlignedPlots(name.cstring, true)
  if not live:
    ui.strips.mgetOrPut(w.id, FftStripsUi()).drawTrace(w, t, name & ".trace",
      ImVec2_c(x: avail.x, y: traceH), marks)
  let o = ui.plots.mgetOrPut(w.id, CurvePlotUi()).drawCurvePlot(name, p, t,
    ImVec2_c(x: avail.x, y: (if not live: spectrumH
    elif phased: round(h * 0.6) else: h)), key, marks, w.cursor,
    follow = not live)
  explainMenu(name & ".explain", o.plotPos, t, marks, st.explainSpectrum(w, false))
  var text = p.readoutText(o.reading)
  if phased:
    keep(ui.kept[w.id].phase, current, w.phasePlot(t))
    template q: untyped = ui.kept[w.id].phase.plot
    var held = PlotCursor()
    if w.cursor.held:
      # found by a loop: `mapIt` would copy the kept curves in every frame
      held = PlotCursor(held: true, x: w.cursor.x)
      for i in 0 ..< q.curves.len:
        if q.curves[i].name == $w.cursorCurve: held.y = i
    let po = ui.phase.drawCurvePlot(name & ".phase", q, t,
      ImVec2_c(x: avail.x, y: max(60'f32, h - round(h * 0.6) - gap)),
      key, marks, held, follow = false)
    explainMenu(name & ".explain 2", po.plotPos, t, marks, st.explainSpectrum(w, true))
    if po.hovered: text = q.readoutText(po.reading)
    elif q.aside.len > 0 and text.find(q.aside) < 0: text.add "   " & q.aside
  if aligned: ImPlot_EndAlignedPlots()
  if w.cursor.held and text.len > 0: text = HeldNote & text
  ui.readout[w.id] = text
  ui.readAt[w.id] = o.reading.index
  igTextUnformatted((if text.len > 0: text else: " ").cstring, nil)
  marks.mark(name & ".readout")
  if w.cursor.held: tip("The keys hold the cursor: Left / Right a frequency, Home / End the " &
    "ends, Up / Down another curve. Move the pointer over the plot, or press Esc, to let it go")
  cursorKeys(w, p, o, res)

proc drawLive*(ui: var SpectraUi; st: AppState; shown: bool; t: Theme; marks: var Marks;
    res: var SpectraOutput) =
  ## The live panel's window, when the View menu shows it (`shown`); it
  ## tells `core` when it comes on screen and leaves it (behind another
  ## tab, hidden, collapsed).
  template live: untyped = st.spectra[0]
  if live.front != ui.front:
    ui.front = live.front
    res.bringForward = true
  var visible = false
  if shown:
    let open = beginClosable(awSpectrum, SpectrumWindowTitle.cstring)
    if open:
      visible = true
      ui.drawBody(st, live, t, marks, res)
    igEnd()
  if visible != live.shown:
    res.commands.add Command(kind: ckSpectrumPanel, onScreen: visible)

proc drawFfts*(ui: var SpectraUi; st: AppState; t: Theme; scale: float32; marks: var Marks;
    res: var SpectraOutput) =
  ## The FFT windows, each with its close button; the first time one of a
  ## number is shown, beside the middle of the main window, a step lower
  ## and to the right for each number, inside it (`placement`). Inside the main
  ## viewport the minimum size gives way to its work area.
  let main = igGetMainViewport()
  var ids: seq[int]
  for i in 0 ..< st.spectra.len:
    # by index: a `for` over `st.spectra` copies every window and its answer in every frame
    template w: untyped = st.spectra[i]
    if w.id != LiveSpectrum:
      ids.add w.id
      placeNext(w.id, FftSize, scale)
      let title = w.fftTitle
      let win = igFindWindowByName(title.cstring)
      let inMain = if win == nil: true else: win.ViewportId == main.ID
      var minimum = ImVec2_c(x: 510 * scale, y: 460 * scale)
      if inMain:
        minimum.x = min(minimum.x, main.WorkSize.x)
        minimum.y = min(minimum.y, main.WorkSize.y)
      igSetNextWindowSizeConstraints(minimum,
        ImVec2_c(x: high(cint).float32, y: high(cint).float32), nil, nil)
      var open = true
      if igBegin(title.cstring, addr open, 0):
        ui.drawBody(st, w, t, marks, res)
        marks.markOverflow(w.markName)
      igEnd()
      if not open: res.commands.add Command(kind: ckCloseSpectrum, spectrum: w.id)
  # The plots of windows that went.
  var gone: seq[int]
  for id in ui.plots.keys:
    if id != LiveSpectrum and id notin ids: gone.add id
  for id in gone:
    ui.strips.del id
    ui.kept.del id
    ui.plots.del id
    ui.readout.del id
    ui.readAt.del id
    ui.widths.del id

func workOf*(ui: SpectraUi; id: int): SpectrumPlotWork =
  ## Counts how often window `id`'s amplitude, phase and recorded trace plots were
  ## built, with zero for each absent plot.
  result = SpectrumPlotWork()
  if id in ui.kept:
    result.amplitude = ui.kept[id].amplitude.made
    result.phase = ui.kept[id].phase.made
  if id in ui.strips:
    result.trace = ui.strips[id].made

func readoutOf*(ui: SpectraUi; id: int): (string, int) =
  ## What window `id`'s pointer read last frame, and the bin; "" and -1
  ## for nothing (tests).
  (ui.readout.getOrDefault(id, ""), ui.readAt.getOrDefault(id, -1))
