## The Shot log window: a table of shots and its problems.
## Import is Project > Import shot log...; this window opens, docked as a tab,
## once a file is chosen, and View shows or hides it. When the project's shot table
## has rows, the grid, Follow the plot and the map read that table (one list), its own
## columns, edited by the shot's time. Problems lists what the last import's reader found,
## on the table's rows, then the rows it left out because their file holds their time
## twice. One cell can be edited at a time, and only while Allow editing is ticked (another
## import or Clear shot log unticks it). A shot's time cannot be edited. Follow the plot,
## off until ticked, shows the row the plot is on.

import std/[algorithm, math, options, os, strutils, tables]
from ../../core/numbertext import toFloatGuarded
from ../../core/records/jobqueries import ShotDuplicate
import imguin/cimgui
import parseSEG/survey/sps
import ../../core/[destwatch, geometry, optiondocs, shotlayout, shotlog, shotlogsps, shotsort, state]
from ../../core/records/jobqueries import ShotColumn
import ../../view/[shotlogrows, shotlogwords, theme]
import chrome, focus, icons, marks, style
from windows import awShotLog, beginClosable

const
  ScanBatch = 1600   ## filter rows looked at in one frame
  SortBatch = 25_000 ## rows whose sort keys are read in one frame
  FilterRoom = 64
  SpsLineRoom = 32

type
  ListMode = enum
    lmAll, lmMatches, lmFaults, lmOnly

  ShotLogUi* = object
    ## The window's own state between frames.
    focus: FocusClicks
    filter: array[FilterRoom, char]
    filterText: string
    needle: string
    scanAt: int
    matches: seq[int]
    filterDone: bool
    problemsOnly: bool
    onlySelected: bool                ## list only the selected rows
    onlyRows: seq[int]                ## the rows listed while `onlySelected`
    chosenRows: ChosenRows            ## the rows marked this frame
    scrolledFor: ScrollKey            ## what the grid last scrolled to, or would have
    allowEditing: bool                ## cell edits, undo and redo; off until ticked
    seenImports: int                  ## the table's `importCount` the tick was set under
    tab: int                          ## 0 grid, 1 problems
    forceGrid: bool                   ## the grid tab is selected next frame
    selected: int
    selectedCol: int                  ## a data column; -1 when the time or status column is selected
    scrollTo: int
    editing: bool
    editRow: int
    editCol: int
    editBuf: seq[char]
    editReason: string
    armEdit: bool                     ## the text box takes the keyboard when it is drawn
    pending: bool                     ## Tab committed: open the next cell next frame
    pendingRow: int
    pendingCol: int
    bound: bool                       ## `boundTable` is set
    followSeen: bool                  ## an answer has been applied
    followRev: int
    faultRows: seq[int]               ## grid rows with a problem
    faultText: Table[int, string]
    boundTable: int64                 ## the shot table's revision bound; -1 for none
    # the times of the shots of the table that the rows above were at the end of the
    # last frame: they are found again by these when the table changes
    selectedTime, editTime, pendingTime, scrollTime: Option[int64]
    spsOpen: bool ## the Export SPS panel is showing
    spsReady: bool ## the panel's options have their first values
    spsRevision: SpsRevision
    spsLine: array[SpsLineRoom, char] ## the default line, empty for none
    spsIndex: int32
    spsCode: array[4, char]
    spsTime: bool
    spsDest: string ## the file chosen; "" before one is
    spsTaken: DestWatch ## whether it exists: asked when chosen, and when an export ended
    spsSeen: string ## the outcome last looked at
    spsAsk: bool ## the Choose file button was pressed: ask for a file
    spsAskAt: string
    layout: ShotLayout ## how the grid is laid out, as the user has it
    layoutSet: bool ## `placed` and `sortCols` are worked out
    layoutCols: int ## ... and its column count
    keys: seq[string] ## the log's columns' names, as a layout keeps them
    placed: seq[ColumnPlace] ## every column but the ignored, in the order shown
    visible: seq[int] ## the shown columns of `placed`, as log columns, in order
    sortCols: seq[tuple[col: int, descending: bool]]
    gridGen: int ## the grid's table is made anew when this changes
    gridAge: int ## frames since
    sortBuild: SortBuild ## the sort under way
    sortKey: string ## what `order` (or the build) is of
    order: seq[int] ## every row in the sort's order, once `haveOrder`
    rank: seq[int32] ## each row's place in `order`
    haveOrder: bool
    orderStamp: int
    sorted: seq[int] ## the listed rows in the sort's order (not for lmAll)
    sortedFrom: seq[int] ## the rows `sorted` is of
    sortedStamp: int

proc hidden*(ui: var ShotLogUi) =
  ## The window is not drawn: it has no focus.
  ui.focus.blur()

func focused*(ui: ShotLogUi): bool {.inline.} =
  ## Whether the window had the focus at the end of the last frame.
  ui.focus.focused

func takesUndo*(ui: ShotLogUi): bool {.inline.} =
  ## Whether this window takes Ctrl+Z and Ctrl+Y: it had the focus and
  ## Allow editing is ticked.
  ui.focus.focused and ui.allowEditing

proc spsAsked*(ui: var ShotLogUi): tuple[ask: bool, at: string] =
  ## Whether the window wants a destination file chosen, and where the dialog
  ## starts. Asked once per press.
  result = (ui.spsAsk, ui.spsAskAt)
  ui.spsAsk = false

proc setSpsDest*(ui: var ShotLogUi; path: string) =
  ## The save dialog's answer; `.sps` is added when the name has no extension.
  ui.spsDest = if path.splitFile.ext.len == 0: path & ".sps" else: path

proc setText(buf: var openArray[char]; text: string) =
  ## `text` in the box, cut at a character's end when it is too long.
  var n = min(text.len, buf.len - 1)
  while n > 0 and n < text.len and (ord(text[n]) and 0xC0) == 0x80: dec n
  for i in 0 ..< n: buf[i] = text[i]
  for i in n ..< buf.len: buf[i] = '\0'

proc bufText(buf: openArray[char]): string =
  $cast[cstring](addr buf[0])

proc beginTip(): bool =
  igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
    ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip()

proc drawTip(text: string) =
  igPushTextWrapPos(igGetFontSize() * 32)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igEndTooltip()

proc optionTip(option: ShotLogOption; marks: var Marks; why = "") =
  if beginTip():
    let words = shotLogWords(option)
    let text = if why.len > 0: why else: words.explain
    drawTip(text)
    marks.mark(words.id & ".tip:" & text)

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

proc whereOf(st: AppState): string =
  if st.inProject: st.project.doc.name else: SessionOnly

proc spsOptions(ui: ShotLogUi): tuple[ok: bool, opts: ShotSpsOptions] =
  ## The panel's options; `ok` is false when the default line is not a number.
  var o = initShotSpsOptions()
  o.revision = ui.spsRevision
  o.defaultIndex = int(ui.spsIndex)
  o.pointCode = bufText(ui.spsCode)
  o.withTime = ui.spsTime
  let typed = bufText(ui.spsLine).strip
  var ok = true
  if typed.len > 0:
    try:
      o.defaultLine = toFloatGuarded(typed)
    except ValueError:
      ok = false
  (ok, o)

