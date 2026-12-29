## The words of the Vibrator analysis window's controls and its named read
## (`vibratorOptions`). One table gives each control's label and tooltip to the window that
## draws it and, with the value, availability and the command that sets it, to the agent. A
## row's ID carries the window's ID: "vibrator.3.roles". The window shares Freeze with the
## other analysis windows (`plotdocs`); its own controls are here.
##
## A tooltip that names the file (the Roles button's, the Details button's) is made by
## `vibTip` from the window and the state, so the window and the read say the same words.

import std/[math, sequtils, strutils]
import agentlevel, analysis, optiondocs, phaseshow, plotdocs, plotoptions, spectrumdocs,
  state, units
from flows/plots import vibSourceFile
from vibfolderconf import ChooseArchived, NeedLimit
from vibfolderqc import FolderRow
from vibanalysis import shownHundredProblem

const
  SignatureChannels* = "from the controller's channels (trace codes)"
    ## Said where a signature file's roles cannot be chosen: its channels are named by its codes.
  ProjectRefTip* = "What the unit was meant to sweep: the phase, frequency and force are " &
    "measured against the project's chosen reference. The recorded trace is then " &
    "measured against it too (Ref (recorded))"
    ## The Ref combo's project entry, as the window draws it.
  FileRefTip* = "The record's trace with trace identification code 21 (vibrator reference): " &
    "Ref, measured on its own, not against the project's reference"
    ## The Ref combo's file entry, as the window draws it.
  SignatureMassPolarity* = "This file's ground force is reversed in the GF row. Its mass and " &
    "baseplate stay as recorded: they are channels of that same force"
    ## Why a signature file's M and B polarity cannot be chosen, and where to reverse instead:
    ## the tooltip of the greyed boxes, and the rows' reason.
  BaseplateAutomatic* = "Automatic, chosen in the M row, decides M and B together from the " &
    "force they make. Choose as recorded or reversed there to set B's own"
    ## Why B's polarity cannot be chosen while M's is Automatic: the tooltip of the greyed box,
    ## and the row's reason.
  ControllerSetFinding = "The controller's QC report follows set A (probable) and this " &
    "window judges set B: choose set A in the settings wheel to compare like with like"
    # The finding when the controller's QC follows set A and the window judges set B.
  RolesLinkTip* = "Open the roles, at the ground force: its polarity is chosen there. " &
    "Remembered for this file layout (in the project when one is open, else in your settings)"
    ## The polarity line's Roles... button, as the window draws it.
  RolesLinkWhy = "Shown when a signature file's ground force is opposite the reference, " &
    "or reversed, and the window has a verdict"
    # Why Roles... is not available: the window is not drawing the button.
  RolesLinkRefused = "A button that opens the roles at the ground force: no command opens " &
    "them there"
    # Roles... has no command.
  AdvancedNote* = "Only if you know the electronics' calibration: it shows forces in " &
    "pounds-force (newtons with the Units setting), and then the 100 % force box above is " &
    "in that unit too. Leave it empty and use 100 % force with Set from this sweep."
    ## The Advanced heading's note, as the window draws it.
  AdvancedWhy* = "Only a signature file opens the force scale" ## Why Advanced is disabled.
  ForceScaleWhy* = "Only a signature file has a force scale" ## Disabled force scale.
  HoldDownLabel = "Hold-down"
  BaseplateJobLabel = "Baseplate"
  ReactionJobLabel = "Reaction mass"
  JobWeightsHint = "Job weights, kilograms. Compared with each file's header and never " &
    "applied. Empty: not set."
    # A job-weight box's tooltip when a project can store it.
  NeedProjectWeights* = "A project is needed to store the job weights." ## Disabled weight box.
  JobWeightsWhy* = "Only a signature file has job weights" ## Disabled Job weights.

type
  VibOption* = enum  ## A control of a Vibrator analysis window, in draw order.
    voRolesLink      ## Roles... on the polarity line
    voRoles          ## the Roles button
    voLimits         ## the Limits... button
    voDetails        ## the Details button
    voSettings       ## the settings wheel
    voFreeze         ## the Freeze pin
    voRef            ## the Ref role's trace
    voRolesFromCodes ## Roles from the codes
    voGroundForce    ## the GF role's trace
    voGfPolarity     ## the ground force's polarity
    voMass           ## the M role's trace
    voMPolarity      ## M's polarity, and Automatic for M and B
    voBaseplate      ## the B role's trace
    voBPolarity      ## B's polarity
    voSwap           ## Swap mass and baseplate

const VibWords: array[VibOption, OptionDoc] = [
  voRolesLink: OptionDoc(id: "roles.link", label: "Roles...", explain: RolesLinkTip),
  voRoles: OptionDoc(id: "roles", label: "Roles"),
  voLimits: OptionDoc(id: "limits", label: "Limits...",
    explain: "Limits...: the limits of the verdict, and the length of the windows they are " &
      "judged in"),
  voDetails: OptionDoc(id: "details", label: "Details"),
  voSettings: OptionDoc(id: "settings", label: "Settings"),
  voFreeze: OptionDoc(id: "freeze", label: FreezeLabel, explain: FreezeTip),
  voRef: OptionDoc(id: "role.ref", label: "Ref",
    explain: "Ref: the phase origin. It is the project's reference when that is in use. " &
      "Otherwise it is the recorded reference, or the aux reference"),
  voRolesFromCodes: OptionDoc(id: "roles.codes", label: "Roles from the codes",
    explain: "Ref is as recorded. This button: the roles as the traces' identification " &
      "codes give them, and the choice remembered for this file layout forgotten"),
  voGroundForce: OptionDoc(id: "role.gf", label: "GF",
    explain: "The ground force, as recorded"),
  voGfPolarity: OptionDoc(id: "polarity.gf", label: "GF polarity",
    explain: "Reversed: times -1, for this analysis only: the samples and the file stay as " &
      "recorded. Remembered for this file layout. Automatic (not for a signature file): " &
      "reversed when its mean phase to Ref is past ±90° (wiring)"),
  voMass: OptionDoc(id: "role.m", label: "M",
    explain: "The reaction mass's acceleration"),
  voMPolarity: OptionDoc(id: "polarity.m", label: "M polarity",
    explain: "Reversed: the mass's trace times -1, for this analysis only (an accelerometer " &
      "wired the other way round). Automatic is M's and B's together: it is decided from " &
      "the force they make, and needs both and both masses"),
  voBaseplate: OptionDoc(id: "role.b", label: "B",
    explain: "The baseplate's acceleration"),
  voBPolarity: OptionDoc(id: "polarity.b", label: "B polarity",
    explain: "Reversed: the baseplate's trace times -1, for this analysis only (an " &
      "accelerometer wired the other way round). Automatic is chosen in the M row, for both"),
  voSwap: OptionDoc(id: "swap", label: "Swap mass and baseplate",
    explain: "The mass takes the baseplate's trace and polarity, and the baseplate the " &
      "mass's. Remembered for files of this layout (the record's trace count " &
      "and codes), in the project when one is open")]

