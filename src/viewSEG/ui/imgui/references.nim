## Analysis > References: the archive window, Generate a reference, and
## Store as reference (the plot's menu). The windows issue commands; they
## do not read a file.

import std/[math, strutils, tables]
import imguin/cimgui
import ../../core/[explain, references, state, viewport]
import ../../view/[curveplot, theme]
import curveplot as curves, explainmenu, genpreview, icons, marks, placement, style
import refoutput, refstore
import refarchive
export ReferencesOutput, StoreDialog, openStore, drawStore
export RefSort

type
  ReferencesUi* = object
    archive: ArchiveUi
    askSeen: int              ## the state's `indexAskSerial` already asked about
    overwrite: Command        ## the store or generate "Overwrite index" sends again
    overwriteWhy: string      ## why its archive's index cannot be read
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
    fixed: StoreDialog        ## Store this pilot as a fixed reference, from a pilot's window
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
    viewPlots: Table[int, tuple[time, spec: CurvePlotUi, ys: seq[float32], rev: int]]



const
  SourceSweep = "Sweep settings"
  SourceRecord = "A trace of the record"

func shown*(ui: ReferencesUi): bool {.inline.} =
  ## Whether the archive window is open.
  ui.archive.shown

proc `shown=`*(ui: var ReferencesUi; value: bool) {.inline.} =
  ## Sets whether the archive window is open.
  ui.archive.shown = value

proc open*(ui: var ReferencesUi) =
  ## Opens the archive window and brings it to the front.
  ui.archive.open()

proc placeAgain*(ui: var ReferencesUi) =
  ## Asks the archive window to take its first place again next frame.
  ui.archive.placeAgain()

proc openGenerate*(ui: var ReferencesUi; dtMs: float64) =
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

func whole(x: float64): int =
  ## A typed number as a whole one; 0 for a number that is not finite or is out of range.
  if x.isNaN: 0
  elif x >= float64(high(int32)): int(high(int32))
  elif x <= float64(low(int32)): int(low(int32))
  else: int(round(x))

func askedFilter(ui: ReferencesUi): RefFilter =
  if ui.genFKind == rfNone: return RefFilter()
  RefFilter(kind: ui.genFKind, taps: whole(ui.genFTaps), highCutHz: ui.genFHigh,
    highSlopeDb: ui.genFHighSlope, lowCutHz: ui.genFLow, lowSlopeDb: ui.genFLowSlope,
    coefficients: (if ui.genFByCoef: ui.coefTaps else: @[]),
    family: ui.genFFamily, highOrder: whole(ui.genFHighOrder), lowOrder: whole(ui.genFLowOrder),
    rippleDb: ui.genFRipple, shiftSamples: whole(ui.genFShift),
    shiftTyped: ui.genFShiftTyped or ui.genFKind == rfMinimum)

proc asked(ui: ReferencesUi): GeneratedReference =
  GeneratedReference(filter: ui.askedFilter, name: bufText(ui.genName), law: ui.genLaw,
      f1Hz: ui.genF1,
    f2Hz: ui.genF2, durationMs: ui.genLength, dtMs: ui.genDt, taperStartMs: ui.genTaper0,
    taperEndMs: ui.genTaper1, taperShape: ui.genShape, taperParam: ui.genParam,
    phaseDeg: ui.genPhase, amplitude: ui.genAmp, boostDb: ui.genBoost)

func pilotRule(ui: ReferencesUi): PilotRule =
  PilotRule(name: bufText(ui.genName), aux: ui.pilotAux,
    trace: (if ui.pilotN.isNaN or abs(ui.pilotN) > 1e9: 0 else: int(ui.pilotN)),
    startMs: ui.pilotStart, spanMs: ui.pilotLength, phaseDeg: ui.pilotPhase)

func settingsKey(g: GeneratedReference): string {.inline.} =
  generateSettingsKey(g)

