## The vibrator signature window's settings: the roles table, the settings
## wheel and the findings those hold, kept between frames.

import std/math
import std/strutils
import std/tables
import imguin/cimgui
import ../../core/plotoptions
import ../../core/state
import ../../core/units
import ../../core/vibprofile
import ../../view/analysisview
import ../../view/theme
import ../../view/vibfolderwords
import chrome, icons, marks, style
import plotoutput

type
  VibSettingsUi* = object
    ## The vibrator windows' settings between frames: findings under the verdict,
    ## the Roles button's words, which roles row to open, the popovers' sizes and
    ## the folder's weights.
    findings: Table[int, seq[string]]
      # per Vibrator window id: what its settings wheel's groups hold that is a finding, told
      # under the verdict (the wheel carries a warning mark while there is one)
    how: Table[int, string]
      # per Vibrator window id: what its numbers are measured against and what they are, in
      # words, which is the Roles button's tooltip
    rolesAsk: Table[int, string]
      # per Vibrator window id: the roles popover is to open, pointing at this row (the
      # polarity line's "Roles..." button)
    rolesRow: Table[int, string] # the row the open roles popover points at
    rolesSize, wheelSize, limitsSize: ImVec2_c # the popovers' sizes as drawn last
    weights: tuple[revision, paired, entries: int; found: FleetWeights] = (-1, 0, 0,
      FleetWeights())
      # the weights per vibrator, of the file list and so one for every window: keyed by its
      # revision (bumped on every change of an entry or of the pairs) and sizes

proc askRoles*(ui: var VibSettingsUi; id: int; row: string) =
  ## Asks the roles popover of window `id` to open, pointing at `row`.
  ui.rolesAsk[id] = row

proc noteHow*(ui: var VibSettingsUi; id: int; text: string) =
  ## Keeps `text` as window `id`'s Roles button tooltip.
  ui.how[id] = text

proc noteFindings*(ui: var VibSettingsUi; id: int; found: seq[string]) =
  ## Keeps `found` as the findings shown under window `id`'s verdict.
  ui.findings[id] = found

proc forget*(ui: var VibSettingsUi; id: int) =
  ## Drops window `id`'s findings, tooltip words and roles popover row.
  ui.findings.del id
  ui.how.del id
  ui.rolesAsk.del id
  ui.rolesRow.del id

const ResetTip* = "Back to the built-in options for this kind of plot. They are then what a " &
  "new window of this kind opens with"
  ## Tooltip of Reset options: this kind's built-in options, then what a new window opens with.

proc phaseShowCombo*(line: ControlLine; name: string; marks: var Marks;
    p: var AnalysisParams; changed: var bool) =
  ## "Phase: Absolute | Signed": the one rule of `core/phaseshow` for the phase plots.
  let width = round(igCalcTextSize("Absolute", nil, false, -1).x + igGetFrameHeight() +
    2 * igGetStyle().FramePadding.x)
  line.follow(textBoxWidth("Phase:", width))
  igAlignTextToFramePadding()
  igTextUnformatted("Phase:", nil)
  igSameLine(0, -1)
  igSetNextItemWidth(width)
  if igBeginCombo("##phaseshow", ($p.phaseShow).cstring, 0):
    for v in PhaseShow:
      if igSelectable_Bool(($v).cstring, v == p.phaseShow, 0, ImVec2_c(x: 0, y: 0)) and
          v != p.phaseShow:
        (p.phaseShow, changed) = (v, true)
      marks.mark(name & ".phase show " & $v)
    igEndCombo()
  marks.mark(name & ".phase show")
  tip(PhaseShowTip)

proc sameMass(a, b: float64): bool {.inline.} =
  a == b or (a.isNaN and b.isNaN)

proc cachedWeightFindings(ui: var VibSettingsUi; st: AppState): FleetWeights =
  ## `vibWeightFindings`, worked out again only when the file list changed.
  let list = st.fileList
  if ui.weights.revision != list.revision or ui.weights.paired != list.pairs.len or
      ui.weights.entries != list.entries.len:
    ui.weights = (list.revision, list.pairs.len, list.entries.len, st.vibWeightFindings())
  ui.weights.found

func broken(text: string; cols = 70): string =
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

func weightsFinding(found: FleetWeights): string =
  ## The weights finding in one line, for under the verdict ("" for none).
  if not found.flagged: return
  var who: seq[string] = @[]
  for v in found.vibrators:
    if v.differs or v.sensDiffers or v.unlike or v.sensUnlike: who.add "vibrator " & $v.vibrator
  let sets = setsWords(found)
  result = "Weights from the header differ across this folder" &
    (if who.len > 0: ": " & who.join(", ") elif sets.len > 0: ": " & sets[0] else: "") &
    " (listed in the settings wheel)"

proc vibFindings*(ui: var VibSettingsUi; st: AppState; w: AnalysisWindow; planeAt: int): seq[string] =
  ## What the settings wheel's groups hold that is a finding, one line each: the weights of the
  ## folder differ, a typed 100 % force not applied, the top frequency's warning, the
  ## controller's QC following set A while B is judged. They are told under the verdict, so
  ## that none is hidden behind the wheel.
  let kind = st.vibSignature(planeAt)
  if kind == sgVib:
    let line = weightsFinding(ui.cachedWeightFindings(st))
    if line.len > 0: result.add line
  if w.result.hundredProblem.len > 0: result.add w.result.hundredProblem
  if w.result.band.warning.len > 0: result.add w.result.band.warning
  if kind == sgVib and w.params.accelSet == asB and "follows set A" in w.result.controllerNote:
    result.add "The controller's QC report follows set A (probable) and this window judges " &
      "set B: choose set A in the settings wheel to compare like with like"