func vibWords*(option: VibOption): OptionDoc {.inline.} =
  ## The label and tooltip of a Vibrator window control, without its window's value. The
  ## Roles, Details and Settings tooltips name the file: `vibTip` makes them.
  VibWords[option]

func broken*(text: string; cols = 70): string =
  ## Inserts line breaks in `text` at word boundaries near `cols` bytes per line.
  var width = 0
  for word in text.splitWhitespace:
    if width > 0 and width + 1 + word.len > cols:
      result.add '\n'
      width = 0
    elif width > 0:
      result.add ' '
      inc width
    result.add word
    width += word.len

func vibJudged*(r: AnalysisResult): bool =
  ## Whether a Vibrator window's answer `r` holds a verdict: no problem, and QC rows or a
  ## reference whose delay fails. The window draws its verdict, its polarity line and its
  ## findings only then, and the rows that tell of them follow the same condition.
  r.problem.len == 0 and (r.qc.rows.len > 0 or r.qc.plan.delayFails)

func vibHow(st: AppState; w: AnalysisWindow): string =
  ## What window `w`'s numbers are measured against and what they are, in words: the end of the
  ## Roles tooltip. "" while the window has no verdict to say it for.
  let r = w.result
  if r.vibJudged:
    result = (if r.against.len > 0: r.against & ". " else: "") &
      (if r.note.len > 0: shownNote(r.note, w.params.reactionMassKg, w.params.baseplateMassKg,
        st.settings.units) else: "")

func vibTip*(st: AppState; w: AnalysisWindow; option: VibOption): string =
  ## The tooltip of `option` in window `w`: the table's words, with what names the file.
  ## Details names the reference type when the window has a trace from an open file.
  let planeAt = st.findPlot(w.id)
  let forceNote = st.vibForceNote(planeAt)
  case option
  of voRoles:
    let how = st.vibHow(w)
    result = (if planeAt >= 0: st.vibRolesLine(w).broken & "\n" else: "") &
      "Roles: which trace is Ref, GF, M and B, their polarity (the one place to reverse the " &
      "ground force), and the project's reference" &
      (if forceNote.len > 0: "\n" & forceNote.broken else: "") &
      (if how.len > 0: "\n" & how.broken else: "")
  of voDetails:
    result = "Details" & (if w.params.details: " (on)" else: " (off)") & ": off, the judged " &
      "signal alone, one force plot, the limits table.\nOn, the other ground force, M and B, " &
      st.vibRefWords(w) & " and the harmonics too, and a table of every signal"
  of voSettings:
    result = "Settings: the ground force judged, harmonics, phase picture and top " &
      "frequency" & (if forceNote.len == 0: ", the masses" else: "") &
      ", the force" & (if st.vibSignature(planeAt) == sgVib:
      ", the accelerometer set, the header's weights" else: "") & ", and " & ResetLabel
  else: result = VibWords[option].explain

func chosenProjectName*(st: AppState): string
func refShown*(projectName: string; projectReference: bool; reference, fileRefPlace: int;
  fileNoun: string; names: openArray[string]): string
proc vibFindingLines*(st: AppState; w: AnalysisWindow; planeAt: int;
  weights: FleetWeights): seq[string]
func settingsWheelTip*(base: string; findings: seq[string]): string

func roleChange(w: AnalysisWindow; what: string): string =
  w.plotChange("plotParams (roles: {" & what & "})")

