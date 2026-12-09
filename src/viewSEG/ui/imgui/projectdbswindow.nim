## The "Project databases" window (Project > Database > Project databases...): this
## computer's project databases, one row each (`core/app/projectdbs`). A row names the
## project, its folder, when it was last opened, the size of the database and its side
## files, and where the project folder stands. Refresh reads them again. Delete asks
## first, naming the project and the size, and does not touch the project folder.
##
## A floating window, as "File memory" is. The list is read on a job when the window
## opens, on Refresh, and after a deletion. Nothing is deleted without the question.

import std/[algorithm, sequtils, strutils, times]
import imguin/cimgui
import ../../core/properties
import ../../core/state
import ../../core/app/projectdbs
import ../../core/records/projectdbfiles
import focus, icons, marks, placement, tablesort

type
  ProjectDbsUi* = object
    ## The window's own state between frames. Not saved.
    shown*: bool
    bringUp: bool
    placeAgain: bool
    ask: bool              ## read the list again once listing and deletion are idle
    focus: FocusClicks
    selected: string       ## the selected database's key; "" for none
    sortCol: int = 2       ## Last opened, until the table says otherwise
    sortDown: bool = true
    seenRemovals: int = -1 ## `removals` last seen: one more reads the list again
    popup: bool            ## open the confirmation next frame
    askedKey: string       ## the database the question names, fixed while it is open
    askedName: string
    askedFolder: string
    askedSize: int64

  ProjectDbsOutput* = object
    ## What the window asked the caller to do.
    list*: bool        ## read this computer's project databases again
    deleteKey*: string ## delete this one, which the user confirmed; "" for none

const
  ColName = 0
  ColOpened = 2
  ColSize = 3
  ConfirmId = "Delete this project database?###projectdbs.confirm"

proc open*(ui: var ProjectDbsUi) =
  ## Opens the window and reads the list again.
  ui.shown = true
  ui.bringUp = true
  ui.ask = true

proc placeAgain*(ui: var ProjectDbsUi) =
  ## Puts the window back at its first place and size when next drawn.
  ui.placeAgain = true

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * 32)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc button(label, mark, help: string; enabled: bool; marks: var Marks): bool =
  igBeginDisabled(not enabled)
  result = igButton(label.cstring, ImVec2_c(x: 0, y: 0))
  igEndDisabled()
  marks.mark(mark)
  if not enabled: marks.mark(mark & ".disabled")
  tip(help)

proc openedText(ns: int64): string =
  ## `ns` (Unix nanoseconds) as a local date and time; "" when there is none.
  if ns <= 0: return
  try:
    result = (ns div 1_000_000_000).fromUnix.local.format("yyyy-MM-dd HH:mm")
  except CatchableError:
    result = $ns

proc shownName(d: ProjectDb): string =
  if d.name.len > 0: d.name else: d.key

proc ordered(dbs: seq[ProjectDb]; col: int; down: bool): seq[int] =
  result.setLen(dbs.len)
  for i in 0 ..< dbs.len: result[i] = i
  result.sort(proc (a, b: int): int =
    let (x, y) = if down: (b, a) else: (a, b)
    let c = case col
      of ColName: cmpIgnoreCase(dbs[x].name, dbs[y].name)
      of ColOpened: cmp(dbs[x].lastOpened, dbs[y].lastOpened)
      of ColSize: cmp(dbs[x].size, dbs[y].size)
      else: 0
    if c != 0: c else: cmp(dbs[a].key, dbs[b].key))

proc question(name, key, folder: string; size: int64): string =
  let who = if name.len > 0: name else: key
  result = "Delete the project database of " & who & " (" & bytesText(size) &
    ")? The database and its side files on this computer are removed. "
  if folder.len > 0: result.add "The project folder " & folder & " is not touched."
  else: result.add "The project folder is not touched."

