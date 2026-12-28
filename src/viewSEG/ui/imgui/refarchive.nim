## The References archive window: the list of stored references, its sort,
## selection, rename and delete.

import std/[algorithm, math, strutils]
import imguin/cimgui
import ../../core/[geometry, refdocs, references, screens, state]
import ../../view/theme
import fittext, focus, listkeys, marks, placement, style
import refoutput

type
  RefSort* = enum
    rsName, rsLength, rsInterval, rsFrequency, rsSource, rsDate

  ArchiveUi* = object    ## The archive window's own state between frames.
    shown: bool
    bringUp: bool
    placeAgain: bool
    focus: FocusClicks
    sort: RefSort
    descending: bool
    renameId: string
    rename: string
    renameProblem: string
    confirmId: string
    confirmAsk: bool
    selected: string     ## the selected row's id: "" for none, `NoneRow` for the None row
    scrollToSelected: bool
    renameFocus: bool
    confirmWasOpen: bool ## the delete confirmation was showing last frame

func shown*(ui: ArchiveUi): bool {.inline.} =
  ## Whether the archive window is open.
  ui.shown

proc `shown=`*(ui: var ArchiveUi; value: bool) {.inline.} =
  ## Sets whether the archive window is open.
  ui.shown = value

proc open*(ui: var ArchiveUi) =
  ## Opens the archive in the main work area and brings it to the front.
  ui.shown = true
  ui.bringUp = true

proc placeAgain*(ui: var ArchiveUi) {.inline.} =
  ## Fits the archive at its first place the next time it is drawn.
  ui.placeAgain = true

proc orderOf(index: ReferenceIndex; sort: RefSort; descending: bool): seq[int] =
  result = newSeq[int](index.entries.len)
  for i in 0 ..< result.len: result[i] = i
  proc key(i: int): string =
    let e = index.entries[i]
    case sort
    of rsName: e.name.toLowerAscii
    of rsLength: align($e.samples, 12, '0')
    of rsInterval: align($int(e.intervalUs), 12, '0')
    of rsFrequency: frequencyText(e)
    of rsSource: sourceText(e).toLowerAscii
    of rsDate: e.date
  result.sort do (a, b: int) -> int:
    let c = cmp(key(a), key(b))
    if descending: -c else: c

type ArchiveColumns = object
  ## The widths the archive tables give their columns: the text each holds, at its widest.
  ## Name takes what is left; Source is as wide as its text, to 24 characters' room, and
  ## shortens it beyond that.
  name, length, interval, frequency, date, use, source: float32

proc archiveColumns(index: ReferenceIndex): ArchiveColumns =
  ## `index`'s columns sized to their texts and headers (a header takes room for the sort
  ## arrow), the name capped at 28 characters' room (the window's first width).
  let st = igGetStyle()
  let pad = 2 * st.CellPadding.x + 2
  let arrow = igGetFontSize() + st.ItemInnerSpacing.x
  func head(h: string): float32 = textWidth(h) + arrow
  result.name = head(ReferenceWords[roName].label)
  result.length = head($rshLength)
  result.interval = head($rshInterval)
  result.frequency = head($rshFrequency)
  result.date = head($rshDate)
  result.source = head($rshSource)
  for e in index.entries:
    result.name = max(result.name, textWidth(e.name))
    result.length = max(result.length, textWidth(lengthText(e)))
    result.interval = max(result.interval, textWidth(intervalText(e)))
    result.frequency = max(result.frequency, textWidth(frequencyText(e)))
    result.date = max(result.date, textWidth(e.date))
    result.source = max(result.source, textWidth(sourceText(e)))
  result.name = min(result.name, igGetFontSize() * 28)
  result.source = min(result.source, igGetFontSize() * 24)
  for w in [addr result.name, addr result.length, addr result.interval, addr result.frequency,
      addr result.date, addr result.source]:
    w[] = round(w[] + pad)
  result.use = round(max(textWidth(ReferenceWords[roRadio].label), igGetFontSize()) + pad)

func tableKey(c: ArchiveColumns): string =
  ## Part of the table's id: its widths, so that texts that grew give the columns a fresh fit.
  $int(c.name + c.length + c.interval + c.frequency + c.date)

