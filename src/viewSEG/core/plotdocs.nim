## The words of the analysis windows' controls and their named reads.
## One table per window gives each control's label and tooltip to the window that draws it and,
## with the value, availability and the command that sets it, to the agent. A row's ID carries
## the window's ID: "envelope.3.against". Reset and Freeze are one label and one tooltip for
## every plot window; the window kinds that have no table of their own draw them from here too.

import std/[math, strutils]
import colourmaps, command, optiondocs, phasepicture, phaseshow, plotoptions, spectrumdocs, state,
    vibjudge
from units import sensible
export optiondocs.ResetLabel

const
  ResetTip* = resetTip("this kind of plot", "a new window of this kind")
    ## Tooltip of Reset options: this kind's built-in options, then what a new window opens with.
  DensityFloorWords* = OptionDoc(id: "floor", label: "floor", unit: "dB",
    explain: "The lowest dB drawn: the colour map's low end (0 dB is the largest amplitude)")
    ## The floor control shared by the density plots.
  DensityMapWords* = OptionDoc(id: "map", label: "Colour map",
    explain: "The colour map, as density's")
    ## The colour map selector shared by the density plots.
  PhaseLabel* = "Phase:" ## The label of a Phase drop-down.
  PhaseAgainstTips*: array[PhaseAgainst, string] = [
    paReference: "The trace's instantaneous phase minus the project's reference's, in " &
      "degrees, against time: 0 where the two keep step. Needs the project's reference, " &
      "chosen in References",
    paSelf: "The trace's own instantaneous phase: it turns once per cycle, so it only shows " &
      "the frequency"]
    ## What each choice of an envelope window's Phase draws.

func boxNumber*(value: float64): string =
  ## A box's number as the input boxes show it: nine significant digits, no trailing zeros.
  result = formatFloat(value, ffDefault, 9)
  result.trimZeros()

func colourMapWords*(): string =
  ## The colour maps `plotParams` takes, quoted and in enum order: `"grey", "viridis" or "x"`.
  var names: seq[string]
  for m in ColourMap: names.add "\"" & $m & "\""
  result = names[0 ..< ^1].join(", ") & " or " & names[^1]

func plotChange*(w: AnalysisWindow; args: string): string =
  ## The `plot display` command that sets a control of window `w`, as docs/agent-control.md
  ## spells it; `args` names the fields it takes.
  "command \"" & $ckPlotDisplay & "\": plot (the window's id: " & $w.id & "), " & args &
    ". Requires change."

func builtinWords*(view: AnalysisView): string =
  ## The built-in values Reset options puts back for kind `view`, as the `plotParams` fields
  ## that hold them.
  let b = builtin(view, AnalysisParams())
  case view
  of avSpectrogram:
    "windowMs " & boxNumber(b.windowMs) & ", overlap " & boxNumber(b.overlap) & ", floorDb " &
      boxNumber(b.floorDb) & ", colourMap \"" & $b.colourMap & "\""
  of avEnvelope:
    "phaseAgainst \"" & $b.phaseAgainst & "\", phaseShow \"" & $b.phaseShow & "\""
  of avPhase:
    "phaseWithinDb " & boxNumber(b.phaseWithinDb) & ", phasePicture \"" & $b.phasePicture & "\""
  of avCorrelation:
    "maxLagMs " & boxNumber(b.maxLagMs) & ", phaseShow \"" & $b.phaseShow & "\""
  of avFk:
    "floorDb " & boxNumber(b.floorDb) & ", colourMap \"" & $b.colourMap & "\", fkRaw " & $b.fkRaw
  of avVibrator:
    func num(x: float64): string = (if x.isNaN: "null" else: boxNumber(x))
    "harmonics " & $b.harmonics & ", phaseShow \"" & $b.phaseShow & "\", details " &
      $b.details & ", reactionMassKg " & num(b.reactionMassKg) & ", baseplateMassKg " &
      num(b.baseplateMassKg) & ", qcWindowMs " & num(b.qcWindowMs) & ", targetPct " &
      num(b.targetPct) & ", forceHundredPct " & num(b.forceHundredPct) &
      ", forceHundredWeighted " & num(b.forceHundredWeighted) & ", qc {avgPhaseDeg " &
      num(b.qc.avgPhaseDeg) & ", peakPhaseDeg " & num(b.qc.peakPhaseDeg) &
      ", avgDistortionPct " & num(b.qc.avgDistortionPct) & ", peakDistortionPct " &
      num(b.qc.peakDistortionPct) & ", avgForcePct " & num(b.qc.avgForcePct) &
      ", peakForcePct " & num(b.qc.peakForcePct) & ", sweepMatchPct " &
      num(b.qc.sweepMatchPct) & ", sweepDelaySamples " & num(b.qc.sweepDelaySamples) &
      "}; the typed top frequencies are cleared"
  else: ""