func tableView(st: AppState): ref ShotTableView =
  ## The shot table when it is the list the grid shows; nil otherwise.
  let v = st.shotTableView
  if v != nil and v.view.rows.len > 0: v else: nil

proc watchSpsDest(ui: var ShotLogUi; st: AppState) =
  ## Check the chosen file again when an export has ended.
  if st.spsOutcome != ui.spsSeen:
    ui.spsSeen = st.spsOutcome
  let watched = ui.spsTaken.follow(st.jobs, ui.spsDest,
    if ui.spsDest.len > 0: ui.spsDest & '\0' & ui.spsSeen else: "")
  st.holdRef(watched.job, watched.pin)

proc drawSps(ui: var ShotLogUi; st: AppState; t: Theme; marks: var Marks): seq[Command] =
  ## The Export SPS panel: the options, the file, and the button that posts the command.
  ## It writes the shot table; the file is first offered beside the shot-log file read
  ## last, or in the project's folder.
  igSeparator()
  igSetNextItemWidth(igGetFontSize() * 6)
  if igBeginCombo((shotLogWords(slSpsRevision).label & "##sps").cstring,
      spsRevisionWords(ui.spsRevision).cstring, 0):
    for r in [sps21, sps10]:
      if igSelectable_Bool(spsRevisionWords(r).cstring, r == ui.spsRevision, 0,
          ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
        ui.spsRevision = r
      marks.mark("shotlog.sps.revision " & spsRevisionWords(r))
    igEndCombo()
  marks.mark("shotlog.sps.revision")
  optionTip(slSpsRevision, marks)
  igSetNextItemWidth(igGetFontSize() * 8)
  discard igInputText((shotLogWords(slSpsLine).label & "##sps").cstring, cast[cstring](
      addr ui.spsLine[0]),
    csize_t(ui.spsLine.len), 0, nil, nil)
  marks.mark("shotlog.sps.line")
  marks.mark("shotlog.sps.linetext " & bufText(ui.spsLine))
  optionTip(slSpsLine, marks)
  igSetNextItemWidth(igGetFontSize() * 8)
  var index = ui.spsIndex
  if igInputInt((shotLogWords(slSpsIndex).label & "##sps").cstring, addr index, 1, 1, 0):
    ui.spsIndex = clamp(index, 0, 9)
  marks.mark("shotlog.sps.index")
  optionTip(slSpsIndex, marks)
  marks.mark("shotlog.sps.indextext " & $ui.spsIndex)
  igSetNextItemWidth(igGetFontSize() * 4)
  discard igInputText((shotLogWords(slSpsCode).label & "##sps").cstring, cast[cstring](
      addr ui.spsCode[0]),
    csize_t(3), 0, nil, nil)
  marks.mark("shotlog.sps.code")
  marks.mark("shotlog.sps.codetext " & bufText(ui.spsCode))
  optionTip(slSpsCode, marks)
  var time = ui.spsTime
  if igCheckbox((shotLogWords(slSpsTime).label & "##sps").cstring, addr time) and ui.focus.acts:
    ui.spsTime = time
  marks.mark("shotlog.sps.time")
  optionTip(slSpsTime, marks)
  let (optsOk, opts) = ui.spsOptions()
  if not optsOk:
    wrapped(SpsBadLine, t.roles[rlWarning])
    marks.mark("shotlog.sps.why " & SpsBadLine)
  let chosen = if ui.spsDest.len > 0: ui.spsDest else: SpsNoFile
  igTextUnformatted(("File: " & chosen).cstring, nil)
  marks.mark("shotlog.sps.file " & ui.spsDest)
  igSameLine(0, -1)
  if igButton((shotLogWords(slSpsChoose).label & "##sps").cstring, ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
    ui.spsAsk = true
    let read = st.shotTableState.readFiles
    ui.spsAskAt = if ui.spsDest.len > 0: ui.spsDest
      elif read.len > 0: read[^1].parentDir / (read[^1].splitFile.name & ".sps")
      else: st.project.dir / "shots.sps"
  marks.mark("shotlog.sps.choose")
  optionTip(slSpsChoose, marks)
  let tableWhy = st.shotLogWhy(slSpsRun)
  let why = if tableWhy.len > 0: tableWhy
            elif ui.spsDest.len == 0: SpsNeedFile
            elif ui.spsTaken.pending: SpsChecking
            elif ui.spsTaken.exists: SpsExistsTip
            elif not optsOk: SpsBadLine
            else: ""
  if why.len > 0: marks.mark("shotlog.sps.why " & why)
  igBeginDisabled(why.len > 0)
  let run = igButton((shotLogWords(slSpsRun).label & "##sps").cstring, ImVec2_c(x: 0, y: 0))
  if run and ui.focus.acts and why.len == 0:
    result.add Command(kind: ckExportShotSps, spsOptions: opts, spsDest: ui.spsDest)
  igEndDisabled()
  marks.mark("shotlog.sps.run")
  optionTip(slSpsRun, marks, why)
  igSameLine(0, -1)
  if igButton((shotLogWords(slSpsClose).label & "##sps").cstring, ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
    ui.spsOpen = false
  marks.mark("shotlog.sps.close")
  optionTip(slSpsClose, marks)
  if st.spsRunning:
    dim(SpsRunningNote, t)
    marks.mark("shotlog.sps.running")
  elif st.spsOutcome.len > 0:
    wrapped(st.spsOutcome, if st.spsWritten.len > 0: t.roles[rlText] else: t.roles[rlWarning])
    marks.mark("shotlog.sps.outcome " & st.spsOutcome)
  igSeparator()

proc textWidth(label: string): float32 =
  igCalcTextSize(label.cstring, nil, false, -1).x

proc buttonWidth(label: string): float32 =
  textWidth(label) + igGetStyle().FramePadding.x * 2 + 8

proc checkWidth(label: string): float32 =
  igGetFrameHeight() + igGetStyle().ItemInnerSpacing.x + textWidth(label) + 8

proc sameLineIfFits(need: float32) =
  ## The next control goes beside the last when it fits in the window, else on a line of its
  ## own (as the Missing traces window's top line does), so that every control can be reached.
  let edge = igGetCursorScreenPos().x + igGetContentRegionAvail().x
  if edge - igGetItemRectMax().x >= need + igGetStyle().ItemSpacing.x: igSameLine(0, -1)

proc resetScan(ui: var ShotLogUi) =
  ui.scanAt = 0
  ui.matches.setLen 0
  ui.filterDone = ui.needle.len == 0

proc stopEdit(ui: var ShotLogUi) =
  ui.editing = false
  ui.editReason = ""
  ui.armEdit = false
  ui.pending = false

proc beginEdit(ui: var ShotLogUi; row, col: int; text: string) =
  if not ui.allowEditing: return
  ui.editing = true
  ui.editRow = row
  ui.editCol = col
  ui.selected = row
  ui.selectedCol = col
  ui.editReason = ""
  ui.armEdit = true
  ui.pending = false
  let n = max(text.len + 64, 256)
  ui.editBuf = newSeq[char](n)
  let m = min(text.len, n - 1)
  for i in 0 ..< m: ui.editBuf[i] = text[i]
  ui.editBuf[m] = '\0'

proc editText(ui: ShotLogUi): string =
  if ui.editBuf.len == 0: ""
  else: $cast[cstring](addr ui.editBuf[0])

proc selectEditedCell(data: ptr ImGuiInputTextCallbackData): cint {.cdecl, raises: [].} =
  ## A multiline box ignores AutoSelectAll. Select the cell once, as it is focused.
  if data != nil and data.EventActivated:
    ImGuiInputTextCallbackData_SelectAll(data)
  0

proc hasBreak(s: string): bool =
  '\n' in s or '\r' in s

proc gridProblems(st: AppState): ProblemList =
  ## The problems the last import's reader found, on the shot table's rows.
  st.shotTableState.problems

proc gridMap(st: AppState): ShotLogMap =
  ## How the grid reads its columns: the shot table's catalogue (`shotTableMap`).
  st.shotTableMap

proc gridWidth(st: AppState): int =
  if tableView(st) != nil: tableView(st).columns.len else: 0

proc gridKeys(st: AppState): seq[string] =
  ## The names a layout keeps the grid's columns under, which its header shows.
  if tableView(st) != nil: tableView(st)[].catalogueKeys else: @[]

proc shotTime(st: AppState; row: int): Option[int64] =
  ## The time that names the shot of grid row `row`, when the grid shows the shot
  ## table; none otherwise.
  let v = tableView(st)
  if v != nil and row in 0 ..< v.view.rows.len: v.view.rows[row].timeUtcUs
  else: none(int64)

proc keepTimes(ui: var ShotLogUi; st: AppState) =
  ui.selectedTime = st.shotTime(ui.selected)
  ui.editTime = st.shotTime(ui.editRow)
  ui.pendingTime = st.shotTime(ui.pendingRow)
  ui.scrollTime = st.shotTime(ui.scrollTo)

proc followShots(ui: var ShotLogUi; st: AppState) =
  ## The table changed: the selected row, the open editor, a Tab under way and a
  ## scroll go to their shots' new rows. A shot that is gone takes its mark with
  ## it, and its editor closes.
  let v = tableView(st)
  proc at(us: Option[int64]): int =
    if v != nil and us.isSome: v.view.rowOfTime(us.get) else: -1
  ui.selected = at(ui.selectedTime)
  ui.scrollTo = at(ui.scrollTime)
  if ui.editing:
    let row = at(ui.editTime)
    if row < 0: ui.stopEdit()
    else: ui.editRow = row
  if ui.pending:
    ui.pendingRow = at(ui.pendingTime)
    if ui.pendingRow < 0: ui.pending = false

proc cacheFaults(ui: var ShotLogUi; st: AppState) =
  ui.faultRows.setLen 0
  ui.faultText.clear()
  if tableView(st) == nil: return
  for p in st.gridProblems.items:
    if p.row >= 0:
      if ui.faultText.hasKey(p.row):
        ui.faultText[p.row].add "; "
        ui.faultText[p.row].add p.text
      else:
        ui.faultText[p.row] = p.text
        ui.faultRows.add p.row
  ui.faultRows.sort()

proc bindTable(ui: var ShotLogUi; st: AppState) =
  ## Rebuilds the problem rows and scans the filter again when the shot table's view
  ## changes; the selected row, an open editor and a scroll follow their shots.
  let table = tableView(st)
  let tableRev = if table != nil: table.revision else: -1'i64
  if ui.bound and tableRev == ui.boundTable: return
  ui.bound = true
  ui.boundTable = tableRev
  ui.resetScan()
  ui.cacheFaults(st)
  ui.followShots(st)

proc sortText(ui: ShotLogUi): string =
  ## The sort as the header marks say it: the columns' names in order, a minus after a
  ## descending one.
  for k, s in ui.sortCols:
    if k > 0: result.add ", "
    result.add ui.keys[s.col]
    if s.descending: result.add " -"

proc layoutNow(ui: ShotLogUi): ShotLayout =
  layoutFrom(ui.placed, ui.keys, ui.sortCols)

proc placeVisible(ui: var ShotLogUi) =
  ui.visible.setLen 0
  for p in ui.placed:
    if not p.hidden: ui.visible.add p.col

proc eligible(ui: ShotLogUi; st: AppState): seq[bool] =
  ## Which columns the grid may show: all but those mapped to Ignore.
  let map = st.gridMap
  result = newSeq[bool](ui.keys.len)
  for c in 0 ..< result.len:
    result[c] = c >= map.roles.len or map.roles[c] != crIgnored

proc clickSort(spec: var seq[tuple[col: int, descending: bool]]; col: int; shift: bool) =
  ## A click on a header: it becomes the one key (or turns round when it is); with Shift it
  ## is added as a further key (or turns round when it is one).
  if shift:
    var at = -1
    for i, s in spec:
      if s.col == col: at = i
    if at >= 0: spec[at].descending = not spec[at].descending
    elif spec.len < MaxLayoutSort: spec.add (col: col, descending: false)
  elif spec.len == 1 and spec[0].col == col:
    spec[0].descending = not spec[0].descending
  else:
    spec.setLen 0
    spec.add (col: col, descending: false)

proc syncLayout(ui: var ShotLogUi; st: AppState; width: int) =
  ## Works the shot table's layout out: the first time, or when the layout kept is changed
  ## (by an agent), it is the one kept; columns the table gained place the same layout
  ## over its columns.
  let kept = st.shotLayout
  if ui.layoutSet and ui.layoutCols == width and kept == ui.layout: return
  ui.layout = kept
  ui.layoutSet = true
  ui.layoutCols = width
  ui.keys = st.gridKeys
  ui.placed = ui.layout.places(ui.keys, ui.eligible(st))
  ui.sortCols = ui.layout.sortColumns(ui.keys)
  ui.placeVisible()
  inc ui.gridGen

proc ensureOrder(ui: var ShotLogUi; st: AppState; n: int) =
  ## The sort's order of the rows: read a batch of rows a frame, so a long table never
  ## holds a frame, and made once for the table's revision and the sort, not every frame.
  if ui.sortCols.len == 0:
    ui.sortKey = ""
    ui.sortBuild = nil
    if ui.haveOrder:
      ui.haveOrder = false
      ui.order.setLen 0
      ui.rank.setLen 0
      inc ui.orderStamp
    return
  let key = $ui.boundTable & "|" & $n & "|" & ui.sortText
  if key != ui.sortKey:
    ui.sortKey = key
    let map = st.gridMap
    var keys: seq[RowKey] = @[]
    for s in ui.sortCols:
      keys.add RowKey(col: s.col, kind: rowKindOf(map, s.col), descending: s.descending)
    ui.sortBuild = newSortBuild(n, keys)
    ui.haveOrder = false
  if ui.sortBuild != nil and st.shotSortStep(ui.sortBuild, SortBatch):
    let rows = ui.sortBuild.order
    ui.order = newSeq[int](rows.len)
    ui.rank = newSeq[int32](rows.len)
    for at, r in rows:
      ui.order[at] = int(r)
      ui.rank[int(r)] = int32(at)
    ui.sortBuild = nil
    ui.haveOrder = true
    inc ui.orderStamp

proc gridRows(st: AppState): int =
  let v = tableView(st)
  if v != nil: v.view.rows.len else: 0

proc gridCell(st: AppState; row, col: int): string =
  ## The cell the grid shows of the shot table.
  let v = tableView(st)
  if v == nil or col notin 0 ..< v.columns.len: return ""
  let role = roleOf(v.columns[col])
  if role == crTime:
    if row < 0 or row >= v.view.rows.len: return ""
    let us = v.view.rows[row].timeUtcUs
    if us.isNone: return ""
    return utcMicrosText(us.get)
  v[].shownCell(row, role, v.columns[col].name)

proc shownColumns(st: AppState; width: int): seq[int] =
  ## The columns the grid shows: all but those mapped to Ignore.
  let map = st.gridMap
  for c in 0 ..< width:
    if c >= map.roles.len or map.roles[c] != crIgnored: result.add c

proc rowHits(st: AppState; row: int; shown: openArray[int]; needle: string): bool =
  ## Whether the time or a shown cell of `row` holds `needle`, as the grid shows them.
  ## An ignored column is not searched.
  let us = st.shotTime(row)
  if us.isSome and needle in utcMicrosText(us.get).toLowerAscii: return true
  for c in shown:
    let cell = gridCell(st, row, c)
    if cell.len >= needle.len and needle in cell.toLowerAscii: return true

proc scanFilter(ui: var ShotLogUi; st: AppState; width, n: int) =
  if ui.needle.len == 0 or ui.filterDone or tableView(st) == nil: return
  let stop = min(n, ui.scanAt + ScanBatch)
  let shown = shownColumns(st, width)
  for row in ui.scanAt ..< stop:
    if rowHits(st, row, shown, ui.needle) and
        (not ui.problemsOnly or ui.faultText.hasKey(row)):
      ui.matches.add row
  ui.scanAt = stop
  ui.filterDone = ui.scanAt >= n

proc rowFiltered(ui: ShotLogUi; st: AppState; row, n: int; shown: openArray[int]): bool =
  ## Whether data row `row` is left out by the filter box or Problems only.
  ## `shown` is `shownColumns`, built once for all the rows a pass asks about.
  if row < 0 or row >= n: return false
  if ui.problemsOnly and not ui.faultText.hasKey(row): return true
  if ui.needle.len > 0 and not rowHits(st, row, shown, ui.needle): return true
  false

proc noteFollow(ui: var ShotLogUi; st: var AppState; width, n: int): string =
  ## The follow line, and a scroll to the one row when the answer changed.
  ## A click's selection stays until that change. Filtering is left as it is.
  if not st.settings.shotLog.followPlot:
    ui.followSeen = false
    return ""
  let a = st.followAnswer()
  let changed = not ui.followSeen or a.revision != ui.followRev
  ui.followSeen = true
  ui.followRev = a.revision
  let hidden = a.match.row >= 0 and
    ui.rowFiltered(st, a.match.row, n, shownColumns(st, width))
  if changed and a.match.row >= 0 and not hidden:
    ui.selected = a.match.row
    ui.selectedCol = -1
    ui.scrollTo = a.match.row
  followStatus(a, hidden)

proc markChosen(ui: var ShotLogUi; st: var AppState; width, n: int) =
  ## The rows marked and listed with Only selected, and the scroll to them. As the Headers
  ## window's Trace tab follows the pointer: the selection first; with none, and Follow the
  ## pointer on, the rows of the shot under the map's pointer; with it off the grid never
  ## scrolls by itself.
  let follow = st.settings.headers.followPointer
  let chosen = st.shotRowsChosen
  const id = ShotTableLogId
  let selected = if chosen.log == id: chosen.rows else: @[]
  var pointed: seq[int]
  # (the trace under the plot's pointer is Follow the plot's: it has its own tick)
  if follow and selected.len == 0: pointed = st.hoveredShotRows(id)
  ui.chosenRows = chosenRows(selected, pointed, follow)
  let key = ui.chosenRows.scrollKey(if chosen.log == id: chosen.revision else: 0)
  if ui.chosenRows.by == rbSelection and key != ui.scrolledFor and
      ui.selected != ui.chosenRows.rows[0]:
    ui.selected = ui.chosenRows.rows[0]
    ui.selectedCol = -1
  if scrollsTo(ui.scrolledFor, key, follow): ui.scrollTo = ui.chosenRows.rows[0]
  ui.scrolledFor = key
  ui.onlyRows.setLen 0
  if ui.onlySelected:
    let me = addr ui
    let state = addr st
    let shown = shownColumns(st, width)
    ui.onlyRows = onlySelected(selected, n,
      proc (row: int): bool = me[].rowFiltered(state[], row, n, shown))

proc chooseRow(row: int): Command =
  ## A click on a row of the grid chooses it: the map selects its point (not its traces).
  Command(kind: ckSelectShotRows, shotRows: @[row], shotTraces: false)

func listMode(ui: ShotLogUi): ListMode =
  if ui.onlySelected: lmOnly
  elif ui.needle.len > 0: lmMatches
  elif ui.problemsOnly: lmFaults
  else: lmAll

func inOrder(ui: ShotLogUi): bool =
  ## Whether the rows are listed in the sort's order: it is made, and a filter that is
  ## still being scanned does not list anything sorted yet.
  ui.haveOrder and not (ui.listMode == lmMatches and not ui.filterDone)

proc refreshSorted(ui: var ShotLogUi) =
  ## `sorted`: the filtered rows in the sort's order; worked out again only when the sort
  ## or the rows the filters list changed, never every frame.
  if not ui.inOrder or ui.listMode == lmAll: return
  let base = case ui.listMode
    of lmOnly: addr ui.onlyRows
    of lmMatches: addr ui.matches
    else: addr ui.faultRows
  if ui.sortedStamp == ui.orderStamp and ui.sortedFrom == base[]: return
  ui.sortedFrom = base[]
  ui.sorted = ui.sortedFrom
  let rank = addr ui.rank
  ui.sorted.sort(proc (a, b: int): int = cmp(rank[][a], rank[][b]))
  ui.sortedStamp = ui.orderStamp

proc listedCount(ui: ShotLogUi; n: int): int =
  if ui.inOrder and ui.listMode == lmAll: ui.order.len
  elif ui.inOrder: ui.sorted.len
  elif ui.onlySelected: ui.onlyRows.len
  elif ui.needle.len > 0: ui.matches.len
  elif ui.problemsOnly: ui.faultRows.len
  else: n

proc listedRow(ui: ShotLogUi; i: int): int =
  if ui.inOrder and ui.listMode == lmAll: ui.order[i]
  elif ui.inOrder: ui.sorted[i]
  elif ui.onlySelected: ui.onlyRows[i]
  elif ui.needle.len > 0: ui.matches[i]
  elif ui.problemsOnly: ui.faultRows[i]
  else: i

proc listedIndex(ui: ShotLogUi; row, n: int): int =
  ## Where data row `row` sits in the list on show, or -1.
  result = -1
  if row < 0: return
  if ui.inOrder and ui.listMode == lmAll:
    if row < ui.rank.len: result = int(ui.rank[row])
  elif ui.inOrder:
    for i, r in ui.sorted:
      if r == row: return i
  elif ui.onlySelected:
    for i, r in ui.onlyRows:
      if r == row: return i
  elif ui.needle.len > 0:
    for i, r in ui.matches:
      if r == row: return i
  elif ui.problemsOnly:
    for i, r in ui.faultRows:
      if r == row: return i
  elif row in 0 ..< n:
    result = row

proc nextListed(ui: ShotLogUi; row, col, n: int; map: ShotLogMap): tuple[row, col: int] =
  ## The next editable cell after (`row`, `col`) among the columns shown, in the order
  ## shown, or (-1, -1): along the row, then the first column of the next listed row.
  ## A time column of `map` (the shot's key) is passed over.
  var next = nextInOrder(ui.visible, col)
  while next >= 0 and map.timeKey(next): next = nextInOrder(ui.visible, next)
  if next >= 0: return (row, next)
  var first = 0
  while first < ui.visible.len and map.timeKey(ui.visible[first]): inc first
  if first >= ui.visible.len: return (-1, -1)
  let at = ui.listedIndex(row, n)
  if at < 0: return (-1, -1)
  if at + 1 >= ui.listedCount(n): return (-1, -1)
  (ui.listedRow(at + 1), ui.visible[first])

proc editCommand(st: AppState; row, col: int; text: string): Command =
  ## The edit of one grid cell: the shot is named by its time, so a table that
  ## changes before the command is applied is not written at the wrong shot.
  Command(kind: ckEditShotCell, logRow: row, logTime: st.shotTime(row),
    logCol: col, logCell: text)

proc editOrRefuse(ui: var ShotLogUi; st: AppState; row, col: int;
    commands: var seq[Command]) =
  ## Opens the editor on a cell. A time cell (GPSTB or Time (UTC), the shot's key) gets
  ## no editor: its unchanged text is sent as an edit, which the core refuses and says why
  ## in Messages, in the words an agent gets.
  let text = gridCell(st, row, col)
  if st.gridMap.timeKey(col):
    ui.selected = row
    ui.selectedCol = col
    commands.add st.editCommand(row, col, text)
  else:
    ui.beginEdit(row, col, text)

proc copyRow(st: AppState; row, width: int; d: Delimiter) =
  var cells = newSeq[string](width)
  for c in 0 ..< width: cells[c] = gridCell(st, row, c)
  igSetClipboardText(joinRow(cells, delimChar(d)).cstring)

proc commitEdit(ui: var ShotLogUi; width, n: int; st: AppState; advance: bool;
    commands: var seq[Command]) =
  let text = ui.editText
  let row = ui.editRow
  let col = ui.editCol
  if hasBreak(text):
    ui.editReason = ShotLogLineBreak
    ui.armEdit = true
    commands.add st.editCommand(row, col, text)
    return
  commands.add st.editCommand(row, col, text)
  if advance:
    let nxt = ui.nextListed(row, col, n, st.gridMap)
    if nxt.row >= 0:
      ui.pending = true
      ui.pendingRow = nxt.row
      ui.pendingCol = nxt.col
      ui.scrollTo = nxt.row
  ui.editing = false
  ui.editReason = ""

proc cellBox(text: string; acts: bool; copy = true): tuple[clicked, copied: bool] =
  let shown = if text.len == 0: " " else: text
  if igSelectable_Bool((shown & "##c").cstring, false, 0, ImVec2_c(x: 0, y: 0)) and acts:
    result.clicked = true
  if copy and igIsItemClicked(ImGui_MouseButton_Right.cint) and acts:
    igSetClipboardText(text.cstring)
    result.copied = true

proc drawEditor(ui: var ShotLogUi; width, n: int; st: AppState; t: Theme;
    marks: var Marks; commands: var seq[Command]) =
  igBeginGroup()
  if ui.armEdit:
    igSetKeyboardFocusHere(0)
    ui.armEdit = false
  igSetNextItemWidth(-1)
  let h = igGetTextLineHeight() + igGetStyle().FramePadding.y * 2
  let flags = ImGui_InputTextFlags_EnterReturnsTrue.cint or
    ImGui_InputTextFlags_CtrlEnterForNewLine.cint or
    ImGui_InputTextFlags_AutoSelectAll.cint or
    ImGui_InputTextFlags_CallbackAlways.cint
  let entered = igInputTextMultiline("##edit", cast[cstring](addr ui.editBuf[0]),
    csize_t(ui.editBuf.len), ImVec2_c(x: 0, y: h), flags, selectEditedCell, nil)
  marks.mark("shotlog.editbox")
  marks.mark("shotlog.edittext " & ui.editText)
  let escape = igIsKeyPressed_Bool(ImGui_Key_Escape, false)
  let tab = igIsKeyPressed_Bool(ImGui_Key_Tab, false) and not igGetIO_Nil().KeyShift
  if entered or tab:
    ui.commitEdit(width, n, st, tab, commands)
  elif escape or igIsItemDeactivated():
    ui.stopEdit()
  if ui.editReason.len > 0:
    wrapped(ui.editReason, t.roles[rlWarning])
    marks.mark("shotlog.editreason")
  igEndGroup()

proc drawGrid(ui: var ShotLogUi; st: AppState; width, n: int; t: Theme;
    marks: var Marks): seq[Command] =
  if not ui.allowEditing:
    if ui.editing or ui.pending: ui.stopEdit()
  elif ui.pending and not ui.editing:
    ui.beginEdit(ui.pendingRow, ui.pendingCol, gridCell(st, ui.pendingRow, ui.pendingCol))
    ui.scrollTo = ui.pendingRow
  ui.scanFilter(st, width, n)
  ui.refreshSorted()
  let listed = ui.listedCount(n)
  if ui.sortCols.len > 0 and not ui.haveOrder:
    dim(SortingNote, t)
    marks.mark("shotlog.sorting")
  marks.mark("shotlog.sort " & ui.sortText)
  marks.mark("shotlog.built " & $ui.orderStamp)
  if ui.needle.len > 0 and not ui.filterDone:
    dim("Filtering...", t)
    marks.mark("shotlog.filtering")
  elif ui.needle.len > 0:
    marks.mark("shotlog.filtered " & $listed)
  if ui.problemsOnly: marks.mark("shotlog.problemsonly")
  if ui.onlySelected:
    let line = if listed == 0: NoRowsSelected else: countText(listed, n)
    dim(line, t)
    marks.mark("shotlog.only " & line)
  marks.mark("shotlog.listed " & $listed)
  marks.mark("shotlog.marked " & $ui.chosenRows.by & " " & $ui.chosenRows.rows.len)
  let font = igGetFontSize()
  let flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
    ImGui_TableFlags_ScrollX.cint or ImGui_TableFlags_Resizable.cint or
    ImGui_TableFlags_BordersInnerV.cint or ImGui_TableFlags_SizingFixedFit.cint
  if not igBeginChild_Str("##grid", ImVec2_c(x: 0, y: 0), 0, 0):
    igEndChild() # always, as Dear ImGui asks (a tab that is hidden or tiny)
    return
  marks.markWindow("shotlog.grid")
  let map = st.gridMap
  let names = ui.keys
  let shown = ui.visible ## the columns shown, in the order shown
  var changed = false ## the layout changed: kept
  var regen = false ## ... and the table is made anew
  if not igBeginTable(("shotlog.grid" & $ui.gridGen).cstring, cint(2 + shown.len), flags,
      ImVec2_c(x: 0, y: 0), 0):
    igEndChild()
    return
  inc ui.gridAge
  igTableSetupScrollFreeze(2, 2)
  igTableSetupColumn(TimeHeader.cstring, ImGui_TableColumnFlags_WidthFixed.cint, font * 16, 0)
  igTableSetupColumn(StatusHeader.cstring, ImGui_TableColumnFlags_WidthFixed.cint, font * 2, 1)
  var widthOf = initTable[int, float32]() ## each shown column's width, in pixels
  for c in shown:
    var w = font * DefaultColumnEm
    for p in ui.placed:
      if p.col == c:
        w = if p.width > 0: p.width * font
            else: max(w, textWidth(names[c]) + font * 2.5)
    widthOf[c] = w
    igTableSetupColumn(names[c].cstring, ImGui_TableColumnFlags_WidthFixed.cint, w,
      ImGuiID(10 + c))
  igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
  var dragFrom = -1
  var dragTo = -1
  for k in 0 ..< 2 + shown.len:
    if not igTableSetColumnIndex(cint(k)): continue
    let col = if k < 2: -1 else: shown[k - 2]
    let name = if k == 0: TimeHeader elif k == 1: StatusHeader else: names[col]
    var label = name
    var place = 0
    for at, sc in ui.sortCols:
      if sc.col == col and col >= 0:
        place = at + 1
        label.add " " & (if sc.descending: IconArrowDown else: IconArrowUp)
        if ui.sortCols.len > 1: label.add $place
    igPushID_Int(cint(k))
    let avail = igGetContentRegionAvail().x
    let hit = igSelectable_Bool((label & "##head").cstring, false, 0,
      ImVec2_c(x: avail, y: 0)) and ui.focus.acts
    if k >= 2: marks.mark("shotlog.header " & name)
    else: marks.mark("shotlog.header " & (if k == 0: TimeHeader else: "status"))
    if place > 0:
      marks.mark("shotlog.headersort " & name & " " & $place &
        (if ui.sortCols[place - 1].descending: " down" else: " up"))
    if k == 2: optionTip(slSort, marks)
    if k >= 2:
      let io = igGetIO_Nil()
      if hit and io.MouseDragMaxDistanceSqr[0] < 25:
        clickSort(ui.sortCols, col, io.KeyShift)
        changed = true
      if igBeginDragDropSource(0):
        var from0 = int32(k - 2)
        discard igSetDragDropPayload("SHOTLOGCOL", addr from0, csize_t(sizeof(int32)), 0)
        igTextUnformatted(name.cstring, nil)
        igEndDragDropSource()
      if igBeginDragDropTarget():
        let payload = igAcceptDragDropPayload("SHOTLOGCOL", 0)
        if payload != nil:
          dragFrom = int(cast[ptr int32](payload.Data)[])
          dragTo = k - 2
        igEndDragDropTarget()
      # the width the user dragged the column to
      let now = (avail + 2 * igGetStyle().CellPadding.x) / font
      var cur = widthOf[col] / font
      if ui.gridAge > 3 and abs(now - cur) * font > 1.5 and not igIsMouseDown_Nil(0):
        for p in ui.placed.mitems:
          if p.col == col: p.width = float32(now)
        changed = true
    if igBeginPopupContextItem("##headmenu", ImGui_PopupFlags_MouseButtonRight.cint):
      if k >= 2 and igMenuItem_Bool(shotLogWords(slHideColumn).label.cstring, nil, false, true):
        for p in ui.placed.mitems:
          if p.col == col: p.hidden = true
        changed = true
        regen = true
      if k >= 2: optionTip(slHideColumn, marks)
      let sortWhy = clearShotSortWhy(ui.sortCols.len)
      igBeginDisabled(sortWhy.len > 0)
      if igMenuItem_Bool(shotLogWords(slClearSort).label.cstring, nil, false, true):
        ui.sortCols.setLen 0
        changed = true
      igEndDisabled()
      marks.mark("shotlog.menu.clearsort")
      optionTip(slClearSort, marks, sortWhy)
      if igMenuItem_Bool(shotLogWords(slResetColumns).label.cstring, nil, false, true):
        ui.placed = ShotLayout().places(ui.keys, ui.eligible(st))
        changed = true
        regen = true
      marks.mark("shotlog.menu.reset")
      optionTip(slResetColumns, marks)
      igSeparator()
      igTextDisabled(shotLogWords(slShowColumns).label.cstring)
      for pi, p in ui.placed.mpairs:
        var on = not p.hidden
        if igMenuItem_Bool((ui.keys[p.col] & "##show" & $pi).cstring, nil, on, true):
          p.hidden = not p.hidden
          changed = true
          regen = true
        marks.mark("shotlog.menu.col " & ui.keys[p.col] & (if on: " shown" else: " hidden"))
        optionTip(slShowColumns, marks)
      igEndPopup()
    igPopID()
  igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  for k in 0 ..< 2 + shown.len:
    if igTableSetColumnIndex(cint(k)):
      let col = if k < 2: -1 else: shown[k - 2]
      let role = if k < 2: "" elif col < map.roles.len: label(map.roles[col])
                 else: label(crText)
      igTextUnformatted(role.cstring, nil)
      if k >= 2: marks.mark("shotlog.role " & $col & " " & role)
      if k >= 2: marks.mark("shotlog.col " & $col & " " & $map.roles[col])
  igPopStyleColor(1)
  if dragFrom >= 0 and dragTo >= 0 and dragFrom != dragTo and dragFrom < shown.len:
    # the dragged column takes the place of the one it was dropped on
    let moving = shown[dragFrom]
    let target = shown[dragTo]
    var at = 0
    for q, p in ui.placed:
      if p.col == moving: at = q
    let one = ui.placed[at]
    ui.placed.delete at
    var into = 0
    for q, p in ui.placed:
      if p.col == target: into = q
    if dragTo > dragFrom: inc into
    ui.placed.insert(one, into)
    changed = true
    regen = true
  let highlight = u32(withAlpha(t.roles[rlHighlight], 70))
  let hoverMark = u32(withAlpha(t.roles[rlHighlight], 40))
  let clipper = ImGuiListClipper_ImGuiListClipper()
  ImGuiListClipper_Begin(clipper, cint(listed), -1)
  let jump = ui.listedIndex(ui.scrollTo, n)
  if jump >= 0: ImGuiListClipper_IncludeItemByIndex(clipper, cint(jump))
  if ui.editing:
    let at = ui.listedIndex(ui.editRow, n)
    if at >= 0: ImGuiListClipper_IncludeItemByIndex(clipper, cint(at))
  var edge = -1
  let delim = map.delimiter
  while ImGuiListClipper_Step(clipper):
    for at in clipper.DisplayStart ..< clipper.DisplayEnd:
      let row = ui.listedRow(at)
      edge = row
      igTableNextRow(0, 0)
      # a shot of the table keeps its widgets' ids when rows come in before it, so
      # an open editor stays open
      let key = st.shotTime(row)
      if key.isSome: igPushID_Str(($key.get).cstring)
      else: igPushID_Int(cint(row))
      if row == ui.selected or ui.chosenRows.isChosen(row):
        igTableSetBgColor(ImGui_TableBgTarget_RowBg1.cint,
          if ui.chosenRows.by == rbPointer: hoverMark else: highlight, -1)
      let us = st.shotTime(row)
      let time = if us.isNone: "" else: utcMicrosText(us.get)
      discard igTableNextColumn()
      igPushID_Int(-1)
      let timeHit = cellBox(time, ui.focus.acts)
      optionTip(slSelectRow, marks)
      igPopID()
      if timeHit.clicked:
        ui.selected = row
        ui.selectedCol = -1
        result.add chooseRow(row)
      if row == 0: marks.mark("shotlog.time 0 " & time)
      marks.mark("shotlog.row " & $row)
      discard igTableNextColumn()
      let fault = if ui.faultText.hasKey(row): ui.faultText[row] else: ""
      igPushID_Int(-2)
      let statusHit = cellBox(if fault.len > 0: IconWarning else: "", ui.focus.acts)
      igPopID()
      if statusHit.clicked:
        ui.selected = row
        ui.selectedCol = -1
        result.add chooseRow(row)
      if fault.len > 0:
        marks.mark("shotlog.fault " & $row)
        if beginTip(): drawTip(fault)
      for slot, c in shown:
        if igTableSetColumnIndex(cint(2 + slot)):
          igPushID_Int(cint(c))
          let text = gridCell(st, row, c)
          let editing = ui.editing and row == ui.editRow and c == ui.editCol
          if editing:
            ui.drawEditor(width, n, st, t, marks, result)
          else:
            let hit = cellBox(text, ui.focus.acts)
            if hit.clicked:
              ui.selected = row
              ui.selectedCol = c
              result.add chooseRow(row)
            let dbl = ui.allowEditing and igIsItemHovered(0) and
              igIsMouseDoubleClicked_Nil(ImGui_MouseButton_Left.cint) and ui.focus.acts
            if dbl: ui.editOrRefuse(st, row, c, result)
            optionTip(slEditCell, marks)
          igPopID()
          if row == 0: marks.mark("shotlog.cell 0 " & $c & " " & text)
      if row == ui.selected: marks.mark("shotlog.at " & $row)
      if ui.chosenRows.isChosen(row): marks.mark("shotlog.chosen " & $ui.chosenRows.by & " " & $row)
      if row == ui.scrollTo:
        if not igIsItemVisible(): igSetScrollHereY(0.5)
        ui.scrollTo = -1
      igPopID()
  if edge >= 0: marks.mark("shotlog.edge " & $edge)
  igEndTable()
  if changed:
    ui.layout = ui.layoutNow()
    if regen:
      ui.placeVisible()
      inc ui.gridGen
      ui.gridAge = 0
    result.add Command(kind: ckShotLayout, slogLayout: ui.layout)
  if ui.selected >= 0 and igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint) and
      not igGetIO_Nil().WantTextInput and igGetIO_Nil().KeyCtrl and
      igIsKeyPressed_Bool(ImGui_Key_C, false):
    copyRow(st, ui.selected, width, delim)
  if ui.allowEditing and not ui.editing and ui.selected >= 0 and ui.selectedCol >= 0 and
      ui.selectedCol < width and
      igIsWindowFocused(ImGui_FocusedFlags_RootAndChildWindows.cint) and
      not igGetIO_Nil().WantTextInput and igIsKeyPressed_Bool(ImGui_Key_F2, false):
    ui.scrollTo = ui.selected
    ui.editOrRefuse(st, ui.selected, ui.selectedCol, result)
  igEndChild()

proc problemRow(ui: var ShotLogUi; row: int; text: string; marks: var Marks) =
  ## One line of the Problems tab. Its button shows row `row` of the shot table in the grid.
  let line = if row >= 0: shotLogWords(slProblemRow).label & " " & $(row + 1) else: "log"
  if igButton(line.cstring, ImVec2_c(x: 0, y: 0)) and row >= 0:
    ui.selected = row
    ui.scrollTo = row
    ui.tab = 0
    ui.forceGrid = true
  if row >= 0:
    marks.mark("shotlog.problem " & $row)
    marks.mark("shotlog.problemat " & $row & " " & $row)
  optionTip(slProblemRow, marks)
  igSameLine(0, -1)
  igTextUnformatted(text.cstring, nil)

proc leftOutRow(d: ShotDuplicate; marks: var Marks) =
  ## One line of the Problems tab for a row of the file the last import left out: it is
  ## not in the table, so there is no row to show.
  let line = shotLogWords(slLeftOut).label & " " & $d.row
  igBeginDisabled(true)
  discard igButton(line.cstring, ImVec2_c(x: 0, y: 0))
  igEndDisabled()
  marks.mark("shotlog.leftout " & $d.row & " " & $d.firstRow)
  optionTip(slLeftOut, marks)
  igSameLine(0, -1)
  igTextUnformatted(d.leftOutText.cstring, nil)

proc drawProblems(ui: var ShotLogUi; st: AppState; t: Theme; marks: var Marks) =
  let list = st.gridProblems
  let left = st.shotTableState.leftOut
  if list.items.len == 0 and left.len == 0:
    dim(EmptyProblems, t)
    marks.mark("shotlog.noproblems")
    return
  if list.count > list.items.len: dim(CappedNote, t)
  for k, p in list.items:
    igPushID_Int(cint(k))
    ui.problemRow(p.row, p.text, marks)
    igPopID()
  if left.len > ProblemCap: dim(CappedNote, t)
  for k in 0 ..< min(left.len, ProblemCap):
    igPushID_Int(cint(list.items.len + k))
    leftOutRow(left[k], marks)
    igPopID()

proc drawShotLog*(ui: var ShotLogUi; title: string; st: var AppState; t: Theme;
    marks: var Marks): seq[Command] =
  ## The window, titled `title`, while it is open. Edits are commands.
  ui.bindTable(st)
  if st.shotTableState.importCount != ui.seenImports:
    # another log imported, or the log cleared: editing is ticked again before it starts
    ui.seenImports = st.shotTableState.importCount
    ui.allowEditing = false
  if beginClosable(awShotLog, title.cstring):
    ui.focus.watch()
    marks.markWindow("shotlog")
    let where = whereOf(st)
    let reading = st.shotLogReading()
    if tableView(st) == nil:
      let line = if reading: Reading & " " & where else: NoLog & " " & where
      igTextUnformatted(line.cstring, nil)
      marks.mark("shotlog.summary " & line)
      if reading: marks.mark("shotlog.reading")
    else:
      let width = st.gridWidth
      let n = gridRows(st)
      ui.syncLayout(st, width)
      ui.ensureOrder(st, n)
      let followLine = ui.noteFollow(st, width, n)
      ui.markChosen(st, width, n)
      let problems = st.gridProblems.count + st.shotTableState.leftOut.len
      var line = shotLogSummary(ShotTableName, n, width, problems, where)
      if st.shotTableState.session:
        line.add " · "
        line.add SessionTableNote
        marks.mark("shotlog.session")
      igAlignTextToFramePadding()
      if ui.allowEditing:
        let undoWhy = st.shotLogWhy(slUndo)
        igBeginDisabled(undoWhy.len > 0)
        if igButton((IconUndo & "##undoshot").cstring, ImVec2_c(x: 0, y: 0)) and
            ui.focus.acts:
          result.add Command(kind: ckUndoShotEdit)
        igEndDisabled()
        marks.mark("shotlog.undo")
        optionTip(slUndo, marks, undoWhy)
        igSameLine(0, -1)
        let redoWhy = st.shotLogWhy(slRedo)
        igBeginDisabled(redoWhy.len > 0)
        if igButton((IconRedo & "##redoshot").cstring, ImVec2_c(x: 0, y: 0)) and
            ui.focus.acts:
          result.add Command(kind: ckRedoShotEdit)
        igEndDisabled()
        marks.mark("shotlog.redo")
        optionTip(slRedo, marks, redoWhy)
        igSameLine(0, -1)
      igTextUnformatted(line.cstring, nil)
      marks.mark("shotlog.summary")
      marks.mark("shotlog.summary " & line)
      marks.mark("shotlog.catalogue")
      if reading:
        dim(Reading, t)
        marks.mark("shotlog.reading")
      igSetNextItemWidth(igGetFontSize() * 14)
      discard igInputText("##filter", cast[cstring](addr ui.filter[0]),
        csize_t(ui.filter.len), 0, nil, nil)
      marks.mark("shotlog.filter")
      optionTip(slFilter, marks)
      let typed = bufText(ui.filter).strip
      if typed != ui.filterText:
        ui.filterText = typed
        ui.needle = typed.toLowerAscii
        ui.resetScan()
      sameLineIfFits(checkWidth(shotLogWords(slProblemsOnly).label))
      var only = ui.problemsOnly
      if igCheckbox(shotLogWords(slProblemsOnly).label.cstring, addr only) and ui.focus.acts:
        ui.problemsOnly = only
        ui.resetScan()
      marks.mark("shotlog.problemsbox")
      optionTip(slProblemsOnly, marks)
      sameLineIfFits(checkWidth(shotLogWords(slOnlySelected).label))
      var onlyChosen = ui.onlySelected
      if igCheckbox(shotLogWords(slOnlySelected).label.cstring, addr onlyChosen) and ui.focus.acts:
        ui.onlySelected = onlyChosen
      marks.mark("shotlog.onlybox")
      if ui.onlySelected: marks.mark("shotlog.onlyon")
      optionTip(slOnlySelected, marks)
      sameLineIfFits(checkWidth(shotLogWords(slAllowEditing).label))
      var allow = ui.allowEditing
      if igCheckbox(shotLogWords(slAllowEditing).label.cstring, addr allow) and ui.focus.acts:
        ui.allowEditing = allow
        if not allow: ui.stopEdit()
      marks.mark("shotlog.allowbox")
      if ui.allowEditing: marks.mark("shotlog.allowon")
      optionTip(slAllowEditing, marks)
      sameLineIfFits(checkWidth(shotLogWords(slFollowPlot).label))
      var follow = st.settings.shotLog.followPlot
      if igCheckbox(shotLogWords(slFollowPlot).label.cstring, addr follow) and ui.focus.acts:
        var s = st.settings
        s.shotLog.followPlot = follow
        result.add Command(kind: ckSettings, settings: s)
      marks.mark("shotlog.followbox")
      if st.settings.shotLog.followPlot: marks.mark("shotlog.followon")
      optionTip(slFollowPlot, marks)
      sameLineIfFits(checkWidth(shotLogWords(slFollowPointer).label))
      var pointer = st.settings.headers.followPointer
      if igCheckbox(shotLogWords(slFollowPointer).label.cstring, addr pointer) and ui.focus.acts:
        var s = st.settings
        s.headers.followPointer = pointer
        result.add Command(kind: ckSettings, settings: s)
      marks.mark("shotlog.pointerbox")
      if st.settings.headers.followPointer: marks.mark("shotlog.pointeron")
      optionTip(slFollowPointer, marks)
      sameLineIfFits(buttonWidth(shotLogWords(slExportSps).label))
      ui.watchSpsDest(st)
      let spsWhy = st.shotLogWhy(slExportSps)
      igBeginDisabled(spsWhy.len > 0)
      let exportSps = igButton(shotLogWords(slExportSps).label.cstring, ImVec2_c(x: 0, y: 0))
      if exportSps and ui.focus.acts and spsWhy.len == 0:
        if not ui.spsReady:
          let o = initShotSpsOptions()
          ui.spsRevision = o.revision
          ui.spsIndex = int32(o.defaultIndex)
          ui.spsReady = true
        ui.spsOpen = not ui.spsOpen
      igEndDisabled()
      marks.mark("shotlog.exportsps")
      if spsWhy.len > 0: marks.mark("shotlog.exportsps.dim")
      optionTip(slExportSps, marks, spsWhy)
      if followLine.len > 0:
        igSameLine(0, -1)
        igAlignTextToFramePadding()
        rightAlign(followLine)
        igTextUnformatted(followLine.cstring, nil)
        marks.mark("shotlog.followline " & followLine)
      if ui.spsOpen: result.add ui.drawSps(st, t, marks)
      if igBeginTabBar("shotlog.tabs", 0):
        let gridFlags = if ui.forceGrid: ImGui_TabItemFlags_SetSelected.cint else: 0
        let gridOn = igBeginTabItem(shotLogWords(slGrid).label.cstring, nil, gridFlags)
        marks.mark("shotlog.tab Grid")
        optionTip(slGrid, marks)
        if gridOn:
          ui.forceGrid = false
          ui.tab = 0
          result.add ui.drawGrid(st, width, n, t, marks)
          igEndTabItem()
        let problemsOn = igBeginTabItem(shotLogWords(slProblems).label.cstring, nil, 0)
        marks.mark("shotlog.tab Problems")
        optionTip(slProblems, marks)
        if problemsOn:
          ui.tab = 1
          ui.drawProblems(st, t, marks)
          igEndTabItem()
        igEndTabBar()
    if tableView(st) != nil and ui.allowEditing and ui.focus.focused and
        not igGetIO_Nil().WantTextInput:
      let io = igGetIO_Nil()
      if io.KeyCtrl and igIsKeyPressed_Bool(ImGui_Key_Z, false):
        if io.KeyShift:
          result.add Command(kind: ckRedoShotEdit)
        else:
          result.add Command(kind: ckUndoShotEdit)
      elif io.KeyCtrl and igIsKeyPressed_Bool(ImGui_Key_Y, false):
        result.add Command(kind: ckRedoShotEdit)
    ui.focus.settle()
  else:
    ui.focus.blur()
  ui.keepTimes(st)
  igEnd()