proc setupArchiveColumns(c: ArchiveColumns) =
  ## The columns, in the order `drawRows` fills them: Use, the name that takes the spare
  ## width, then the fixed ones.
  const fixed = ImGui_TableColumnFlags_WidthFixed.cint
  igTableSetupColumn(ReferenceWords[roRadio].label.cstring, ImGui_TableColumnFlags_NoSort.cint or
      fixed, c.use, 0)
  igTableSetupColumn(ReferenceWords[roName].label.cstring,
    ImGui_TableColumnFlags_WidthStretch.cint, 1, 1)
  let widths: array[ReferenceSortHeader, float32] = [c.length, c.interval, c.frequency,
    c.source, c.date]
  for header in ReferenceSortHeader:
    igTableSetupColumn(($header).cstring, fixed, widths[header], ImGuiID(header.ord + 2))

func archiveWindowWidth(c: ArchiveColumns): float32 =
  ## The window's width that holds the table: the columns at their widths, the scroll bar
  ## and the window's padding.
  c.name + c.length + c.interval + c.frequency + c.date + c.use + c.source +
    2 * igGetStyle().WindowPadding.x + igGetStyle().ScrollbarSize + 16

proc markCell(marks: var Marks; row: int; column: string; index: int) =
  # Mark the text and its cell so their rectangles can be compared.
  marks.mark("references." & column & "." & $row)
  let cell = igTableGetCellBgRect(igGetCurrentTable(), cint(index))
  marks.markRect("references." & column & " column." & $row,
    ImVec2_c(x: cell.Min.x, y: cell.Min.y), ImVec2_c(x: cell.Max.x, y: cell.Max.y))

proc rightText(text: string) =
  ## `text` against the right edge of the cell.
  let room = igGetContentRegionAvail().x - textWidth(text)
  if room > 0: igSetCursorPosX(igGetCursorPosX() + room)
  igTextUnformatted(text.cstring, nil)

type
  ArchiveAct = range[aaUse..aaCompareB]
  ActState = array[ArchiveAct, tuple[enabled: bool; why: string]]
    ## Which actions the selected row allows, and why one does not (its tooltip).

const NoneRow = "\x01none" ## the selected row's id when it is the None row

const ActMark: array[ArchiveAct, string] = ["use", "view", "rename", "delete", "compareA",
  "compareB"]

proc actionsOf(st: AppState; id: string): ActState =
  # What the selected row allows.
  for a in ArchiveAct: result[a] = (false, NoSelection)
  let index = st.references
  if id == NoneRow:
    for a in ArchiveAct: result[a] = (false, NoneSelected)
    result[aaUse] = (st.chosenReference.len > 0, AlreadyNone)
  elif id.len > 0 and index.findId(id) >= 0:
    let e = index.entries[index.findId(id)]
    let used = e.id == st.chosenReference
    result[aaUse] = (not used, AlreadyUsed)
    result[aaView] = (e.viewable(st), NoFile)
    result[aaRename] = (true, "")
    result[aaDelete] = (true, "")
    result[aaCompareA] = (e.comparable, if e.isPilot: NoWaveform else: NoFile)
    result[aaCompareB] = result[aaCompareA]

proc perform(ui: var ArchiveUi; res: var ReferencesOutput; a: ArchiveAct; id: string;
    st: AppState) =
  ## Does action `a` on the row `id`.
  case a
  of aaUse: res.commands.add Command(kind: ckSelectReference, refId: (if id ==
      NoneRow: "" else: id))
  of aaView: res.commands.add Command(kind: ckViewReference, refId: id)
  of aaRename:
    let i = st.references.findId(id)
    if i >= 0:
      ui.renameId = id
      ui.renameFocus = true
      setBuf(ui.rename, st.references.entries[i].name)
  of aaDelete:
    ui.confirmId = id
    ui.confirmAsk = true
  of aaCompareA:
    res.commands.add Command(kind: ckSetCompare, compareSlot: cwA, compareRef: id,
      compareTrace: -1)
  of aaCompareB:
    res.commands.add Command(kind: ckSetCompare, compareSlot: cwB, compareRef: id,
      compareTrace: -1)

proc drawActionBar(ui: var ArchiveUi; st: AppState; marks: var Marks;
    res: var ReferencesOutput) =
  # The buttons act on the selected row.
  let acts = st.actionsOf(ui.selected)
  for a in ArchiveAct:
    if a != aaUse: igSameLine(0, -1)
    igBeginDisabled(not acts[a].enabled)
    if igButton(ReferenceWords[a].label.cstring, ImVec2_c(x: 0, y: 0)) and acts[a].enabled:
      ui.perform(res, a, ui.selected, st)
    igEndDisabled()
    marks.mark("references.act." & ActMark[a])
    tip(if acts[a].enabled: ReferenceWords[a].explain else: acts[a].why)

