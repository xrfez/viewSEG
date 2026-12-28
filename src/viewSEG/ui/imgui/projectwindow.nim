## The project's windows (docs/project.md): "New project" (Project > New
## project...: a name, a place, the data folders, and what the session takes
## along) and "Project" (Project > Project settings...: the project open, its data
## folders, each with Remove, then List when found or Locate... when missing,
## before its path, its survey and whether each file
## is as it was imported, with Update from the original when one changed,
## the underlays it keeps, its QC limits, its job counts, and Close project).
## Both float, as "File memory" does; the Project window comes forward by itself
## when an original changed or the listed survey is missing from this computer.
## Its first-use height aims to show the headers through QC limits and is
## capped at 85% of the main viewport's work height.

import std/[math, os, options, strformat, strutils, times]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[components, crsdef, noisearea, numbertext, projectdocs,
  qclimits, sensors, state]
from ../../core/optiondocs import OptionDoc
import ../../core/underlayrows
import ../../view/theme
import chrome, crschooser, focus, icons, jobsection, style

type
  ProjectAsk* = enum
    ## A folder dialog the window asks for (the frontend shows it).
    paNone, paPlace, paData, paLocate

  ProjectUi* = object
    ## The windows' own state between frames.
    shown*: bool              ## the Project window
    making*: bool             ## the New project window
    bringUp: bool
    placeAgain: bool
    attempt: int
    submitted: bool
    name: array[128, char]
    place*: string            ## where the project folder is made (its parent)
    data*: seq[string]        ## its data folders
    takePresets*: bool = true
    locating*: string         ## the missing folder a Locate... is for
    wasOffered: bool          ## the project offered an update at the frame before
    earlierSeen: int          ## earlier outputs of the file shown, at the frame before
    editing: string           ## the sensor box being typed in, its mark ("": none)
    draft: array[32, char]    ## ... as typed so far
    sensorsAsked: int         ## frames left to open the Sensors section and scroll to it
    sensorRefusal: string     ## why the last sensor figure typed was refused ("": none)
    unitPicked: array[256, int8]
      ## per component, the unit chosen for a row not made yet, as an index into the
      ## units offered it (0 until the user chooses)
    focus: FocusClicks ## the New project window's
    focusProject: FocusClicks ## the Project window's
    crs: CrsChooser ## the coordinate-system chooser (its search text and pick only)
    qcEditing: int ## the QC limit box being typed in (0: none)
    qcDraft: float64 ## ... as typed so far
    qcRefusal: string ## why the last QC limit typed was refused ("": none)

  ProjectOutput* = object
    commands*: seq[Command]
    ask*: ProjectAsk   ## a folder dialog to show
    askAt*: string     ## where it starts
    clearSurvey*: bool ## Clear survey was clicked: ask for its confirmation
    readJob*: bool     ## the Job counts section is on screen
    clearJobs*: bool   ## Clear job counts was clicked: ask for its confirmation
    jobKind*: string   ## another gather kind was clicked: ask for that change
    needCatalog*: bool ## the chooser wants the list of coordinate systems: ask the state for it

proc open*(ui: var ProjectUi) =
  ## Shows the Project window, in front.
  ui.shown = true
  ui.bringUp = true

proc openSensors*(ui: var ProjectUi) =
  ## Shows the Project window, in front, with its Sensors section open and in view.
  ui.open()
  ui.sensorsAsked = 3 # the window is laid out before the scroll can reach the section

proc startNew*(ui: var ProjectUi; place, folder: string) =
  ## Shows a fresh New project draft with a starting place and data folder.
  ui.making = true
  ui.submitted = false
  ui.bringUp = true
  ui.place = place
  ui.data = if folder.len > 0: @[folder] else: @[]
  let name = if folder.len > 0: folder.extractFilename else: ""
  for i in 0 ..< ui.name.len: ui.name[i] = '\0'
  for i, c in name:
    if i < ui.name.high: ui.name[i] = c

proc addData*(ui: var ProjectUi; folder: string) =
  ## Keeps the first spelling of each data folder in the New project window.
  for path in ui.data:
    if path.sameFolder(folder): return
  ui.data.add(folder)

proc placeAgain*(ui: var ProjectUi) = ui.placeAgain = true

proc tip(text: string; marks: ptr Marks = nil; markName = "") =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    if marks != nil: marks[].mark(markName & ".tip:" & text)
    igPopTextWrapPos()
    igEndTooltip()

proc button(label, mark, help: string; enabled: bool; marks: var Marks): bool =
  igBeginDisabled(not enabled)
  result = igButton(label.cstring, ImVec2_c(x: 0, y: 0))
  igEndDisabled()
  marks.mark(mark)
  tip(help, addr marks, mark)

func help(row: OptionDoc): string =
  ## The tooltip of a row: the reason it cannot be used now, else what it does.
  if not row.available and row.whyNot.len > 0: row.whyNot else: row.explain

proc button(row: OptionDoc; suffix, mark: string; marks: var Marks; icon = ""): bool =
  ## A button drawn from its row: label, tooltip, and dimmed when the row is not available.
  button(icon & row.label & suffix, mark, row.help, row.available, marks)