proc vibRow(st: AppState; w: AnalysisWindow; option: VibOption): OptionDoc =
  ## The control as drawn for Vibrator window `w`, with its value, availability and command.
  ## The roles of a signature file are named by its codes, so they are not available and
  ## say so. The ground force's rows of a window with no analysis (a `.vib` with no ground
  ## force is not judged) give the analysis's own `problem` as `whyNot`.
  let prefix = "vibrator." & $w.id
  let planeAt = st.findPlot(w.id)
  let signature = st.vibForceNote(planeAt).len > 0
  let roles = w.params.roles
  result = VibWords[option]
  result.id = prefix & "." & result.id
  result.explain = st.vibTip(w, option)
  result.available = true
  case option
  of voRolesLink:
    let pol = w.result.polarity
    let link = st.vibSignature(planeAt) != sgNone and w.result.vibJudged and pol.line.len > 0 and
      (pol.kind == pkOpposite or roles.groundForcePolarity == poReversed)
    result.available = link
    result.refused = RolesLinkRefused
    if not link: result.whyNot = RolesLinkWhy
  of voRoles:
    result.value = if planeAt >= 0: st.vibRolesLine(w, long = false) else: ""
    result.change = w.roleChange("reference, groundForce, mass, baseplate: a place in the " &
      "window's traces, 0 the first, -1 none; groundForcePolarity, massPolarity and " &
      "baseplatePolarity")
  of voLimits:
    result.refused = "A button that opens the limits: each limit has its own row"
  of voDetails:
    result.value = if w.params.details: "on" else: "off"
    result.change = w.plotChange("plotParams (details: true or false)")
  of voSettings:
    result.refused = "A button that opens the settings: each setting has its own row"
    result.explain = settingsWheelTip(result.explain,
      st.vibFindingLines(w, planeAt, st.vibWeightFindings()))
  of voFreeze: result = freezeRow(prefix, w)
  of voRef, voGroundForce, voMass, voBaseplate:
    let (place, field) = case option
      of voRef: (roles.reference, "reference")
      of voGroundForce: (roles.groundForce, "groundForce")
      of voMass: (roles.mass, "mass")
      else: (roles.baseplate, "baseplate")
    let names = st.vibTraceNames(w)
    if option == voRef:
      let fileRefPlace = if planeAt >= 0: st.vibReferencePlace(planeAt) else: -1
      result.value = refShown(st.chosenProjectName, w.params.projectReference, place,
        fileRefPlace, st.vibRefNoun(w), names)
    else:
      result.value = if place in 0 ..< names.len: names[place] else: "none"
    if signature:
      result.available = false
      result.whyNot = SignatureChannels
      result.refused = "The channels of a signature file are named by its codes"
    elif option == voRef:
      result.change = w.roleChange("reference: a place in the window's traces, 0 the first, " &
        "-1 none; projectReference: true or false")
    else:
      result.change = w.roleChange(field & ": a place in the window's traces, 0 the first, " &
        "-1 none")
  of voRolesFromCodes:
    if signature:
      result.available = false
      result.whyNot = SignatureChannels
    result.refused = "No command takes the roles from the codes: give each place in " &
      "`roles`, or open a new window"
  of voSwap:
    if signature:
      result.available = false
      result.whyNot = SignatureChannels
    result.refused = "No swap command: give `mass` and `baseplate` the other's place in " &
      "`roles`. Unless M is automatic, exchange `massPolarity` and `baseplatePolarity` too"
  of voGfPolarity, voMPolarity, voBPolarity:
    let pair = roles.accelerometerPolarities
    let (now, field) = case option
      of voGfPolarity: (roles.groundForcePolarity, "groundForcePolarity")
      of voMPolarity: (pair.mass, "massPolarity")
      else: (pair.baseplate, "baseplatePolarity")
    result.value = $now
    if signature and option != voGfPolarity:
      result.available = false
      result.whyNot = SignatureMassPolarity
      result.explain = SignatureMassPolarity
      result.refused = "No command keeps a reversed mass or baseplate polarity on a " &
        "signature file: plot display sets " & field & " back to \"as recorded\""
    elif signature and option == voGfPolarity:
      result.change = w.roleChange("groundForcePolarity: \"as recorded\" or \"reversed\"")
    elif option == voBPolarity:
      if pair.mass == poAutomatic:
        result.available = false
        result.whyNot = BaseplateAutomatic
      result.change = w.roleChange("baseplatePolarity: \"as recorded\" or \"reversed\"; " &
        "massPolarity \"automatic\" decides both")
    else:
      result.change = w.roleChange(field & ": \"as recorded\", \"reversed\" or \"automatic\"")
  if option in {voGroundForce, voGfPolarity} and w.result.problem.len > 0:
    # (no ground force to judge: the analysis says why, as it holds it)
    result.available = false
    result.whyNot = w.result.problem

type
  VibSetting* = enum ## Vibrator settings controls in SEG-Y draw order.
    vsJudge          ## which ground force is judged
    vsHarmonics      ## the highest harmonic drawn with Details
    vsPhase          ## how the phase is shown
    vsTopFrequency   ## the sweep's top frequency
    vsReactionMass   ## the reaction mass
    vsBaseplateMass  ## the baseplate mass
    vsUnits          ## kg | lb, the Units setting
    vsTargetForce    ## the drive level
    vsHundredForce   ## the force that is 100 %
    vsSetHundred     ## Set from this sweep
    vsAdvanced       ## Advanced: force in pounds
    vsForceScale     ## the signature force scale
    vsJobHoldDown    ## the job's hold-down weight
    vsJobBaseplate   ## the job's baseplate weight
    vsJobReaction    ## the job's reaction-mass weight
    vsJudgeSet       ## the accelerometer set judged
    vsJudgeSetB      ## set B
    vsJudgeSetA      ## set A
    vsReset          ## Reset options
    vsAvgPhase       ## Average phase limit
    vsPeakPhase      ## Peak phase limit
    vsAvgDistortion  ## Average distortion limit
    vsPeakDistortion ## Peak distortion limit
    vsAvgForce       ## Average force limit
    vsPeakForce      ## Peak force limit
    vsSameSweep      ## Same sweep limit
    vsDelay          ## Delay limit
    vsQcWindow       ## the verdict's window

