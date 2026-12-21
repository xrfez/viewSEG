## Project > Program settings draws its controls and hover help from the Settings option rows.

import std/math
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[agentlevels, firstbreaks, itempool, noisearea, qclimits, settingsdocs, state,
  units]
from ../../core/optiondocs import OptionDoc
from ../../view/agentwords import AgentIntro, AgentSection, StillRefused, startedAtLine
import ../../view/theme
import icons, marks, style

type
  SettingsUi* = object
    shown*: bool
    placed: bool
    toAgent: bool ## scroll to the Agent section when next drawn

const Title = IconSettings & "  Settings###settings"

proc open*(ui: var SettingsUi) =
  ## Shows the window.
  ui.shown = true

proc openAtAgent*(ui: var SettingsUi) =
  ## Shows the window, scrolled to the Agent section.
  ui.shown = true
  ui.toAgent = true

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc numberBox(id: string; value: float64; format: string; typed: var float64): bool =
  ## A box for a number that acts as it is typed: true on each change, the value in `typed`.
  var v = cdouble(value)
  igSetNextItemWidth(round(igCalcTextSize("0000000.0", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x))
  result = igInputDouble(id.cstring, addr v, 0, 0, format.cstring, 0)
  typed = float64(v)

proc noModelNote(st: AppState): string =
  ## Why the record shown has no first-break model, when it is known that it has none.
  let k = st.recordQc.key.breaks
  for b in st.firstBreaks:
    if b.key == k and b.state == bkDone and not b.hasModel:
      return "The record shown has no first-break model, so no time can be used there."

proc drawNoiseSettings(st: AppState; s: var NoiseSettings;
    rows: array[SettingsOption, OptionDoc]; marks: var Marks; t: Theme): bool =
  ## The noisy-trace test's choice of exclusion area; true when it changed.
  igSeparatorText("Noisy traces: the area left out of the judgement")
  marks.mark("settings.noise")
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("Traces near the source are loud, and not noisy. The test leaves them out " &
    "and judges the rest. Choose how that area is set.")
  igPopStyleColor(1)
  var typed = 0.0
  for c in NoiseChoice:
    let row = rows[c.settingsOption]
    if igRadioButton_Bool(row.label.cstring, s.choice == c) and s.choice != c:
      s.choice = c
      result = true
    marks.mark("settings.noise choice " & NoiseChoiceNames[c])
    tip(row.explain)
    case c
    of ncAuto: discard
    of ncTime:
      igSameLine(0, -1)
      if numberBox("##noiseTime", s.edgeMs, "%.1f", typed):
        s.edgeMs = typed
        result = true
      marks.mark("settings.noise time")
      tip(rows[soTimeBox].explain)
      igSameLine(0, -1)
      igTextUnformatted(rows[soTimeBox].label.cstring, nil)
      let note = noModelNote(st)
      if note.len > 0:
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
        igTextWrapped(note.cstring)
        igPopStyleColor(1)
        marks.mark("settings.noise no model")
    of ncRadius:
      igSameLine(0, -1)
      if numberBox("##noiseRadius", s.radius, "%.1f", typed):
        s.radius = typed
        result = true
      marks.mark("settings.noise radius")
      tip(rows[soRadiusBox].explain)
      igSameLine(0, -1)
      igTextUnformatted(rows[soRadiusBox].label.cstring, nil)
    of ncSteps:
      igSameLine(0, -1)
      if numberBox("##noiseSteps", float64(s.steps), "%.0f", typed):
        s.steps = clamp(int(typed), 0, MaxStations)
        result = true
      marks.mark("settings.noise steps")
      tip(rows[soStepsBox].explain)
      igSameLine(0, -1)
      igTextUnformatted(rows[soStepsBox].label.cstring, nil)
  igSeparator()
  if igCheckbox(rows[soAllLines].label.cstring, addr s.allLines):
    result = true
  marks.mark("settings.noise all lines")
  tip(rows[soAllLines].explain)
  if s.choice == ncAuto:
    let n = float64(s.steps)
    igTextUnformatted(rows[soFallback].label.cstring, nil)
    igSameLine(0, -1)
    if numberBox("##noiseFallback", n, "%.0f", typed):
      s.steps = clamp(int(typed), 0, MaxStations)
      result = true
    marks.mark("settings.noise fallback steps")
    tip(rows[soFallback].explain)
  if igCheckbox(rows[soTemplate].label.cstring, addr s.templateOnly):
    result = true
  marks.mark("settings.noise template only")
  tip(rows[soTemplate].explain)
  if st.inProject and st.project.doc.qcLimits.hasNoise:
    let line = noiseOverrideWords(st.project.doc.qcLimits.noiseSet) &
      " Change these in Project > Project settings..., under QC limits. " &
      "This window sets the program's values."
    igTextWrapped(line.cstring)
    marks.mark("settings.noise project")
    marks.mark("settings.noise source " & line)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("Whatever you choose, the components of unrotated nodes are never compared " &
    "across nodes: the hydrophone is judged on its own, and nodes on the energy of their " &
    "motion traces.")
  igPopStyleColor(1)

proc drawThreads(s: var Settings; row: OptionDoc; marks: var Marks): bool =
  ## The threads the folder reports read files with; true when the choice changed.
  igTextUnformatted(row.label.cstring, nil)
  marks.mark("settings.threads")
  igSameLine(0, -1)
  let label = settingsThreadDoc(s.itemThreads, s.itemThreads).label
  igSetNextItemWidth(round(igCalcTextSize("Automatic (00)", nil, false, -1).x +
    2 * igGetStyle().FramePadding.x + igGetFrameHeight()))
  if igBeginCombo("##threads", label.cstring, 0):
    for n in 0 .. MaxItemThreads:
      let entry = settingsThreadDoc(n, s.itemThreads)
      if igSelectable_Bool(entry.label.cstring, s.itemThreads == n, 0, ImVec2_c(x: 0, y: 0)) and
          s.itemThreads != n:
        s.itemThreads = n
        result = true
      marks.mark("settings.threads " & (if n == 0: "auto" else: $n))
      tip(entry.explain)
    igEndCombo()
  marks.mark("settings.threads choice")
  tip(row.explain)

proc drawAgent(ui: var SettingsUi; st: AppState; rows: array[SettingsOption, OptionDoc];
    marks: var Marks; t: Theme): seq[Command] =
  ## The Agent section: one radio per level; picking one is a `ckAgentLevel`.
  igTextUnformatted(AgentSection.cstring, nil)
  marks.mark("settings.agent")
  if ui.toAgent:
    igSetScrollHereY(0)
    ui.toAgent = false
  igTextWrapped(AgentIntro.cstring)
  for level in AgentLevel:
    let row = rows[level.settingsOption]
    if igRadioButton_Bool(row.label.cstring, st.agentLevel == level) and
        st.agentLevel != level:
      result.add Command(kind: ckAgentLevel, agentLevel: level)
    marks.mark("settings.agent " & agentLevelWord(level))
    tip(row.explain)
    igSameLine(0, -1)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igTextUnformatted(row.explain.cstring, nil)
    igPopStyleColor(1)
  let started = startedAtLine(st.agentLevel, st.settings.agent.level)
  if started.len > 0:
    igTextWrapped(started.cstring)
    marks.mark("settings.agent started")
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped(StillRefused.cstring)
  igPopStyleColor(1)

proc drawSettingsWindow*(ui: var SettingsUi; st: AppState; t: Theme; marks: var Marks):
    seq[Command] =
  ## The window, when it is open. A change of Units is a `ckSettings`.
  if not ui.shown: return
  if not ui.placed:
    let vp = igGetMainViewport()
    igSetNextWindowViewport(vp.ID)
    igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + 220, y: vp.WorkPos.y + 48),
      ImGui_Cond_FirstUseEver.cint, ImVec2_c(x: 0, y: 0))
    igSetNextWindowSize(ImVec2_c(x: 540, y: 520), ImGui_Cond_FirstUseEver.cint)
    ui.placed = true
  var open = true
  if igBegin(Title.cstring, addr open, 0):
    marks.markWindow("settings")
    let rows = st.settings.settingsDocs(st.agentLevel)
    igTextUnformatted(rows[soUnits].label.cstring, nil)
    marks.mark("settings.units")
    tip(rows[soUnits].explain)
    var s = st.settings
    var changed = false
    for u in UnitSystem:
      let row = rows[u.settingsOption]
      if igRadioButton_Bool(row.label.cstring, s.units == u) and s.units != u:
        s.units = u
        changed = true
      marks.mark("settings.unit " & systemName(u))
      tip(row.explain)
    if changed: result.add Command(kind: ckSettings, settings: s)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igTextWrapped("Changes masses and forces in the Vibrator window (kg and N, or lb and " &
      "lbf). It does not change distances, offsets or velocities: they always follow the " &
      "file's or the survey's own units.")
    igTextWrapped("A mass box has the same switch beside it. The number converts in place, " &
      "so the mass does not change.")
    igPopStyleColor(1)
    igSeparator()
    if drawThreads(s, rows[soThreads], marks): result.add Command(kind: ckSettings, settings: s)
    var noise = s.noise
    if drawNoiseSettings(st, noise, rows, marks, t):
      s.noise = noise
      result.add Command(kind: ckSettings, settings: s)
    igSeparator()
    result.add ui.drawAgent(st, rows, marks, t)
  igEnd()
  if not open: ui.shown = false