proc place(ui: var ProjectUi; title: string; w, h: float32) =
  let vp = igGetMainViewport()
  let cond = if ui.placeAgain: ImGui_Cond_Always.cint else: ImGui_Cond_FirstUseEver.cint
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2, y: vp.WorkPos.y +
    vp.WorkSize.y / 2), cond, ImVec2_c(x: 0.5, y: 0.5))
  igSetNextWindowSize(ImVec2_c(x: min(igGetFontSize() * w, vp.WorkSize.x - 40),
    y: min(igGetFontSize() * h, vp.WorkSize.y * 0.85)), cond)

proc dim(t: Theme; text: string) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextWrapped("%s", text.cstring)
  igPopStyleColor(1)

proc drawNew(ui: var ProjectUi; title, refusal: string; waiting: bool; t: Theme;
    marks: var Marks; res: var ProjectOutput) =
  if ui.bringUp and not ui.shown:
    igSetWindowFocus_Str(title.cstring)
  let vp = igGetMainViewport()
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2, y: vp.WorkPos.y +
    vp.WorkSize.y / 2), ImGui_Cond_Appearing.cint, ImVec2_c(x: 0.5, y: 0.5))
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 36, y: 0),
    ImVec2_c(x: igGetFontSize() * 60, y: vp.WorkSize.y - 40), nil, nil)
  var open = true
  if igBegin(title.cstring, addr open, ImGui_WindowFlags_NoDocking.cint or
      ImGui_WindowFlags_AlwaysAutoResize.cint):
    ui.focus.watch()
    marks.markWindow("newproject")
    let rows = newProjectDocs()
    t.dim("A folder of its own for this job: what you do to its files, its survey (imported " &
      "once, never again), its filters, presets and windows. Copy the folder to hand the job " &
      "over. Data folders are never written to.")
    igBeginDisabled(waiting)
    igTextUnformatted(rows[npName].label.cstring, nil)
    marks.mark("newproject.name.label")
    igSameLine(igGetFontSize() * 7, -1)
    igSetNextItemWidth(-1)
    discard igInputText("##projectname", cast[cstring](addr ui.name[0]), csize_t(ui.name.len),
      0, nil, nil)
    marks.mark("newproject.name")
    tip(rows[npName].help, addr marks, "newproject.name")
    let name = ($cast[cstring](addr ui.name[0])).strip
    igTextUnformatted(rows[npPlace].label.cstring, nil)
    marks.mark("newproject.place.label")
    igSameLine(igGetFontSize() * 7, -1)
    igTextUnformatted((if ui.place.len > 0: ui.place else: "(choose a place)").cstring, nil)
    igSameLine(0, -1)
    if button(ChoosePlaceWords & "##place", "newproject.place", rows[npPlace].help, true, marks):
      res.ask = paPlace
      res.askAt = ui.place
    igSeparatorText("Data folders")
    var gone = -1
    for i, d in ui.data:
      igPushID_Int(cint(i))
      igTextUnformatted((IconFolder & "  " & d).cstring, nil)
      igSameLine(0, -1)
      if igSmallButton(rows[npRemove].label.cstring): gone = i
      let mark = "newproject.remove." & $i
      marks.mark(mark)
      tip(rows[npRemove].help, addr marks, mark)
      igPopID()
    if gone >= 0: ui.data.delete(gone)
    if ui.data.len == 0: igTextDisabled("None yet: add the folders the job's records are in.")
    if rows[npAddData].button("", "newproject.adddata", marks, IconOpenFolder & "  "):
      res.ask = paData
      res.askAt = if ui.data.len > 0: ui.data[^1] else: ""
    igSeparatorText("Take along")
    discard igCheckbox(rows[npPresets].label.cstring, addr ui.takePresets)
    marks.mark("newproject.presets")
    tip(rows[npPresets].help, addr marks, "newproject.presets")
    let why = if name.len == 0: "a name is needed" else: projectNameProblem(name)
    let dir = if ui.place.len > 0 and name.len > 0: ui.place / name else: ""
    var inside = ""
    for d in ui.data:
      if dir.len > 0 and dir.isInside(d): inside = d
    if why.len > 0 and name.len > 0:
      igTextColored(vec4(t.roles[rlWarning]), "%s", ("The name cannot be used: " & why).cstring)
    elif inside.len > 0:
      igTextColored(vec4(t.roles[rlWarning]), "%s", ("It would be inside the data folder " &
        inside & ", which is never written to.").cstring)
    elif dir.len > 0: t.dim("The project's folder: " & dir)
    igSpacing()
    var make = rows[npMake]
    make.available = why.len == 0 and dir.len > 0 and inside.len == 0
    if make.button("", "newproject.make", marks) and ui.focus.acts:
      # The arrangement as it is now: the frontend reports a change a frame after it.
      res.commands.add Command(kind: ckLayout, arrangement: $igSaveIniSettingsToMemory(nil))
      inc ui.attempt
      res.commands.add Command(kind: ckNewProject, projectPath: dir, projectName: name,
        dataFolders: ui.data, takePresets: ui.takePresets, newProjectAttempt: ui.attempt)
      ui.submitted = true
    igEndDisabled()
    igSameLine(0, -1)
    let escape = igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint) and
      igIsKeyPressed_Bool(ImGui_Key_Escape, false)
    if rows[npCancel].button("##newproject", "newproject.cancel", marks) or escape:
      ui.making = false
    if refusal.len > 0:
      igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * 42)
      igTextColored(vec4(t.roles[rlWarning]), "%s", refusal.cstring)
      marks.mark("newproject.refusal:" & refusal)
      igPopTextWrapPos()
    ui.focus.settle()
  igEnd()
  if not open: ui.making = false