const
  EmptyLimit = "Empty: that limit is off"
  SettingWords: array[VibSetting, OptionDoc] = [
    vsJudge: OptionDoc(id: "judge", label: "Ground force:",
      explain: "Which ground force the window uses: its plots, the verdict and the limits " &
        "table. In the record is the trace coded as ground force, as it is. Made from mass " &
        "and baseplate is the weighted sum formed here, Mr·M + Mb·B, with the masses you " &
        "typed (a converter's SEG-Y file: its reaction-mass and baseplate weights, which " &
        "undo the converter's scaling). A .dat's channels are forces already (plain sum) " &
        "and a .vib uses its header's weights. Remembered with the roles, for this file " &
        "layout"),
    vsHarmonics: OptionDoc(id: "harmonics", label: "Harmonics to",
      explain: "The highest harmonic drawn with Details (2 to 16)"),
    vsPhase: OptionDoc(id: "phase", label: PhaseLabel, explain: PhaseShowTip),
    vsTopFrequency: OptionDoc(id: "top", label: "Top frequency (Hz)", unit: "Hz",
      explain: "The sweep's top frequency in Hz. Distortion counts harmonics up to the 16th " &
        "and up to 200 Hz, or up to the sweep's top if it is higher. THD is 0 where the 2nd " &
        "harmonic exceeds that limit. Where the 2nd harmonic is within it but above 80 % of " &
        "Nyquist, the curve has a gap and the average is of the rest. A generated Ref " &
        "fills the box with its top frequency. For another Ref, " &
        "the top is fitted from its frequency track and rounded to a whole hertz within " &
        "0.5 % of one. Type the sweep's design value to override the reading. " &
        "The project keeps the typed top with its reference"),
    vsReactionMass: OptionDoc(id: "reaction", label: "Reaction mass"),
    vsBaseplateMass: OptionDoc(id: "baseplate", label: "baseplate"),
    vsUnits: OptionDoc(id: "units", label: "kg"),
    vsTargetForce: OptionDoc(id: "target", label: "Target force (%)", unit: "%"),
    vsHundredForce: OptionDoc(id: "hundred", label: "100 % force ="),
    vsSetHundred: OptionDoc(id: "hundred.set", label: "Set from this sweep"),
    vsAdvanced: OptionDoc(id: "advanced", label: "Advanced: force in pounds",
      explain: AdvancedNote),
    vsForceScale: OptionDoc(id: "forcescale", label: "Force scale: counts per lbf"),
    vsJobHoldDown: OptionDoc(id: "job.holddown", label: HoldDownLabel,
      explain: JobWeightsHint),
    vsJobBaseplate: OptionDoc(id: "job.baseplate", label: BaseplateJobLabel,
      explain: JobWeightsHint),
    vsJobReaction: OptionDoc(id: "job.reaction", label: ReactionJobLabel,
      explain: JobWeightsHint),
    vsJudgeSet: OptionDoc(id: "set", label: "Judge set",
      explain: "Which of the two accelerometer sets the window judges: M, B and the ground " &
        "force computed from them. Set B is the default. A writable project stores this " &
        "choice on the vibrator QC profile, and the next .vib opens with it. With no " &
        "project it is not stored."),
    vsJudgeSetB: OptionDoc(id: "set.b", label: "B",
      explain: "B: the set the .dat file records (the default)"),
    vsJudgeSetA: OptionDoc(id: "set.a", label: "A",
      explain: "A: the set the controller's QC report follows (probable)"),
    vsReset: OptionDoc(id: "reset", label: ResetLabel, explain: ResetTip),
    vsAvgPhase: OptionDoc(id: "limit.avgphase", label: "Average phase ≤", unit: "°",
      explain: "The largest average of the windows' mean |phase|, degrees. " & EmptyLimit),
    vsPeakPhase: OptionDoc(id: "limit.peakphase", label: "Peak phase ≤", unit: "°",
      explain: "The largest window's mean |phase|, degrees. " & EmptyLimit),
    vsAvgDistortion: OptionDoc(id: "limit.avgdistortion", label: "Average distortion ≤",
      unit: "%", explain: "The largest average of the windows' mean in-band distortion, %. " &
        EmptyLimit),
    vsPeakDistortion: OptionDoc(id: "limit.peakdistortion", label: "Peak distortion ≤",
      unit: "%", explain: "The largest window's mean in-band distortion, %. " & EmptyLimit),
    vsAvgForce: OptionDoc(id: "limit.avgforce", label: "Average force ≥",
      unit: qlAvgForce.measureUnit, explain: "The smallest average of the windows' mean " &
        "force, % of the target force. " & EmptyLimit),
    vsPeakForce: OptionDoc(id: "limit.peakforce", label: "Peak force ≤",
      unit: qlPeakForce.measureUnit, explain: "The largest peak of a window, % of the " &
        "100 % force. " & EmptyLimit),
    vsSameSweep: OptionDoc(id: "limit.samesweep", label: "Same sweep ≤", unit: "%"),
    vsDelay: OptionDoc(id: "limit.delay", label: "Delay ≤", unit: "samples",
      explain: "The largest late or early start that is matched, in samples. 0 accepts " &
        "none. Empty and a negative value are refused; the previous value stays."),
    vsQcWindow: OptionDoc(id: "qcwindow", label: "QC window", unit: "ms",
      explain: "The sweep is cut into pieces of this length; each limit is checked on the " &
        "average inside a piece. Average = mean of all pieces; peak = the worst piece.")]

func vibSettingWords*(setting: VibSetting): OptionDoc {.inline.} =
  ## The label, unit and tooltip of a Vibrator settings control, without its window's value.
  ## The tooltips that name the file or the unit are made by `vibSettingTip`.
  SettingWords[setting]

func massesNote*(forceNote: string): string =
  ## What the Masses group says of a signature file, whose channels are forces already.
  "No masses are asked for this file. " & forceNote & ". Made from mass and baseplate " &
    "(Ground force) uses the file's own weights."

func hundredFromSweep*(w: AnalysisWindow; target: float64): float64 =
  ## The 100 % force Set from this sweep would give: its average force over the share of
  ## `target`, %.
  w.result.qc.stats.avgForce / (target / 100)

func setHundredWhyNot*(w: AnalysisWindow; target: float64): string =
  ## Explain why Set from this sweep is disabled. Check the average, then whether a
  ## target was given, then the resulting force. Return "" when the button is active.
  let average = w.result.qc.stats.avgForce
  if not ForceHundredRange.allows(average):
    result = "this sweep's average force is " & (if average.isNaN: "not a number"
      else: sensible(average)) & ", which gives no 100 % force (" & ForceHundredRange.words & ")"
  elif target.isNaN:
    result = TargetFirst & ": the sweep's average force is that share of the 100 % force" &
      (if w.forces == foUser: ". The 100 in its box is only the built-in value: type it too " &
        "when the sweep was at full scale" else: "")
  elif not ForceHundredRange.allows(w.hundredFromSweep(target)):
    result = "this sweep's average force over a target of " & sensible(target) &
      " % gives " & sensible(w.hundredFromSweep(target)) & ", which is no 100 % force (" &
      ForceHundredRange.words & ")"

func judgedForceAxis*(w: AnalysisWindow): string =
  ## The axis label of the force judged: the unit of its 100 % box.
  if w.result.judgedAxis.len > 0: w.result.judgedAxis else: forceAxisLabel(w.result.plots)

func chosenProjectName*(st: AppState): string =
  ## The name of the project's chosen reference, or "" when none is loaded or it is missing.
  if not st.referencesLoaded: return ""
  let found = st.references.findId(st.chosenReference)
  if found >= 0 and not st.references.entries[found].missing:
    st.references.entries[found].name
  else: ""

func projectRefLabel*(name: string): string =
  ## The Ref combo's project entry. "" when no reference is chosen.
  if name.len == 0: "" else: ProjectReferencePrefix & name

func fileRefLabel*(noun: string): string =
  ## The Ref combo's file entry: this record's reference trace.
  fileReferenceName(noun)

func refShown*(projectName: string; projectReference: bool; reference, fileRefPlace: int;
    fileNoun: string; names: openArray[string]): string =
  ## The label the Ref combo shows: the project's reference, this record's, a trace, or none.
  let projectOn = projectName.len > 0 and projectReference
  if projectName.len > 0 and projectOn: projectRefLabel(projectName)
  elif fileRefPlace >= 0 and reference == fileRefPlace: fileRefLabel(fileNoun)
  elif reference in 0 ..< names.len: names[reference]
  else: "none"