proc drawRolesPopover(ui: var VibSettingsUi; st: AppState; w: AnalysisWindow; name: string;
    planeAt: int; forceNote: string; at: ImVec2_c; t: Theme; marks: var Marks;
    p: var AnalysisParams; changed: var bool) =
  ## The roles: a table (role, trace, polarity) in a popover under the Roles button. The one
  ## place to reverse a polarity: GF's, and M's with B following it. A signature file's
  ## channels are named by its codes: the traces cannot be changed, the polarity can.
  let names = st.vibTraceNames(w)
  var longest = igCalcTextSize("trace 00000", nil, false, -1).x
  for n in names: longest = max(longest, igCalcTextSize(n.cstring, nil, false, -1).x)
  let combo = round(longest + igGetFrameHeight() + 2 * igGetStyle().FramePadding.x)
  let polar = round(igCalcTextSize("as recorded", nil, false, -1).x + igGetFrameHeight() +
    2 * igGetStyle().FramePadding.x)
  # The project's chosen reference, offered first in the Ref role's list: what the unit
  # was meant to sweep, against the recorded trace of what it says it swept.
  var projectName = ""
  if st.referencesLoaded:
    let found = st.references.findId(st.chosenReference)
    if found >= 0 and not st.references.entries[found].missing:
      projectName = st.references.entries[found].name
  let projectLabel = "Project's reference: " & projectName
  let ownNoun = st.vibRefWords(w)[4 .. ^1] # "recorded reference" or "aux reference"
  let projectOn = projectName.len > 0 and p.projectReference
  let refCombo = if projectName.len > 0:
                   max(combo, round(igCalcTextSize(projectLabel.cstring, nil, false, -1).x +
                     igGetFrameHeight() + 2 * igGetStyle().FramePadding.x))
                 else: combo
  let fileRefPlace = if planeAt >= 0: st.vibReferencePlace(planeAt) else: -1
  placePopover(at.x, at.y, ui.rolesSize)
  if not igBeginPopup("##roles", 0):
    ui.rolesRow.del w.id
    return
  ui.rolesSize = igGetWindowSize()
  marks.markWindow(name & ".roles popover")
  if planeAt >= 0:
    wrapped(st.vibRolesLine(w), t)
    marks.mark(name & ".roles line")
    let notes = st.vibChoiceNotes(w)
    if notes.len > 0:
      wrapped(notes[2 .. ^1].capitalizeAscii, t)
      marks.mark(name & ".choices")
  const flags = ImGui_TableFlags_SizingFixedFit.cint or ImGui_TableFlags_BordersInnerH.cint
  if igBeginTable(("##roles" & name).cstring, 3, flags, ImVec2_c(x: 0, y: 0), 0):
    igTableSetupColumn("Role", 0, 0, 0)
    igTableSetupColumn("Trace", 0, 0, 0)
    igTableSetupColumn("Polarity", 0, 0, 0)
    let pointed = ui.rolesRow.getOrDefault(w.id)
    template roleRow(role: string; field: untyped; what: string) =
      igTableNextRow(0, 0)
      if role == pointed:
        igTableSetBgColor(ImGui_TableBgTarget_RowBg1.cint,
          u32(withAlpha(t.roles[rlAccent], 60)), -1)
      discard igTableSetColumnIndex(0)
      igAlignTextToFramePadding()
      igTextUnformatted(role, nil)
      tip(what)
      discard igTableSetColumnIndex(1)
      let project = role == "Ref" and projectName.len > 0
      igSetNextItemWidth(if project: refCombo else: combo)
      let now = p.roles.field
      let fileRef = role == "Ref" and fileRefPlace >= 0
      let shown = if project and projectOn: projectLabel
                  elif fileRef and now == fileRefPlace: "This record's " & ownNoun
                  elif now in 0 ..< names.len: names[now]
                  else: "none"
      if igBeginCombo(("##" & role).cstring, shown.cstring, 0):
        if project:
          if igSelectable_Bool(projectLabel.cstring, projectOn, 0, ImVec2_c(x: 0, y: 0)) and
              not projectOn:
            (p.projectReference, changed) = (true, true)
          marks.mark(name & ".role Ref project")
          tip("What the unit was meant to sweep: the phase, frequency and force are " &
            "measured against the project's chosen reference. The recorded trace is then " &
            "measured against it too (Ref (recorded))")
        if fileRef:
          let on = now == fileRefPlace and not projectOn
          let ownLabel = ("This record's " & ownNoun).cstring
          if igSelectable_Bool(ownLabel, on, 0, ImVec2_c(x: 0, y: 0)) and not on:
            (p.roles.field, changed) = (fileRefPlace, true)
            if project: p.projectReference = false
          marks.mark(name & ".role Ref file")
          tip("The record's trace with trace identification code 21 (vibrator reference): " &
            "Ref, measured on its own, not against the project's reference")
        if igSelectable_Bool("none", now < 0 and not projectOn, 0,
            ImVec2_c(x: 0, y: 0)) and (now >= 0 or projectOn):
          (p.roles.field, changed) = (-1, true)
          if project: p.projectReference = false
        for i, n in names:
          igPushID_Int(cint(i))
          if igSelectable_Bool(n.cstring, i == now and not projectOn, 0,
              ImVec2_c(x: 0, y: 0)) and (i != now or projectOn):
            (p.roles.field, changed) = (i, true)
            if project: p.projectReference = false
          igPopID()
        igEndCombo()
      marks.mark(name & ".role " & role)
    template polarityCombo(role: string; field: untyped; what: string) =
      discard igTableSetColumnIndex(2)
      igSetNextItemWidth(polar)
      if igBeginCombo(("##polarity " & role).cstring, ($p.roles.field).cstring, 0):
        for v in Polarity:
          if v == poAutomatic and forceNote.len > 0: continue # (never offered for a signature file)
          if igSelectable_Bool(($v).cstring, v == p.roles.field, 0, ImVec2_c(x: 0, y: 0)) and
              v != p.roles.field:
            (p.roles.field, changed) = (v, true)
          marks.mark(name & ".polarity " & role & " " & $v)
        igEndCombo()
      marks.mark(name & ".polarity " & role)
      tip(what)
    # (a signature file's channels are named by its codes: its traces are not chosen, but a
    # polarity is)
    igBeginDisabled(forceNote.len > 0)
    roleRow("Ref", reference, "Ref: the phase origin. It is the project's reference when " &
      "that is in use. Otherwise it is the recorded reference, or the aux reference")
    discard igTableSetColumnIndex(2)
    if planeAt >= 0 and igSmallButton("Roles from the codes##codes"):
      p.roles = st.codeRoles(planeAt)
      changed = true
    marks.mark(name & ".roles from codes")
    tip("Ref is as recorded. This button: the roles as the traces' identification codes " &
      "give them, and the choice remembered for this file layout forgotten")
    igEndDisabled()
    igBeginDisabled(forceNote.len > 0)
    roleRow("GF", groundForce, "The ground force, as recorded")
    igEndDisabled()
    polarityCombo("GF", groundForcePolarity, "Reversed: times -1, for this analysis only: the " &
      "samples and the file stay as recorded. Remembered for this file layout. Automatic " &
      "(not for a signature file): reversed when its mean phase to Ref is past " &
      "±90° (wiring)")
    igBeginDisabled(forceNote.len > 0)
    roleRow("M", mass, "The reaction mass's acceleration")
    igEndDisabled()
    polarityCombo("M", massPolarity, "M's and B's polarity, together (the baseplate moves " &
      "against the mass). Automatic needs both and both masses: it is decided from the " &
      "force they make")
    igBeginDisabled(forceNote.len > 0)
    roleRow("B", baseplate, "The baseplate's acceleration")
    discard igTableSetColumnIndex(2)
    if igSmallButton("Swap mass and baseplate##swap"):
      swap(p.roles.mass, p.roles.baseplate)
      changed = true
    marks.mark(name & ".swap")
    tip("B has M's polarity. This button: the mass takes the baseplate's trace and the " &
      "baseplate the mass's. Remembered for files of this layout (the record's trace " &
      "count and codes), in the project when one is open")
    igEndDisabled()
    igEndTable()
  if forceNote.len > 0:
    igTextDisabled("from the controller's channels (trace codes)")
  igEndPopup()