func stateWords(s: PlaceState): string =
  case s
  of psLooking: "looking..."
  of psFound: "found"
  of psMissing: "missing"
  of psNotAnswering: "not answering"

func originalWords(s: OriginalState): string =
  case s
  of osLooking: "looking..."
  of osAsCopied: "as imported"
  of osChanged: "changed since it was imported"
  of osNotFound: "original not found: the project uses the records it holds"

proc lastOpened(c: FileRecord): string =
  if c.opened == Time(): "" else: " (last opened " & c.opened.utc.format("yyyy-MM-dd HH:mm") &
    " UTC)"

proc drawShownFile(ui: var ProjectUi; st: AppState; t: Theme; marks: var Marks;
    res: var ProjectOutput) =
  ## The file the plot shows: whether its edits are being checked, and the
  ## earlier outputs of its name, whose edits are not its own.
  let shown = st.shownFile(st.findPanel(MainPanel))
  if shown < 0: return
  let s = st.sessions[shown]
  let checking = st.checkingWords(s.path)
  if checking.len > 0:
    igTextColored(vec4(t.roles[rlWarning]), "%s", (IconWarning & "  " & checking &
      ". Its edits wait until that is done: none is shown or taken meanwhile.").cstring)
  let earlier = st.earlierOf(s.path)
  if earlier.len == 0: return
  igSeparatorText(("Edits kept apart for " & s.name).cstring)
  t.dim("Edits made on other contents under the same name, or on a content its own is not " &
    "proven to be, are not applied to it. They are kept, to apply or to forget.")
  for i, c in earlier:
    igPushID_Int(cint(4000 + i))
    let made = (if c.opened == Time(): "an earlier day" else:
      c.opened.local.format("yyyy-MM-dd HH:mm"))
    let on = if c.name.len > 0: c.name else: s.name
    let marksKept =
      if c.marks > 0: ". " & keptWords(EditLists(), c.marks) & " kept." else: ""
    let rowText = if c.unconfirmed:
      "Edits you made on " & on & " on " & made & ", not confirmed as made " &
        "on this content: " & keptWords(c.edits) & marksKept
    else:
      "Edits: " & keptWords(c.edits) & marksKept & lastOpened(c)
    igPushTextWrapPos(0)
    igTextUnformatted(rowText.cstring, nil)
    igPopTextWrapPos()
    marks.mark("project.earlier." & $i)
    marks.mark("project.earlier.text." & $i & " " & rowText)
    let rows = st.earlierDocs(s, c, i)
    if rows[epApply].button("", "project.earlier.apply." & $i, marks) and
        ui.focusProject.acts:
      res.commands.add Command(kind: ckImportEdits, panel: MainPanel, listPath: c.doc,
        replaceEdits: c.unconfirmed)
    igSameLine(0, -1)
    if rows[epForget].button("", "project.earlier.forget." & $i, marks) and
        ui.focusProject.acts:
      res.commands.add Command(kind: ckForgetFiles, forget: @[c.doc])
    igPopID()

proc figureBox(ui: var ProjectUi; row: OptionDoc; mark: string; value: float64;
    marks: var Marks): Option[string] =
  ## One sensor figure's box, blank while `value` is 0. Once the user has finished a change,
  ## the text typed, stripped.
  var buf: array[32, char]
  if ui.editing == mark: buf = ui.draft
  elif value != 0:
    let text = &"{value:g}"
    for i in 0 ..< min(text.len, buf.len - 1): buf[i] = text[i]
  igSetNextItemWidth(igGetFontSize() * 7)
  discard igInputText(("##" & mark).cstring, cast[cstring](addr buf[0]), csize_t(buf.len),
    ImGui_InputTextFlags_AutoSelectAll.cint, nil, nil)
  if igIsItemDeactivatedAfterEdit(): result = some(($cast[cstring](addr buf[0])).strip)
  if igIsItemActive(): (ui.editing, ui.draft) = (mark, buf)
  elif ui.editing == mark: ui.editing = ""
  marks.mark(mark)
  tip(row.help, addr marks, mark)