proc pickShape(ui: var ReferencesUi; shape: TaperShape) =
  if shape == ui.genShape: return
  ui.genShape = shape
  ui.genParam = taperDefaultParam(shape)

proc combo(label, current, mark: string; marks: var Marks; flags = 0'i32): bool =
  igTextUnformatted(label.cstring, nil)
  igSameLine(igGetFontSize() * 12, -1)
  igSetNextItemWidth(igGetFontSize() * 12)
  result = igBeginCombo(("##" & mark).cstring, current.cstring, flags)
  marks.mark(mark)

const CoefBuffer = 400_000 ## room for 16 384 coefficients typed or pasted

func kindTitle(k: RefFilterKind): string =
  case k
  of rfNone: "None"
  of rfLinear: "Linear phase"
  of rfMinimum: "Minimum phase"

proc refreshCoefficients(ui: var ReferencesUi) =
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

proc drawCoefficients(ui: var ReferencesUi; t: Theme; marks: var Marks) =
  igTextUnformatted("Coefficients", nil)
  igSameLine(igGetFontSize() * 12, -1)
  discard igInputTextMultiline("##generate.filter.coef", cast[cstring](addr ui.genFCoef[0]),
    csize_t(ui.genFCoef.len), ImVec2_c(x: -1, y: igGetFontSize() * 6), 0, nil, nil)
  marks.mark("generate.filter.coef")
  tip("One number per line, or separated by spaces or commas; a line's text after # is a " &
    "comment. The filter is used as typed: its gain and delay are the coefficients'.")
  if ui.coefProblem.len > 0:
    warningText(t, ui.coefProblem, "generate.filter.coefproblem", marks)
  else:
    let words = $ui.coefTaps.len & " coefficients"
    igTextUnformatted(words.cstring, nil)
    marks.mark("generate.filter.coefcount:" & words)

proc drawFilter(ui: var ReferencesUi; t: Theme; marks: var Marks) =
  ## "Recording filter": the filter that backs a generated reference through the recorder's
  ## response, and the delay to back out. Every value is typed here; none by default.
  igSeparatorText("Recording filter")
  if combo("Filter", kindTitle(ui.genFKind), "generate.filter.kind", marks):
    for k in RefFilterKinds:
      if igSelectable_Bool(kindTitle(k).cstring, k == ui.genFKind, 0, ImVec2_c(x: 0, y: 0)):
        if k != ui.genFKind:
          # each kind's delay starts from its own: computed (linear) or 0 (minimum)
          ui.genFShift = 0
          ui.genFShiftTyped = false
          ui.previewDelay = NaN
        ui.genFKind = k
      marks.mark("generate.filter.kind " & $k)
    igEndCombo()
  tip("None leaves the sweep as it is. Linear phase and minimum phase pass the generated " &
    "sweep through the recorder's filter, then back out its delay by a bulk shift of whole " &
    "samples, so that the reference matches what the recorder wrote. Every value is typed " &
    "here: nothing is read from a file's headers. Only a generated reference is filtered: " &
    "one stored from a record already went through the recorder's filter.")
  if ui.genFKind == rfNone: return
  let f = ui.askedFilter
  let designLabel = if ui.genFKind == rfLinear: "Design" else: "Family"
  let how = if ui.genFByCoef: "Coefficients" else: designLabel
  if combo("Defined by", how, "generate.filter.by", marks):
    for (byCoef, label) in [(false, designLabel), (true, "Coefficients")]:
      if igSelectable_Bool(label.cstring, byCoef == ui.genFByCoef, 0, ImVec2_c(x: 0, y: 0)):
        ui.genFByCoef = byCoef
      marks.mark("generate.filter.by " & label)
    igEndCombo()
  tip("Type or paste the filter's coefficients (its taps), or give the filter by " &
    (if ui.genFKind == rfLinear: "its number of taps, cutoffs and slopes."
      else: "its type, order and cutoff (Butterworth or Chebyshev)."))
  if ui.genFByCoef:
    ui.drawCoefficients(t, marks)
    warningText(t, symmetryNote(f), "generate.filter.symmetry", marks)
  elif ui.genFKind == rfLinear:
    discard number("Number of taps", ui.genFTaps, "generate.filter.taps", marks)
    ui.genFTaps = round(ui.genFTaps)
    tip("The filter's length: an odd number (it delays by (taps - 1) / 2 samples, a whole " &
      "number). Up to 2047.")
    discard number("High-cut (Hz)", ui.genFHigh, "generate.filter.high", marks)
    discard number("High-cut slope (dB/oct)", ui.genFHighSlope, "generate.filter.highslope",
      marks)
    tip("The roll-off in dB per octave above the cutoff (the gain is -3 dB at the cutoff). " &
      "A filter of N taps cannot roll off faster than its length allows.")
    discard number("Low-cut (Hz)", ui.genFLow, "generate.filter.low", marks)
    discard number("Low-cut slope (dB/oct)", ui.genFLowSlope, "generate.filter.lowslope", marks)
    tip("0 Hz switches a cut off.")
    warningText(t, lowCutNote(f, ui.genDt), "generate.filter.lowcutnote", marks)
  else:
    if combo("Family", $ui.genFFamily, "generate.filter.family", marks):
      for fam in RefFilterFamily:
        if igSelectable_Bool(($fam).cstring, fam == ui.genFFamily, 0, ImVec2_c(x: 0, y: 0)):
          ui.genFFamily = fam
        marks.mark("generate.filter.family " & $fam)
      igEndCombo()
    discard number("High-cut (Hz)", ui.genFHigh, "generate.filter.high", marks)
    discard number("High-cut order", ui.genFHighOrder, "generate.filter.highorder", marks)
    ui.genFHighOrder = round(ui.genFHighOrder)
    tip("The number of poles; the roll-off is 6 dB per octave for each. Up to 32.")
    discard number("Low-cut (Hz)", ui.genFLow, "generate.filter.low", marks)
    discard number("Low-cut order", ui.genFLowOrder, "generate.filter.loworder", marks)
    ui.genFLowOrder = round(ui.genFLowOrder)
    tip("0 Hz switches a cut off.")
    if ui.genFFamily == rfChebyshev:
      discard number("Ripple (dB)", ui.genFRipple, "generate.filter.ripple", marks)
      tip("The passband ripple; the cutoff is where the gain leaves it. From 0.001 to 12 dB.")
  # the bulk delay
  if ui.genFKind == rfLinear:
    if not ui.genFShiftTyped: ui.genFShift = float64(effectiveShift(f))
    if number("Delay (samples)", ui.genFShift, "generate.filter.shift", marks):
      ui.genFShiftTyped = true
      ui.genFShift = round(ui.genFShift)
    tip("The delay to back out, in whole samples. It is floor((taps - 1) / 2) from the " &
      "number of taps, until you type another value.")
    if ui.genFShiftTyped:
      igSameLine(0, -1)
      if igButton("Use (taps - 1) / 2", ImVec2_c(x: 0, y: 0)): ui.genFShiftTyped = false
      marks.mark("generate.filter.shiftcalc")
    warningText(t, evenTapsNote(f), "generate.filter.even", marks)
  else:
    if number("Delay (samples)", ui.genFShift, "generate.filter.shift", marks):
      ui.genFShift = round(ui.genFShift)
    tip("The recorder's bulk delay, which it backs out by moving the data earlier by this " &
      "many whole samples. Type the recorder's number: a minimum-phase filter's delay " &
      "depends on frequency, so only the recorder's own shift matches its data.")
    # a suggestion belongs to the settings it was computed for: never show an older one
    if ui.previewDelay == ui.previewDelay and ui.delayKey == settingsKey(ui.asked):
      let words = "Suggested: " & $(if ui.previewDelay >= 0: int(floor(ui.previewDelay + 0.5))
        else: -int(floor(-ui.previewDelay + 0.5))) & " (" &
        formatFloat(ui.previewDelay, ffDecimal, 2) & " samples over " & plainFieldText(ui.genF1) &
        "-" & plainFieldText(ui.genF2) & " Hz)"
      igTextUnformatted(words.cstring, nil)
      marks.mark("generate.filter.suggested")
      igSameLine(0, -1)
      if igButton("Use it", ImVec2_c(x: 0, y: 0)):
        ui.genFShift = float64(if ui.previewDelay >= 0: int(floor(ui.previewDelay + 0.5))
          else: -int(floor(-ui.previewDelay + 0.5)))
      marks.mark("generate.filter.usesuggested")
      tip("A suggestion only, from the filter you typed (the least-squares delay over the " &
        "sweep's band). It is not used unless you press this or type it.")
  warningText(t, topWarning(f, max(ui.genF1, ui.genF2)), "generate.filter.top", marks)

proc drawPlots(ui: var ReferencesUi; t: Theme; plotH: float32; facts: ExplainFacts;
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

proc followPreview(ui: var ReferencesUi; g: GeneratedReference; key, problem: string) =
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

proc followPilot(ui: var ReferencesUi; st: AppState; rule: PilotRule;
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

proc drawGenerate(ui: var ReferencesUi; st: AppState; t: Theme; marks: var Marks):
    ReferencesOutput =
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
  if combo("Source", (if ui.genSource == 0: SourceSweep else: SourceRecord), "generate.source",
      marks):
    for (n, label) in [(0, SourceSweep), (1, SourceRecord)]:
      if igSelectable_Bool(label.cstring, n == ui.genSource, 0, ImVec2_c(x: 0, y: 0)):
        ui.genSource = n
      marks.mark("generate.source " & $n)
    igEndCombo()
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
  igTextUnformatted("Name", nil)
  igSameLine(font * 12, -1)
  igSetNextItemWidth(-1)
  if ui.genName.len < 160: setBuf(ui.genName, "")
  discard igInputText("##gen.name", cast[cstring](addr ui.genName[0]), csize_t(ui.genName.len),
    0, nil, nil)
  marks.mark("generate.name")
  if ui.genSource == 0:
    igSeparatorText("Sweep")
    discard number("Start frequency (Hz)", ui.genF1, "generate.f1", marks)
    discard number("End frequency (Hz)", ui.genF2, "generate.f2", marks)
    discard number("Length (ms)", ui.genLength, "generate.length", marks)
    tip(lengthTip(ui.genLength, ui.genDt, true))
    discard number("Sample interval (ms)", ui.genDt, "generate.dt", marks)
    discard number("Amplitude", ui.genAmp, "generate.amplitude", marks)
    if combo("Type", lawTitle(ui.genLaw), "generate.law", marks):
      for law in ReferenceLaw:
        if igSelectable_Bool(lawTitle(law).cstring, law == ui.genLaw, 0, ImVec2_c(x: 0, y: 0)):
          ui.genLaw = law
        marks.mark("generate.law " & $law)
      igEndCombo()
    if ui.genLaw in {rlDbPerOctave, rlDbPerHz}:
      discard number("Boost (dB)", ui.genBoost, "generate.boost", marks)
    igSeparatorText("Taper")
    if combo("Shape", taperShapeTitle(ui.genShape), "generate.shape", marks,
        ImGui_ComboFlags_HeightLargest.cint):
      for shape in TaperShape:
        if igSelectable_Bool(taperShapeTitle(shape).cstring, shape == ui.genShape, 0,
            ImVec2_c(x: 0, y: 0)):
          ui.pickShape(shape)
        marks.mark("generate.shape " & $shape)
      igEndCombo()
    let paramLabel = taperParamLabel(ui.genShape)
    if paramLabel.len > 0:
      if ui.genParam.isNaN: ui.genParam = taperDefaultParam(ui.genShape)
      discard number(paramLabel, ui.genParam, "generate.param", marks)
      tip(case ui.genShape
        of tpKaiser: "Kaiser beta, from 0 to 50"
        of tpGaussian: "Gaussian sigma, in ramp lengths, above 0"
        of tpPower: "Power exponent, above 0; 1 is a linear ramp"
        else: "")
    discard number("Taper start (ms)", ui.genTaper0, "generate.taper0", marks)
    discard number("Taper end (ms)", ui.genTaper1, "generate.taper1", marks)
    igSeparatorText("Phase")
    discard number("Start phase (deg)", ui.genPhase, "generate.phase", marks)
    tip("Degrees. 180 reverses the polarity")
    ui.drawFilter(t, marks)
  else:
    igSeparatorText("From a record")
    let kind = if ui.pilotAux: "Auxiliary trace" else: "Trace of the record"
    if combo("Which trace", kind, "generate.record.kind", marks):
      for (aux, label) in [(true, "Auxiliary trace"), (false, "Trace of the record")]:
        if igSelectable_Bool(label.cstring, aux == ui.pilotAux, 0, ImVec2_c(x: 0, y: 0)):
          ui.pilotAux = aux
        marks.mark("generate.record.kind " & $aux)
      igEndCombo()
    tip("An auxiliary trace is counted among the record's auxiliary traces " &
      "(a time break, an aux reference, a monitor); on a vibrator record every trace is a " &
      "channel and the recorded reference is one of them. A trace of the record is counted " &
      "among all of its traces, in file order. Each record uses its own, by this rule.")
    discard number("Number (from 1)", ui.pilotN, "generate.record.n", marks)
    ui.pilotN = round(ui.pilotN)
    discard number("Start (ms)", ui.pilotStart, "generate.record.start", marks)
    discard number("Length (ms)", ui.pilotLength, "generate.record.length", marks)
    tip("The window from Start for Length, cut to the end of the trace. The whole " &
      "trace is filled in while a file is open. " &
      lengthTip(ui.pilotLength, st.shownIntervalMs, false))
    let phase = if ui.pilotPhase == 180: "180 degrees (polarity reversed)" else: "0 degrees"
    if combo("Phase", phase, "generate.record.phase", marks):
      for (deg, label) in [(0.0, "0 degrees"), (180.0, "180 degrees (polarity reversed)")]:
        if igSelectable_Bool(label.cstring, deg == ui.pilotPhase, 0, ImVec2_c(x: 0, y: 0)):
          ui.pilotPhase = deg
        marks.mark("generate.record.deg " & $int(deg))
      igEndCombo()
    tip("A recorded trace takes 0 or 180 degrees; 180 reverses its polarity, after the " &
      "trace is taken (as recorded, reversed when the trace is, never with a filter or the " &
      "plot's settings) and cut. A trace you also reversed on the plot is turned twice: back " &
      "as recorded.")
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
  igBeginDisabled(problem.len > 0)
  if igButton("Generate", ImVec2_c(x: 0, y: 0)) and problem.len == 0:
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
  igSameLine(0, -1)
  if igButton("Cancel", ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
  marks.mark("generate.cancel")
  igEndPopup()

proc thinPair(xs, ys: seq[float64]): (seq[float64], seq[float64]) =
  ## At most about 4000 points that keep every peak and notch (`extremeBins`).
  if ys.len <= 4000: return (xs, ys)
  let step = (ys.len + 1999) div 2000
  for (lo, hi) in extremeBins(ys, step):
    if lo >= 0:
      result[0].add xs[min(lo, xs.high)]
      result[1].add ys[lo]
      if hi != lo:
        result[0].add xs[min(hi, xs.high)]
        result[1].add ys[hi]

proc pilotLine(w: RefView): string =
  ## What a pilot of the record's window says of where it is from: its length and its start.
  "From " & (if w.record.len > 0: w.record else: "the record on show") & ", " &
    pilotWords(w.pilot.aux, w.pilot.trace) & ", " & msWords(w.pilot.spanMs) & " ms from " &
    msWords(w.pilot.startMs) & " ms" &
    (if w.pilot.phaseDeg == 180: ", 180 deg phase" else: "") & ". Another record has its own."

proc drawRefViews*(ui: var ReferencesUi; st: AppState; t: Theme; scale: float32;
    marks: var Marks): seq[Command] =
  ## Each reference opened with View, in its own dockable window. The file
  ## under QC is not touched.
  var ids: seq[int] = @[]
  for w in st.refViews:
    ids.add w.id
    placeNext(w.id + 8, (640'f32, 720'f32), scale)
    var open = true
    let title = IconReference & "  Reference: " & w.name & "###refview-" & $w.id
    if igBegin(title.cstring, addr open, 0):
      marks.markWindow("reference.view")
      if w.gone:
        igTextWrapped("%s", w.note.cstring)
        marks.mark("reference.view.gone")
      elif w.waiting:
        igTextUnformatted("Reading...", nil)
      elif w.note.len > 0 and w.ys.len == 0:
        if w.pilot.trace > 0:
          igTextWrapped("%s", pilotLine(w).cstring)
          marks.mark("reference.view.record")
        igTextWrapped("%s", w.note.cstring)
        marks.mark("reference.view.note")
      else:
        if w.pilot.trace > 0:
          igTextWrapped("%s", pilotLine(w).cstring)
          marks.mark("reference.view.record")
          if w.pilotTrace >= 0 and igButton("Store this cut as a fixed reference",
              ImVec2_c(x: 0, y: 0)):
            ui.fixed.openStore(w.pilotTrace, w.name & " (" & w.record & ")", w.pilotFrom,
              w.pilotTo, (if w.dtMs > 0: int(round(w.pilotTraceMs / w.dtMs)) else: 0), w.dtMs,
              false, w.pilot.phaseDeg)
          marks.mark("reference.view.fix")
          tip("Saves this record's cut as an ordinary stored waveform, as the " &
            "rule gives it for this record: the recorded trace, reversed when the " &
            "trace is, the cut, and the rule's phase. No filter, nothing of the plot's.")
        if w.pilotNote.len > 0:
          igTextWrapped("%s", ("From the record: " & w.pilotNote).cstring)
          marks.mark("reference.view.recordnote")
        var uis = ui.viewPlots.getOrDefault(w.id)
        let ink = t.roles[rlAccent]
        if uis.rev != w.revision + 1 or uis.ys.len != w.ys.len:
          uis.rev = w.revision + 1
          uis.ys = newSeq[float32](w.ys.len)
          for i, v in w.ys: uis.ys[i] = float32(v)
        let dt = if w.dtMs > 0: w.dtMs else: 1.0
        let env = columnEnvelope(uis.ys, w.fromMs, dt, 1024)
        var time = CurvePlot(xLabel: "Time (ms)", xUnit: "ms", yLabel: "Amplitude",
          xs: env.xs, curves: @[Curve(name: w.name, colour: ink, ys: env.ys)], legend: false,
          roomRight: true)
        if uis.ys.len > 1:
          time.dense = DenseSignal(values: cast[ptr UncheckedArray[float32]](addr uis.ys[0]),
            count: uis.ys.len, x0: w.fromMs, dx: dt)
        let ot = curves.drawCurvePlot(uis.time, "reference.view.time", time, t,
          ImVec2_c(x: -1, y: igGetFontSize() * 12), $w.revision, marks)
        let mark = "reference.view " & $w.id & "."
        marks.markRect(mark & "signal", ot.plotPos,
          ImVec2_c(x: ot.plotPos.x + ot.plotSize.x, y: ot.plotPos.y + ot.plotSize.y))
        explainMenu("reference.view.explain", ot.plotPos, t, marks,
          explain(pkReferenceSignal, refViewFacts(w)))
        let (hx, hy) = thinPair(w.hz, w.amps)
        var spec = CurvePlot(xLabel: "Frequency (Hz)", xUnit: "Hz", yLabel: "Amplitude",
          xs: hx, curves: @[Curve(name: "amplitude", colour: ink, ys: hy)], legend: false,
          roomRight: true)
        if hy.len == 0: spec.note = "No spectrum."
        let os = curves.drawCurvePlot(uis.spec, "reference.view.spectrum", spec, t,
          ImVec2_c(x: -1, y: igGetFontSize() * 12), "s" & $w.revision, marks)
        marks.markRect(mark & "spectrum", os.plotPos,
          ImVec2_c(x: os.plotPos.x + os.plotSize.x, y: os.plotPos.y + os.plotSize.y))
        explainMenu("reference.view.explain 2", os.plotPos, t, marks,
          explain(pkReferenceSpectrum, refViewFacts(w)))
        ui.viewPlots[w.id] = uis
    igEnd()
    if not open: result.add Command(kind: ckCloseRefView, refWindow: w.id)
  var gone: seq[int] = @[]
  for id in ui.viewPlots.keys:
    if id notin ids: gone.add id
  for id in gone: ui.viewPlots.del id

func generateExplain*(ui: ReferencesUi): GenerateExplain {.inline.} =
  ## The Generate dialog's preview explanations from the last frame.
  ui.previewExplain

proc drawOverwrite(ui: var ReferencesUi; st: AppState; marks: var Marks): seq[Command] =
  ## Asks, when a store or generate from a window met an archive index that
  ## cannot be read or is damaged, whether to overwrite it. "Overwrite index"
  ## sends that command again, overwriting; Cancel changes nothing.
  const id = "Reference index###reference-index-overwrite"
  if st.indexAskSerial != ui.askSeen:
    ui.askSeen = st.indexAskSerial
    ui.overwrite = st.indexAsked
    ui.overwriteWhy = st.indexAskReason
    igOpenPopup_Str(id.cstring, 0)
  centreModal(id)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 30, y: 0),
    ImVec2_c(x: igGetFontSize() * 40, y: 4000), nil, nil)
  if not igBeginPopupModal(id.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint): return
  marks.markWindow("references.overwrite")
  let name = if ui.overwrite.kind == ckStoreReference: ui.overwrite.refStore.name.strip
             else: ui.overwrite.refGenerate.name.strip
  igTextWrapped("%s", "The reference archive's index cannot be read:".cstring)
  igTextWrapped("%s", ui.overwriteWhy.cstring)
  igTextWrapped("%s", ("Overwrite index starts a new index holding \"" & name &
    "\" alone. The references the old index listed leave the archive; their files " &
    "stay in the folder, and the old index is kept as index.nif.damaged.").cstring)
  if igButton("Overwrite index", ImVec2_c(x: 0, y: 0)):
    var again = ui.overwrite
    again.overwriteIndex = true
    result.add again
    igCloseCurrentPopup()
  marks.mark("references.overwrite.overwrite")
  igSameLine(0, -1)
  if igButton("Cancel", ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
  marks.mark("references.overwrite.cancel")
  igEndPopup()

proc drawReferences*(ui: var ReferencesUi; title: string; st: AppState; t: Theme;
    marks: var Marks): ReferencesOutput =
  ## The archive window, the Generate dialog, and the question a broken archive
  ## index asks.
  result = ui.archive.drawArchive(title, st, t, marks)
  let gen = ui.drawGenerate(st, t, marks)
  result.commands.add gen.commands
  result.commands.add drawStore(ui.fixed, st, t, marks)
  result.commands.add ui.drawOverwrite(st, marks)