proc drawRows(ui: var ArchiveUi; index: ReferenceIndex; st: AppState;
    marks: var Marks; res: var ReferencesOutput) =
  # A click selects a row, a double click views it. The radio marks the reference in use.
  let order = orderOf(index, ui.sort, ui.descending)
  let chosen = st.chosenReference
  let rows = @[-1] & order
  for n, i in rows:
    let isNone = i < 0
    let id = if isNone: NoneRow else: index.entries[i].id
    let rowMark = if isNone: "references.nonerow" else: "references.row." & $(n - 1)
    igPushID_Str(id.cstring)
    igTableNextRow(0, 0)
    discard igTableNextColumn()
    let start = igGetCursorScreenPos()
    let selected = ui.selected == id
    var missing = false
    var name = ReferenceWords[roNone].label
    if not isNone:
      missing = index.entries[i].missing
      name = index.entries[i].name
    # The selectable takes the clicks only; the highlight is the table's row background,
    # which is exactly the row.
    for c in [ImGui_Col_Header, ImGui_Col_HeaderHovered, ImGui_Col_HeaderActive]:
      igPushStyleColor_Vec4(c.cint, ImVec4_c(x: 0, y: 0, z: 0, w: 0))
    if igSelectable_Bool("##row", selected, ImGui_SelectableFlags_SpanAllColumns.cint or
        ImGui_SelectableFlags_AllowOverlap.cint or ImGui_SelectableFlags_AllowDoubleClick.cint,
        ImVec2_c(x: 0, y: 0)):
      ui.selected = id
    igPopStyleColor(3)
    marks.mark(rowMark)
    let table = igGetCurrentTable()
    if selected or igIsItemHovered(0):
      let shade = if selected: ImGui_Col_Header else: ImGui_Col_HeaderHovered
      igTableSetBgColor(ImGui_TableBgTarget_RowBg0.cint, igGetColorU32_Col(shade.cint, 1), -1)
    if igIsItemHovered(0) and igIsMouseDoubleClicked_Nil(ImGui_MouseButton_Left.cint):
      if st.actionsOf(id)[aaView].enabled: ui.perform(res, aaView, id, st)
    if selected:
      if ui.scrollToSelected:
        if not igIsItemVisible(): igSetScrollHereY(0.5)
        ui.scrollToSelected = false
    if igIsItemClicked(ImGui_MouseButton_Right.cint):
      ui.selected = id
    if igBeginPopupContextItem("##rowmenu", ImGui_PopupFlags_MouseButtonRight.cint):
      let acts = st.actionsOf(id)
      for a in ArchiveAct:
        if igMenuItem_Bool(ReferenceWords[a].label.cstring, nil, false, acts[a].enabled):
          ui.perform(res, a, id, st)
        tip(if acts[a].enabled: ReferenceWords[a].explain else: acts[a].why)
      igEndPopup()
    # the radio over the row's selectable
    igSetCursorScreenPos(start)
    let used = if isNone: chosen.len == 0 else: id == chosen
    # a ring and a dot the size of the text, no filled disc
    igPushStyleVar_Vec2(ImGui_StyleVar_FramePadding.cint, ImVec2_c(x: 0, y: 0))
    igPushStyleVar_Float(ImGui_StyleVar_FrameBorderSize.cint, 1)
    let ring = igGetStyleColorVec4(ImGui_Col_TextDisabled.cint)[]
    igPushStyleColor_Vec4(ImGui_Col_Border.cint, ring)
    for c in [ImGui_Col_FrameBg, ImGui_Col_FrameBgHovered, ImGui_Col_FrameBgActive]:
      igPushStyleColor_Vec4(c.cint, ImVec4_c(x: 0, y: 0, z: 0, w: 0))
    let picked = igRadioButton_Bool("##use", used)
    igPopStyleColor(4)
    igPopStyleVar(2)
    if picked:
      res.commands.add Command(kind: ckSelectReference,
        refId: (if used or isNone: "" else: id))
    marks.mark(if isNone: "references.none" else: "references.use." & $(n - 1))
    let radio = if isNone: roNone elif used: roChosen else: roRadio
    tip(ReferenceWords[radio].explain)
    discard igTableNextColumn()
    if ui.renameId == id and not isNone:
      if ui.renameFocus:
        igSetKeyboardFocusHere(0)
        ui.renameFocus = false
      igSetNextItemWidth(-1)
      let enter = igInputText("##rename", cast[cstring](addr ui.rename[0]),
        csize_t(ui.rename.len), ImGui_InputTextFlags_EnterReturnsTrue.cint, nil, nil)
      marks.mark("references.rename")
      tip(ReferenceWords[roName].explain)
      if (igIsItemActive() or igIsItemDeactivated()) and
          igIsKeyPressed_Bool(ImGui_Key_Escape, false):
        ui.renameId = ""
        ui.renameProblem = ""
      elif enter:
        let newName = bufText(ui.rename).strip
        let problem = index.nameProblem(newName)
        if problem.len == 0 or index.findName(newName) == i:
          res.commands.add Command(kind: ckRenameReference, refId: id, refNewName: newName)
          ui.renameId = ""
          ui.renameProblem = ""
        else:
          ui.renameProblem = problem
    else:
      let shown = shortenEnd(name, igGetContentRegionAvail().x)
      if missing: igTextDisabled("%s", shown.cstring) else: igTextUnformatted(shown.cstring, nil)
      if shown != name or missing:
        tip(if missing: "its SEG-Y file is missing" else: name)
    if not isNone:
      let e = index.entries[i]
      let k = n - 1
      discard igTableNextColumn()
      rightText(lengthText(e))
      markCell(marks, k, "length", 2)
      discard igTableNextColumn()
      rightText(intervalText(e))
      markCell(marks, k, "interval", 3)
      discard igTableNextColumn()
      rightText(frequencyText(e))
      markCell(marks, k, "frequency", 4)
      discard igTableNextColumn()
      fittedText(sourceText(e), igGetContentRegionAvail().x)
      discard igTableNextColumn()
      igTextUnformatted(e.date.cstring, nil)
      markCell(marks, k, "date", 6)
    if selected:
      # the highlight: the whole row, known now that every cell is drawn
      let (a, b) = (igTableGetCellBgRect(table, 0), igTableGetCellBgRect(table, 6))
      marks.markRect("references.selected", a.Min, b.Max)
    igPopID()

