## The coordinate-system chooser: a modal popup with one search box (a code, or words
## of the name, the area or the unit), the filters, the list of systems the library
## has (`state.crsCatalog`, read once on a job), the picked system's details and an
## OK that gives its code. The caller applies that choice. The list keeps its height
## while loading or unavailable so the buttons stay put. The grid folder counts
## and the creation of the project grids folder run on background jobs. The
## file-manager request is carried out even after closing the chooser. A refusal
## received after it closes goes to Messages.
##
## The search (`view/crslist`) is pure and runs again only when the text, the filters or
## the list change, never on every frame. Labels and tooltips come from `crsDocs`.

import std/[os, strutils]
import sdl3_nim
import imguin/cimgui
import ../../core/[crsdocs, crsrows, optiondocs, state, survey]
import ../../core/app/gridfolderstate
import ../../view/[crslist, gridwords, headwords, theme]
import marks, placement, style
from explainmenu import TipWidth
from outputwindow import fileUrl

const
  PopupId = "Choose the coordinate system###crs.chooser"
  QueryBytes = 128

type
  CrsChooser* = object
    ## The chooser's own state between frames.
    asked: bool             ## open it next frame
    query: array[QueryBytes, char]
    filters: CrsFilters
    geographicOnly: bool    ## no projected system is listed or proposed
    picked: string          ## the code of the picked row; "" for none
    matches: seq[int]       ## the rows the search gave, as indices into the list
    seenQuery: string
    seenFilters: CrsFilters
    seenRows: int
    seenStatus: CatalogStatus
    searched: bool
    shownFrame: cint        ## ImGui frame that drew the chooser, cleared when it closes
    gridProject: string
    gridPaths: seq[string]
    grids: GridFolderState
    gridsRead: bool
    gridsOnly: bool         ## the open chooser has switched to the grid view
    proposals: seq[HeadRow] ## what the survey files' headers say, by file (made on opening
                            ## and when the survey or the list changes, never every frame)
    seenSurvey: int         ## the survey's revision the proposals were made from
    seenCatalog: int        ## the list's length the proposals were made from

func popupWindowMark(id: string): string =
  ## The window mark of a chooser popup: the id after `###`, so a caller that passes its
  ## own popup id is marked apart from this one.
  let cut = id.find("###")
  if cut >= 0: id[cut + 3 .. ^1] else: id

proc open*(c: var CrsChooser; geographic = false) =
  ## Opens the chooser, with an empty search and nothing picked: listing projected systems,
  ## or with `geographic` latitude and longitude ones only (no Projected checkbox, and no
  ## header row of a projected system).
  c.asked = true
  c.query[0] = '\0'
  c.picked = ""
  c.geographicOnly = geographic
  c.filters = if geographic: CrsFilters(projected: false, geographic: true) else: CrsFilters()
  c.searched = false
  c.gridsRead = false
  c.gridsOnly = false
  c.seenSurvey = -1

func unitWords*(word: string): string =
  ## A project file's unit word ("usFeet") in words; "" when none is given.
  case word
  of "metres": "metres"
  of "feet": "international feet"
  of "usFeet": "US survey feet"
  of "degrees": "degrees"
  else: word

func catalogUnitWords(r: CrsRow): string =
  case r.unit
  of cuMetres: "metres"
  of cuFtUs: "US survey feet"
  of cuFt: "international feet"
  of cuOther: (if r.unitName.len > 0: r.unitName else: "")

func shortUnit(r: CrsRow): string =
  case r.unit
  of cuMetres: "m"
  of cuFtUs: "ftUS"
  of cuFt: "ft"
  of cuOther: (if r.kind == rkGeographic: "deg" else: r.unitName)

proc refresh(c: var CrsChooser; cat: CrsCatalog) =
  let query = ($cast[cstring](addr c.query[0]))
  if not c.searched or query != c.seenQuery or c.filters != c.seenFilters or
      cat.rows.len != c.seenRows or cat.status != c.seenStatus:
    c.matches = if cat.status == catReady: searchCrs(cat.rows, query, c.filters) else: @[]
    c.seenQuery = query
    c.seenFilters = c.filters
    c.seenRows = cat.rows.len
    c.seenStatus = cat.status
    c.searched = true
    if c.picked.len > 0:
      var found = false
      for i in c.matches:
        if cat.rows[i].code == c.picked: found = true
      if not found: c.picked = ""