func shownHundredValue*(p: AnalysisParams; weighted, signature: bool;
    appliedPct: float64): float64 =
  ## The 100 % force the box shows, before the display unit's scale. Pass the judged 100 %
  ## force as `appliedPct`. It is NaN when the analysis could not apply the typed value.
  if weighted: p.forceHundredWeighted
  elif signature and not weighted and p.forceHundredPct > 0: appliedPct
  else: p.forceHundredPct

func weightsFindingLine(found: FleetWeights): string =
  # The weights finding in one line, for under the verdict ("" for none).
  if not found.flagged: return ""
  var who: seq[string] = @[]
  for v in found.vibrators:
    if v.differs or v.sensDiffers or v.unlike or v.sensUnlike: who.add "vibrator " & $v.vibrator
  let sets = setsWords(found)
  "Weights from the header differ across this folder" &
    (if who.len > 0: ": " & who.join(", ") elif sets.len > 0: ": " & sets[0] else: "") &
    " (listed in the settings wheel)"

proc vibFindingLines*(st: AppState; w: AnalysisWindow; planeAt: int;
    weights: FleetWeights): seq[string] =
  ## What the settings wheel's groups hold that is a finding, one line each. None while the
  ## window has no verdict (`vibJudged`): the window tells its findings under the verdict.
  if not w.result.vibJudged: return
  let kind = st.vibSignature(planeAt)
  if kind == sgVib:
    let line = weightsFindingLine(weights)
    if line.len > 0: result.add line
  if w.result.hundredProblem.len > 0:
    result.add shownHundredProblem(w.result.hundredProblem, st.settings.units)
  if w.result.band.warning.len > 0: result.add w.result.band.warning
  if kind == sgVib and w.params.accelSet == asB and "follows set A" in w.result.controllerNote:
    result.add ControllerSetFinding

func settingsWheelTip*(base: string; findings: seq[string]): string =
  ## The settings wheel's tooltip: its words, then the findings it holds.
  base & (if findings.len > 0: "\nFindings kept here:\n" & findings.join("\n").broken else: "")

func vibratorResetWords(w: AnalysisWindow; signature: bool): string =
  # The built-in values Reset options puts back for this window, including the reference
  # and the 100 % force unit. A signature file clears the drive level and the typed force.
  let b = w.builtin(w.params, signature)
  func num(x: float64): string = (if x.isNaN: "null" else: boxNumber(x))
  "harmonics " & $b.harmonics & ", phaseShow \"" & $b.phaseShow & "\", details " & $b.details &
    ", projectReference " & $b.projectReference & ", reactionMassKg " & num(b.reactionMassKg) &
    ", baseplateMassKg " & num(b.baseplateMassKg) & ", qcWindowMs " & num(b.qcWindowMs) &
    ", targetPct " & num(b.targetPct) & ", targetTyped " & $b.targetTyped &
    ", forceHundredPct " & num(b.forceHundredPct) &
    ", forceHundredUnit \"" & b.forceHundredUnit & "\", forceHundredWeighted " &
    num(b.forceHundredWeighted) & ", qc {avgPhaseDeg " & num(b.qc.avgPhaseDeg) &
    ", peakPhaseDeg " & num(b.qc.peakPhaseDeg) & ", avgDistortionPct " &
    num(b.qc.avgDistortionPct) & ", peakDistortionPct " & num(b.qc.peakDistortionPct) &
    ", avgForcePct " & num(b.qc.avgForcePct) & ", peakForcePct " & num(b.qc.peakForcePct) &
    ", sweepMatchPct " & num(b.qc.sweepMatchPct) & ", sweepDelaySamples " &
    num(b.qc.sweepDelaySamples) & "}; the typed top frequencies are cleared"

func unitToggleTip*(u: UnitSystem): string =
  ## The kg or lb button's tooltip: the Units setting, as the window draws it.
  "Show masses in " & massName(u) & " (" & systemName(u) & "). The numbers convert " &
    "in place, so the masses do not change; they are kept in kilograms. This is the " &
    "Units setting."

func judgeShown*(judge: JudgeOn): string =
  ## The ground-force combo's entry, as the window draws it.
  if judge == joRecorded: "In the record" else: "Made from mass and baseplate"

func forceScaleLabel*(kind: SignatureKind): string =
  ## The force-scale box's label: counts per lbf on a `.dat`, the accelerometer constant
  ## on a `.vib`.
  if kind == sgVib: "Force scale: accelerometer constant" else: "Force scale: counts per lbf"

const
  UseWindowLimits* = "Use this window's"
    ## The button beside `limitsNote`'s line.
  UseWindowLimitsTip* = "Gives the project every limit and the QC window as this window " &
    "shows them. Vibrator QC judges its folder with the project's."
    ## That button's tooltip.

proc limitsNote*(st: AppState; w: AnalysisWindow): string =
  ## Names each project value that differs from the sweep window's boxes. If a window's
  ## source session has closed, says these limits belong to the window.
  ## Otherwise returns "".
  result = ""
  if w.file.len > 0 and st.vibSourceFile(w) < 0:
    result = "This window's file was closed. These limits belong to this window."
  elif st.hasVibProfileInEffect and st.ofSweep(w):
    let project = st.vibProfileInEffect
    var parts: seq[string] = @[]
    template differs(setting: VibSetting; own, theirs: float64) =
      if not (own == theirs or (own.isNaN and theirs.isNaN)):
        let words = vibSettingWords(setting)
        parts.add(if theirs.isNaN: words.label & " none"
          else: words.label & " " & sensible(theirs) &
            (if words.unit == "°": "" else: " ") & words.unit)
    differs(vsAvgPhase, w.params.qc.avgPhaseDeg, project.limits.avgPhaseDeg)
    differs(vsPeakPhase, w.params.qc.peakPhaseDeg, project.limits.peakPhaseDeg)
    differs(vsAvgDistortion, w.params.qc.avgDistortionPct, project.limits.avgDistortionPct)
    differs(vsPeakDistortion, w.params.qc.peakDistortionPct, project.limits.peakDistortionPct)
    differs(vsAvgForce, w.params.qc.avgForcePct, project.limits.avgForcePct)
    differs(vsPeakForce, w.params.qc.peakForcePct, project.limits.peakForcePct)
    differs(vsSameSweep, w.params.qc.sweepMatchPct, project.limits.sweepMatchPct)
    differs(vsDelay, w.params.qc.sweepDelaySamples, project.limits.sweepDelaySamples)
    differs(vsQcWindow, w.params.qcWindowMs, project.qcWindowMs)
    if parts.len > 0:
      result = "The project judges with " & parts.join(", ") & "."