proc drawGroundForceGroup(w: AnalysisWindow; name: string; planeAt: int; box: float32;
    t: Theme; marks: var Marks; p: var AnalysisParams; changed: var bool;
    res: var PlotWindowsOutput; st: AppState) =
  ## Which ground force is judged (when the unit has both), the harmonics, the phase picture
  ## and the top frequency.
  var typed = 0.0
  template label(text: string) =
    igAlignTextToFramePadding()
    igTextUnformatted(cstring(text), nil)
    igSameLine(0, -1)
  group("Ground force", name, marks)
  if w.result.bothSignals or w.result.canMake:
    const judgeNames = [joRecorded: "In the record", joWeighted: "Made from mass and baseplate"]
    label("Ground force:")
    igSetNextItemWidth(buttonWidth(judgeNames[joWeighted]) + igGetFrameHeight())
    if igBeginCombo("##judge", judgeNames[p.roles.judge].cstring, 0):
      for j in JudgeOn:
        if igSelectable_Bool(judgeNames[j].cstring, j == p.roles.judge, 0,
            ImVec2_c(x: 0, y: 0)) and j != p.roles.judge:
          (p.roles.judge, changed) = (j, true)
        marks.mark(name & ".judge " & $j)
      igEndCombo()
    marks.mark(name & ".judge")
    tip("Which ground force the window uses: its plots, the verdict and the limits table. " &
      "In the record is the trace coded as ground force, as it is. Made from mass and " &
      "baseplate is the weighted sum formed here, Mr·M + Mb·B, with the masses you typed (a " &
      "converter's SEG-Y file: its reaction-mass and baseplate weights, which undo the " &
      "converter's scaling). A .dat's channels are forces already (plain sum) and a .vib " &
      "uses its header's weights. Remembered with the roles, for this file layout")
    if w.result.madeNote.len > 0:
      wrapped(w.result.madeNote, t)
      marks.mark(name & ".judge note")
  label("Harmonics to")
  var h = cint(p.harmonics)
  igSetNextItemWidth(box)
  if igInputInt("##harmonics", addr h, 0, 0, 0) and HarmonicRange.allows(float64(h)) and
      h != p.harmonics:
    (p.harmonics, changed) = (int(h), true)
  marks.mark(name & ".harmonics")
  tip("The highest harmonic tracked (2 to 16): THD sums them from the 2nd")
  let line = beginControlLine()
  line.phaseShowCombo(name, marks, p, changed)
  # the top frequency of the sweep (the band distortion is judged in)
  let band = w.result.band
  let topKey = if planeAt >= 0: st.vibTopKey(st.plots[planeAt]) else: RecordedKey
  let typedTop = if planeAt >= 0: st.vibTyped(st.plots[planeAt]) else: p.tops.topOf(topKey)
  let shownTop = if typedTop.isNaN: (if band.hz.isNaN: NaN else: round(band.hz * 10) / 10)
                 else: typedTop
  label("Top frequency (Hz)")
  if limitBox("##topfrequency", shownTop, box, typed):
    if typed.isNaN:
      if not typedTop.isNaN: (p.tops, changed) = (p.tops.withTop(topKey, NaN), true)
    elif TopHzRange.allows(typed):
      if typed != shownTop: (p.tops, changed) = (p.tops.withTop(topKey, typed), true)
    else:
      res.notes.add "The top frequency must be " & TopHzRange.words & ", not " &
        sensible(typed) & "."
  marks.mark(name & ".top frequency")
  tip("The sweep's top frequency, Hz: distortion is the harmonics up to it (the in-band " &
    "distortion a vibrator controller reports), shown and judged here. A generated " &
    "Ref fills it exactly with its end frequency; another is read from its " &
    "frequency track (a line to the sweep's end, to a whole hertz when it is within 0.5 % " &
    "of one: type the sweep's design value when it is not). Empty: from Ref. " &
    "What is typed is kept with the project's reference")
  igSameLine(0, -1)
  igAlignTextToFramePadding()
  igTextDisabled(
    (if not typedTop.isNaN: "(typed)" elif band.hz.isNaN: "" else: "(from Ref)").cstring)
  marks.mark(name & ".top frequency source")