proc sendFigure(ui: var ProjectUi; res: var ProjectOutput; row: SensorRow; part: SensorPart;
    unit: SensitivityUnit; text: string) =
  ## The command for `text` typed in the box `part` of `row`, `unit` the combo's: an empty
  ## box takes the figure away. A text that is no figure, or one the row cannot hold, is
  ## said under the section and nothing is sent.
  var cmd = Command(kind: ckSensor, sensorComponent: int(row.component))
  var edit = SensorEdit()
  var number = 0.0
  ui.sensorRefusal = ""
  if text.len == 0:
    let had = case part
      of spNaturalHz: row.naturalHz
      of spDamping: row.damping
      else: row.value
    if had == 0: return
    case part
    of spNaturalHz: cmd.sensorClearNaturalHz = true
    of spDamping: cmd.sensorClearDamping = true
    else: cmd.sensorClearValue = true
  elif parseFloatGuarded(text, number) != text.len:
    ui.sensorRefusal = "\"" & text & "\" is not a number"
    return
  else:
    case part
    of spNaturalHz: (cmd.sensorNaturalHz, edit.naturalHz) = (number, some(number))
    of spDamping: (cmd.sensorDamping, edit.damping) = (number, some(number))
    else:
      (cmd.sensorValue, cmd.sensorUnit) = (number, $unit)
      (edit.value, edit.unit) = (some(number), unit)
    ui.sensorRefusal = row.refusal(edit)
    if ui.sensorRefusal.len > 0: return
  res.commands.add cmd

proc drawSensors(ui: var ProjectUi; st: AppState; t: Theme; marks: var Marks;
    res: var ProjectOutput; fixed: array[ProjectOption, OptionDoc]) =
  ## The sensors: one row per component present in the open files or already typed, its
  ## sensitivity as wired and its unit, and what is converted.
  if ui.sensorsAsked > 0: igSetNextItemOpen(true, 0)
  let open = igCollapsingHeader_TreeNodeFlags("Sensors##sensors", 0)
  marks.mark("project.sensors")
  if ui.sensorsAsked > 0:
    igSetScrollHereY(0)
    dec ui.sensorsAsked
  if not open: return
  let imperial = st.settings.units == usImperial
  t.dim((if st.inProject: "Sensors are kept in the project" else:
    "No project is open: these sensors hold for this run only") & ". They turn the status " &
    "bar's raw amplitude into physical units, with the counts-to-volts factor the file itself " &
    "gives.")
  t.dim("Type the sensitivity as wired: a data sheet's figure is usually the open-circuit " &
    "sensitivity, and a damping shunt lowers it, so use the figure for your shunt.")
  t.dim("Only the flat band is converted: below the sensor's natural frequency the true " &
    "motion is larger than shown.")
  t.dim("A geophone's natural frequency and damping are kept with its row; the plot and " &
    "the readout do not use them.")
  t.dim("Physical units divide volts by this one number. That is right in the sensor's flat " &
    "band, above its natural frequency; the sensor's response is not removed.")
  igTextUnformatted("Raw amplitude in:", nil)
  for a in AmplitudeIn:
    igSameLine(0, 8)
    let row = fixed[[poAmpCounts, poAmpVolts, poAmpPhysical][ord(a)]]
    if igRadioButton_Bool(row.label.cstring, st.settings.amplitudeIn == a) and
        st.settings.amplitudeIn != a:
      res.commands.add Command(kind: ckSettings, settings: st.settings.withAmplitudeIn(a))
    marks.mark("project.amplitude." & $a)
    tip(row.help, addr marks, "project.amplitude." & $a)
  let comps = st.presentComponents
  if comps.len == 1:
    t.dim("Open a seismic file to list its components here.")
  for c in comps:
    igPushID_Int(cint(c))
    let have = st.sensors.get(c)
    let row = have.get(SensorRow(component: c))
    let units = unitsFor(kindOf(c), imperial)
    var unit = units[0]
    if row.value != 0: unit = row.unit
    elif ui.unitPicked[c] in 0'i8 ..< int8(units.len): unit = units[ui.unitPicked[c]]
    let rows = st.sensorDocs(c, some(unit))
    igTextUnformatted(rows[spValue].label.cstring, nil)
    igSameLine(max(igGetFontSize() * 17, 0), -1)
    let typed = ui.figureBox(rows[spValue], "project.sensor.value." & $c, row.value, marks)
    igSameLine(0, 6)
    var picked = unit
    let preview = rows[spUnit].label
    let font = igGetFontSize()
    igSetNextItemWidth(max(font * 8, igCalcTextSize(preview.cstring, nil, false, -1).x + font * 2))
    if igBeginCombo("##unit", preview.cstring, 0):
      for u in units:
        let label = $u
        if igSelectable_Bool(label.cstring, u == unit, 0, ImVec2_c(x: 0, y: 0)): picked = u
        marks.mark("project.sensor.unit.choice." & $c & ":" & label)
      igEndCombo()
    marks.mark("project.sensor.unit." & $c)
    marks.mark("project.sensor.unit.preview." & $c & ":" & preview)
    tip(rows[spUnit].help, addr marks, "project.sensor.unit." & $c)
    if picked != unit:
      ui.unitPicked[c] = int8(units.find(picked))
      if row.value != 0:
        ui.sendFigure(res, row, spValue, picked, &"{row.value}")
    elif typed.isSome:
      ui.sendFigure(res, row, spValue, unit, typed.get)
    if have.isSome:
      igSameLine(0, 6)
      if igSmallButton(rows[spRemove].label.cstring):
        ui.sensorRefusal = ""
        res.commands.add Command(kind: ckSensor, sensorComponent: int(c), sensorForget: true)
      marks.mark("project.sensor.remove." & $c)
      tip(rows[spRemove].help, addr marks, "project.sensor.remove." & $c)
    if st.constantsShown(c, unit):
      igIndent(0)
      for (part, value) in [(spNaturalHz, row.naturalHz), (spDamping, row.damping)]:
        if part == spDamping: igSameLine(0, 16)
        igAlignTextToFramePadding()
        igTextUnformatted(rows[part].label.cstring, nil)
        igSameLine(0, 6)
        let mark = if part == spDamping: "project.sensor.damping." & $c
          else: "project.sensor.naturalHz." & $c
        let figure = ui.figureBox(rows[part], mark, value, marks)
        if figure.isSome: ui.sendFigure(res, row, part, unit, figure.get)
      if row.incomplete: t.dim(row.incompleteText)
      igUnindent(0)
    igPopID()
  if ui.sensorRefusal.len > 0:
    igTextColored(vec4(t.roles[rlWarning]), "%s",
      ("Not kept: " & ui.sensorRefusal.strip(chars = {'.'}) & ".").cstring)
    marks.mark("project.sensor.refusal")