proc readProposals(c: var CrsChooser; st: AppState) =
  ## Makes the rows from the files' headers (kept on their layers) when the survey or the
  ## list changed, never every frame and never from disk.
  let cat = st.crsCatalog
  if st.survey.revision != c.seenSurvey or cat.rows.len != c.seenCatalog:
    var files: seq[HeadFile]
    for l in st.survey.layers:
      if l.kind.isSurvey and l.path.len > 0:
        files.add HeadFile(name: l.path.extractFilename, crs: l.headCrs, unit: l.headUnit,
          latLon: l.headLatLon)
    c.proposals = headRows(files, cat.rows)
    if c.geographicOnly:
      var shown: seq[HeadRow] = @[]
      for p in c.proposals:
        var projected = false
        for r in cat.rows:
          if r.kind == rkProjected and r.code == p.code: projected = true
        if not projected: shown.add p
      c.proposals = move shown
    c.seenSurvey = st.survey.revision
    c.seenCatalog = cat.rows.len

proc tip(text, mark: string; marks: var Marks) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    marks.mark(mark & ".tip:" & text)
    igPopTextWrapPos()
    igEndTooltip()

proc drawProposals(c: CrsChooser; marks: var Marks; use: OptionDoc): string =
  ## The rows from the files' headers; the code of the one whose Use was pressed, else "".
  result = ""
  if c.proposals.len > 0:
    igSeparator()
    igTextDisabled("From the files' headers")
    for k, r in c.proposals:
      igPushID_Int(cint(k))
      if r.code.len > 0:
        if igButton(use.label.cstring, ImVec2_c(x: 0, y: 0)): result = r.code
        let head = "crs.head." & $k
        marks.mark(head)
        tip(use.explain, head, marks)
        igSameLine(0, -1)
      igTextWrapped("%s", r.text.cstring)
      igPopID()

proc pollGridFolders*(c: var CrsChooser; st: var AppState) =
  ## Takes grid job replies for the current project, opening the folder on success
  ## and recording a refusal in Messages if the chooser is closed.
  if c.gridProject != st.project.dir:
    c.gridProject = st.project.dir
    c.gridsRead = false
    c.grids.resetGrids(st.jobs)
  let reply = c.grids.pollGrids(st.jobs)
  if reply.opened.len > 0:
    discard SDL_OpenURL(fileUrl(reply.opened).cstring)
  if reply.refusal.len > 0 and c.shownFrame != igGetFrameCount():
    st.report(sevWarning, "grid folders", "Could not create the project grids folder. " &
      reply.refusal)

proc drawGrids(c: var CrsChooser; st: AppState; t: Theme; marks: var Marks; grids: OptionDoc) =
  let folders = st.gridFolders
  if not c.gridsRead or folders != c.gridPaths:
    c.gridsRead = true
    # The creation request recounts the same folders. Keep it if the chooser reopens.
    if not c.grids.creating:
      c.gridPaths = folders
      c.grids.requestGrids(st.jobs, folders)
  var height = 5 * igGetFontSize()
  if st.inProject:
    igBeginDisabled(c.grids.creating)
    if igButton((grids.label & "##crsgrids").cstring, ImVec2_c(x: 0, y: 0)):
      c.grids.requestGrids(st.jobs, folders, create = folders[0])
    igEndDisabled()
    marks.mark("crs.grids.open")
    tip(grids.explain, "crs.grids.open", marks)
    height -= igGetFrameHeightWithSpacing()
  if igBeginChild_Str("##gridFolders", ImVec2_c(x: 0, y: height), 0, 0):
    let rows = gridRowsFor(folders, st.inProject, st.settingsGridFolder, c.grids.counts)
    igTextWrapped("%s", rows.gridLineWords(c.grids.counting).cstring)
    marks.mark("crs.grids")
    if c.grids.counting: marks.mark("crs.grids.counting")
    if c.grids.problem.len > 0:
      igTextWrapped("%s", c.grids.problem.cstring)
      marks.mark("crs.grids.problem")
    # Read the project's survey reports so an open chooser follows imports and clears.
    let missing = st.surveyMissingGrids.missingGridWords
    if missing.len > 0:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igTextWrapped("%s", missing.cstring)
      igPopStyleColor(1)
      marks.mark("crs.grids.missing " & missing)
  igEndChild()