func openSweep(kind: SignatureKind): string =
  ## "open a .dat sweep in Vibrator signature", for a file of `kind`.
  "open " & (case kind
    of sgDat: "a .dat sweep"
    of sgVib: "a .vib sweep"
    of sgNone: "a converted SEG-Y sweep") & " in Vibrator signature"

func polarityHint(row: FolderRow): string =
  ## Where the ground force can be reversed, when it is opposite to the reference and fails a
  ## phase limit; "" otherwise. It names the place and judges nothing: the choice is the user's.
  if row.opposite and row.measures.anyIt(it.limit in {qlAvgPhase, qlPeakPhase} and
      it.status == qsFail):
    # (a signature file's window has the link, a converter's the button)
    let roles = vibWords(if row.kind == sgNone: voRoles else: voRolesLink).label
    "The ground force is opposite to the reference. To reverse it, " & openSweep(row.kind) &
      ", select a trace of the sweep, then " & roles & " > " & vibWords(voGroundForce).label &
      " > " & $poReversed & "."
  else: ""

func setupHint(row: FolderRow): string =
  ## Where to set what kept `row` from being judged, for a file of its kind; "" when nothing
  ## is missing.
  const EnterTarget = "enter " & vibSettingWords(vsTargetForce).label & " in the settings wheel"
  const SetFromSweep = EnterTarget & ", then press " & vibSettingWords(vsSetHundred).label
  const ForcePrefix = "the force limits are not judged: "
  let openSweep = openSweep(row.kind) & ", select a trace of the sweep, then "
  let setHundred = "Set the 100 % force: " & openSweep & SetFromSweep
  result = ""
  if row.problem.startsWith("no Ref:"):
    result = "Choose a stored sweep in View > Grids > Reference archive"
    if row.kind == sgNone:
      result.add ", or open the file in Vibrator signature and assign " & vibWords(voRef).label &
        " in " & vibWords(voRoles).label
    result.add "."
  elif row.problem.startsWith("the project's reference ") and
      "is no longer in the archive" in row.problem:
    result = ChooseArchived.capitalizeAscii
  elif "NOT JUDGED: no window" in row.sentence:
    # (a recorded ground force always has a polarity line)
    if row.kind == sgNone and row.polarity.len == 0:
      result = "No ground force to judge: open the file in Vibrator signature, assign " &
        vibWords(voGroundForce).label & " in " & vibWords(voRoles).label & ", or assign " &
        vibWords(voMass).label & " and " & vibWords(voBaseplate).label &
        " there and enter both masses in the settings wheel."
  elif "NOT JUDGED: no limit could be judged" in row.sentence and row.measures.len > 0 and
      row.measures.allIt(it.bound.isNaN):
    result = "QC limits are off. " & NeedLimit
  elif row.forceWhy.len > 0 and row.measures.anyIt(not it.measured.isNaN):
    # (a dead ground force gives no 100 % force: there is nothing to set for it)
    case row.forceWhy
    of ForcePrefix & "no counts-per-pound scale is set",
        ForcePrefix & "no accelerometer constant is set":
      # (the target is entered for either way: a .dat's scale needs it too)
      result = setHundred & " or set " & forceScaleLabel(row.kind) & " under " &
        vibSettingWords(vsAdvanced).label & "."
    of ForcePrefix & "no drive level is set":
      result = "Set the target force: " & openSweep & EnterTarget & "."
    of ForcePrefix & "no 100 % force is set for the ground force made from mass and baseplate":
      # (with no recorded ground force the made one is judged: there is no choice to make)
      result = "Set the made ground force's 100 % force: " & openSweep &
        (if row.polarity.len == 0: "" else: "choose " & judgeShown(joWeighted) & " and ") &
        SetFromSweep & "."
    of ForcePrefix & "this file holds no target force",
        ForcePrefix & "the header gives no hold-down weight":
      result = setHundred & "."
    else:
      if row.forceWhy.startsWith(ForcePrefix & "no 100 % force"):
        result = setHundred & "."
      elif row.forceWhy.startsWith(ForcePrefix & "the typed 100 % force does not apply"):
        # the project has one 100 % force: only in pounds does it fit both kinds
        result = "Replace the project's one 100 % force: " & openSweep & SetFromSweep &
          ". For .dat and .vib files together, first set each kind's force scale (" &
          vibSettingWords(vsAdvanced).label & ")."

func folderSentence*(row: FolderRow): string =
  ## The report sentence with setup directions, including selecting a trace before typing
  ## a target force. Names where to reverse an opposite ground force that fails a phase limit.
  result = if row.sentence.len > 0: row.sentence else: row.problem
  for hint in [setupHint(row), polarityHint(row)]:
    if hint.len > 0:
      result.add(if result.endsWith("."): " " else: ". ")
      result.add hint

func forceScaleTip*(kind: SignatureKind): string =
  ## The force-scale box's tooltip, as the window draws it for `kind`.
  (if kind == sgDat: "Your scale for a .dat's force channels: counts per pound-force. "
    else: "Your accelerometer constant: with the header's sensitivity it turns the pound-" &
      "counts of the ground force into pounds-force. ") &
     "Empty: the force stays in counts (pound-counts). It changes what is shown and judged, " &
     "never the samples. A local setting, kept in your settings and shipped with nothing"

func settingRefused(field: string): string =
  writeRefused(ckSettings) & " The field is " & field & "."

func weightsChange(field: string): string =
  "command \"" & $ckVibWeights & "\": vibWeights (holdDownKg, baseplateMassKg and " &
    "reactionMassKg: each kilograms, " & massLimitWords(usMetric) &
    ", or null; this row is " & field & "). Requires keep."