proc drawUnitToggle(name: string; t: Theme; marks: var Marks; res: var PlotWindowsOutput;
    st: AppState) =
  ## kg | lb after the mass boxes: it sets Units (the Settings window's switch), so one choice
  ## serves every mass and weight box of the window; the numbers convert in place and the
  ## stored kilograms stay; the unit shown is the one selected.
  let units = st.settings.units
  igSameLine(0, -1)
  for i, u in [usMetric, usImperial]:
    if i > 0: igSameLine(0, 0)
    let on = units == u
    if on:
      igPushStyleColor_Vec4(ImGui_Col_Button.cint, vec4(withAlpha(t.roles[rlAccent], 110)))
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlText]))
      igPushStyleColor_Vec4(ImGui_Col_Border.cint, vec4(t.roles[rlAccent]))
      igPushStyleVar_Float(ImGui_StyleVar_FrameBorderSize.cint, 1)
    else:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    if igButton((massName(u) & "##units" & name).cstring, ImVec2_c(x: 0, y: 0)) and not on:
      var s = st.settings
      s.units = u
      res.commands.add Command(kind: ckSettings, settings: s)
    if on:
      igPopStyleVar(1)
      igPopStyleColor(3)
    else: igPopStyleColor(1)
    marks.mark(name & ".unit " & massName(u))
    tip("Show masses in " & massName(u) & " (" & systemName(u) & "). The numbers convert " &
      "in place, so the masses do not change; they are kept in kilograms. This is the " &
      "Units setting.")

proc drawMassesGroup(w: AnalysisWindow; name: string; planeAt: int; box: float32;
    forceNote: string; t: Theme;
    marks: var Marks; p: var AnalysisParams; changed: var bool; res: var PlotWindowsOutput;
    st: AppState) =
  ## The reaction and baseplate masses, kg or lb: only where M and B are accelerations that
  ## need them. A signature file's channels are forces already (or its own weights are used):
  ## one muted line says so.
  var typed = 0.0
  template label(text: string) =
    igAlignTextToFramePadding()
    igTextUnformatted(cstring(text), nil)
    igSameLine(0, -1)
  if forceNote.len > 0:
    wrapped("No masses are asked for this file. " & forceNote & ". Made from mass and " &
      "baseplate (Ground force) uses the file's own weights.", t)
    marks.mark(name & ".masses note")
    return
  let units = st.settings.units
  let unitWord = massName(units)
  template takeMass(which: string; stored, shown: untyped) =
    # a number left as the box showed it is no edit (the box rounds a conversion)
    let got = massTyped(typed, shown, stored, units)
    if got.changed: (stored, changed) = (got.kg, true)
    elif got.refused:
      res.notes.add "The " & which & " must be " & massLimitWords(units) & ", not " &
        sensible(typed) & " " & unitWord & "."
  group("Masses", name, marks)
  # which trace each mass multiplies, as the roles say (the pickers can swap them)
  if planeAt >= 0 and p.roles.mass >= 0 and p.roles.baseplate >= 0:
    let names = st.vibTraceNames(w)
    if p.roles.mass < names.len and p.roles.baseplate < names.len:
      wrapped("The reaction mass multiplies " & names[p.roles.mass] & "; the baseplate mass " &
        names[p.roles.baseplate] & ". For a converter's SEG-Y file these are its reaction-" &
        "mass and baseplate weights, which undo the converter's scaling" &
        (if st.vibConverter(w): ", and its code 19 trace is the reaction mass's channel " &
          "(the roles are set that way; Swap mass and baseplate in Roles turns them)"
        else: "") & ".", t)
      marks.mark(name & ".masses traces")
  label("Reaction mass")
  let shownReaction = massBoxValue(p.reactionMassKg, units)
  if limitBox("##reaction." & $units, shownReaction, box, typed):
    takeMass("reaction mass", p.reactionMassKg, shownReaction)
  marks.mark(name & ".reaction mass")
  tip("The reaction mass, in " & unitWord & ": with the baseplate's, the ground force is " &
    "generated from M and B (Mr·M + Mb·B), drawn over the recorded one. Empty: none. " &
    "A mass is " & massLimitWords(units) & ".")
  igSameLine(0, -1)
  label("baseplate")
  let shownBase = massBoxValue(p.baseplateMassKg, units)
  if limitBox("##baseplate." & $units, shownBase, box, typed):
    takeMass("baseplate's mass", p.baseplateMassKg, shownBase)
  marks.mark(name & ".baseplate mass")
  tip("The baseplate's mass, in " & unitWord & ". Empty: none. A mass is " &
    massLimitWords(units) & ".")
  drawUnitToggle(name, t, marks, res, st)
  if st.inProject and st.vibConverter(w):
    # a converter's weights are the project's one set (not per vibrator): said, never asked
    wrapped(OneSetOfWeights, t)
    marks.mark(name & ".masses project 0")