proc details(r: CrsRow; t: Theme) =
  igTextWrapped("%s", (r.name & " (" & r.code & ")").cstring)
  let unit = r.catalogUnitWords
  igTextWrapped("%s", ("Unit: " & (if unit.len > 0: unit else: "not given") &
    (if r.projectionMethod.len > 0: ". Projection: " & r.projectionMethod else: "") &
    (if r.deprecated: ". Deprecated" else: "")).cstring)
  if r.areaName.len > 0:
    igTextWrapped("%s", ("Area: " & r.areaName).cstring)

proc drawCrsChooser*(c: var CrsChooser; st: AppState; t: Theme;
    marks: var Marks; needCatalog: var bool; gridsOnly = false; heading = "";
    popupId = ""): string =
  ## Draws the chooser while it is open. The result is the code of the system the user
  ## accepted this frame with OK, Use or a double-click, else "". `needCatalog` is set while
  ## the list is wanted and the caller has yet to ask for it.
  ## `gridsOnly` switches to the grid view, whose button is Close.
  ## `heading`, when given, is said above the search: what the system is chosen for.
  ## `popupId`, when given, is this chooser's own popup, so that it is never drawn into
  ## another chooser's; the window mark is the part of that id after `###`.
  result = ""
  let id = if popupId.len > 0: popupId else: PopupId
  if c.asked:
    igOpenPopup_Str(id.cstring, 0)
    c.asked = false
  let vp = igGetMainViewport()
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2, y: vp.WorkPos.y +
    vp.WorkSize.y / 2), ImGui_Cond_Appearing.cint, ImVec2_c(x: 0.5, y: 0.5))
  igSetNextWindowSize(ImVec2_c(x: min(igGetFontSize() * 52, vp.WorkSize.x - 40),
    y: min(igGetFontSize() * 36, vp.WorkSize.y - 40)), ImGui_Cond_Appearing.cint)
  defer:
    if not igIsPopupOpen_Str(id.cstring, 0): c.shownFrame = 0
  if not beginModal(id).shown: return
  c.shownFrame = igGetFrameCount()
  marks.markWindow(id.popupWindowMark)
  let rows = crsDocs(st)
  c.gridsOnly = c.gridsOnly or gridsOnly
  if c.gridsOnly:
    c.drawGrids(st, t, marks, rows[crsGrids])
    if igButton(rows[crsClose].label.cstring, ImVec2_c(x: igGetFontSize() * 6, y: 0)):
      igCloseCurrentPopup()
    marks.mark("crs.grids.close")
    tip(rows[crsClose].explain, "crs.grids.close", marks)
    endModal()
    return
  let cat = st.crsCatalog
  if cat.status in {catIdle} or (cat.status == catUnavailable and cat.retry):
    needCatalog = true
  if heading.len > 0:
    igTextWrapped("%s", heading.cstring)
    marks.mark("crs.heading " & heading)
  igSetNextItemWidth(-1)
  if igIsWindowAppearing(): igSetKeyboardFocusHere(0)
  discard igInputTextWithHint("##crsquery", rows[crsQuery].label.cstring,
    cast[cstring](addr c.query[0]), csize_t(c.query.len), 0, nil, nil)
  marks.mark("crs.query")
  tip(rows[crsQuery].explain, "crs.query", marks)
  if not c.geographicOnly:
    discard igCheckbox(rows[crsProjected].label.cstring, addr c.filters.projected)
    marks.mark("crs.projected")
    tip(rows[crsProjected].explain, "crs.projected", marks)
    igSameLine(0, -1)
  discard igCheckbox(rows[crsGeographic].label.cstring, addr c.filters.geographic)
  marks.mark("crs.geographic")
  tip(rows[crsGeographic].explain, "crs.geographic", marks)
  igSameLine(0, -1)
  discard igCheckbox(rows[crsDeprecated].label.cstring, addr c.filters.deprecated)
  marks.mark("crs.deprecated")
  tip(rows[crsDeprecated].explain, "crs.deprecated", marks)
  c.refresh(cat)
  c.readProposals(st)
  let footer = igGetFontSize() *
    (17 + (if c.proposals.len > 0: 2 + 2 * c.proposals.len.float32 else: 0))
  let listSize = ImVec2_c(y: -footer)
  case cat.status
  of catIdle, catLoading:
    igTextDisabled("Reading the list of coordinate systems...")
  of catUnavailable:
    igTextColored(vec4(t.roles[rlWarning]), "%s", ("The list of coordinate systems is not " &
      "available: " & cat.reason).cstring)
  of catReady:
    let shown = c.matches.len
    igTextDisabled((if shown == 0: "No system matches." elif shown >= MaxCrsMatches:
      "The first " & $MaxCrsMatches & " matches: type more to narrow them." else:
      $shown & " matches.").cstring)
    if igBeginTable("##crslist", 4, ImGui_TableFlags_ScrollY.cint or ImGui_TableFlags_RowBg.cint or
        ImGui_TableFlags_Resizable.cint or ImGui_TableFlags_BordersInnerV.cint,
        listSize, 0):
      igTableSetupScrollFreeze(0, 1)
      igTableSetupColumn(rows[crsResult].label.cstring, ImGui_TableColumnFlags_WidthFixed.cint,
        igGetFontSize() * 7, 0)
      igTableSetupColumn("Name", ImGui_TableColumnFlags_WidthStretch.cint, 3, 0)
      igTableSetupColumn("Unit", ImGui_TableColumnFlags_WidthFixed.cint, igGetFontSize() * 4, 0)
      igTableSetupColumn("Area", ImGui_TableColumnFlags_WidthStretch.cint, 2, 0)
      igTableHeadersRow()
      for k, i in c.matches:
        let r = cat.rows[i]
        igPushID_Int(cint(k))
        discard igTableNextColumn()
        if igSelectable_Bool(r.code.cstring, r.code == c.picked,
            ImGui_SelectableFlags_SpanAllColumns.cint or
            ImGui_SelectableFlags_AllowDoubleClick.cint, ImVec2_c(x: 0, y: 0)):
          c.picked = r.code
          if igIsMouseDoubleClicked_Nil(0):
            result = r.code
            igCloseCurrentPopup()
        if k == 0: marks.mark("crs.row.first")
        tip(rows[crsResult].explain, $crsResult, marks)
        discard igTableNextColumn()
        igTextUnformatted(r.name.cstring, nil)
        discard igTableNextColumn()
        igTextUnformatted(r.shortUnit.cstring, nil)
        discard igTableNextColumn()
        igTextUnformatted(r.areaName.cstring, nil)
        igPopID()
      igEndTable()
  if cat.status != catReady:
    discard igBeginChild_Str("##crsPlaceholder", listSize, 0, 0)
    igEndChild()
  var pick = -1
  if c.picked.len > 0:
    for i, r in cat.rows:
      if r.code == c.picked: pick = i
  if igBeginChild_Str("##crsdetails", ImVec2_c(x: 0, y: igGetFontSize() * 6), 0, 0):
    if pick >= 0: cat.rows[pick].details(t)
    else: igTextDisabled("Pick a system to see its unit, area and projection.")
  igEndChild()
  let proposed = c.drawProposals(marks, rows[crsUse])
  if proposed.len > 0:
    result = proposed
    igCloseCurrentPopup()
  c.drawGrids(st, t, marks, rows[crsGrids])
  igSeparator()
  igBeginDisabled(c.picked.len == 0)
  if igButton(rows[crsOk].label.cstring, ImVec2_c(x: igGetFontSize() * 6, y: 0)):
    result = c.picked
    igCloseCurrentPopup()
  igEndDisabled()
  marks.mark("crs.ok")
  tip(rows[crsOk].explain, "crs.ok", marks)
  igSameLine(0, -1)
  if igButton(rows[crsCancel].label.cstring, ImVec2_c(x: igGetFontSize() * 6, y: 0)):
    igCloseCurrentPopup()
  marks.mark("crs.cancel")
  tip(rows[crsCancel].explain, "crs.cancel", marks)
  endModal()
