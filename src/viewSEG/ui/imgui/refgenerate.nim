## The Generate a reference dialog: the sweep settings, the recording filter,
## the pilot of a record, and the preview of what they make.

import std/[math, strutils]
import imguin/cimgui
import ../../core/[explain, gendocs, references, state]
import ../../view/[curveplot, theme]
import curveplot as curves, explainmenu, genpreview, marks, style
import refoutput

type
  GenerateUi* = object        ## The Generate dialog's own state between frames.
    genAsk: bool
    genWide: bool             ## the Generate dialog had its settings and plots side by side last frame
    genName: string
    genF1, genF2, genLength, genDt, genTaper0, genTaper1, genAmp, genBoost: float64
    genPhase: float64
    genParam: float64
    genLaw: ReferenceLaw
    genShape: TaperShape
    genMessage: string
    genFKind: RefFilterKind   ## the recording filter: every value typed, none by default
    genFFamily: RefFilterFamily
    genFByCoef: bool          ## minimum phase: typed coefficients rather than a family
    genFTaps, genFHigh, genFHighSlope, genFLow, genFLowSlope: float64
    genFHighOrder, genFLowOrder, genFRipple, genFShift: float64
    genFShiftTyped: bool
    genFCoef: string          ## the coefficients' text (a buffer)
    coefText: string          ## the text `coefTaps` was read from
    coefTaps: seq[float64]
    coefProblem: string
    previewDelay: float64     ## the filter's bulk delay in the preview (NaN: none)
    delayKey: string          ## the settings `previewDelay` was computed for
    failKey, failText: string ## settings whose preview failed, and why
    genSource: int            ## 0: the sweep settings; 1: a trace of the record
    autoName: string          ## the name the dialog filled in last (replaced while it is not edited)
    pilotAux: bool
    pilotN, pilotStart, pilotLength: float64
    pilotPhase: float64       ## 0 or 180 degrees
    pilotAsked: string        ## the pilot ask last sent
    pilotLive: string
    pilotStable: int
    pilotLengthFilled: bool   ## the whole trace was put in Length once; a later edit stands
    pilotGen: int             ## the preview's picture this dialog copied last
    previewExplain: GenerateExplain
    previewSamples: seq[float32]
    previewHz, previewDb: seq[float64]
    previewDt, askedDt: float64
    previewF1, previewF2: float64
    previewKey: string        ## the settings the dialog is showing a key for
    askedKey: string          ## the settings last sent to the worker
    liveKey: string
    stable: int               ## frames the settings have stayed put
    askedGen, shownGen: int
    signalPlot, spectrumPlot: CurvePlotUi

proc openGenerate*(ui: var GenerateUi; dtMs: float64) =
  ## Resets every setting to its default and opens the dialog; `dtMs` is the
  ## record's interval (0: none known).
  ui.genAsk = true
  ui.genLaw = rlLinear
  ui.genShape = initSweepTaper(0.0, 0.0).shape
  ui.genF1 = 8
  ui.genF2 = 80
  ui.genLength = 8000
  ui.genDt = if dtMs > 0: dtMs else: 2
  ui.genTaper0 = 200
  ui.genTaper1 = 200
  ui.genAmp = 1
  ui.genBoost = 0
  ui.genPhase = 0
  ui.genParam = NaN
  ui.genMessage = ""
  ui.genFKind = rfNone
  ui.genFFamily = rfButterworth
  ui.genFByCoef = false
  (ui.genFTaps, ui.genFHigh, ui.genFHighSlope, ui.genFLow, ui.genFLowSlope) = (0.0, 0.0, 0.0, 0.0, 0.0)
  (ui.genFHighOrder, ui.genFLowOrder, ui.genFRipple, ui.genFShift) = (0.0, 0.0, 0.0, 0.0)
  ui.genFShiftTyped = false
  ui.coefText = ""
  ui.coefTaps = @[]
  ui.coefProblem = ""
  ui.previewDelay = NaN
  if ui.genFCoef.len > 0: ui.genFCoef[0] = '\0'
  ui.genSource = 0
  ui.pilotAux = true
  ui.pilotN = 1
  ui.pilotStart = 0
  ui.pilotLength = 0
  ui.pilotPhase = 0
  ui.pilotLengthFilled = false
  ui.pilotAsked = ""
  ui.pilotLive = ""
  ui.pilotStable = 0
  ui.pilotGen = -1
  ui.previewSamples.setLen 0
  ui.previewHz.setLen 0
  ui.previewDb.setLen 0
  ui.previewKey = ""
  ui.askedKey = ""
  ui.liveKey = ""
  ui.stable = 0
  ui.askedGen = 0
  ui.shownGen = 0
  ui.previewDt = 0
  ui.previewF1 = 0
  ui.previewF2 = 0
  let g = GeneratedReference(law: ui.genLaw, f1Hz: ui.genF1, f2Hz: ui.genF2,
    durationMs: ui.genLength, dtMs: ui.genDt, taperShape: ui.genShape)
  setBuf(ui.genName, defaultGenerateName(g))
  ui.autoName = defaultGenerateName(g)