func vibSettingTip*(st: AppState; w: AnalysisWindow; setting: VibSetting): string =
  ## The tooltip of `setting` in window `w`: the table's words, with what names the file, the
  ## unit or the sweep. The target force and the 100 % force give their disabled reason when the
  ## window has no trace.
  let p = w.params
  let units = st.settings.units
  let planeAt = st.findPlot(w.id)
  case setting
  of vsReactionMass:
    "The reaction mass, in " & massName(units) & ": with the baseplate's, the ground force is " &
      "generated from M and B (Mr·M + Mb·B), drawn over the recorded one. Empty: none. " &
      "A mass is " & massLimitWords(units) & "."
  of vsBaseplateMass:
    "The baseplate's mass, in " & massName(units) & ". Empty: none. A mass is " &
      massLimitWords(units) & "."
  of vsHundredForce:
    let disabledFor = w.targetForceWhyNot
    let unit = forceLimitOf(w.judgedForceAxis, units).unit
    if disabledFor.len > 0: disabledFor
    else: "The force that is 100 % (full scale) of " &
      (if w.judgedWeighted: "the ground force made from M and B" else: "the ground force") &
      " (each has its own: counts, or kg x counts; a .dat's or .vib's two are the same), " &
      "in the unit of the signal judged" & (if unit.len > 0: " (" & unit & ")" else: "") &
      ". The file cannot tell it (no sensor sensitivities): take it from the vibrator's " &
      "own QC of one sweep. The peak force limit is in % of it; the average force limit is " &
      "in % of the target. Empty: the force is not judged, and the limits table " &
      "says which box to fill"
  of vsSetHundred:
    let target = p.givenTarget(w.forces)
    let whyNot = w.setHundredWhyNot(target)
    "Use on a sweep where the vibrator held its target force: 100 % force becomes this " &
      "sweep's average force divided by the target" &
      (if target.isNaN: "" else: " (" & sensible(target) & " %)") &
      ". A target changed afterwards leaves the 100 % force as it was set: press this " &
      "again to set it for the new target" &
      (if whyNot.len > 0: ". Not available yet: " & whyNot else: "")
  of vsTargetForce:
    let disabledFor = w.targetForceWhyNot
    if disabledFor.len > 0:
      disabledFor
    else:
      "The drive level the sweep was set to, % of 100 % force (the vibrator's force setting, " &
        "e.g. 60). The average force is judged as % of this target; the peak force as % of " &
        "the 100 % force. 100 when the sweep is at full scale. Empty: 100" &
        (if st.vibForceNote(planeAt).len > 0: " for the limits, and not typed: a .dat's " &
          "100 % force from the controller's target force needs the drive level typed here, " &
          "in this window. A project keeps what is typed for the next sweep and window"
        else: "") & ". Set from this sweep needs it typed"
  of vsSameSweep:
    capitalizeAscii(st.vibRefWords(w)) & " against the project's reference: amplitudes " &
      "matched, then the RMS of what remains, % of the signal. A taper, a phase or an end " &
      "frequency that is not the plan's is over 1. Empty keeps the previous value; a value " &
      "not above zero is refused and the previous value stays."
  of vsUnits:
    unitToggleTip(usMetric) & "\n" & unitToggleTip(usImperial)
  of vsForceScale:
    let kind = st.vibSignature(planeAt)
    if kind == sgNone: ForceScaleWhy else: forceScaleTip(kind)
  of vsJobHoldDown, vsJobBaseplate, vsJobReaction:
    if st.vibSignature(planeAt) == sgNone: JobWeightsWhy
    elif st.inProject: JobWeightsHint
    else: NeedProjectWeights
  of vsTopFrequency:
    # (a line wider than the screen is cut off by it)
    SettingWords[setting].explain.broken
  of vsReset:
    if st.inProject and st.ofSweep(w):
      ResetTip & ". Also restores the project's built-in QC limits and QC window"
    else: ResetTip
  else: SettingWords[setting].explain