func resetRow*(id: string; view: AnalysisView): OptionDoc =
  ## Reset options of window `id`'s kind: it has no command, so the row says what to set.
  OptionDoc(id: id & ".reset", label: ResetLabel, explain: ResetTip, available: true,
    refused: "No reset command. Use `plot display` to set the `plotParams` fields to the " &
    "built-in values: " & builtinWords(view))

func onOff(on: bool): string = (if on: "on" else: "off")

func freezeRow*(id: string; w: AnalysisWindow): OptionDoc =
  ## The Freeze pin of window `w`; `id` is the row's id.
  OptionDoc(id: id & ".freeze", label: FreezeLabel, explain: FreezeTip, available: true,
    value: onOff(w.frozen), change: w.plotChange("plotFrozen (true or false)"))

const OwnReferenceTip = "The record's trace with the vibrator reference code (21), whole, as " &
  "the reference" # the record button's tip where it is the only reference offered

func fileReferenceRow*(st: AppState; w: AnalysisWindow; kind: string; allowed: bool;
    notAllowed: string): OptionDoc =
  ## The button that measures against the record's own reference trace instead of the
  ## project's (and back), for a correlation or an envelope window `w` of `kind`. `allowed`
  ## says whether the window's other choices leave it drawn, and `notAllowed` is why not.
  ## The record button's label names the reference type for a trace from an open file.
  ## An allowed row with no record gives the window's selection prompt. For a searched
  ## record without a reference the reason names the traces searched.
  result = OptionDoc(id: kind & "." & $w.id & ".filereference",
    label: "Use this record's reference", explain: OwnReferenceTip & ", instead of the " &
    "project's reference; the same button goes back")
  let plot = st.findPlot(w.id)
  let held = plot >= 0 and st.hasFileReference(plot)
  result.value = onOff(w.params.fileReference)
  result.available = allowed and (w.params.fileReference or held)
  if w.params.fileReference: result.label = "Use the project's reference"
  elif plot >= 0: result.label = "Use this record's " & st.vibRefNoun(w)
  if not result.available:
    if not allowed:
      result.whyNot = notAllowed
    else:
      result.whyNot = st.noFileReference(plot)
      if result.whyNot.len == 0:
        result.whyNot = awaitingWords(w.view)
  result.change = w.plotChange("plotParams (fileReference: true or false)")

type
  EnvelopeOption* = enum ## A control of an Envelope window, in draw order.
    eoPhase
    eoShow
    eoReference
    eoFileReference
    eoReset
    eoFreeze

const EnvelopeWords: array[EnvelopeOption, OptionDoc] = [
  eoPhase: OptionDoc(id: "against", label: PhaseLabel),
  eoShow: OptionDoc(id: "show", label: PhaseLabel, explain: PhaseShowTip),
  eoReference: OptionDoc(id: "reference", label: "Reference",
    explain: "The reference the phase is measured against: the project's (chosen in " &
      "References) or this record's own"),
  eoFileReference: OptionDoc(id: "filereference"),
  eoReset: OptionDoc(id: "reset", label: ResetLabel, explain: ResetTip),
  eoFreeze: OptionDoc(id: "freeze", label: FreezeLabel, explain: FreezeTip)]