proc number(label: string; v: var float64; mark: string; marks: var Marks): bool =
  igTextUnformatted(label.cstring, nil)
  igSameLine(igGetFontSize() * 12, -1)
  igSetNextItemWidth(igGetFontSize() * 8)
  let fmt = plainFieldFormat(v)
  result = igInputDouble(("##" & mark).cstring, addr v, 0, 0, fmt.cstring, 0)
  marks.mark(mark)

proc number(option: GenerateOption; v: var float64; mark: string; marks: var Marks): bool =
  let row = generateWords(option)
  result = number(row.label, v, mark, marks)
  tip(row.explain)

proc lengthField(option: GenerateOption; v: var float64; mark: string; marks: var Marks;
    dtMs: float64) =
  discard number(generateWords(option).label, v, mark, marks)
  tip(generateWords(option, v, dtMs).explain)

func whole(x: float64): int =
  ## A typed number as a whole one; 0 for a number that is not finite or is out of range.
  if x.isNaN: 0
  elif x >= float64(high(int32)): int(high(int32))
  elif x <= float64(low(int32)): int(low(int32))
  else: int(round(x))

func askedFilter(ui: GenerateUi): RefFilter =
  if ui.genFKind == rfNone: return RefFilter()
  RefFilter(kind: ui.genFKind, taps: whole(ui.genFTaps), highCutHz: ui.genFHigh,
    highSlopeDb: ui.genFHighSlope, lowCutHz: ui.genFLow, lowSlopeDb: ui.genFLowSlope,
    coefficients: (if ui.genFByCoef: ui.coefTaps else: @[]),
    family: ui.genFFamily, highOrder: whole(ui.genFHighOrder), lowOrder: whole(ui.genFLowOrder),
    rippleDb: ui.genFRipple, shiftSamples: whole(ui.genFShift),
    shiftTyped: ui.genFShiftTyped or ui.genFKind == rfMinimum)

proc asked(ui: GenerateUi): GeneratedReference =
  GeneratedReference(filter: ui.askedFilter, name: bufText(ui.genName), law: ui.genLaw,
      f1Hz: ui.genF1,
    f2Hz: ui.genF2, durationMs: ui.genLength, dtMs: ui.genDt, taperStartMs: ui.genTaper0,
    taperEndMs: ui.genTaper1, taperShape: ui.genShape, taperParam: ui.genParam,
    phaseDeg: ui.genPhase, amplitude: ui.genAmp, boostDb: ui.genBoost)

func pilotRule(ui: GenerateUi): PilotRule =
  PilotRule(name: bufText(ui.genName), aux: ui.pilotAux,
    trace: (if ui.pilotN.isNaN or abs(ui.pilotN) > 1e9: 0 else: int(ui.pilotN)),
    startMs: ui.pilotStart, spanMs: ui.pilotLength, phaseDeg: ui.pilotPhase)

func settingsKey(g: GeneratedReference): string {.inline.} =
  generateSettingsKey(g)

proc pickShape(ui: var GenerateUi; shape: TaperShape) =
  if shape == ui.genShape: return
  ui.genShape = shape
  ui.genParam = taperDefaultParam(shape)