proc drawForceGroup(w: AnalysisWindow; name: string; planeAt: int; box: float32;
    kind: SignatureKind; forceNote: string; t: Theme; marks: var Marks;
    p: var AnalysisParams; changed: var bool; res: var PlotWindowsOutput; st: AppState) =
  ## The 100 % force (and Set from this sweep), the target force and, for a signature file, the
  ## force scale. Nothing here changes a sample or a sign.
  var typed = 0.0
  template label(text: string) =
    igAlignTextToFramePadding()
    igTextUnformatted(cstring(text), nil)
    igSameLine(0, -1)
  let units = st.settings.units
  group("Force", name, marks)
  # the unit of the judged force (GF counts, or GF from M and B's kg x counts)
  let judgedAxis = if w.result.judgedAxis.len > 0: w.result.judgedAxis
                   else: forceAxisLabel(w.result.plots)
  let forceShown = forceLimitOf(judgedAxis, units)
  label("100 % force =")
  # the full scale of the signal judged (GF in counts, GF (M, B) in kg × counts)
  let weighted = w.result.judged == "GF (M, B)" and not w.result.sameAsRecorded
  let judgedUnit = unitOfLabel(judgedAxis)
  # (a signature file's typed 100 % force is shown as it is applied: in the unit now on the
  # axis, or not at all when it was typed in another unit and cannot be converted)
  let sigWin = forceNote.len > 0 and not weighted
  let shownHundred = if weighted: p.forceHundredWeighted
    elif sigWin and p.forceHundredPct > 0:
      (if w.result.hundredProblem.len > 0: NaN else: w.result.qc.hundredPct)
    else: p.forceHundredPct
  let hundred = showScaled(shownHundred, forceShown.divisor)
  if limitBox("##hundred." & (if weighted: "m." else: "g.") & forceShown.unit, hundred, box,
      typed):
    let stored = storeScaled(typed, forceShown.divisor)
    if typed.isNaN or ForceHundredRange.allows(stored):
      if sigWin and stored.isNaN:
        # emptied: no typed force (one not applied, shown empty, goes too)
        if not p.forceHundredPct.isNaN:
          (p.forceHundredPct, p.forceHundredUnit, changed) = (NaN, "", true)
      elif not (stored.isNaN and shownHundred.isNaN) and stored != shownHundred:
        if weighted: p.forceHundredWeighted = stored
        else: (p.forceHundredPct, p.forceHundredUnit) = (stored, judgedUnit)
        p.forceHundredHow = hhTyped
        changed = true
    else:
      res.notes.add "100 % force must be above 0, not " & sensible(typed) & "."
  marks.mark(name & ".force target")
  tip("The force that is 100 % (full scale) of " &
    (if weighted: "the ground force made from M and B" else: "the ground force") &
    " (each has its own: counts, or kg x counts; a .dat's or .vib's two are the same), " &
    "in the unit of the signal judged" &
    (if forceShown.unit.len > 0: " (" & forceShown.unit & ")" else: "") &
    ". The file cannot tell it (no sensor sensitivities): take it from the vibrator's " &
    "own QC of one sweep. The peak force limit is in % of it; the average force limit is " &
    "in % of the target below. Empty: the force is not judged, and the limits table " &
    "says which box to fill")
  if forceShown.unit.len > 0:
    igSameLine(0, -1)
    igAlignTextToFramePadding()
    igTextUnformatted(forceShown.unit.cstring, nil)
    marks.mark(name & ".force unit")
  # where the value came from: typed, or set on a sweep (which file, which vibrator, which
  # target); it is the project's one, used for every vibrator
  let source = hundredSource(p)
  # (the sentence of a project that kept different values: made once a frame, and only when shown)
  let said = if source.len > 0: source
             elif planeAt >= 0 and p.forceHundredPct.isNaN: st.hundredConflictNote(w)
             else: ""
  if said.len > 0:
    igSameLine(0, -1)
    igAlignTextToFramePadding()
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igTextUnformatted(("(" & said & ")").cstring, nil)
    igPopStyleColor(1)
    marks.mark(name & ".hundred source")
  if w.result.hundredWords.len > 0 and p.forceHundredPct.isNaN:
    igSameLine(0, -1)
    igAlignTextToFramePadding()
    igTextDisabled(("(" & w.result.hundredWords & ")").cstring)
    marks.mark(name & ".hundred words")
  # (a problem is a finding, told under the verdict too; the hint is only help)
  let hint = if w.result.hundredProblem.len > 0: w.result.hundredProblem
             else: w.result.hundredHint
  if hint.len > 0:
    wrapped(hint, t, colour = rlWarning)
    marks.mark(name & ".hundred hint")
  if p.forceHundredHow == hhSweep and p.forceHundredFile == w.file:
    # set on this very sweep: when the controller reports another force for it than the target
    # typed, say so (the value is set all the same)
    let guard = hundredGuard(w.result.controllerAvgForcePct, p.forceHundredAtPct)
    if guard.len > 0:
      wrapped(guard, t, colour = rlWarning)
      marks.mark(name & ".hundred guard")
  # 100 % from this very sweep: its average force (the verdict's) over the target's share
  let average = w.result.qc.stats.avgForce
  let fromSweep = average / ((if p.targetPct > 0: p.targetPct else: 100.0) / 100)
  let fromSweepOk = ForceHundredRange.allows(fromSweep)
  igBeginDisabled(not fromSweepOk)
  if igSmallButton("Set from this sweep##hundred"):
    if weighted: p.forceHundredWeighted = fromSweep
    else: (p.forceHundredPct, p.forceHundredUnit) = (fromSweep, judgedUnit)
    p.forceHundredHow = hhSweep
    changed = true
  igEndDisabled()
  marks.mark(name & ".set hundred")
  tip("Use on a sweep where the vibrator held its target force: 100 % force becomes this " &
    "sweep's average force divided by the target (" &
    (if p.targetPct > 0: sensible(p.targetPct) else: "100") & " %). Kept like a typed value" &
    (if fromSweepOk: "" else: ". Not available here: this sweep's value is " &
      (if fromSweep.isNaN: "not a number" else: sensible(fromSweep)) &
      ", which the setting does not take (" & ForceHundredRange.words & ")"))
  label("Target force (%)")
  # (a signature file's window: empty until typed, and emptied by clearing it; the limits
  # then take 100)
  let sigTarget = forceNote.len > 0
  if limitBox("##targetpct", p.targetPct, box, typed):
    if TargetPctRange.allows(typed):
      if typed != p.targetPct: (p.targetPct, changed) = (typed, true)
    elif typed.isNaN:
      if sigTarget:
        if not p.targetPct.isNaN: (p.targetPct, changed) = (NaN, true)
      elif p.targetPct != 100: (p.targetPct, changed) = (100.0, true)
    else:
      res.notes.add "The target force must be " & TargetPctRange.words & ", not " &
        sensible(typed) & "."
  marks.mark(name & ".target force")
  tip("The drive level the sweep was set to, % of 100 % force (the vibrator's force " &
    "setting, e.g. 60). The average force is judged as % of this target; the peak force " &
    "as % of the 100 % force. 100 when the sweep is at full scale. Empty: 100" &
    (if sigTarget: " for the limits, and not typed: a .dat's 100 % force from the " &
      "controller's target force needs the drive level typed here, in this window"
      else: ""))
  if kind != sgNone:
    let open = igCollapsingHeader_TreeNodeFlags("Advanced: force in pounds##advanced", 0)
    marks.mark(name & ".advanced")
    if open:
      wrapped("Only if you know the electronics' calibration: it shows forces in pounds-force " &
        "(newtons with the Units setting), and then the 100 % force box above is in that unit " &
        "too. Leave it empty and use 100 % force with Set from this sweep.", t)
      marks.mark(name & ".advanced note")
      let scale = st.settings.forceScale
      let (shown, id, what) = if kind == sgDat: (scale.datCountsPerLbf, "##datscale",
          "counts per lbf") else: (scale.vibAccMvPerCount, "##vibscale", "accelerometer constant")
      label("Force scale: " & what)
      if limitBox(id, shown, box, typed):
        if typed.isNaN or ForceScaleRange.allows(typed):
          if not sameMass(typed, shown):
            var s = st.settings
            if kind == sgDat: s.forceScale.datCountsPerLbf = typed
            else: s.forceScale.vibAccMvPerCount = typed
            res.commands.add Command(kind: ckSettings, settings: s)
        else:
          res.notes.add "The force scale must be " & ForceScaleRange.words & ", not " &
            sensible(typed) & "."
      marks.mark(name & ".force scale")
      tip((if kind == sgDat: "Your scale for a .dat's force channels: counts per pound-force. "
        else: "Your accelerometer constant: with the header's sensitivity it turns the pound-" &
          "counts of the ground force into pounds-force. ") &
        "Empty: the force stays in counts (pound-counts). It changes what is shown and judged, " &
        "never the samples. A local setting, kept in your settings and shipped with nothing")

