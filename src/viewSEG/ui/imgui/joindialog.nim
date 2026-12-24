## The "Import survey" window (Project > Survey > Import survey): a survey's files
## put on the map and matched to an open file's
## traces, in memory (`ckJoin`, `core/join`; the code keeps parseSEG's word,
## the join); with no file open, put on the map only.
##
## After the survey files and preview, Match to names the open file whose
## traces to match. Coordinates and units and Line names and channels start
## collapsed. Import uses their settings whether open or closed. Warnings about
## units, headers, line mappings and file readings stay above Import. Invalid
## columns and unknown file kinds disable Import. A preview without data only
## warns because later lines may hold records. Last import
## shows the report and offers "Select unmatched traces" for a partial match.
## The window opens in merge mode. While a project is open it offers overwrite
## and previews what that overwrite would replace.
## **Units and the CRS come from the headers first:** each dropdown starts at
## what the headers say, and the user only confirms or corrects. The import's units
## label the map and the status bar. A survey file's headers are read as soon
## as it is chosen (its first bytes, on a job: `ckSurveyUnits`), so the
## survey's box shows what they say, and the files that disagree are named;
## sending Import checks their stamps again, and again when its report arrives:
## a cached header whose stamp differs is read again, so a loaded row uses the
## header at the stamp Import read. A known layer unit can supply the initial
## value, but a listed row also needs a head for the watch to refresh.
## The seismic file's box follows the survey's where its own headers say
## nothing, or only "feet" (SEG-Y cannot tell the US survey foot from the
## international), so the user enters a unit once at most; a metres-against-
## feet conflict is a warning. The options are remembered (the settings); the
## units the user chose by hand are the state's (`ckChooseUnit`,
## `unitChoices`): a survey's by its files, a seismic file's by its path;
## nothing the headers say replaces them, and "As the headers say" in the
## dropdown takes one back.
##
## **The preview:** click a file row or its arrow `>` to show its lines. The first ticked
## file is shown by default. Its `v` hides the lines until another selection or program exit.
## Loaded files have a separate tick box.
## An added row gets its kind from the units lookup. The preview job
## reads each ticked file with that kind for its row summary. Only the selected
## file keeps its lines, including when selected while unticked.
## Its preview fills the spare height in whole rows under a pinned ruler, with field bands
## and dimmed headers. A held reading is drawn only for the file it was made for.
## Selecting a file whose kind is still being read says so and does not show
## another file's columns, lines or sentence.
## Once their kinds are known, only the last chosen X stays ticked. Unticked rows keep their
## reading choices.
## Columns, Header rows and Read as edit one SPS row. Import sends each ticked row's choices.
## A record click shows that SPS line's values in Columns and sets From for a selected field.
##
## Fits inside the main window when opened and can be dragged out afterward.
## Tab moves between its controls. Import and Select act only in a window
## that already had focus when clicked.

import std/[options, os, strutils, tables, times]
import imguin/cimgui
from explainmenu import TipWidth
import parseSEG
import ../../core/[coordreport, filekinds, geometry, state]
from ../../core/app/surveyrequest import SpsChoices, problems, readAs
from ../../core/app/surveycolumns import columnProblem
import ../../core/app/surveygate
from ../../core/app/surveypreview import PreviewSummary
import ../../view/[surveyrows, theme]
import chrome, clearsurvey, focus, fonts, icons, style, surveypreviewdraw
from windows import fitNextWindowIntoMain

type
  PreviewSource = object
    path: string
    size: int64
    modified: Time
    kind: FileKind
    readable: bool
    choices: Option[SpsChoices]

  RowJob = object
    source: PreviewSource
    job: JobId = NoJob

  ImportEntry = object
    row: SurveyHead
    input: JoinFile
    choices: SpsChoices
    units: SurveyHead
    loaded: string
    addedIndex: int = -1

  JoinUi* = object
    ## The window's own state between frames.
    shown*: bool                ## the window is open
    bringUp: bool               ## bring it forward next frame
    fitOnOpen: bool             ## fit the kept placement on the first frame after opening
    placeAgain: bool            ## put it back at its first place and size next frame
    focus: FocusClicks
    overwrite: bool             ## "Overwrite the whole survey": off at each opening
    session: SessionId          ## the file chosen; `NoSession`: the one the plot shows
    added: seq[JoinFile]        ## Files added for import, including from Files.
    addRefusal: string          ## why a file was refused by the latest Add
    ticks: SurveyTicks
    drawn: JoinUnits            ## the units Import would send
    drawnNote: string           ## the reason for the seismic file unit
    lineText: array[4096, char] ## the line names, as typed
    lineFrom: seq[LineName]     ## the settings' line names the text was made from
    lineProblems: seq[string]
    footerHeight: cfloat        ## the height measured in the previous frame
    about: SessionId            ## the file `crs` and `fileUnits` are of
    crs: seq[char]              ## its CRS text, for a read-only box
    crsFormat: string
    fileUnits: SurveyUnit       ## what its headers say (`headerUnitOf`)
    reported: int               ## the join report shown last (its serial)
    selected: string            ## Explicit selection, ahead of the first ticked file.
    linesHidden: bool           ## Kept across window opens until a file is selected.
    previewed: PreviewSource
    columnPick: ColumnPick
    summaries: Table[string, RowJob]
    checkHeads: bool            # recheck the rows once after opening, adding files or an import
    importSerial: int           # the join report serial the rows were last rechecked for
    previewJob: JobId = NoJob   # the request whose result belongs to the selected row

  JoinOutput* = object
    commands*: seq[Command]
    addFiles*: bool    ## show the file dialog for survey files to add
    clearSurvey*: bool ## Clear survey was clicked: ask for its confirmation
    stopImport*: bool  ## Ask the current import to stop