proc combo(option: GenerateOption; current, mark: string; marks: var Marks;
    flags = 0'i32): bool =
  igTextUnformatted(generateWords(option).label.cstring, nil)
  igSameLine(igGetFontSize() * 12, -1)
  igSetNextItemWidth(igGetFontSize() * 12)
  result = igBeginCombo(("##" & mark).cstring, current.cstring, flags)
  marks.mark(mark)

const CoefBuffer = 400_000 ## room for 16 384 coefficients typed or pasted

proc refreshCoefficients(ui: var GenerateUi) =
  ## Reads the coefficients' text again when it changed.
  if ui.genFCoef.len < CoefBuffer: ui.genFCoef.setLen CoefBuffer
  if ui.genFKind == rfNone or not ui.genFByCoef: return
  let text = bufText(ui.genFCoef)
  if text == ui.coefText: return
  ui.coefText = text
  let r = parseCoefficients(text)
  ui.coefTaps = r.taps
  ui.coefProblem = r.problem

proc warningText(t: Theme; text, mark: string; marks: var Marks) =
  if text.len == 0: return
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
  igTextWrapped("%s", text.cstring)
  igPopStyleColor(1)
  marks.mark(mark)

proc drawCoefficients(ui: var GenerateUi; t: Theme; marks: var Marks) =
  let row = generateWords(goCoefficients)
  igTextUnformatted(row.label.cstring, nil)
  igSameLine(igGetFontSize() * 12, -1)
  discard igInputTextMultiline("##generate.filter.coef", cast[cstring](addr ui.genFCoef[0]),
    csize_t(ui.genFCoef.len), ImVec2_c(x: -1, y: igGetFontSize() * 6), 0, nil, nil)
  marks.mark("generate.filter.coef")
  tip(row.explain)
  if ui.coefProblem.len > 0:
    warningText(t, ui.coefProblem, "generate.filter.coefproblem", marks)
  else:
    let words = $ui.coefTaps.len & " coefficients"
    igTextUnformatted(words.cstring, nil)
    marks.mark("generate.filter.coefcount:" & words)

proc drawFilter(ui: var GenerateUi; t: Theme; marks: var Marks) =
  ## "Recording filter": the filter that backs a generated reference through the recorder's
  ## response, and the delay to back out. Every value is typed here; none by default.
  igSeparatorText("Recording filter")
  if combo(goFilter, GenerateFilterKinds[ui.genFKind], "generate.filter.kind", marks):
    for k in RefFilterKinds:
      if igSelectable_Bool(GenerateFilterKinds[k].cstring, k == ui.genFKind, 0, ImVec2_c(x: 0, y: 0)):
        if k != ui.genFKind:
          # each kind's delay starts from its own: computed (linear) or 0 (minimum)
          ui.genFShift = 0
          ui.genFShiftTyped = false
          ui.previewDelay = NaN
        ui.genFKind = k
      marks.mark("generate.filter.kind " & $k)
    igEndCombo()
  tip(generateWords(goFilter).explain)
  if ui.genFKind == rfNone: return
  let f = ui.askedFilter
  let designLabel = if ui.genFKind == rfLinear: "Design" else: "Family"
  let coefficients = generateWords(goCoefficients).label
  let how = if ui.genFByCoef: coefficients else: designLabel
  let byOption = if ui.genFKind == rfLinear: goLinearBy else: goMinimumBy
  if combo(byOption, how, "generate.filter.by", marks):
    for (byCoef, label) in [(false, designLabel), (true, coefficients)]:
      if igSelectable_Bool(label.cstring, byCoef == ui.genFByCoef, 0, ImVec2_c(x: 0, y: 0)):
        ui.genFByCoef = byCoef
      marks.mark("generate.filter.by " & label)
    igEndCombo()
  tip(generateWords(byOption).explain)
  if ui.genFByCoef:
    ui.drawCoefficients(t, marks)
    warningText(t, symmetryNote(f), "generate.filter.symmetry", marks)
  elif ui.genFKind == rfLinear:
    discard number(goTaps, ui.genFTaps, "generate.filter.taps", marks)
    ui.genFTaps = round(ui.genFTaps)
    discard number(goHigh, ui.genFHigh, "generate.filter.high", marks)
    discard number(goHighSlope, ui.genFHighSlope, "generate.filter.highslope",
      marks)
    discard number(goLow, ui.genFLow, "generate.filter.low", marks)
    discard number(goLowSlope, ui.genFLowSlope, "generate.filter.lowslope", marks)
    warningText(t, lowCutNote(f, ui.genDt), "generate.filter.lowcutnote", marks)
  else:
    if combo(goFamily, $ui.genFFamily, "generate.filter.family", marks):
      for fam in RefFilterFamily:
        if igSelectable_Bool(($fam).cstring, fam == ui.genFFamily, 0, ImVec2_c(x: 0, y: 0)):
          ui.genFFamily = fam
        marks.mark("generate.filter.family " & $fam)
      igEndCombo()
    tip(generateWords(goFamily).explain)
    discard number(goHigh, ui.genFHigh, "generate.filter.high", marks)
    discard number(goHighOrder, ui.genFHighOrder, "generate.filter.highorder", marks)
    ui.genFHighOrder = round(ui.genFHighOrder)
    discard number(goLow, ui.genFLow, "generate.filter.low", marks)
    discard number(goLowOrder, ui.genFLowOrder, "generate.filter.loworder", marks)
    ui.genFLowOrder = round(ui.genFLowOrder)
    if ui.genFFamily == rfChebyshev:
      discard number(goRipple, ui.genFRipple, "generate.filter.ripple", marks)
  # the bulk delay
  if ui.genFKind == rfLinear:
    if not ui.genFShiftTyped: ui.genFShift = float64(effectiveShift(f))
    if number(goLinearDelay, ui.genFShift, "generate.filter.shift", marks):
      ui.genFShiftTyped = true
      ui.genFShift = round(ui.genFShift)
    if ui.genFShiftTyped:
      igSameLine(0, -1)
      let reset = generateWords(goCalcDelay)
      if igButton(reset.label.cstring, ImVec2_c(x: 0, y: 0)): ui.genFShiftTyped = false
      marks.mark("generate.filter.shiftcalc")
      tip(reset.explain)
    warningText(t, evenTapsNote(f), "generate.filter.even", marks)
  else:
    if number(goMinimumDelay, ui.genFShift, "generate.filter.shift", marks):
      ui.genFShift = round(ui.genFShift)
    # a suggestion belongs to the settings it was computed for: never show an older one
    if ui.previewDelay == ui.previewDelay and ui.delayKey == settingsKey(ui.asked):
      let words = "Suggested: " & $(if ui.previewDelay >= 0: int(floor(ui.previewDelay + 0.5))
        else: -int(floor(-ui.previewDelay + 0.5))) & " (" &
        formatFloat(ui.previewDelay, ffDecimal, 2) & " samples over " & plainFieldText(ui.genF1) &
        "-" & plainFieldText(ui.genF2) & " Hz)"
      igTextUnformatted(words.cstring, nil)
      marks.mark("generate.filter.suggested")
      igSameLine(0, -1)
      let suggested = generateWords(goSuggestedDelay)
      if igButton(suggested.label.cstring, ImVec2_c(x: 0, y: 0)):
        ui.genFShift = float64(if ui.previewDelay >= 0: int(floor(ui.previewDelay + 0.5))
          else: -int(floor(-ui.previewDelay + 0.5)))
      marks.mark("generate.filter.usesuggested")
      tip(suggested.explain)
  warningText(t, topWarning(f, max(ui.genF1, ui.genF2)), "generate.filter.top", marks)

proc drawPlots(ui: var GenerateUi; t: Theme; plotH: float32; facts: ExplainFacts;
    marks: var Marks) =
  let ink = t.roles[rlAccent]
  let scale = max(1'f32, igGetIO_Nil().DisplayFramebufferScale.x)
  let cols = max(64, int(igGetContentRegionAvail().x * scale))
  let fit = $ui.shownGen
  if ui.previewSamples.len > 1 and ui.previewDt > 0:
    let env = columnEnvelope(ui.previewSamples, 0.0, ui.previewDt, cols)
    var time = CurvePlot(xLabel: "Time (ms)", xUnit: "ms", yLabel: "Amplitude",
      xs: env.xs, curves: @[Curve(name: "sweep", colour: ink, ys: env.ys)], legend: false,
          roomRight: true,
      dense: DenseSignal(values: cast[ptr UncheckedArray[float32]](addr ui.previewSamples[0]),
      count: ui.previewSamples.len, x0: 0.0, dx: ui.previewDt))
    let o = curves.drawCurvePlot(ui.signalPlot, "generate.preview", time, t,
      ImVec2_c(x: -1, y: plotH), fit, marks)
    ui.previewExplain.signal = explain(pkGenerateSignal, facts)
    explainMenu("generate.explain", o.plotPos, t, marks, ui.previewExplain.signal)
  if ui.previewDb.len > 1 and ui.previewHz.len > 1:
    let dx = ui.previewHz[1] - ui.previewHz[0]
    let nyquist = if ui.previewDt > 0: 500.0 / ui.previewDt else: ui.previewHz[^1]
    let axis = spectrumAxis(ui.previewF1, ui.previewF2, nyquist)
    var i0 = 0
    var i1 = ui.previewHz.high
    while i0 < i1 and ui.previewHz[i0] < axis.lo: inc i0
    while i1 > i0 and ui.previewHz[i1] > axis.hi: dec i1
    if i1 <= i0:
      i0 = 0
      i1 = ui.previewHz.high
    let n = i1 - i0 + 1
    var db = newSeq[float32](n)
    for i in 0 ..< n: db[i] = float32(ui.previewDb[i0 + i])
    let env = columnEnvelope(db, ui.previewHz[i0], dx, cols)
    var spec = CurvePlot(xLabel: "Frequency (Hz)", xUnit: "Hz", yLabel: "Amplitude (dB)",
      yUnit: "dB", xs: env.xs, xFloor: axis.lo, xCeil: axis.hi, legend: false, roomRight: true,
      curves: @[Curve(name: "amplitude", colour: ink, ys: env.ys)])
    let o = curves.drawCurvePlot(ui.spectrumPlot, "generate.spectrum", spec, t,
      ImVec2_c(x: -1, y: plotH), spectrumFitKey(ui.shownGen, ui.previewF1,
      ui.previewF2, nyquist), marks)
    ui.previewExplain.spectrum = explain(pkGenerateSpectrum, facts)
    explainMenu("generate.explain 2", o.plotPos, t, marks, ui.previewExplain.spectrum)

proc followPreview(ui: var GenerateUi; g: GeneratedReference; key, problem: string) =
  let ready = takeGeneratePreview()
  # A result is shown only when it is the latest ask, not an older one that
  # reused the generation number.
  if ready.got and ready.key == key:
    if ready.problem.len == 0:
      ui.previewSamples = ready.samples
      ui.previewHz = ready.hz
      ui.previewDb = ready.db
      ui.shownGen = ready.gen
      ui.previewDt = ui.askedDt
      ui.previewDelay = ready.delay
      ui.delayKey = ready.key
      if ui.failKey == ready.key: ui.failKey = ""
      ui.previewF1 = g.f1Hz
      ui.previewF2 = g.f2Hz
    elif problem.len == 0:
      ui.genMessage = ready.problem
      ui.failKey = ready.key
      ui.failText = ready.problem
  if problem.len > 0:
    ui.genMessage = problem
    return
  ui.genMessage = ""
  if key != ui.liveKey:
    ui.liveKey = key
    ui.stable = 0
  else:
    inc ui.stable
  let wait = if ui.askedKey.len == 0: 0 else: 4
  if ui.stable >= wait and ui.askedKey != key:
    ui.askedKey = key
    ui.askedDt = g.dtMs
    inc ui.askedGen
    askGeneratePreview(ui.askedGen, g)

proc followPilot(ui: var GenerateUi; st: AppState; rule: PilotRule;
    output: var ReferencesOutput) =
  ## The pilot of the record on show: asked when the rule or the record moves
  ## (once it has stayed put a few frames), and shown when it arrives.
  let key = $rule.aux & "|" & $rule.trace & "|" & $rule.startMs & "|" & $rule.spanMs & "|" &
    st.pilotShownKey
  if key != ui.pilotLive:
    ui.pilotLive = key
    ui.pilotStable = 0
  else:
    inc ui.pilotStable
  let wait = if ui.pilotAsked.len == 0: 0 else: 4
  if ui.pilotStable >= wait and ui.pilotAsked != key:
    ui.pilotAsked = key
    output.commands.add Command(kind: ckPilotPreview, refFromRecord: rule)
  let shown = st.pilotPreview
  if shown.gen != ui.pilotGen:
    ui.pilotGen = shown.gen
    ui.previewSamples = shown.samples
    ui.previewHz = shown.hz
    ui.previewDb = shown.db
    ui.previewDt = shown.dtMs
    ui.previewF1 = 0
    ui.previewF2 = if shown.dtMs > 0: 500.0 / shown.dtMs else: 0.0
    ui.shownGen = 1_000_000 + shown.gen

const WideDialog = 70 ## the width in font heights from which the Generate dialog has two columns

proc drawGenerate*(ui: var GenerateUi; st: AppState; t: Theme; marks: var Marks):
    ReferencesOutput =
  ## Draws the Generate dialog when it is open and returns the commands it issues.
  ui.previewExplain = GenerateExplain()
  const id = "Generate a reference###generate-reference"
  let font = igGetFontSize()
  let vp = igGetMainViewport()
  let openWide = min(font * 84, vp.WorkSize.x * 0.92) >= font * WideDialog
  if ui.genAsk:
    igOpenPopup_Str(id.cstring, 0)
    ui.genAsk = false
    ui.genWide = openWide # (the size it opens with: its minimum height follows)
  # Narrow (under font×70 wide): font×64 holds the settings, including the optional boost and
  # parameter and the filter choice, both plots and the buttons, one under the other. Wide: the
  # settings are a column of their own that scrolls, the plots another; it opens as tall as the
  # screen allows (font×64 at most) and font×40 is tall enough. The buttons are drawn under a child that takes the rest, so they stay inside at any
  # size.
  igSetNextWindowSize(ImVec2_c(x: (if openWide: min(font * 84, vp.WorkSize.x * 0.92)
    else: font * 46), y: (if openWide: min(font * 64, vp.WorkSize.y * 0.92) else: font * 64)),
    ImGui_Cond_FirstUseEver.cint)
  igSetNextWindowSizeConstraints(ImVec2_c(x: font * 36,
    y: if ui.genWide: font * 40 else: font * 64), ImVec2_c(x: 4000, y: 4000), nil, nil)
  if not igBeginPopupModal(id.cstring, nil, 0): return
  marks.markWindow("generate")
  let footer = igGetFrameHeightWithSpacing()
  let wide = igGetContentRegionAvail().x >= font * WideDialog
  ui.genWide = wide
  discard igBeginChild_Str("##generate.body", ImVec2_c(x: 0, y: -footer),
    ImGui_ChildFlags_NavFlattened.cint, 0)
  if wide:
    discard igBeginChild_Str("##generate.settings", ImVec2_c(x: max(font * 36,
      igGetContentRegionAvail().x * 0.46), y: 0), 0, 0)
  let before = ui.genSource
  if combo(goSource, GenerateSources[ui.genSource], "generate.source", marks):
    for n, label in GenerateSources:
      if igSelectable_Bool(label.cstring, n == ui.genSource, 0, ImVec2_c(x: 0, y: 0)):
        ui.genSource = n
      marks.mark("generate.source " & $n)
    igEndCombo()
  tip(generateWords(goSource).explain)
  if ui.genSource != before:
    # the other source's picture is not this one's
    ui.previewSamples.setLen 0
    ui.previewHz.setLen 0
    ui.previewDb.setLen 0
    ui.askedKey = ""
    ui.liveKey = ""
    ui.stable = 0
    ui.pilotAsked = ""
    ui.pilotGen = -1
    ui.shownGen = 0
  if ui.genSource == 1 and not ui.pilotLengthFilled and st.shownLengthMs > 0:
    ui.pilotLength = st.shownLengthMs
    ui.pilotLengthFilled = true
  ui.refreshCoefficients()
  let defaultName = if ui.genSource == 0: defaultGenerateName(ui.asked)
                    else: defaultPilotName(ui.pilotRule)
  if bufText(ui.genName).len == 0 or bufText(ui.genName) == ui.autoName:
    if defaultName != ui.autoName or bufText(ui.genName).len == 0:
      setBuf(ui.genName, defaultName)
    ui.autoName = defaultName
  let name = generateWords(goName)
  igTextUnformatted(name.label.cstring, nil)
  igSameLine(font * 12, -1)
  igSetNextItemWidth(-1)
  if ui.genName.len < 160: setBuf(ui.genName, "")
  discard igInputText("##gen.name", cast[cstring](addr ui.genName[0]), csize_t(ui.genName.len),
    0, nil, nil)
  marks.mark("generate.name")
  tip(name.explain)
  if ui.genSource == 0:
    igSeparatorText("Sweep")
    discard number(goStart, ui.genF1, "generate.f1", marks)
    discard number(goEnd, ui.genF2, "generate.f2", marks)
    lengthField(goLength, ui.genLength, "generate.length", marks, ui.genDt)
    discard number(goInterval, ui.genDt, "generate.dt", marks)
    discard number(goAmplitude, ui.genAmp, "generate.amplitude", marks)
    if combo(goLaw, lawTitle(ui.genLaw), "generate.law", marks):
      for law in ReferenceLaw:
        if igSelectable_Bool(lawTitle(law).cstring, law == ui.genLaw, 0, ImVec2_c(x: 0, y: 0)):
          ui.genLaw = law
        marks.mark("generate.law " & $law)
      igEndCombo()
    tip(generateWords(goLaw).explain)
    if ui.genLaw in {rlDbPerOctave, rlDbPerHz}:
      discard number(goBoost, ui.genBoost, "generate.boost", marks)
    igSeparatorText("Taper")
    if combo(goShape, taperShapeTitle(ui.genShape), "generate.shape", marks,
        ImGui_ComboFlags_HeightLargest.cint):
      for shape in TaperShape:
        if igSelectable_Bool(taperShapeTitle(shape).cstring, shape == ui.genShape, 0,
            ImVec2_c(x: 0, y: 0)):
          ui.pickShape(shape)
        marks.mark("generate.shape " & $shape)
      igEndCombo()
    tip(generateWords(goShape).explain)
    case ui.genShape
    of tpKaiser, tpGaussian, tpPower:
      let option = case ui.genShape
        of tpKaiser: goBeta
        of tpGaussian: goSigma
        else: goExponent
      if ui.genParam.isNaN: ui.genParam = taperDefaultParam(ui.genShape)
      discard number(option, ui.genParam, "generate.param", marks)
    else: discard
    discard number(goTaperStart, ui.genTaper0, "generate.taper0", marks)
    discard number(goTaperEnd, ui.genTaper1, "generate.taper1", marks)
    igSeparatorText("Phase")
    discard number(goPhase, ui.genPhase, "generate.phase", marks)
    ui.drawFilter(t, marks)
  else:
    igSeparatorText("From a record")
    if combo(goRecordKind, GenerateTraceKinds[ui.pilotAux], "generate.record.kind", marks):
      for aux in [true, false]:
        let label = GenerateTraceKinds[aux]
        if igSelectable_Bool(label.cstring, aux == ui.pilotAux, 0, ImVec2_c(x: 0, y: 0)):
          ui.pilotAux = aux
        marks.mark("generate.record.kind " & $aux)
      igEndCombo()
    tip(generateWords(goRecordKind).explain)
    discard number(goRecordNumber, ui.pilotN, "generate.record.n", marks)
    ui.pilotN = round(ui.pilotN)
    discard number(goRecordStart, ui.pilotStart, "generate.record.start", marks)
    lengthField(goRecordLength, ui.pilotLength, "generate.record.length", marks, st.shownIntervalMs)
    let phase = GenerateRecordPhases[ord(ui.pilotPhase == 180)]
    if combo(goRecordPhase, phase, "generate.record.phase", marks):
      for i, label in GenerateRecordPhases:
        let deg = float64(i) * 180.0
        if igSelectable_Bool(label.cstring, deg == ui.pilotPhase, 0, ImVec2_c(x: 0, y: 0)):
          ui.pilotPhase = deg
        marks.mark("generate.record.deg " & $int(deg))
      igEndCombo()
    tip(generateWords(goRecordPhase).explain)
  var g = GeneratedReference()
  var rule = PilotRule()
  var problem = ""
  var key = ""
  if ui.genSource == 0:
    g = ui.asked
    key = settingsKey(g)
    problem = generateProblem(g)
    if problem.len == 0 and ui.failKey == key: problem = ui.failText
    if ui.genFKind != rfNone and ui.genFByCoef:
      if ui.coefProblem.len > 0: problem = ui.coefProblem
      elif ui.coefTaps.len == 0 and problem.len == 0:
        problem = "type or paste the filter's coefficients"
    ui.followPreview(g, key, problem)
  else:
    rule = ui.pilotRule
    key = "record " & $rule.aux & " " & $rule.trace & " " & $rule.startMs & " " &
      $rule.spanMs
    problem = pilotProblem(rule)
    if problem.len == 0: ui.followPilot(st, rule, result)
  ui.previewKey = key
  igDummy(ImVec2_c(x: 1, y: 1))
  marks.mark("generate.previewkey." & key)
  if wide:
    igEndChild() # the settings
    igSameLine(0, -1)
    discard igBeginChild_Str("##generate.preview", ImVec2_c(x: 0, y: 0), 0, 0)
  let spacing = igGetStyle().ItemSpacing.y
  let room = igGetContentRegionAvail().y
  let plotH = max(font * 4, (room - spacing) / 2) # a long dialog scrolls
  if problem.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextWrapped("%s", problem.cstring)
    igPopStyleColor(1)
    marks.mark("generate.message")
  elif ui.genSource == 1:
    let shown = st.pilotPreview
    let where = if shown.record.len > 0: "From " & shown.record & ", the record on show."
                else: "Taken from each record when this reference is chosen."
    igTextWrapped("%s", where.cstring)
    marks.mark("generate.record.record")
    if shown.note.len > 0 and shown.problem.len == 0:
      igTextWrapped("%s", ("From the record: " & shown.note).cstring)
      marks.mark("generate.record.note")
    if shown.problem.len > 0:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igTextWrapped("%s", shown.problem.cstring)
      igPopStyleColor(1)
      marks.mark("generate.record.message")
    elif ui.previewSamples.len > 1:
      ui.drawPlots(t, max(1'f32, plotH - igGetTextLineHeightWithSpacing() / 2),
        pilotFacts(rule, shown.record, shown.note), marks)
    else:
      igTextUnformatted("Reading this record's reference...", nil)
      marks.mark("generate.computing")
  elif ui.previewSamples.len > 1:
    ui.drawPlots(t, plotH, generateFacts(g), marks)
  else:
    igTextUnformatted("Computing the preview...", nil)
    marks.mark("generate.computing")
  if wide: igEndChild() # the preview
  igEndChild()
  let generate = generateWords(goGenerate)
  igBeginDisabled(problem.len > 0)
  if igButton(generate.label.cstring, ImVec2_c(x: 0, y: 0)) and problem.len == 0:
    if ui.genSource == 0:
      var made = g
      if made.name.len == 0: made.name = defaultGenerateName(made)
      result.commands.add Command(kind: ckGenerateReference, refGenerate: made)
    else:
      var made = rule
      if made.name.isEmptyOrWhitespace: made.name = defaultPilotName(made)
      result.commands.add Command(kind: ckPilotReference, refFromRecord: made)
    igCloseCurrentPopup()
  igEndDisabled()
  marks.mark("generate.ok")
  tip(if problem.len > 0: problem else: generate.explain)
  igSameLine(0, -1)
  let cancel = generateWords(goCancel)
  if igButton(cancel.label.cstring, ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
  marks.mark("generate.cancel")
  tip(cancel.explain)
  igEndPopup()

func generateExplain*(ui: GenerateUi): GenerateExplain {.inline.} =
  ## The dialog's preview explanations from the last frame.
  ui.previewExplain