proc drawCrs(ui: var ProjectUi; st: AppState; t: Theme; marks: var Marks;
    res: var ProjectOutput) =
  ## The coordinate system: the project's (the run's with no project open), with Change and
  ## Clear. Every change is a command; a project with a survey shows it dimmed and says why.
  let open = igCollapsingHeader_TreeNodeFlags("Coordinate system##crs", 0)
  marks.mark("project.crs")
  if not open: return
  let locked = st.crsLocked
  let frozen = locked
  let crs = st.mapCrs
  if not st.inProject:
    t.dim("No project is open: the system chosen holds for this run only.")
  igBeginDisabled(frozen)
  if crs.isSome:
    let c = crs.get
    let unit = unitWords(c.unit)
    igTextWrapped("%s", ((if c.name.len > 0: c.name else: "custom system") & ", " &
      (if c.code.len > 0: c.code else: "no code") & (if unit.len > 0: ", " &
          unit else: "")).cstring)
    marks.mark("project.crs.text")
  else:
    igTextWrapped("%s", "Not set: survey coordinates are drawn as the files give them, and a " &
      "survey in another system cannot be transformed. Choose the system the data are in.")
    marks.mark("project.crs.text")
  let rows = st.projectDocs
  if rows[poCrsChange].button("##crs", "project.crs.change", marks):
    ui.crs.open()
  if crs.isSome:
    igSameLine(0, -1)
    if rows[poCrsClear].button("##crs", "project.crs.clear", marks):
      res.commands.add Command(kind: ckProjectCrs, crsCode: "")
  igEndDisabled()
  if frozen and st.surveyMissingGrids.len > 0:
    igSameLine(0, -1)
    if rows[poCrsGrids].button("", "project.crs.grids", marks):
      ui.crs.open()
  let code = ui.crs.drawCrsChooser(st, t, marks, res.needCatalog, gridsOnly = frozen)
  if code.len > 0:
    res.commands.add Command(kind: ckProjectCrs, crsCode: code)

proc qcNumber(ui: var ProjectUi; id: int; row: OptionDoc; mark, format: string; value: float64;
    marks: var Marks; typed: var float64; indent = 0.0): bool =
  ## One QC limit's box: its label, the value in effect (the draft while it is typed in).
  ## True when the user has finished a change, the number in `typed`.
  if indent > 0: igIndent(indent)
  igAlignTextToFramePadding()
  igTextUnformatted(row.label.cstring, nil)
  igSameLine(max(igGetFontSize() * 13, 0), -1)
  var v = if ui.qcEditing == id: ui.qcDraft else: value
  igSetNextItemWidth(igGetFontSize() * 7)
  if igInputDouble(("##qc" & $id).cstring, addr v, 0, 0, format.cstring,
      ImGui_InputTextFlags_AutoSelectAll.cint):
    (ui.qcEditing, ui.qcDraft) = (id, v)
  result = igIsItemDeactivatedAfterEdit()
  if igIsItemActive(): (ui.qcEditing, ui.qcDraft) = (id, v)
  elif ui.qcEditing == id: ui.qcEditing = 0
  marks.mark(mark)
  tip(row.help, addr marks, mark)
  typed = v
  if indent > 0: igUnindent(indent)

proc qcSend(ui: var ProjectUi; res: var ProjectOutput; cmd: Command) =
  ## Sends a QC limits command; a value it would refuse is also said under the section,
  ## in the command's own words.
  ui.qcRefusal = limitsProblem(cmd.qcSetAmplitude, cmd.qcSetNoise, cmd.qcSetTolerance,
    cmd.qcAmplitude, cmd.qcNoise, cmd.qcPositionTolerance, cmd.qcNoiseFields,
    cmd.qcSetSnr, cmd.qcMinSnrDb)
  res.commands.add cmd

func originWords(own: bool): string =
  if own: "this project's" else: "the program's"