proc drawAccelGroup(name: string; t: Theme; marks: var Marks; p: var AnalysisParams;
    changed: var bool) =
  ## A `.vib`'s accelerometer set: the window's own choice, not remembered for the next file.
  group("Accelerometer set", name, marks)
  igAlignTextToFramePadding()
  igTextUnformatted("Judge set", nil)
  for (which, text) in [(asB, "B"), (asA, "A")]:
    igSameLine(0, -1)
    if igRadioButton_Bool((text & "##set" & $which).cstring, p.accelSet == which) and
        p.accelSet != which:
      (p.accelSet, changed) = (which, true)
    marks.mark(name & ".set " & $which)
    tip((if which == asB: "B: the set the .dat file records (the default)"
      else: "A: the set the controller's QC report follows (probable)"))
  tip("Which of the two accelerometer sets the window judges: M, B and the ground force " &
    "computed from them. Set B is the default. This choice is this window's only: it is " &
    "not remembered for the next file")

proc drawWeightsGroup(ui: var VibSettingsUi; st: AppState; planeAt: int; name: string;
    t: Theme; marks: var Marks) =
  ## A `.vib`'s weights from its header, and across the folder the weights per vibrator (a
  ## difference is a finding, in the warning colour; nothing is corrected).
  let found = ui.cachedWeightFindings(st)
  igSeparatorText((if found.flagged: "Weights from the header: a difference found"
    else: "Weights from the header").cstring)
  marks.mark(name & ".fleet header")
  marks.mark(name & ".group Weights from the header")
  let wts = st.vibWeights(planeAt)
  igPushTextWrapPos(igGetCursorPos().x + 34 * igGetFontSize())
  igTextUnformatted((weightsText(wts) & ".").cstring, nil)
  marks.mark(name & ".weights")
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextUnformatted(WeightsDepend.cstring, nil)
  igPopStyleColor(1)
  igAlignTextToFramePadding()
  igTextUnformatted("Weights per vibrator in this folder:", nil)
  template line(text: string; odd: bool) =
    if odd: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextUnformatted(text.cstring, nil)
    if odd: igPopStyleColor(1)
  for v in found.vibrators:
    line(vibratorWords(v), v.differs or v.sensDiffers or v.unlike or v.sensUnlike)
  for i, l in setsWords(found): line(l, i == 0)
  if found.unknown > 0: line(unknownWords(found.unknown), false)
  marks.mark(name & ".fleet")
  igPopTextWrapPos()

