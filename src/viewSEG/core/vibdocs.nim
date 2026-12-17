## The words of the Vibrator analysis window's controls and its named read
## (`vibratorOptions`). One table gives each control's label and tooltip to the window that
## draws it and, with the value, availability and the command that sets it, to the agent. A
## row's ID carries the window's ID: "vibrator.3.roles". The window shares Freeze with the
## other analysis windows (`plotdocs`); its own controls are here.
##
## A tooltip that names the file (the Roles button's, the Details button's) is made by
## `vibTip` from the window and the state, so the window and the read say the same words.

import std/strutils
import optiondocs, plotdocs, spectrumdocs, state, units

const
  SignatureChannels* = "from the controller's channels (trace codes)"
    ## Said where a signature file's roles cannot be chosen: its channels are named by its codes.

type
  VibOption* = enum  ## A control of a Vibrator analysis window, in draw order.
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
    voMPolarity      ## M's and B's polarity
    voBaseplate      ## the B role's trace
    voSwap           ## Swap mass and baseplate

const VibWords: array[VibOption, OptionDoc] = [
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
    explain: "M's and B's polarity, together (the baseplate moves against the mass). " &
      "Automatic needs both and both masses: it is decided from the force they make"),
  voBaseplate: OptionDoc(id: "role.b", label: "B",
    explain: "The baseplate's acceleration"),
  voSwap: OptionDoc(id: "swap", label: "Swap mass and baseplate",
    explain: "B has M's polarity. This button: the mass takes the baseplate's trace and the " &
      "baseplate the mass's. Remembered for files of this layout (the record's trace count " &
      "and codes), in the project when one is open")]

func vibWords*(option: VibOption): OptionDoc {.inline.} =
  ## The label and tooltip of a Vibrator window control, without its window's value. The
  ## Roles, Details and Settings tooltips name the file: `vibTip` makes them.
  VibWords[option]

func broken*(text: string; cols = 70): string =
  ## `text` with a line break at a space near every `cols` characters, for a tooltip (which
  ## does not wrap).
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

func vibHow*(st: AppState; w: AnalysisWindow): string =
  ## What window `w`'s numbers are measured against and what they are, in words: the end of the
  ## Roles tooltip. "" while the window has no verdict to say it for.
  let r = w.result
  if r.problem.len == 0 and (r.qc.rows.len > 0 or r.qc.plan.delayFails):
    result = (if r.against.len > 0: r.against & ". " else: "") &
      (if r.note.len > 0: shownNote(r.note, w.params.reactionMassKg, w.params.baseplateMassKg,
        st.settings.units) else: "")

func vibTip*(st: AppState; w: AnalysisWindow; option: VibOption): string =
  ## The tooltip of `option` in window `w`: the table's words, with what names the file.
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
      "the " & st.vibRefNoun(w) & " and the harmonics too, and a table of every signal"
  of voSettings:
    result = "Settings: the ground force judged, harmonics, phase picture and top " &
      "frequency" & (if forceNote.len == 0: ", the masses" else: "") &
      ", the force" & (if st.vibSignature(planeAt) == sgVib:
      ", the accelerometer set, the header's weights" else: "") & ", and " & ResetLabel
  else: result = VibWords[option].explain

func roleChange(w: AnalysisWindow; what: string): string =
  w.plotChange("plotParams (roles: {" & what & "})")

func vibRow*(st: AppState; w: AnalysisWindow; option: VibOption): OptionDoc =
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
  of voRoles:
    result.value = if planeAt >= 0: st.vibRolesLine(w, long = false) else: ""
    result.change = w.roleChange("reference, groundForce, mass, baseplate: a place in the " &
      "window's traces, 0 the first, -1 none; groundForcePolarity and massPolarity")
  of voLimits:
    result.refused = "A button that opens the limits: each limit has its own row"
  of voDetails:
    result.value = if w.params.details: "on" else: "off"
    result.change = w.plotChange("plotParams (details: true or false)")
  of voSettings:
    result.refused = "A button that opens the settings: each setting has its own row"
  of voFreeze: result = freezeRow(prefix, w)
  of voRef, voGroundForce, voMass, voBaseplate:
    let (place, field) = case option
      of voRef: (roles.reference, "reference")
      of voGroundForce: (roles.groundForce, "groundForce")
      of voMass: (roles.mass, "mass")
      else: (roles.baseplate, "baseplate")
    let names = st.vibTraceNames(w)
    result.value = if place in 0 ..< names.len: names[place] else: "none"
    if signature:
      result.available = false
      result.whyNot = SignatureChannels
      result.refused = "The channels of a signature file are named by its codes"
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
      "`roles`"
  of voGfPolarity, voMPolarity:
    let (now, field) = if option == voGfPolarity: (roles.groundForcePolarity,
      "groundForcePolarity") else: (roles.massPolarity, "massPolarity")
    result.value = $now
    result.change = w.roleChange(field & ": \"as recorded\", \"reversed\" or \"automatic\"" &
      (if signature and option == voGfPolarity: " (\"automatic\" is refused for a " &
        "signature file)" else: ""))
  if option in {voGroundForce, voGfPolarity} and w.result.problem.len > 0:
    # (no ground force to judge: the analysis says why, as it holds it)
    result.available = false
    result.whyNot = w.result.problem

func vibratorDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Vibrator window, in window order.
  for w in st.plots:
    if w.view == avVibrator:
      for option in VibOption:
        result.add st.vibRow(w, option)