proc drawConfirm(ui: var ProjectDbsUi; page: ProjectDbs; res: var ProjectDbsOutput;
    marks: var Marks) =
  ## The question, fixed when it opened. Cancel is the default. Escape cancels.
  if ui.popup:
    igOpenPopup_Str(ConfirmId.cstring, 0)
    ui.popup = false
  centreModal(ConfirmId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 28, y: 0),
    ImVec2_c(x: igGetFontSize() * 46, y: 4000), nil, nil)
  if igBeginPopupModal(ConfirmId.cstring, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    marks.markWindow("projectdbs.confirm")
    let words = question(ui.askedName, ui.askedKey, ui.askedFolder, ui.askedSize)
    igTextWrapped("%s", words.cstring)
    marks.mark("projectdbs.ask " & shownName(ProjectDb(name: ui.askedName,
      key: ui.askedKey)) & " " & bytesText(ui.askedSize))
    igSeparator()
    let why = page.whyNotRemove(ui.askedKey)
    igBeginDisabled(why.len > 0)
    if igButton((IconTrash & "  Delete").cstring, ImVec2_c(x: 0, y: 0)):
      res.deleteKey = ui.askedKey
      ui.askedKey = ""
      igCloseCurrentPopup()
    igEndDisabled()
    marks.mark("projectdbs.confirm.delete")
    tip(if why.len > 0: why else: "Delete this computer's copy. The project folder stays")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(ImGui_Key_Escape,
        false):
      ui.askedKey = ""
      igCloseCurrentPopup()
    igSetItemDefaultFocus()
    marks.mark("projectdbs.confirm.cancel")
    tip("Keep the database (Escape)")
    igEndPopup()

proc drawProjectDbs*(ui: var ProjectDbsUi; title: string; st: AppState;
    marks: var Marks): ProjectDbsOutput =
  ## The window, titled `title`, while it is open.
  if not ui.shown: return
  let page = st.projectDbs
  if ui.seenRemovals != page.removals:
    ui.seenRemovals = page.removals
    ui.ask = true
  if ui.ask and not page.listing and not page.removing:
    result.list = true
    ui.ask = false
  if ui.bringUp:
    igSetWindowFocus_Str(title.cstring)
    ui.bringUp = false
  let vp = igGetMainViewport()
  let cond = if ui.placeAgain: ImGui_Cond_Always.cint else: ImGui_Cond_FirstUseEver.cint
  ui.placeAgain = false
  igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2, y: vp.WorkPos.y +
    vp.WorkSize.y / 2), cond, ImVec2_c(x: 0.5, y: 0.5))
  igSetNextWindowSize(ImVec2_c(x: min(igGetFontSize() * 56, vp.WorkSize.x - 40),
    y: min(igGetFontSize() * 24, vp.WorkSize.y - 40)), cond)
  var open = true
  if igBegin(title.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    ui.focus.watch()
    marks.markWindow("projectdbs")
    igTextWrapped("%s", ("This computer's project databases. Deleting one removes that " &
      "copy and its side files. The project folder is not touched.").cstring)
    marks.mark("projectdbs.about")
    if page.listWhy.len > 0:
      igTextWrapped("%s", ("The list could not be read: " & page.listWhy).cstring)
    elif page.listing: igTextDisabled("Reading...")
    elif page.listed and page.dbs.len == 0:
      igTextDisabled("No project database on this computer.")
    let footer = igGetFrameHeightWithSpacing() + igGetStyle().ItemSpacing.y
    const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_BordersInnerV.cint or
      ImGui_TableFlags_ScrollY.cint or ImGui_TableFlags_Resizable.cint or
      ImGui_TableFlags_Sortable.cint
    if page.dbs.len > 0 and igBeginTable("##projectdbs", 5, flags,
        ImVec2_c(x: 0, y: -footer), 0):
      igTableSetupScrollFreeze(0, 1)
      let em = igGetFontSize()
      igTableSetupColumn("Name", ImGui_TableColumnFlags_WidthStretch.cint, 0, 0)
      igTableSetupColumn("Folder", ImGui_TableColumnFlags_WidthStretch.cint or
        ImGui_TableColumnFlags_NoSort.cint, 0, 0)
      igTableSetupColumn("Last opened", ImGui_TableColumnFlags_WidthFixed.cint, em * 10, 0)
      igTableSetupColumn("Size", ImGui_TableColumnFlags_WidthFixed.cint, em * 8, 0)
      igTableSetupColumn("State", ImGui_TableColumnFlags_WidthFixed.cint or
        ImGui_TableColumnFlags_NoSort.cint, em * 8, 0)
      igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
      const headers = ["Name", "Folder", "Last opened", "Size", "State"]
      var pressed = -1
      for c, name in headers:
        if igTableSetColumnIndex(cint(c)):
          igTableHeader(name.cstring)
          if headerPressed() and c in {ColName, ColOpened, ColSize}: pressed = c
          marks.mark("projectdbs.header " & name)
          if c in {ColName, ColOpened, ColSize}: tip("Click to sort by " & name)
      if pressed >= 0:
        if ui.sortCol == pressed: ui.sortDown = not ui.sortDown
        else:
          ui.sortCol = pressed
          ui.sortDown = pressed != ColName
      let specs = igTableGetSortSpecs()
      if specs != nil and (specs.SpecsCount == 0 or
          int(specs.Specs.ColumnIndex) != ui.sortCol or
          (specs.Specs.SortDirection == ImGui_SortDirection_Descending) != ui.sortDown):
        igTableSetColumnSortDirection(cint(ui.sortCol),
          if ui.sortDown: ImGui_SortDirection_Descending
          else: ImGui_SortDirection_Ascending, false)
        discard igTableGetSortSpecs()
      if specs != nil: specs.SpecsDirty = false
      for i in ordered(page.dbs.toSeq, ui.sortCol, ui.sortDown):
        let d = page.dbs[i]
        igPushID_Str(d.key.cstring)
        igTableNextRow(0, 0)
        discard igTableNextColumn()
        let name = d.shownName
        if igSelectable_Bool(name.cstring, d.key == ui.selected,
            ImGui_SelectableFlags_SpanAllColumns.cint, ImVec2_c(x: 0, y: 0)) and
            ui.focus.acts:
          ui.selected = if d.key == ui.selected: "" else: d.key
        marks.mark("projectdbs.row." & d.key)
        if d.fromRecent:
          tip(name & " is the name of a recent project, not one the database records")
        elif d.name.len == 0: tip("No name is recorded; this is the database's key")
        elif d.why.len > 0: tip(d.why)
        discard igTableNextColumn()
        igTextUnformatted((if d.folder.len > 0: d.folder else: "").cstring, nil)
        discard igTableNextColumn()
        igTextUnformatted(openedText(d.lastOpened).cstring, nil)
        discard igTableNextColumn()
        igTextUnformatted(bytesText(d.size).cstring, nil)
        discard igTableNextColumn()
        igTextUnformatted(($d.place).cstring, nil)
        if d.why.len > 0: tip(d.why)
        igPopID()
      igEndTable()
    if ui.selected.len > 0: marks.mark("projectdbs.selected " & ui.selected)
    let busy = page.listing or page.removing
    if button(IconRefresh & "  Refresh", "projectdbs.refresh",
        "Read this computer's project databases again", not busy, marks):
      ui.ask = true
    igSameLine(0, -1)
    let why = if ui.selected.len == 0: "Select a project database"
              else: page.whyNotRemove(ui.selected)
    if button(IconTrash & "  Delete", "projectdbs.delete",
        if why.len > 0: why else: "Delete the selected database, after a question",
        why.len == 0, marks) and ui.focus.acts:
      var picked = -1
      for i, d in page.dbs:
        if d.key == ui.selected: picked = i
      if picked >= 0:
        let d = page.dbs[picked]
        ui.askedKey = d.key
        ui.askedName = d.name
        ui.askedFolder = d.folder
        ui.askedSize = d.size
        ui.popup = true
    ui.drawConfirm(page, result, marks)
    ui.focus.settle()
  igEnd()
  if not open:
    ui.shown = false
    ui.askedKey = ""