proc drawTable(ui: var ArchiveUi; index: ReferenceIndex; st: AppState;
    marks: var Marks; res: var ReferencesOutput; height: float32) =
  ## One archive table of `height` (at most 0: what is left, less its size).
  const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_BordersInnerV.cint or
    ImGui_TableFlags_ScrollY.cint or ImGui_TableFlags_Resizable.cint or
    ImGui_TableFlags_Sortable.cint
  let columns = archiveColumns(index)
  if igBeginTable(("references.table" & columns.tableKey).cstring, 7, flags,
      ImVec2_c(x: 0, y: height), 0):
    let table = igGetCurrentTable()
    let outer = table.OuterRect
    marks.markRect("references.table", outer.Min, outer.Max)
    marks.markRect("references.table.id." & $table.ID, outer.Min, outer.Max)
    igTableSetupScrollFreeze(0, 1)
    setupArchiveColumns(columns)
    igTableHeadersRow()
    let specs = igTableGetSortSpecs()
    if specs != nil and specs.SpecsCount > 0:
      let s = specs.Specs[]
      ui.sort = RefSort(clamp(int(s.ColumnIndex) - 1, 0, 5))
      ui.descending = s.SortDirection == ImGui_SortDirection_Descending
      specs.SpecsDirty = false
    ui.drawRows(index, st, marks, res)
    igEndTable()

proc stepSelection(ui: var ArchiveUi; st: AppState; step: ListStep) =
  # The arrow, page, Home and End keys move the selection along the table.
  var ids = @[NoneRow]
  let index = st.references
  for i in orderOf(index, ui.sort, ui.descending): ids.add index.entries[i].id
  let at = ids.find(ui.selected)
  let last = ids.high
  let to = case step
    of lsNext: min(at + 1, last)
    of lsPrevious: max(at - 1, 0)
    of lsPageDown: min(max(at, 0) + 10, last)
    of lsPageUp: max(max(at, 0) - 10, 0)
    of lsFirst: 0
    of lsLast: last
    of lsNone: at
  if to != at:
    ui.selected = ids[to]
    ui.scrollToSelected = true

const ConfirmId = "Delete this reference?###refs.confirm"