proc drawJobWeightsGroup(st: AppState; name: string; box: float32; t: Theme;
    marks: var Marks; res: var PlotWindowsOutput) =
  ## The job's three weights, kept with the project and compared by the folder QC with each
  ## `.vib` header's (never applied). Empty is not set. Inactive without a project. Shown in
  ## kg or lb as the Units setting says; stored in kilograms.
  let can = st.inProject
  let units = st.settings.units
  igSeparatorText("Job weights (vibrator QC)")
  marks.mark(name & ".group Job weights")
  wrapped("Compared with each .vib header's weights in the folder QC; never applied to a " &
    "signal.", t)
  marks.mark(name & ".job weights note")
  if not can: igBeginDisabled(true)
  let now = if can: st.vibWeightsInEffect else: VibJobWeights()
  var next = now
  var changed = false
  template one(label, id: string; field: untyped) =
    igAlignTextToFramePadding()
    igTextUnformatted(label, nil)
    igSameLine(0, -1)
    var typed = 0.0
    let shown = massBoxValue(now.field, units)
    if limitBox(id & "." & $units, shown, box, typed) and can:
      let got = massTyped(typed, shown, now.field, units)
      if got.changed:
        next.field = got.kg
        changed = true
      elif got.refused:
        res.notes.add "The weight must be " & massLimitWords(units) & ", not " &
          sensible(typed) & " " & massName(units) & "."
    marks.mark(name & ".job weight " & label)
    tip(if can: WeightsHint else: NeedProjectWeights)
    igSameLine(0, -1)
    igTextUnformatted(massName(units).cstring, nil)
  one(HoldDownLabel, "##jobholddown", holdDownKg)
  one(BaseplateLabel, "##jobbaseplate", baseplateMassKg)
  one(ReactionLabel, "##jobreaction", reactionMassKg)
  if not can: igEndDisabled()
  igSameLine(0, -1)
  drawUnitToggle(name & ".job", t, marks, res, st)
  if changed: res.commands.add Command(kind: ckVibWeights, vibWeights: next)

proc drawWheel(ui: var VibSettingsUi; st: AppState; w: AnalysisWindow; name: string;
    planeAt: int; kind: SignatureKind; forceNote: string; box: float32; at: ImVec2_c;
    t: Theme; marks: var Marks; p: var AnalysisParams; changed: var bool;
    res: var PlotWindowsOutput) =
  ## The settings wheel's popover, right-aligned under the wheel: headed groups, and only
  ## those that apply to the file shown.
  placePopover(at.x - ui.wheelSize.x, at.y, ui.wheelSize)
  if not igBeginPopup("##wheel", 0): return
  ui.wheelSize = igGetWindowSize()
  marks.markWindow(name & ".wheel popover")
  drawGroundForceGroup(w, name, planeAt, box, t, marks, p, changed, res, st)
  drawMassesGroup(w, name, planeAt, box, forceNote, t, marks, p, changed, res, st)
  drawForceGroup(w, name, planeAt, box, kind, forceNote, t, marks, p, changed, res, st)
  if kind != sgNone: drawJobWeightsGroup(st, name, box, t, marks, res)
  if kind == sgVib:
    drawAccelGroup(name, t, marks, p, changed)
    ui.drawWeightsGroup(st, planeAt, name, t, marks)
  igSeparator()
  if w.view.hasOptions:
    if igSmallButton("Reset options##reset"):
      p = builtin(w.view, p, kind != sgNone)
      changed = true
    marks.mark(name & ".reset")
    tip(ResetTip)
  igEndPopup()