func sendsOverwrite*(ticked, inProject: bool): bool =
  ## Whether Import sends the overwrite flag for a ticked box in a project.
  ticked and inProject

proc open*(ui: var JoinUi) =
  ## Shows the window in front with merge selected. Fits it on opening from closed.
  ui.overwrite = false
  ui.addRefusal = ""
  ui.selected = ""
  ui.previewed = PreviewSource()
  ui.columnPick = ColumnPick()
  ui.previewJob = NoJob
  for reading in ui.summaries.mvalues:
    reading.source = PreviewSource()
  ui.checkHeads = true
  ui.fitOnOpen = ui.fitOnOpen or not ui.shown
  ui.shown = true
  ui.bringUp = true

func units*(ui: JoinUi): JoinUnits {.inline.} =
  ## The survey and seismic file units Import would send, even with options closed.
  ui.drawn

func fileNote*(ui: JoinUi): lent string {.inline.} =
  ## The note for the seismic file unit, even with options closed: why it is
  ## not what the headers say ("The headers say feet; taken as US survey
  ## feet, as the survey says"); "" for none.
  ui.drawnNote

proc placeAgain*(ui: var JoinUi) =
  ## Puts the window back at its first place and size when next drawn
  ## (Reset the windows).
  ui.placeAgain = true

proc addFiles*(ui: var JoinUi; paths: openArray[string]) =
  ## Include survey paths in order. The last X takes precedence when rows are read.
  ## Remember the refusal if any path ends in .csv.
  ui.addRefusal = ""
  for given in paths:
    if given.csvSurveyPath:
      ui.addRefusal = CsvSurveyRefusal
    else:
      let p = canonical(given) # as the map's layers name them
      ui.ticks.setIncluded(p, true)
      var known = false
      for f in ui.added:
        if f.path == p: known = true
      if not known:
        ui.added.add JoinFile(path: p)
      ui.checkHeads = true

proc offer*(ui: var JoinUi; paths: openArray[string]) =
  ## Brings Import survey forward, includes the files and shows the first one's lines.
  ## An open window keeps its edits and Overwrite setting. A file on the map that was
  ## unticked is included again unless a later X displaces it.
  ## A .csv path is refused (`CsvSurveyRefusal`); when it is the
  ## first, `selected` names no row and the preview shows the first ticked one. With no paths
  ## it does nothing.
  if paths.len > 0:
    if ui.shown:
      ui.bringUp = true
    else:
      ui.open()
    ui.addFiles(paths)
    ui.selected = canonical(paths[0])
    ui.linesHidden = false

proc tip(text: string; marks: ptr Marks = nil; markName = "") =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    if marks != nil and markName.len > 0: marks[].mark(markName & ".tip:" & text)
    igPopTextWrapPos()
    igEndTooltip()

proc dim(text: string; t: Theme) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc wrapped(text: string; colour: Rgba) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc drawReport(words: seq[string]; colour: Rgba; marks: var Marks) =
  var firstRow = 0
  while firstRow < words.len and not words[firstRow].startsWith(FlaggedStationsHeading):
    wrapped(words[firstRow], colour)
    inc firstRow
  let rows = words.len - firstRow
  if rows > 0:
    var submitted = 0
    let rowHeight = igGetTextLineHeightWithSpacing()
    let height = min(rows, 12).cfloat * rowHeight + igGetStyle().ScrollbarSize
    if igBeginChild_Str("##flagged-stations", ImVec2_c(x: 0, y: height),
        ImGui_ChildFlags_None.cint, ImGui_WindowFlags_HorizontalScrollbar.cint):
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
      let clipper = ImGuiListClipper_ImGuiListClipper()
      ImGuiListClipper_Begin(clipper, rows.cint, rowHeight)
      while ImGuiListClipper_Step(clipper):
        for i in int(clipper.DisplayStart) ..< int(clipper.DisplayEnd):
          igTextUnformatted(words[firstRow + i].cstring, nil)
          inc submitted
      ImGuiListClipper_End(clipper)
      ImGuiListClipper_destroy(clipper)
      igPopStyleColor(1)
    igEndChild()
    marks.mark("join.report rows " & $submitted)

proc marked(marks: var Marks; name: string) =
  ## Marks the item drawn last as `name`, and as "join.focused <name>" while
  ## it has the keyboard focus (Tab moves it).
  marks.mark(name)
  if igIsItemFocused(): marks.mark("join.focused " & name)