func referenceText*(w: AnalysisWindow): string =
  ## What a correlation or envelope window says it draws against: the record's own reference
  ## (its kind, record and trace) or the project's, as chosen for the displayed answer.
  if w.result.fileReference: w.reference else: ProjectReferencePrefix & w.reference

func envelopeRow*(st: AppState; w: AnalysisWindow; option: EnvelopeOption): OptionDoc =
  ## The control as drawn for Envelope window `w`, with its value, availability and command.
  ## The reference row reads the shown answer, whether or not a newer one is awaited. Its
  ## `whyNot` is `notUsed` when that answer did not use the reference, else the answer's
  ## problem when it drew nothing, else `ChooseReference` when an answer is in and names no
  ## reference. It is empty when available, or while the first answer is awaited.
  let prefix = "envelope." & $w.id
  let againstReference = w.params.phaseAgainst == paReference
  case option
  of eoReset: result = resetRow(prefix, avEnvelope)
  of eoFreeze: result = freezeRow(prefix, w)
  of eoFileReference:
    result = st.fileReferenceRow(w, "envelope", againstReference, "Phase is not against " &
      "the reference")
  else:
    result = EnvelopeWords[option]
    result.id = prefix & "." & result.id
    result.available = true
    case option
    of eoPhase:
      result.value = $w.params.phaseAgainst
      result.explain = PhaseAgainstTips[w.params.phaseAgainst]
      result.change = w.plotChange("plotParams (phaseAgainst: \"" & $paReference &
        "\" or \"" & $paSelf & "\")")
    of eoShow:
      result.value = $w.params.phaseShow
      result.available = againstReference
      if not againstReference: result.whyNot = "Phase is not against the reference"
      result.change = w.plotChange("plotParams (phaseShow: \"" & $psAbsolute & "\" or \"" &
        $psSigned & "\")")
    else:
      # the shown answer, whether or not a newer one is awaited
      let notUsed = w.result.notUsed
      result.value = if w.reference.len > 0: w.referenceText else: ""
      if notUsed.len > 0:
        result.available = false
        result.whyNot = notUsed
      elif w.result.problem.len > 0 and w.result.plots.len == 0:
        result.available = false
        result.whyNot = w.result.problem
      elif w.reference.len > 0:
        result.available = true
      elif w.result.gen > 0 or not w.waiting:
        result.available = false
        result.whyNot = ChooseReference
      else:
        result.available = false
      result.refused = "Choose the project's reference with `select reference`; this row " &
        "only reads it"

func envelopeDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Envelope window, in window order.
  for w in st.plots:
    if w.view == avEnvelope:
      for option in EnvelopeOption:
        result.add st.envelopeRow(w, option)

type
  PhaseOption* = enum ## A control of a Phase window, in draw order.
    phWithin
    phPicture
    phReset
    phFreeze

const PhaseWords: array[PhaseOption, OptionDoc] = [
  phWithin: OptionDoc(id: "within", label: "Phase where within", unit: "dB of the peak",
    explain: "The phase is drawn where the amplitude is within this many dB of its peak: " &
      "elsewhere it is noise"),
  phPicture: OptionDoc(id: "picture", label: PhaseLabel),
  phReset: OptionDoc(id: "reset", label: ResetLabel, explain: ResetTip),
  phFreeze: OptionDoc(id: "freeze", label: FreezeLabel, explain: FreezeTip)]

func phaseWords*(option: PhaseOption): OptionDoc {.inline.} =
  ## The label, unit and tooltip of a Phase window's box as drawn, without its value.
  PhaseWords[option]