proc usePrograms(ui: var ProjectUi; res: var ProjectOutput; marks: var Marks;
    part: string; row: OptionDoc; cmd: Command) =
  ## The button that gives one QC group back to the program. The caller draws it
  ## only when that group is the project's.
  igSameLine(0, -1)
  let mark = "project.qc.useprogram." & part
  if row.button("##" & part, mark, marks):
    ui.qcSend(res, cmd)

proc drawQcLimits(ui: var ProjectUi; st: AppState; t: Theme; marks: var Marks;
    res: var ProjectOutput) =
  ## The QC limits in effect, including the optional minimum SNR for the Map filter.
  ## Every change is a `ckQcLimits` command.
  ## A group this project keeps has "Use the program's", which gives that group back.
  let open = igCollapsingHeader_TreeNodeFlags("QC limits##qclimits", 0)
  marks.mark("project.qclimits")
  if not open: return
  let own = st.project.doc.qcLimits
  t.dim("A limit set here is this project's: every count and report made from now on uses " &
    "it. Noise fields and other groups left unset use the program's values.")
  marks.mark("project.qc.note")
  t.dim(LimitsKeepCounts)
  marks.mark("project.qc.counts:" & LimitsKeepCounts)
  var typed = 0.0
  let rows = st.projectDocs
  let a = st.amplitudeInEffect
  igTextUnformatted(("Amplitude: " & originWords(own.hasAmplitude)).cstring, nil)
  marks.mark("project.qc.amplitude " & (if own.hasAmplitude: "project" else: "program"))
  if own.hasAmplitude:
    ui.usePrograms(res, marks, "amplitude", rows[poUseAmplitude],
      Command(kind: ckQcLimits, qcClearAmplitude: true))
  var next = a
  var done = false
  if ui.qcNumber(1, rows[poClipRun], "project.qc.clipRun", "%.0f", float64(a.clipRun), marks,
      typed, 12):
    next.clipRun = int(clamp(round(typed), -1e9, 1e9))
    done = true
  if ui.qcNumber(2, rows[poClipTolerance], "project.qc.clipTolerance", "%.6g", a.clipTolerance,
      marks, typed, 12):
    next.clipTolerance = typed
    done = true
  if ui.qcNumber(3, rows[poSpikeFactor], "project.qc.spikeFactor", "%.6g", a.spikeFactor, marks,
      typed, 12):
    next.spikeFactor = typed
    done = true
  if ui.qcNumber(4, rows[poSpikeHalfWindow], "project.qc.spikeHalfWindow", "%.6g",
      a.spikeHalfWindowMs, marks, typed, 12):
    next.spikeHalfWindowMs = typed
    done = true
  if ui.qcNumber(5, rows[poDcRatio], "project.qc.dcRatio", "%.6g", a.dcRatio, marks, typed, 12):
    next.dcRatio = typed
    done = true
  if ui.qcNumber(6, rows[poOutlierZ], "project.qc.outlierZ", "%.6g", a.outlierZ, marks, typed,
      12):
    next.outlierZ = typed
    done = true
  if done:
    ui.qcSend(res, Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: next))

  igTextUnformatted("Noisy-trace area", nil)
  if own.hasNoise:
    ui.usePrograms(res, marks, "noise", rows[poUseNoise],
      Command(kind: ckQcLimits, qcClearNoise: true))
  let source = noiseOverrideWords(own.noiseSet)
  igTextWrapped(source.cstring)
  marks.mark("project.qc.noise source " & source)
  let n = st.noiseInEffect
  var nn = n
  var noiseFields: set[NoiseKept]
  igIndent(12)
  for c in NoiseChoice:
    let row = rows[[poNoiseAuto, poNoiseTime, poNoiseRadius, poNoiseSteps][ord(c)]]
    if igRadioButton_Bool(row.label.cstring, n.choice == c) and n.choice != c:
      nn.choice = c
      noiseFields.incl NoiseKept.Area
    marks.mark("project.qc.noise choice " & NoiseChoiceNames[c])
    tip(row.help, addr marks, "project.qc.noise choice " & NoiseChoiceNames[c])
  igUnindent(12)
  case n.choice
  of ncAuto:
    if ui.qcNumber(24, rows[poFallbackBox], "project.qc.noiseSteps", "%.0f", float64(n.steps),
        marks, typed, 12):
      nn.steps = int(clamp(round(typed), -1e9, 1e9))
      noiseFields.incl NoiseKept.Steps
  of ncTime:
    if ui.qcNumber(21, rows[poTimeBox], "project.qc.noiseTime", "%.1f", n.edgeMs, marks, typed,
        12):
      nn.edgeMs = typed
      noiseFields.incl NoiseKept.Time
  of ncRadius:
    if ui.qcNumber(22, rows[poRadiusBox], "project.qc.noiseRadius", "%.1f", n.radius, marks,
        typed, 12):
      nn.radius = typed
      noiseFields.incl NoiseKept.Radius
  of ncSteps:
    if ui.qcNumber(24, rows[poStepsBox], "project.qc.noiseSteps", "%.0f", float64(n.steps),
        marks, typed, 12):
      nn.steps = int(clamp(round(typed), -1e9, 1e9))
      noiseFields.incl NoiseKept.Steps
  igIndent(12)
  var b = n.allLines
  if igCheckbox(rows[poAllLines].label.cstring, addr b):
    nn.allLines = b
    noiseFields.incl NoiseKept.AllLines
  marks.mark("project.qc.noise all lines")
  tip(rows[poAllLines].help, addr marks, "project.qc.noise all lines")
  b = n.templateOnly
  if igCheckbox(rows[poTemplateOnly].label.cstring, addr b):
    nn.templateOnly = b
    noiseFields.incl NoiseKept.TemplateOnly
  marks.mark("project.qc.noise template only")
  tip(rows[poTemplateOnly].help, addr marks, "project.qc.noise template only")
  igUnindent(12)
  if noiseFields != {}:
    ui.qcSend(res, Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: nn,
      qcNoiseFields: noiseFields))

  igTextUnformatted(("Header position tolerance: " &
    originWords(own.hasPositionTolerance)).cstring, nil)
  marks.mark("project.qc.tolerance " & (if own.hasPositionTolerance: "project" else: "program"))
  if own.hasPositionTolerance:
    ui.usePrograms(res, marks, "tolerance", rows[poUseTolerance],
      Command(kind: ckQcLimits, qcClearTolerance: true))
  if ui.qcNumber(30, rows[poTolerance], "project.qc.toleranceValue", "%.6g",
      st.positionToleranceSetting, marks, typed, 12):
    ui.qcSend(res, Command(kind: ckQcLimits, qcSetTolerance: true, qcPositionTolerance: typed))
  let snr = own.minSnrDb
  if ui.qcNumber(31, rows[poMinSnr], "project.qc.minSnrDb", (if snr.isSome: "%.6g" else: ""),
      snr.get(NaN), marks, typed, 12):
    ui.qcSend(res, Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: typed))
  if snr.isSome:
    igSameLine(0, -1)
    if rows[poClearSnr].button("##snrLimit", "project.qc.clearSnr", marks):
      ui.qcSend(res, Command(kind: ckQcLimits, qcClearSnr: true))
  if ui.qcRefusal.len > 0:
    igTextColored(vec4(t.roles[rlWarning]), "%s", ("Not kept: " & ui.qcRefusal & ".").cstring)
    marks.mark("project.qc.refused")