proc drawVibratorSettings*(ui: var VibSettingsUi; st: AppState; w: AnalysisWindow; name: string;
    box: float32; t: Theme; marks: var Marks; p: var AnalysisParams; frozen, changed: var bool;
    res: var PlotWindowsOutput) =
  ## A vibrator signature's controls: one strip under the verdict (Roles, Limits..., Details,
  ## the settings wheel and Freeze at the right). Roles opens the roles
  ## table (the one place to reverse a polarity), the wheel the settings, in headed groups for
  ## the file shown, Limits... the limits of the verdict and the window they are judged in.
  ## What is set here is kept as the project's vibrator QC profile as it is set; with
  ## no project open it holds for the session.
  let planeAt = st.findPlot(w.id)
  let forceNote = st.vibForceNote(planeAt)
  let kind = st.vibSignature(planeAt)
  let findings = ui.findings.getOrDefault(w.id)
  let strip = beginControlLine()
  let gap = igGetStyle().ItemSpacing.x
  let size = strip.size
  # Roles
  let rolesAt = ImVec2_c(x: strip.left, y: strip.top + size)
  let rolesTip = (if planeAt >= 0: st.vibRolesLine(w).broken & "\n" else: "") &
    "Roles: which trace is Ref, GF, M and B, their polarity (the one place to reverse the " &
    "ground force), and the project's reference" &
    (if forceNote.len > 0: "\n" & forceNote.broken else: "") &
    (if ui.how.getOrDefault(w.id).len > 0: "\n" & ui.how[w.id].broken else: "")
  if iconButton(IconTable, "Roles", "", size, t, marks,
      selected = igIsPopupOpen_Str("##roles", 0), tipText = rolesTip, markName = name & ".roles"):
    igOpenPopup_Str("##roles", 0)
  # Limits
  igSameLine(0, 2)
  let limitsAt = ImVec2_c(x: igGetCursorScreenPos().x, y: strip.top + size)
  if iconButton(IconRuler, "Limits...", "", size, t, marks,
      selected = igIsPopupOpen_Str("##limits", 0), tipText = "Limits...: the limits of " &
      "the verdict, and the length of the windows they are judged in",
      markName = name & ".limits"):
    igOpenPopup_Str("##limits", 0)
  # Details
  igSameLine(0, 2)
  if iconButton(IconList, "Details", "", size, t, marks, selected = p.details,
      tipText = "Details" & (if p.details: " (on)" else: " (off)") & ": off, the judged signal " &
      "alone, one force plot, the limits table.\nOn, the other ground force, M and B, the " &
      st.vibRefWords(w)[4 .. ^1] & " and the harmonics too, and a table of every signal",
      markName = name & ".details"):
    p.details = not p.details
    changed = true
  # the settings wheel and Freeze, at the right
  let wheelX = strip.rowRight - size
  igSetCursorScreenPos(ImVec2_c(x: wheelX, y: strip.top))
  let wheelAt = ImVec2_c(x: wheelX + size, y: strip.top + size)
  let wheelTip = "Settings: the ground force judged, harmonics, phase picture and top " &
    "frequency" & (if forceNote.len == 0: ", the masses" else: "") &
    ", the force" & (if kind == sgVib: ", the accelerometer set, the header's weights" else: "") &
    ", and Reset options" & (if findings.len > 0: "\nFindings kept here:\n" &
    findings.join("\n").broken else: "")
  if iconButton(IconSettings, "Settings", "", size, t, marks,
      selected = igIsPopupOpen_Str("##wheel", 0), tipText = wheelTip,
      markName = name & ".wheel", badge = findings.len > 0):
    igOpenPopup_Str("##wheel", 0)
  if strip.drawFreeze(name, PlotFreeze, name & ".freeze", frozen, t, marks):
    frozen = not frozen
    changed = true
  # the roles asked for from the polarity line: the popover opens at the ground force's row
  if w.id in ui.rolesAsk:
    ui.rolesRow[w.id] = ui.rolesAsk[w.id]
    ui.rolesAsk.del w.id
    igOpenPopup_Str("##roles", 0)
  ui.drawRolesPopover(st, w, name, planeAt, forceNote, rolesAt, t, marks, p, changed)
  ui.drawWheel(st, w, name, planeAt, kind, forceNote, box, wheelAt, t, marks, p, changed, res)
  placePopover(limitsAt.x, limitsAt.y, ui.limitsSize)
  var typed = 0.0
  if igBeginPopup("##limits", 0):
    ui.limitsSize = igGetWindowSize()
    igTextUnformatted("The verdict's limits (judged on the flat part of the sweep)", nil)
    template qcLimit(text, id: string; field: untyped; unit, what: string;
        empty = "Empty: that limit is off") =
      igAlignTextToFramePadding()
      igTextUnformatted(cstring(text), nil)
      marks.mark(name & ".qc limit " & text)
      igSameLine(0, -1)
      if limitBox(id, p.qc.field, box, typed) and
          not (typed.isNaN and p.qc.field.isNaN) and typed != p.qc.field:
        (p.qc.field, changed) = (typed, true)
      tip(what & ". " & empty)
      igSameLine(0, -1)
      igTextUnformatted(cstring(unit), nil)
    qcLimit("Average phase ≤", "##qcavgphase", avgPhaseDeg, "°",
      "The largest average of the windows' mean |phase|, degrees")
    qcLimit("Peak phase ≤", "##qcpeakphase", peakPhaseDeg, "°",
      "The largest window's mean |phase|, degrees")
    qcLimit("Average distortion ≤", "##qcavgdist", avgDistortionPct, "%",
      "The largest average of the windows' mean in-band distortion, %")
    qcLimit("Peak distortion ≤", "##qcpeakdist", peakDistortionPct, "%",
      "The largest window's mean in-band distortion, %")
    qcLimit("Average force ≥", "##qcavgforce", avgForcePct, "% of target",
      "The smallest average of the windows' mean force, % of the target force")
    qcLimit("Peak force ≤", "##qcpeakforce", peakForcePct, "% of 100 %",
      "The largest peak of a window, % of the 100 % force")
    igAlignTextToFramePadding()
    igTextUnformatted("Same sweep ≤", nil)
    marks.mark(name & ".qc limit Same sweep ≤")
    igSameLine(0, -1)
    if limitBox("##qcsweep", p.qc.sweepMatchPct, box, typed):
      if SweepMatchRange.allows(typed):
        if typed != p.qc.sweepMatchPct: (p.qc.sweepMatchPct, changed) = (typed, true)
      elif not typed.isNaN:
        res.notes.add "Same sweep must be " & SweepMatchRange.words & ", not " &
          sensible(typed) & "."
    tip(capitalizeAscii(st.vibRefWords(w)) & " against the project's reference: amplitudes " &
      "matched, then the RMS " &
      "of what remains, % of the signal. A taper, a phase or an end frequency that is not " &
      "the plan's is over 1. Empty keeps the previous value; a value not above zero is " &
      "refused and the previous value stays.")
    igSameLine(0, -1)
    igTextUnformatted("%", nil)
    igAlignTextToFramePadding()
    igTextUnformatted("Delay ≤", nil)
    marks.mark(name & ".qc limit Delay ≤")
    igSameLine(0, -1)
    if limitBox("##qcdelay", p.qc.sweepDelaySamples, box, typed):
      if SweepDelayRange.allows(typed):
        if typed != p.qc.sweepDelaySamples: (p.qc.sweepDelaySamples, changed) = (typed, true)
      else:
        res.notes.add "Delay must be " & SweepDelayRange.words & ", not " &
          (if typed.isNaN: "empty" else: sensible(typed)) & "."
    tip("The largest late or early start that is matched, in samples. 0 accepts none. " &
      "Empty and a negative value are refused; the previous value stays.")
    igSameLine(0, -1)
    igTextUnformatted("samples", nil)
    igSeparator()
    igAlignTextToFramePadding()
    igTextUnformatted("QC window", nil)
    igSameLine(0, -1)
    if limitBox("##qcwindow", p.qcWindowMs, box, typed):
      if WindowMsRange.allows(typed):
        if typed != p.qcWindowMs: (p.qcWindowMs, changed) = (typed, true)
      elif not typed.isNaN:
        res.notes.add "The window must be " & WindowMsRange.words & ", not " &
            sensible(typed) & "."
    marks.mark(name & ".qc window")
    tip("The sweep is cut into pieces of this length; each limit is checked on the average " &
      "inside a piece. Average = mean of all pieces; peak = the worst piece.")
    igSameLine(0, -1)
    igTextUnformatted("ms", nil)
    igEndPopup()