proc unitCombo(id: string; shown, headers: SurveyUnit; chosen: bool; marks: var Marks;
    name: string): tuple[picked, byHand: bool; unit: SurveyUnit] =
  ## A dropdown of the units, `shown` now (`chosen`: by the user), with "as
  ## the headers say" (`headers`) first, which takes a choice back; what the
  ## user picked, if anything.
  igSetNextItemWidth(igGetFontSize() * 16)
  let preview = $shown & (if chosen: "  (yours)" else: "")
  if igBeginCombo(id.cstring, preview.cstring, 0):
    if igSelectable_Bool(("As the headers say: " & $headers).cstring, not chosen, 0,
        ImVec2_c(x: 0, y: 0)):
      result = (true, false, headers)
    marks.mark(name & " headers")
    for v in SurveyUnit:
      if igSelectable_Bool(($v).cstring, chosen and v == shown, 0, ImVec2_c(x: 0, y: 0)):
        result = (true, true, v)
      marks.mark(name & " " & $v)
    igEndCombo()
  marks.marked(name)

proc enumCombo[T: enum](id: string; v: var T; width: float32): bool =
  igSetNextItemWidth(width)
  if igBeginCombo(id.cstring, ($v).cstring, 0):
    for x in T:
      if igSelectable_Bool(($x).cstring, x == v, 0, ImVec2_c(x: 0, y: 0)):
        v = x
        result = true
    igEndCombo()

proc setText(buf: var array[4096, char]; text: string) =
  let n = min(text.len, buf.len - 1)
  for i in 0 ..< n: buf[i] = text[i]
  buf[n] = '\0'

proc learn(ui: var JoinUi; st: AppState; i: int) =
  ## What the headers of open file `sessions[i]` say: its CRS and units.
  let s = st.sessions[i]
  if ui.about == s.id: return
  ui.about = s.id
  # Read on the open job: nothing here reads the file (a network drive may hang).
  let text = s.crs.text
  ui.fileUnits = headerUnitOf(s.crs)
  ui.crsFormat = if s.crs.format == ctNone: "" else: $s.crs.format
  ui.crs = newSeq[char](text.len + 1)
  for k, c in text: ui.crs[k] = c

proc drawLineOptions(ui: var JoinUi; opts: var JoinOptions; marks: var Marks): bool =
  ## True when a line name, channel or trace matching option changed.
  if igCheckbox("Use the trailing digits of line names (CLT4960 is line 4960)",
      addr opts.trailingDigits):
    result = true
  marks.marked("join.trailing digits")
  tip("For survey files whose line names are not numbers (SPS 1.0, P1), after the names " &
    "mapped below")
  if opts.lineNames != ui.lineFrom:
    ui.lineFrom = opts.lineNames
    ui.lineText.setText(lineNamesText(opts.lineNames))
  igTextUnformatted("Line names as numbers, one per line (name = number):", nil)
  if igInputTextMultiline("##linenames", cast[cstring](addr ui.lineText[0]),
      csize_t(ui.lineText.len), ImVec2_c(x: -1, y: igGetTextLineHeight() * 3), 0, nil, nil):
    ui.lineProblems.setLen 0
    let names = parseLineNames($cast[cstring](addr ui.lineText[0]), ui.lineProblems)
    if ui.lineProblems.len == 0 and names != opts.lineNames:
      opts.lineNames = names
      ui.lineFrom = names
      result = true
  marks.marked("join.line names")
  if igCheckbox("Several channels per station (multi-component X records)",
      addr opts.multiComponent):
    result = true
  marks.marked("join.components")
  tip("An X record's channel increment k covers k channels per station, components 1 to k; " &
    "off, only every k-th channel is in it")
  igTextUnformatted("The records' check against the relation records (Records, Missing):", nil)
  igAlignTextToFramePadding()
  igTextUnformatted("a record's traces by", nil)
  igSameLine(0, -1)
  if enumCombo("##tracematch", opts.traceMatch, igGetFontSize() * 6): result = true
  tip("A shot is checked against the X record at its source station, a receiver gather " &
    "against the O records at its receiver station; never by a record number. Auto finds " &
    "a record's traces by their receiver stations, else their channel numbers")

func previewRow(ui: JoinUi; st: AppState): int =
  # Count only rows with an arrow, in the order they are drawn.
  result = -1
  if not ui.linesHidden:
    var index = 0
    template consider(path: string; ticked: bool) =
      if path == ui.selected: return index
      if result < 0 and ticked: result = index
      inc index
    for layer in st.survey.layers:
      if layer.origin == loSurveyFile and not st.isMadePath(layer.path):
        consider(layer.path, ui.ticks.included(layer.path))
    for file in ui.added:
      consider(file.path, ui.ticks.included(file.path))

func source(row: SurveyHead; st: AppState): PreviewSource =
  PreviewSource(path: row.file.path, size: row.size, modified: row.modified,
    kind: row.kind, readable: row.problem.len == 0, choices: st.importRow(row.file).choices)

func singleLine(text: string): string =
  text.multiReplace([("\r\n", " "), ("\r", " "), ("\n", " ")])

proc rowSummary(ui: JoinUi; st: AppState; path: string): PreviewSummary =
  let job = if ui.previewed.path == path: ui.previewJob else: ui.summaries.getOrDefault(path).job
  result = st.previewSummary(job)