proc removeFolderButton(ui: ProjectUi; i: int; row: OptionDoc; path: string;
    marks: var Marks; res: var ProjectOutput) =
  ## The Remove button of data folder row `i`, the first thing in the row: takes the folder
  ## off the project's list, with no confirmation (adding it again is one click) and nothing
  ## on disk touched.
  if row.button("", "project.folder.remove." & $i, marks) and ui.focusProject.acts:
    res.commands.add Command(kind: ckProjectFolder, folderAction: faRemove, folderPath: path)

proc drawProject(ui: var ProjectUi; title: string; st: AppState; t: Theme; marks: var Marks;
    res: var ProjectOutput; notice: string) =
  let p = st.project
  let rows = st.projectDocs
  ui.place(title, 44, 56)
  var open = true
  if igBegin(title.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    ui.focusProject.watch()
    marks.markWindow("project")
    ui.drawShownFile(st, t, marks, res)
    if not st.inProject:
      let opening = st.projectOpening
      ui.qcRefusal = ""
      igTextDisabled((if opening.len > 0: "Opening " & opening & "..." else:
        "No project is open. Project > New project... makes one; Project > Open project... opens " &
        "one.").cstring)
      ui.drawCrs(st, t, marks, res)
      ui.drawSensors(st, t, marks, res, rows)
    else:
      igTextUnformatted((IconFolder & "  " & p.doc.name).cstring, nil)
      t.dim(p.dir)
      t.dim(st.databaseBackupLine)
      if notice.len > 0:
        igSeparator()
        igTextWrapped("%s", notice.cstring)
        marks.mark("project.survey.notice")
        if rows[poImportAgain].button("", "project.survey.again", marks,
            IconSync & "  ") and ui.focusProject.acts:
          res.commands.add Command(kind: ckImportAgain)
        if p.surveyNote.len > 0: igTextWrapped("%s", p.surveyNote.cstring)
      if p.offer:
        igSeparator()
        igTextColored(vec4(t.roles[rlWarning]), "%s", (IconWarning & "  A survey file changed " &
          "since it was imported. The project uses the records held at import until you " &
          "update it.").cstring)
        if rows[poUpdate].button("", "project.update", marks, IconSync & "  ") and
            ui.focusProject.acts:
          res.commands.add Command(kind: ckUpdateSurvey)
        igSameLine(0, -1)
        igTextDisabled("or leave it: the held records stay")
      igSeparatorText("Data folders")
      for i, d in p.doc.data:
        igPushID_Int(cint(i))
        let look = if i < p.folders.len: p.folders[i] else: PlaceLook()
        let where = p.doc.dataFolderPlace(p.folders, i)
        # the buttons come before the path: a long one runs on to the right, where the
        # window cuts it, and cannot push them out of it
        let folder = st.folderDocs(i)
        ui.removeFolderButton(i, folder[fpRemove], where, marks, res)
        igSameLine(0, -1)
        if look.state == psMissing:
          if folder[fpLocate].button("", "project.locate." & $i, marks):
            ui.locating = if d.absolute.len > 0: d.absolute else: d.path
            res.ask = paLocate
            res.askAt = p.dir.parentDir
          igSameLine(0, -1)
          igTextColored(vec4(t.roles[rlWarning]), "%s", (IconWarning & "  " & d.displayName &
            ": missing (last at " & where & ")").cstring)
        else:
          if folder[fpList].button("", "project.folder.list." & $i, marks):
            res.commands.add Command(kind: ckBrowse, paths: @[look.path], showFirst: true)
          igSameLine(0, -1)
          igTextUnformatted((IconFolder & "  " & where & "  (" & stateWords(look.state) &
            ")").cstring, nil)
          marks.mark("project.folder." & $i)
        igPopID()
      if rows[poAddFolder].button("", "project.adddata", marks, IconOpenFolder & "  "):
        res.ask = paData
        res.askAt = p.dir.parentDir
      let surveyOpen = igCollapsingHeader_TreeNodeFlags("Survey##survey", 0)
      marks.mark("project.survey.header")
      if surveyOpen:
        if not p.surveyHeld:
          if notice.len == 0:
            igTextDisabled("None imported: Project > Survey > Import survey imports it into the " &
              "project, once.")
        else:
          let state = case p.survey
            of srNone: "not loaded"
            of srLoading: "loading from the project..."
            of srLoaded: "on the map; every file opened is matched to it"
            of srKeeping: "being imported into the database..."
            of srFailed: "could not be made: " & p.surveyNote
          # what the records database holds, published with its list of held files
          let held = heldWords(p.doc.store)
          igTextUnformatted((held & ": " & state).cstring, nil)
          marks.mark("project.survey")
          marks.mark("project.survey:" & held)
          if p.restoreMs > 0:
            t.dim("Restored from the records database in " & formatFloat(p.restoreMs, ffDecimal,
                0) &
              " ms, without reading a survey file.")
          for i, c in p.doc.survey:
            let o = if i < p.originals.len: p.originals[i] else: OriginalLook()
            let line = c.original.displayName & ": " & originalWords(o.state)
            if o.state == osChanged: igTextColored(vec4(t.roles[rlWarning]), "%s", line.cstring)
            else: igTextUnformatted(line.cstring, nil)
            tip("Imported from " & c.original.absolute)
          if rows[poSurveyClear].button("", "project.survey.clear", marks,
              IconTrash & "  ") and ui.focusProject.acts:
            res.clearSurvey = true
        for i, c in p.doc.unheld:
          t.dim(c.original.displayName & ": " & SurveyNotImported)
          marks.mark("project.survey.unheld." & $i)
          tip(c.original.absolute)
      let underlaysOpen = igCollapsingHeader_TreeNodeFlags("Underlays##underlays", 0)
      marks.mark("project.underlays.header")
      if underlaysOpen:
        let kept = keptLines(st.project.doc.underlays)
        for i, line in kept:
          igTextUnformatted(line.cstring, nil)
          marks.mark("project.underlay." & $i)
        if kept.len == 0:
          igTextDisabled("None")
          marks.mark("project.underlays none")
      ui.drawCrs(st, t, marks, res)
      ui.drawSensors(st, t, marks, res, rows)
      ui.drawQcLimits(st, t, marks, res)
      let job = drawJobSection(st, t, marks, rows)
      res.readJob = job.read
      if ui.focusProject.acts:
        res.clearJobs = job.clear
        res.jobKind = job.kind
        res.commands.add job.commands
      igSeparator()
      if rows[poClose].button("", "project.close", marks, IconClose & "  "):
        res.commands.add Command(kind: ckCloseProject)
    ui.focusProject.settle()
  igEnd()
  if not open: ui.shown = false

proc pollGridFolders*(ui: var ProjectUi; st: var AppState) =
  ## Handles grid job results while the Project window or its chooser is closed.
  ui.crs.pollGridFolders(st)

proc drawProjectWindows*(ui: var ProjectUi; projectTitle, newTitle: string; st: AppState;
    t: Theme; marks: var Marks): ProjectOutput =
  ## The windows that are open. The Project window comes forward once when
  ## the project offers Update or Import again.
  result = ProjectOutput()
  let notice = st.surveyNotice
  let offered = st.inProject and (st.project.offer or notice.len > 0)
  if offered and not ui.wasOffered: ui.open()
  ui.wasOffered = offered
  let shown = st.shownFile(st.findPanel(MainPanel))
  let earlier = if shown >= 0: st.earlierOf(st.sessions[shown].path).len else: 0
  if earlier > ui.earlierSeen: ui.open() # an earlier output said: shown where it can be acted on
  ui.earlierSeen = earlier
  if ui.making:
    let outcome = if ui.submitted: st.newProjectOutcome(ui.attempt) else: none(string)
    if outcome == some(""):
      ui.making = false
    else:
      ui.drawNew(newTitle, outcome.get(""), ui.submitted and outcome.isNone, t, marks, result)
  if ui.shown:
    if ui.bringUp: igSetWindowFocus_Str(projectTitle.cstring)
    ui.drawProject(projectTitle, st, t, marks, result, notice)
  ui.bringUp = false
  ui.placeAgain = false