func phaseRow*(w: AnalysisWindow; option: PhaseOption): OptionDoc =
  ## The control as drawn for Phase window `w`, with its value and command.
  let prefix = "phase." & $w.id
  case option
  of phReset: result = resetRow(prefix, avPhase)
  of phFreeze: result = freezeRow(prefix, w)
  else:
    result = PhaseWords[option]
    result.id = prefix & "." & result.id
    result.available = true
    if option == phWithin:
      result.value = boxNumber(w.params.phaseWithinDb)
      result.change = w.plotChange("plotParams (phaseWithinDb: " & PhaseWithinRange.words & ")")
    else:
      var pictures: seq[string]
      for v in PhasePicture: pictures.add "\"" & $v & "\""
      result.value = $w.params.phasePicture
      result.explain = phasePictureTip(w.params.phasePicture)
      result.change = w.plotChange("plotParams (phasePicture: " &
        pictures[0 ..< ^1].join(", ") & " or " & pictures[^1] & ")")

func phaseDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Phase window, in window order.
  for w in st.plots:
    if w.view == avPhase:
      for option in PhaseOption:
        result.add w.phaseRow(option)

type
  CorrelationOption* = enum ## A control of a Correlation window, in draw order.
    cwReference
    cwReferences
    cwFileReference
    cwLags
    cwShow
    cwReset
    cwFreeze

const CorrelationWords: array[CorrelationOption, OptionDoc] = [
  cwReference: OptionDoc(id: "reference", label: "Reference",
    explain: "The reference the traces are correlated against: the project's (chosen in " &
      "References) or this record's own"),
  cwReferences: OptionDoc(id: "references", label: "References",
    explain: "Open References, where the project's reference is chosen",
    refused: "The button opens the References window. Choose the project's reference with " &
      "`select reference`"),
  cwFileReference: OptionDoc(id: "filereference"),
  cwLags: OptionDoc(id: "lags", label: "lags ±", unit: "ms",
    explain: "The lags shown either side of 0, ms"),
  cwShow: OptionDoc(id: "show", label: PhaseLabel, explain: PhaseShowTip),
  cwReset: OptionDoc(id: "reset"),
  cwFreeze: OptionDoc(id: "freeze")]

func correlationWords*(option: CorrelationOption): OptionDoc {.inline.} =
  ## The label, unit and tooltip of a Correlation window's control as drawn, without its value.
  ## Reset options, Freeze and the record's-reference button hold only their ids here: their
  ## words come with `correlationRow`.
  CorrelationWords[option]

func showsReferenceProblem*(w: AnalysisWindow): bool =
  ## The correlation error area is up: the shown answer has a reference problem and no
  ## plot, whether or not a newer answer is awaited.
  w.view == avCorrelation and w.result.problem.len > 0 and w.result.plots.len == 0 and
    w.result.image.isEmpty

func correlationRow*(st: AppState; w: AnalysisWindow; option: CorrelationOption): OptionDoc =
  ## The control as drawn for Correlation window `w`, with its value, availability and command.
  ## While the window shows a reference problem and no plot, the reference row is not
  ## available and its `whyNot` is that problem, the answer's own value.
  let prefix = "correlation." & $w.id
  case option
  of cwReset: result = resetRow(prefix, avCorrelation)
  of cwFreeze: result = freezeRow(prefix, w)
  of cwFileReference: result = st.fileReferenceRow(w, "correlation", true, "")
  else:
    result = CorrelationWords[option]
    result.id = prefix & "." & result.id
    result.available = true
    case option
    of cwReference:
      if w.reference.len > 0: result.value = w.referenceText
      elif w.result.problem == NoReferenceChosen:
        result.value = ProjectReferencePrefix & "none"
      if w.showsReferenceProblem:
        (result.available, result.whyNot) = (false, w.result.problem)
      elif w.reference.len == 0: result.available = false
      result.refused = "Choose the project's reference with `select reference`; this row " &
        "only reads it"
    of cwLags:
      result.value = boxNumber(w.params.maxLagMs)
      result.change = w.plotChange("plotParams (maxLagMs: " & LagMsRange.words & ")")
    of cwShow:
      result.value = $w.params.phaseShow
      result.change = w.plotChange("plotParams (phaseShow: \"" & $psAbsolute & "\" or \"" &
        $psSigned & "\")")
    else: discard