func vibSettingRow(st: AppState; w: AnalysisWindow; setting: VibSetting): OptionDoc =
  ## The settings control as drawn for Vibrator window `w`, with its value, availability and
  ## command. A control that needs the ground force gives the analysis's own `problem` as
  ## `whyNot` when the window has none (a `.vib` without ground force is not judged).
  ## The target force and the 100 % force give the trace selection reason first when the window
  ## has no trace.
  let prefix = "vibrator." & $w.id
  let p = w.params
  let planeAt = st.findPlot(w.id)
  let forceNote = st.vibForceNote(planeAt)
  let units = st.settings.units
  result = SettingWords[setting]
  result.id = prefix & "." & result.id
  result.explain = st.vibSettingTip(w, setting)
  result.available = true
  func number(x: float64): string = sensible(x)
  template limit(field, what: string; now: float64) =
    result.value = number(now)
    result.change = w.plotChange("plotParams (qc: {" & field & ": " & what & ", or null})")
  case setting
  of vsJudge:
    result.value = judgeShown(p.roles.judge)
    result.change = w.plotChange("plotParams (roles: {judge: \"GF\" or \"GF (M, B)\"})")
    if w.result.problem.len > 0:
      result.available = false
      result.whyNot = w.result.problem
    elif not (w.result.bothSignals or w.result.canMake):
      result.available = false
      result.whyNot = "The window has one ground force: there is nothing to choose between"
  of vsHarmonics:
    result.value = $p.harmonics
    result.change = w.plotChange("plotParams (harmonics: " & HarmonicRange.words & ")")
  of vsPhase:
    result.value = $p.phaseShow
    result.change = w.plotChange(PhaseShowChange)
  of vsTopFrequency:
    let typed = if planeAt >= 0: st.vibTyped(w) else: p.tops.topOf(RecordedKey)
    result.value = number(if typed.isNaN: (if w.result.band.hz.isNaN: NaN else:
      round(w.result.band.hz * 10) / 10) else: typed)
    result.change = w.plotChange("plotParams (tops: a list of {reference, hz}: hz " &
      TopHzRange.words & ")")
  of vsReactionMass, vsBaseplateMass:
    let (kg, field) = if setting == vsReactionMass: (p.reactionMassKg, "reactionMassKg")
      else: (p.baseplateMassKg, "baseplateMassKg")
    result.value = number(massBoxValue(kg, units))
    result.unit = massName(units)
    result.change = w.plotChange("plotParams (" & field & ": kilograms, " &
      massLimitWords(usMetric) & ", or null)")
    if forceNote.len > 0:
      result.available = false
      result.whyNot = massesNote(forceNote)
  of vsHundredForce:
    let shown = shownHundredValue(p, w.judgedWeighted, forceNote.len > 0,
      w.result.qc.hundredPct)
    let scaled = showScaled(shown, forceLimitOf(w.judgedForceAxis, units).divisor)
    result.value = sensible(scaled)
    result.unit = forceLimitOf(w.judgedForceAxis, units).unit
    result.change = w.plotChange(if w.judgedWeighted: "plotParams (forceHundredWeighted: " &
      ForceHundredRange.words & ", or null)" else: "plotParams (forceHundredPct: " &
      ForceHundredRange.words & ", or null, with forceHundredUnit)")
  of vsSetHundred:
    result.whyNot = w.setHundredWhyNot(p.givenTarget(w.forces)).capitalizeAscii
    result.available = result.whyNot.len == 0
    if w.judgedWeighted:
      result.refused = "No command works the value out from the sweep: give " &
        "`forceHundredWeighted` the sweep's average force divided by the target's share"
    else:
      let unit = unitOfLabel(w.judgedForceAxis)
      result.refused = "No command works the value out from the sweep: give " &
        "`forceHundredPct` the sweep's average force divided by the target's share and " &
        "`forceHundredUnit` the recorded signal's unit" &
        (if unit.len > 0: " (\"" & unit & "\")" else: "")
    result.refused.add ". Give `forceHundredHow` \"set from a sweep\" to record its source."
  of vsTargetForce:
    result.value = number(p.targetPct)
    result.change = w.plotChange("plotParams (targetPct: " & TargetPctRange.words &
      (if w.forces == foUser: ", with targetTyped true to mean a 100" else: "") & ")")
    let disabledFor = w.targetForceWhyNot
    result.whyNot = if disabledFor.len > 0: disabledFor else: w.result.problem
    result.available = result.whyNot.len == 0
  of vsUnits:
    result.value = massName(units)
    result.refused = settingRefused("units")
  of vsAdvanced:
    if st.vibSignature(planeAt) == sgNone:
      result.available = false
      result.whyNot = AdvancedWhy
    result.refused = "A heading that opens the force scale: " & writeRefused(ckSettings)
  of vsForceScale:
    let kind = st.vibSignature(planeAt)
    if kind == sgNone:
      result.available = false
      result.whyNot = ForceScaleWhy
    else:
      result.label = forceScaleLabel(kind)
      let field = if kind == sgDat: "datCountsPerLbf" else: "vibAccMvPerCount"
      let shown = if kind == sgDat: st.settings.forceScale.datCountsPerLbf
        else: st.settings.forceScale.vibAccMvPerCount
      result.value = sensible(shown)
      result.refused = settingRefused(field)
  of vsJobHoldDown, vsJobBaseplate, vsJobReaction:
    let (kg, field) = case setting
      of vsJobHoldDown: (st.vibWeightsInEffect.holdDownKg, "holdDownKg")
      of vsJobBaseplate: (st.vibWeightsInEffect.baseplateMassKg, "baseplateMassKg")
      else: (st.vibWeightsInEffect.reactionMassKg, "reactionMassKg")
    result.value = sensible(massBoxValue(kg, units))
    result.unit = massName(units)
    if st.vibSignature(planeAt) == sgNone:
      result.available = false
      result.whyNot = JobWeightsWhy
    elif not st.inProject:
      result.available = false
      result.whyNot = NeedProjectWeights
    else: result.change = weightsChange(field)
  of vsJudgeSet:
    result.value = $p.accelSet
    result.change = w.plotChange("plotParams (accelSet: \"B\" or \"A\")")
    result.refused = ""
  of vsJudgeSetB, vsJudgeSetA:
    result.value = if (p.accelSet == asB) == (setting == vsJudgeSetB): "on" else: "off"
    result.change = w.plotChange("plotParams (accelSet: \"" & result.label & "\")")
  of vsReset:
    let tip = result.explain
    result = resetRow(prefix, avVibrator)
    result.explain = tip
    result.refused = "No reset command. Use `plot display` to set the `plotParams` fields " &
      "to the built-in values: " & vibratorResetWords(w, forceNote.len > 0)
  of vsAvgPhase: limit("avgPhaseDeg", "degrees", p.qc.avgPhaseDeg)
  of vsPeakPhase: limit("peakPhaseDeg", "degrees", p.qc.peakPhaseDeg)
  of vsAvgDistortion: limit("avgDistortionPct", "%", p.qc.avgDistortionPct)
  of vsPeakDistortion: limit("peakDistortionPct", "%", p.qc.peakDistortionPct)
  of vsAvgForce: limit("avgForcePct", "% of the target", p.qc.avgForcePct)
  of vsPeakForce: limit("peakForcePct", "% of the 100 % force", p.qc.peakForcePct)
  of vsSameSweep:
    result.value = number(p.qc.sweepMatchPct)
    result.change = w.plotChange("plotParams (qc: {sweepMatchPct: " & SweepMatchRange.words &
      ", or null for the default})")
  of vsDelay:
    result.value = number(p.qc.sweepDelaySamples)
    result.change = w.plotChange("plotParams (qc: {sweepDelaySamples: " &
      SweepDelayRange.words & "})")
  of vsQcWindow:
    result.value = number(p.qcWindowMs)
    result.change = w.plotChange("plotParams (qcWindowMs: " & WindowMsRange.words & ")")
  if setting in {vsHundredForce, vsSetHundred} and w.result.problem.len > 0:
    result.available = false
    result.whyNot = w.result.problem
  if setting == vsHundredForce and w.targetForceWhyNot.len > 0:
    result.available = false
    result.whyNot = w.targetForceWhyNot
  if setting == vsJudgeSet or setting in {vsJudgeSetB, vsJudgeSetA}:
    if st.vibSignature(planeAt) != sgVib:
      result.available = false
      result.whyNot = "Only a .vib has two accelerometer sets"

proc vibratorDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Vibrator window, in draw order for its file kind.
  ## The kg | lb toggle follows the masses on SEG-Y and Job weights on a signature file.
  ## Target force waits for a trace. The limits are available while it waits.
  for w in st.plots:
    if w.view == avVibrator:
      for option in VibOption:
        result.add st.vibRow(w, option)
      let beforeUnits =
        if st.vibSignature(st.findPlot(w.id)) == sgNone: vsBaseplateMass else: vsJobReaction
      for setting in {low(VibSetting)..beforeUnits} - {vsUnits}:
        result.add st.vibSettingRow(w, setting)
      result.add st.vibSettingRow(w, vsUnits)
      for setting in {succ(beforeUnits)..high(VibSetting)} - {vsUnits}:
        result.add st.vibSettingRow(w, setting)