proc drawArchive*(ui: var ArchiveUi; title: string; st: AppState; t: Theme;
    marks: var Marks): ReferencesOutput =
  ## Draws the project's reference archive and its row actions.
  if not ui.shown: return
  let vp = igGetMainViewport()
  let columns = archiveColumns(st.references)
  igSetNextWindowSize(ImVec2_c(x: min(vp.WorkSize.x - 80, archiveWindowWidth(columns)),
    y: min(igGetFontSize() * 26, vp.WorkSize.y - 80)), ImGui_Cond_FirstUseEver.cint)
  if ui.placeAgain or ui.bringUp:
    let work = Rect(pos: vec2(vp.WorkPos.x, vp.WorkPos.y),
      size: vec2(vp.WorkSize.x, vp.WorkSize.y))
    var box = Rect(pos: vec2(work.pos.x + 40, work.pos.y + 40))
    let win = igFindWindowByName(title.cstring)
    if win != nil:
      box.size = vec2(win.SizeFull.x, win.SizeFull.y)
      box = box.fitOnto(work)
      igSetNextWindowSize(ImVec2_c(x: box.size.x, y: box.size.y), ImGui_Cond_Always.cint)
    igSetNextWindowViewport(vp.ID)
    igSetNextWindowPos(ImVec2_c(x: box.pos.x, y: box.pos.y), ImGui_Cond_Always.cint, ImVec2_c())
    ui.placeAgain = false
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 30, y: igGetFontSize() * 16),
    ImVec2_c(x: 4000, y: 4000), nil, nil)
  if ui.bringUp:
    igSetWindowFocus_Str(title.cstring)
    ui.bringUp = false
  var open = true
  if igBegin(title.cstring, addr open, ImGui_WindowFlags_NoDocking.cint):
    ui.focus.watch()
    marks.markWindow("references")
    if igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint):
      marks.markWindow("references.focused") # for the tests
    let which = referenceArchiveTitle(st)
    igTextUnformatted(("Showing the " & which & " archive.").cstring, nil)
    marks.mark("references.which")
    if not st.referencesLoaded: igTextDisabled("Reading...")
    for p in st.references.problems:
      igTextWrapped("%s", p.cstring)
    # a selection whose row is gone (deleted, another archive) is none
    if ui.selected != NoneRow:
      if st.references.findId(ui.selected) < 0: ui.selected = ""
    if ui.renameId.len > 0 and ui.renameId != ui.selected:
      ui.renameId = ""
      ui.renameProblem = ""
    ui.drawActionBar(st, marks, result)
    let height = if ui.renameProblem.len > 0: -igGetTextLineHeightWithSpacing()
                 else: -1e-30'f32
    ui.drawTable(st.references, st, marks, result, height)
    if ui.renameProblem.len > 0:
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igTextWrapped("%s", ui.renameProblem.cstring)
      igPopStyleColor(1)
      marks.mark("references.rename.problem")
    # the keys of the list, while the window has the focus and no name is being typed
    if ui.renameId.len == 0:
      let step = stepOf("references")
      if step != lsNone: ui.stepSelection(st, step)
      if igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint) and
          not igGetIO_Nil().WantTextInput:
        let acts = st.actionsOf(ui.selected)
        if igIsKeyPressed_Bool(ImGui_Key_Delete, false) and acts[aaDelete].enabled:
          ui.perform(result, aaDelete, ui.selected, st)
        if igIsKeyPressed_Bool(ImGui_Key_F2, false) and acts[aaRename].enabled:
          ui.perform(result, aaRename, ui.selected, st)
  igEnd()
  if not open: ui.shown = false
  if ui.confirmAsk:
    igOpenPopup_Str(ConfirmId.cstring, 0)
    ui.confirmAsk = false
  centreModal(ConfirmId)
  igSetNextWindowSizeConstraints(ImVec2_c(x: igGetFontSize() * 26, y: 0),
    ImVec2_c(x: 4000, y: 4000), nil, nil)
  let confirming = beginModal(ConfirmId, ImGui_WindowFlags_AlwaysAutoResize.cint).shown
  ui.confirmWasOpen.handBack(confirming, title)
  if confirming:
    marks.markWindow("references.confirm")
    var name = ui.confirmId
    let i = st.references.findId(ui.confirmId)
    if i >= 0: name = st.references.entries[i].name
    igTextWrapped("%s", ("Delete the reference \"" & name & "\"? This cannot be undone.").cstring)
    if igButton(ReferenceWords[roConfirm].label.cstring, ImVec2_c(x: 0, y: 0)):
      result.commands.add Command(kind: ckDeleteReference, refId: ui.confirmId)
      ui.confirmId = ""
      igCloseCurrentPopup()
    marks.mark("references.confirm.delete")
    tip(ReferenceWords[roConfirm].explain)
    igSameLine(0, -1)
    if igButton(ReferenceWords[roCancel].label.cstring, ImVec2_c(x: 0, y: 0)): igCloseCurrentPopup()
    marks.mark("references.confirm.cancel")
    tip(ReferenceWords[roCancel].explain)
    endModal()