func showsAreaRecord*(st: AppState; w: AnalysisWindow): bool =
  ## The error area's record button: the record has its own reference, and it is not on.
  let at = st.findPlot(w.id)
  w.showsReferenceProblem and not w.params.fileReference and at >= 0 and st.hasFileReference(at)

func correlationAreaReferences*(w: AnalysisWindow): OptionDoc =
  ## The error area's References button, after Freeze, while that problem is shown: the bar's
  ## References row (`cwReferences`) under the id `references.area`.
  result = CorrelationWords[cwReferences]
  result.id = "correlation." & $w.id & "." & result.id & ".area"
  result.available = true

func correlationAreaRecord*(st: AppState; w: AnalysisWindow): OptionDoc =
  ## The error area's record button: the bar's row (`cwFileReference`) under the id
  ## `filereference.area`, with the shorter tip the area draws (there is nothing to go back to).
  result = st.correlationRow(w, cwFileReference)
  result.id.add ".area"
  result.explain = OwnReferenceTip

func correlationDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Correlation window, in window order.
  for w in st.plots:
    if w.view == avCorrelation:
      for option in CorrelationOption:
        result.add st.correlationRow(w, option)
      if w.showsReferenceProblem:
        result.add correlationAreaReferences(w)
        if st.showsAreaRecord(w): result.add st.correlationAreaRecord(w)

type
  FkOption* = enum ## An F-K control, in draw order.
    fkoFrom
    fkoTo
    fkoFloor
    fkoMap
    fkoRaw
    fkoReset
    fkoFreeze

const FkWords: array[FkOption, OptionDoc] = [
  fkoFrom: OptionDoc(id: "from", label: "From", unit: "ms",
    explain: "The box's first time, ms (empty: the traces' start)"),
  fkoTo: OptionDoc(id: "to", label: "to", unit: "ms",
    explain: "The box's last time, ms (empty: the traces' end)"),
  fkoFloor: DensityFloorWords,
  fkoMap: DensityMapWords,
  fkoRaw: OptionDoc(id: "raw", label: "Raw", explain: "On: the traces as recorded. Off: " &
    "through the Seismic window's filters, so the effect of a filter shows"),
  fkoReset: OptionDoc(id: "reset", label: ResetLabel, explain: ResetTip),
  fkoFreeze: OptionDoc(id: "freeze", label: FreezeLabel, explain: FreezeTip)]

func fkWords*(option: FkOption): OptionDoc {.inline.} =
  ## The label, unit and tooltip of an F-K control, without its window's value.
  FkWords[option]

func fkRow(w: AnalysisWindow; option: FkOption): OptionDoc =
  let prefix = "fk." & $w.id
  result = fkWords(option)
  result.id = prefix & "." & result.id
  result.available = true
  case option
  of fkoFrom:
    result.value = sensible(w.params.fkFromMs)
    result.change = w.plotChange("plotParams (fkFromMs: " & TimeMsRange.words &
      ", or null for the traces' start)")
  of fkoTo:
    result.value = sensible(w.params.fkToMs)
    result.change = w.plotChange("plotParams (fkToMs: " & TimeMsRange.words &
      ", or null for the traces' end)")
  of fkoFloor:
    result.value = boxNumber(w.params.floorDb)
    result.change = w.plotChange("plotParams (floorDb: " & FloorDbRange.words & ")")
  of fkoMap:
    result.value = $w.params.colourMap
    result.change = w.plotChange("plotParams (colourMap: " & colourMapWords() & ")")
  of fkoRaw:
    result.value = onOff(w.params.fkRaw)
    result.change = w.plotChange("plotParams (fkRaw: true or false)")
  of fkoReset: result = resetRow(prefix, avFk)
  of fkoFreeze: result = freezeRow(prefix, w)

func fkDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open F-K window, in window order.
  for w in st.plots:
    if w.view == avFk:
      for option in FkOption:
        result.add w.fkRow(option)