proc drawFileRow(ui: var JoinUi; path: string; cells: SurveyRowCells; expanded: bool;
    addedIndex: int; readings: seq[RowReading]; drop: var int;
    marks: var Marks): (ImVec2_c, ImVec2_c) =
  # Submit the row controls before the spanning selectable so they get the click first.
  igPushID_Str(path.cstring)
  igTableNextRow(0, 0)
  discard igTableSetColumnIndex(0)
  let arrow = if expanded: "v" else: ">"
  if igSelectable_Bool((arrow & "###lines").cstring, false, 0, ImVec2_c()):
    ui.linesHidden = expanded
    ui.selected = path
  marks.marked("join.select " & cells.name)
  marks.mark("join.selector " & cells.name & " " & arrow & " " & $igGetItemID())
  tip(if expanded: "Hide the first lines" else: "Show this file's first lines below")
  discard igTableSetColumnIndex(1)
  var on = ui.ticks.included(path)
  if igCheckbox("##include", addr on):
    ui.ticks.setIncluded(path, on)
    ui.ticks.resolve(readings)
  let tickMark = if addedIndex < 0: "join.survey " else: "join.tick "
  marks.marked(tickMark & cells.name)
  tip("Include this file in the import")
  if addedIndex >= 0:
    discard igTableSetColumnIndex(8)
    if igSmallButton(IconRemove.cstring): drop = addedIndex
    marks.marked("join.leave " & cells.name)
    tip("Leave it out")

  discard igTableSetColumnIndex(2)
  let pos = igGetCursorScreenPos()
  let flags = ImGui_SelectableFlags_SpanAllColumns.cint
  if igSelectable_Bool("##file", expanded, flags, ImVec2_c(x: 0, y: igGetTextLineHeight())):
    ui.linesHidden = false
    ui.selected = path
  result = (igGetItemRectMin(), igGetItemRectMax())
  marks.marked("join.row " & cells.name)
  let words = cells.details
  tip(path & "\n" & words)
  igSetCursorScreenPos(pos)
  let name = cells.name.singleLine
  igTextUnformatted(name.cstring, nil)
  marks.mark("join.name " & cells.name)
  marks.mark("join.details " & cells.name & " " & words)
  if addedIndex >= 0:
    marks.mark("join.added " & cells.name)
  let columns = if cells.notice.len > 0: "Records differ   " & cells.columns else: cells.columns
  discard igTableSetColumnIndex(3)
  igTextUnformatted(cells.kind.cstring, nil)
  marks.mark("join.kind " & cells.name & " " & cells.kind)
  for i, cell in [cells.revision, cells.count, columns, cells.unread]:
    discard igTableSetColumnIndex(cint(i + 4))
    let text = cell.singleLine
    igTextUnformatted(text.cstring, nil)
  igPopID()

proc updateSummaries(ui: var JoinUi; st: var AppState; heads: seq[SurveyHead]) =
  var current: Table[string, RowJob]
  for row in heads:
    let path = row.file.path
    if row.done and path != ui.previewed.path:
      let wanted = row.source(st)
      var reading = ui.summaries.getOrDefault(path)
      if reading.source == wanted:
        ui.summaries.del(path)
      else:
        reading = RowJob(source: wanted, job: st.requestSurveyPreview(path, row.kind,
          summaryOnly = true))
      current[path] = reading
  for reading in ui.summaries.values:
    st.forgetSummary(reading.job)
  ui.summaries = current

proc close*(ui: var JoinUi; st: var AppState) =
  ## Hide Import survey and retire the background readings for its file rows.
  ui.shown = false
  ui.updateSummaries(st, @[])

proc drawJoin*(ui: var JoinUi; title: string; st: var AppState; t: Theme;
    marks: var Marks; fonts = Fonts()): JoinOutput =
  ## The window, titled `title`, while it is open. The selected file row's first lines
  ## are drawn in the monospaced face of `fonts`. The table clips cells to one line
  ## and highlights the shown file. The arrow hides its lines until the next selection.
  ## Only ticked rows supply units, summaries and files for Import. A held reading belongs to
  ## the shown file.
  if not ui.shown: return
  if ui.bringUp:
    igSetWindowFocus_Str(title.cstring)
    ui.bringUp = false
  let vp = igGetMainViewport()
  # First over the left of the main window (the file list): the plot and the
  # map, which show what the import does, stay in sight. Start at 72 by 50 font-size units.
  let font = igGetFontSize()
  let first = Rect(pos: vec2(vp.WorkPos.x + font, vp.WorkPos.y + font * 5),
    size: vec2(min(font * 72, vp.WorkSize.x - font * 2),
      min(font * 50, vp.WorkSize.y - font * 6)))
  let cond = if ui.placeAgain: ImGui_Cond_Always.cint else: ImGui_Cond_FirstUseEver.cint
  igSetNextWindowPos(ImVec2_c(x: first.pos.x, y: first.pos.y), cond, ImVec2_c())
  igSetNextWindowSize(ImVec2_c(x: first.size.x, y: first.size.y), cond)
  if ui.fitOnOpen and not ui.placeAgain:
    fitNextWindowIntoMain(title, first)
  ui.fitOnOpen = false
  ui.placeAgain = false
  var open = true
  if igBegin(title.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    ui.focus.watch()
    marks.markWindow("join")
    let underWay = st.joinUnderWay
    let busy = st.importing
    var opts = st.settings.join
    var changed = false
    var files: seq[JoinFile]
    # The file the survey is matched to: the one chosen, else the plot's,
    # else the first open; its index in `sessions`, -1 for none.
    let k = st.findPanel(MainPanel)
    let shown = if k >= 0: st.shownFile(k) else: -1
    var target = st.findSession(ui.session)
    if target < 0: target = shown
    if target < 0 and st.sessions.len > 0: target = 0
    let (id, joinedAt) =
      if target >= 0:
        let session = st.sessions[target].id
        (session, st.joinedOf(session))
      else:
        (NoSession, -1)
    if st.inProject:
      discard igCheckbox("Overwrite the whole survey", addr ui.overwrite)
      marks.marked("join.overwrite")
      if ui.overwrite:
        let words = overwriteSurveyWords(st.project.doc)
        var preview = words
        if words.startsWith("Replaces"):
          preview.add " If the import reads no relations, the project then holds no relations."
        dim(preview, t)
        marks.mark("join.replacement")
        marks.mark("join.replacement:" & preview)
    # Reserve the measured footer below the scrolling content. Tab goes
    # through both (a flattened child).
    let footer = max(ui.footerHeight, igGetFrameHeightWithSpacing() + igGetStyle().ItemSpacing.y)
    discard igBeginChild_Str("##content", ImVec2_c(x: 0, y: -footer),
      ImGui_ChildFlags_NavFlattened.cint, 0)
    # -- the survey files
    igSeparatorText("Survey files")
    var gate = ImportGate()
    var heads: seq[SurveyHead] # what each chosen file's headers say, in order
    var rowRects: seq[(ImVec2_c, ImVec2_c)] = @[]
    # A file added that is on the map now (Import loaded it) is listed with
    # the loaded ones, retaining its tick.
    var a = 0
    while a < ui.added.len:
      if st.survey.findFile(ui.added[a].path) >= 0:
        ui.added.delete(a)
      else: inc a
    var entries: seq[ImportEntry] = @[]
    var readings: seq[RowReading] = @[]
    var ask: seq[JoinFile]
    template headOf(f: JoinFile): SurveyHead =
      block:
        let h = st.surveyHead(f.path)
        if h < 0 or ui.checkHeads: ask.add f
        if h >= 0: st.heads[h] else: SurveyHead(file: f)
    var loaded = 0
    for layer in st.survey.layers:
      if layer.origin == loSurveyFile and st.isMadePath(layer.path):
        # The generated O file is rebuilt from X and is never an import choice.
        inc loaded
        let name = layer.name.singleLine
        igTextUnformatted((name & "  (O, made from the X file)").cstring, nil)
        marks.marked("join.survey " & layer.name)
        tip(layer.path & "\nMade from the X file when none is chosen; it is made again when " &
          "another X file is imported.")

    var drop = -1
    let table = igBeginTable("##survey files", 9, ImGui_TableFlags_SizingStretchSame.cint,
      ImVec2_c(), 0)
    if table:
      const Fixed = ImGui_TableColumnFlags_WidthFixed.cint
      const Stretch = ImGui_TableColumnFlags_WidthStretch.cint
      let font = igGetFontSize()
      igTableSetupColumn("##lines", Fixed, font, 0)
      igTableSetupColumn("##include", Fixed, font, 0)
      igTableSetupColumn("File", Stretch, 2, 0)
      igTableSetupColumn("Kind", Stretch, 1, 0)
      igTableSetupColumn("Reads as", Stretch, 2, 0)
      igTableSetupColumn("Count / size", Stretch, 1.5, 0)
      igTableSetupColumn("Columns", Stretch, 2, 0)
      igTableSetupColumn("Unread", Stretch, 1.5, 0)
      igTableSetupColumn("##remove", Fixed, 1.4 * font, 0)
      igTableHeadersRow()
      let style = igGetStyle()
      igPushStyleVar_Vec2(ImGui_StyleVar_FramePadding.cint,
        ImVec2_c(x: style.FramePadding.x, y: 0))
      # Selectable extends by half the item spacing on each side of the text.
      igPushStyleVar_Vec2(ImGui_StyleVar_ItemSpacing.cint,
        ImVec2_c(x: 0, y: 2 * style.CellPadding.y))
    for l in st.survey.layers:
      if l.origin == loSurveyFile and not st.isMadePath(l.path):
        inc loaded
        let f = JoinFile(path: l.path, kind: l.kind.joinKind)
        let loadedHead = SurveyHead(file: f, kind: l.kind, done: true, size: l.size,
          modified: l.modified, head: headUnitOf(l.gridUnit))
        let useLayerUnit = l.kind != fkP1 and l.gridUnit.known
        let reuse = useLayerUnit and st.surveyHead(f.path) < 0 and
          not (ui.checkHeads or st.fileList.find(f.path) >= 0)
        let cached = if reuse: loadedHead else: headOf(f)
        let changed = cached.done and
          (cached.size != l.size or cached.modified != l.modified)
        let row = if changed: cached else: loadedHead
        let input = st.importRow(row.file)
        entries.add ImportEntry(row: row, input: input, choices: input.choices.get(l.spsChoices),
          units: (if useLayerUnit and not changed: loadedHead else: cached), loaded: l.summary)
    for a in 0..<ui.added.len:
      let row = headOf(ui.added[a])
      ui.added[a].kind = row.file.kind
      let input = st.importRow(ui.added[a])
      entries.add ImportEntry(row: row, input: input, choices: input.choices.get(SpsChoices()),
        units: row, addedIndex: a)
    for entry in entries:
      readings.add RowReading(path: entry.input.path, kind: entry.row.kind,
        readAs: entry.choices.readAs)
    ui.ticks.resolve(readings)
    let expandedRow = ui.previewRow(st)
    for i, entry in entries:
      let row = entry.row
      let path = entry.input.path
      if table:
        let problem = columnProblem(row.kind, entry.choices.problems, entry.choices.readAs)
        let cells = row.fileCells(entry.loaded, ui.rowSummary(st, path), problem)
        rowRects.add ui.drawFileRow(path, cells, expandedRow == i, entry.addedIndex, readings,
          drop, marks)
    if table:
      igPopStyleVar(2)
      igEndTable()
    let shownRow = ui.previewRow(st)
    for entry in entries:
      let path = entry.input.path
      if ui.ticks.included(path):
        files.add entry.input
        gate.checkRow(entry.row, entry.choices, ui.rowSummary(st, path))
        heads.add entry.units
    if drop >= 0:
      result.commands.add Command(kind: ckSurveyDraft, draftFile: ui.added[drop])
      ui.added.delete(drop)
    if ask.len > 0: result.commands.add Command(kind: ckSurveyUnits, unitsOf: ask)
    ui.checkHeads = false
    let said = surveyUnitsSaid(heads)
    if loaded == 0 and ui.added.len == 0:
      dim("Choose the survey's SPS (S, R, X and O) or SEG P1 files.", t)
    if igButton((IconOpenFile & "  Add files...").cstring, ImVec2_c(x: 0, y: 0)):
      result.addFiles = true
    marks.marked("join.add")
    tip("SPS (S, R, X and O) or SEG P1 files")
    if ui.addRefusal.len > 0:
      dim(ui.addRefusal, t)
      marks.mark("join.add refusal:" & ui.addRefusal)
    # -- the preview of the selected row, else of the first ticked file
    let wanted = if shownRow >= 0 and entries[shownRow].row.done:
        entries[shownRow].row.source(st)
      else: PreviewSource()
    if wanted != ui.previewed:
      if wanted.path != ui.previewed.path:
        ui.columnPick = ColumnPick()
      ui.previewed = wanted
      ui.previewJob = if wanted.path.len > 0:
          st.requestSurveyPreview(wanted.path, entries[shownRow].row.kind)
        else: NoJob
    ui.updateSummaries(st, heads)
    if shownRow >= 0:
      let row = entries[shownRow].row
      if table:
        let (a, b) = rowRects[shownRow]
        marks.markRect("join.selected " & row.file.path.extractFilename, a, b)
      if ui.previewed.path == row.file.path and ui.previewJob == st.latestSurveyPreviewJob:
        # Keep Match to and both option headings below the lines. Their expanded content
        # and the last import report can scroll with the rest of the window.
        let style = igGetStyle()
        let lineHeight = igGetTextLineHeightWithSpacing()
        let frameHeight = igGetFrameHeightWithSpacing()
        let separatorHeight = lineHeight + 2 * style.SeparatorTextPadding.y
        let reserve = 2 * separatorHeight + float32(1 + ord(joinedAt >= 0)) * lineHeight +
          float32(2 + ord(target >= 0)) * frameHeight
        igPushID_Str(row.file.path.cstring)
        let edit = drawSurveyPreview(row.file.path.extractFilename, row.kind,
          st.latestSurveyPreview, st.latestSurveyPreviewProblem, st.latestSurveyPreviewFailure,
          st.latestSurveyPreviewOptions, st.latestSurveyPreviewReceived, reserve, fonts, t, marks,
          ui.columnPick)
        igPopID()
        if edit.isSome:
          result.commands.add Command(kind: ckSurveyDraft,
            draftFile: JoinFile(path: row.file.path, choices: edit))
      else:
        discard drawSurveyPreview(row.file.path.extractFilename, fkUnknown,
          none(SpsPreview), "", "", SpsOptions(), false, 0, fonts, t, marks, ui.columnPick)
    # -- the seismic file
    igSeparatorText("Match to")
    if target < 0:
      const noFile = "(none: the survey is put on the map only)"
      dim(noFile, t)
      marks.mark("join.none")
    else:
      template s: untyped = st.sessions[target]
      dim("The survey's stations are matched to this file's traces:", t)
      igSetNextItemWidth(-1)
      if igBeginCombo("##file", s.name.cstring, 0):
        for j in 0 ..< st.sessions.len:
          let name = st.sessions[j].name & (if j == shown: "  (in the plot)" else: "")
          igPushID_Int(cint(j))
          if igSelectable_Bool(name.cstring, j == target, 0, ImVec2_c(x: 0, y: 0)):
            ui.session = st.sessions[j].id
          marks.mark("join.file " & st.sessions[j].name)
          igPopID()
        igEndCombo()
      marks.marked("join.file")
      tip(s.path)
      if joinedAt >= 0:
        dim("A survey was imported for it already (" & $st.joins[joinedAt].files.len &
          " files): importing again starts from its keys as they are now.", t)
    igSeparatorText("Options")
    let coordinates = igCollapsingHeader_TreeNodeFlags("Coordinates and units", 0)
    marks.marked("join.unit options")
    tip("Check units and choose which coordinates to keep. Import uses these choices even " &
      "when this section is closed.")
    # Resolve both units every frame, even when their controls are hidden.
    var paths: seq[string] = @[] # the survey: its hand choice is of these files
    for f in files: paths.add f.path
    var units = JoinUnits(survey: said.unit, fileFromHeaders: true)
    let surveyChosen = st.unitChoices.chosenFor(paths, units.survey)
    units.surveyFromHeaders = not surveyChosen
    if coordinates:
      igSeparatorText("Survey units")
      igAlignTextToFramePadding()
      igTextUnformatted("Their coordinates are in", nil)
      igSameLine(0, -1)
      let pick = unitCombo("##surveyunits", units.survey, said.unit, surveyChosen, marks,
        "join.survey units")
      if pick.picked and paths.len > 0:
        result.commands.add Command(kind: ckChooseUnit, unitChoice: UnitChoice(survey: paths,
          unit: pick.unit, byHand: pick.byHand))
        units.survey = pick.unit
        units.surveyFromHeaders = not (surveyChosen or pick.byHand)
      tip(if surveyChosen: "As you chose, for these files. The headers say " & (if said.unit ==
            suNotGiven: "nothing of it" else: $said.unit) & ": \"As the headers say\" takes " &
            "your choice back. Nothing is converted: the map and the status bar label the " &
            "coordinates with it."
          elif said.unit != suNotGiven: "What the survey files' headers say. Change it when " &
            "they are wrong; nothing is converted: the map and the status bar label the " &
            "coordinates with it."
          else: "No survey file chosen says. Choose what its coordinates are in: the map " &
            "and the status bar label them with it; nothing is converted.")
      for w in said.words: dim(w, t)
      if said.words.len > 0: marks.marked("join.survey said")
      if surveyChosen and units.survey != said.unit and said.unit != suNotGiven:
        dim("You chose " & $units.survey & " for these files; their headers say " & $said.unit &
          ".", t)
        marks.marked("join.survey yours")
      var reading = 0
      for h in heads:
        if not h.done: inc reading
      if reading > 0:
        dim("Reading what " & (if reading == 1: "a survey file's headers say"
          else: $reading & " survey files' headers say") & " of the unit... Import need " &
          "not wait: it takes the units from the headers as it reads the files.", t)
        marks.marked("join.survey reading")
      igAlignTextToFramePadding()
      igTextUnformatted("Coordinates the headers give:", nil)
      igSameLine(0, -1)
      if enumCombo("##coordinates", opts.coordinates, igGetFontSize() * 16): changed = true
      marks.marked("join.coordinates")
      tip("Keep them and fill only those the headers lack, or replace them by the survey's. " &
        "Coordinates at (0, 0) count as none when every coordinate the headers give is (0, 0).")
    ui.drawnNote = ""
    if target >= 0:
      ui.learn(st, target)
      let key = st.sessions[target].path
      let fu = st.unitChoices.fileUnit(key, ui.fileUnits, units.survey)
      units.file = fu.unit
      units.fileFromHeaders = not fu.byHand
      ui.drawnNote = fu.note
      if coordinates:
        igSeparatorText(st.sessions[target].name.cstring)
        igAlignTextToFramePadding()
        igTextUnformatted("Its headers' coordinates are in", nil)
        igSameLine(0, -1)
        let filePick = unitCombo("##fileunits", units.file, fileUnitOf(ui.fileUnits,
          units.survey).unit, fu.byHand, marks, "join.file units")
        if filePick.picked:
          result.commands.add Command(kind: ckChooseUnit, unitChoice: UnitChoice(file: key,
            unit: filePick.unit, byHand: filePick.byHand))
          units.file = filePick.unit
          units.fileFromHeaders = not filePick.byHand
        tip("What the file's headers say: " & $ui.fileUnits & (if fu.note.len > 0: ". " &
          fu.note else: ".") & " Change it when it is wrong; nothing is converted.")
        if fu.note.len > 0:
          dim(fu.note, t)
          marks.marked("join.file note")
        if ui.crs.len > 1:
          igTextUnformatted(("Its coordinate reference system, as the file gives it (" &
            ui.crsFormat & "):").cstring, nil)
          discard igInputTextMultiline("##crs", cast[cstring](addr ui.crs[0]), csize_t(ui.crs.len),
            ImVec2_c(x: -1, y: igGetTextLineHeight() * 4), ImGui_InputTextFlags_ReadOnly.cint,
            nil, nil)
          marks.marked("join.crs")
        else:
          dim("The file gives no coordinate reference system: the survey files' headers say " &
            "what the coordinates are (above).", t)
    let lines = igCollapsingHeader_TreeNodeFlags("Line names and channels", 0)
    marks.marked("join.line options")
    tip("Choose how to read line names and match channels. Import uses these choices even " &
      "when this section is closed.")
    if lines:
      if ui.drawLineOptions(opts, marks): changed = true
    # -- what the last import did
    let r {.cursor.} = st.joinReport
    if r.serial != ui.importSerial:
      # the import's report has arrived, after its layers: its file may have changed since
      # Import's own read
      ui.importSerial = r.serial
      ui.checkHeads = true
    if r.serial > 0 and r.session == id:
      igSeparatorText("Last import")
      marks.mark("join.last")
      if r.serial != ui.reported: # a new one: shown
        igSetScrollHereY(0)
        ui.reported = r.serial
      let colour = case r.outcome
        of joJoined, joMapOnly: t.roles[rlText]
        of joNothing: t.roles[rlWarning]
        of joFailed: t.roles[rlError]
        else: t.roles[rlTextDim]
      drawReport(r.words, colour, marks)
      marks.marked("join.report")
      let j = st.joinedOf(id)
      if j >= 0:
        for n in st.joins[j].survey.notes: dim(n, t)
      if r.outcome == joJoined and r.unmatched > 0 and j >= 0:
        if igButton(("Select unmatched traces (" & $r.unmatched & ")").cstring,
            ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
          result.commands.add Command(kind: ckSelectUnmatched, unmatchedOf: id)
        marks.marked("join.unmatched")
        tip("Select the traces the survey has no source or receiver station for, in the " &
          "plot and on the map")
    ui.drawn = units
    igEndChild()
    let footerTop = igGetCursorPosY()
    igSeparator()
    let warning = t.roles[rlWarning]
    let line = ui.ticks.notice.singleLine
    if line.len > 0:
      wrapped(line, warning)
      marks.mark("join.relation " & line)
    if target >= 0:
      let conflict = st.unitChoices.fileUnit(st.sessions[target].path, ui.fileUnits,
        units.survey).conflict
      if conflict.len > 0:
        wrapped(conflict & (if opts.coordinates == hcFill: " Or choose \"" & $hcReplace &
          "\" to have the survey's coordinates everywhere." else: "") &
          " See Coordinates and units.", warning)
        marks.marked("join.file conflict")
    if said.disagree.len > 0:
      wrapped(said.disagree & " Set it under Coordinates and units.", warning)
      marks.marked("join.survey disagree")
    for w in said.warnings:
      wrapped(w & " Check the survey units under Coordinates and units.", warning)
      marks.marked("join.survey warning")
    var unreadable = 0
    for h in heads:
      if h.done and h.problem.len > 0:
        let name = h.file.path.extractFilename
        wrapped(name & ": " & h.problem & ". Check the survey units under Coordinates and units.",
          warning)
        marks.mark("join.unreadable " & name)
        inc unreadable
        if unreadable == 4: break
    for p in ui.lineProblems:
      wrapped(p & ". Check Line names and channels.", warning)
      marks.mark("join.line problem")
    for sentence in gate.sentences:
      wrapped(sentence, warning)
      marks.mark("join.gate " & sentence)
    let can = not busy and files.len > 0 and gate.allowed
    let sendOverwrite = sendsOverwrite(ui.overwrite, st.inProject)
    igBeginDisabled(not can)
    if igButton((IconSurvey & "  Import").cstring, ImVec2_c(x: 0, y: 0)) and ui.focus.acts and
        can:
      result.commands.add Command(kind: ckJoin, joinFile: (if target >= 0:
        st.sessions[target].id else: NoSession), joinFiles: files, joinOptions: opts,
        joinUnits: units, overwrite: sendOverwrite)
      ui.checkHeads = true
    igEndDisabled()
    marks.marked("join.run")
    var help = if busy: "An import is under way"
      elif files.len == 0: "Choose the survey's files first"
      elif target < 0: "Put the survey on the map (no seismic file is open to match it to)"
      else: "Put the survey on the map and match it to " & st.sessions[target].name &
        "'s traces, in memory: the file is not changed"
    if sendOverwrite and can:
      help.add ", and replace the project's whole survey"
    tip(help, addr marks, "join.run")
    igSameLine(0, -1)
    if igButton("Close", ImVec2_c(x: 0, y: 0)): open = false
    marks.marked("join.close")
    tip("Close this window (the survey already imported stays)")
    igSameLine(0, -1)
    igBeginDisabled(not st.surveyInEffect)
    if igButton((IconTrash & "  " & ClearSurveyWords).cstring, ImVec2_c(x: 0, y: 0)) and
        ui.focus.acts and st.surveyInEffect:
      result.clearSurvey = true
    igEndDisabled()
    marks.marked("join.clear")
    tip(if st.surveyInEffect: ClearSurveyHelp else: NoSurveyHelp)
    if busy:
      igSameLine(0, -1)
      let info = st.jobs.info(underWay.job)
      var fraction = -float32(igGetTime())
      var text = if underWay.job == NoJob: "putting the survey on the map" else: $underWay.step
      if info.isSome:
        let p = info.get.progress
        if p.total > 0: fraction = float32(p.done) / float32(p.total)
        if p.phase.len > 0: text = p.phase
      igProgressBar(fraction, ImVec2_c(x: igGetFontSize() * 12, y: 0), text.cstring)
      marks.marked("join.progress")
      # Once the keys are being changed the join runs to its end (a second or
      # so a million traces): no Cancel then.
      if underWay.job != NoJob and (info.isNone or info.get.spec.cancellable):
        igSameLine(0, -1)
        if igSmallButton((IconStop & " Cancel").cstring):
          result.stopImport = true
        marks.marked("join.cancel")
        tip("Ask the import to stop")
    ui.footerHeight = igGetCursorPosY() - footerTop
    if changed:
      var s = st.settings
      s.join = opts
      result.commands.add Command(kind: ckSettings, settings: s)
    ui.focus.settle()
  igEnd()
  if not open: ui.close(st)
