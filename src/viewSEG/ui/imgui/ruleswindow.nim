## The Trace rules window: every trace rule of the project, one row each (station,
## component, the edit, and whether it holds in all records or from a record's time on), with
## a tick and a Remove button per row. A click on a header sorts by it (again: the other way); the
## sort is kept in the project's window book, and only the user's press on a header posts it.
## Remove
## sends the command the trace menu's "Remove this rule" sends. The rows are read again when
## the project's rules change (`rulesRevision`), wherever the change came from.
##
## Above the table: the count of ticked rules, Clear selection, Remove selected, Set on and
## Set off (one command for the whole selection, with the revision of the rows shown).
## Undo rules and Redo rules name the next rule edit and how many each can still move,
## even when the table is empty. The focused window takes Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y
## for rule history. Ticks are kept through sorting and cleared when the
## rules change or the window hides; a click on an unfocused window only focuses it, a header
## click included.
##
## Below the rules, a second table lists the project's station moves (receiver, from when,
## position, note), each with a Remove that sends the command the plot's "Remove the move of
## this station" sends. Its rows follow the stored order and are not sorted.

import imguin/cimgui
from explainmenu import TipWidth
import std/options
import ../../core/[state, stationmoves, tracerules, windowbook]
import ../../core/app/listsync
import ../../view/ruleslist
import chrome, focus, marks, overflow, stationmovemenu, tablesort
from windows import awRules, beginClosable

type
  RulesUi* = object
    ## The window's own state between frames.
    focus: FocusClicks                  ## a click acts only in a window that had the focus
    ticked: RuleSelection               ## the ticked rules, by key
    sortBy: RuleColumn
    descending: bool
    sortChosen: bool                    ## the book had a sort; a return to none puts the table back on Station
    heldSort: bool                      ## an unfocused header release is being put back on Station
    rows: seq[RuleRow]                  ## the rules, in the order shown
    built: (int, int, bool, RuleColumn) ## what `rows` were made from

const TickColumns = 1 ## columns before the rule columns: the tick

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

func rulesColumn(c: RuleColumn): RulesColumn =
  ## The book's name of a table column (the two enums run in the same order).
  RulesColumn(ord(c))

func ruleColumn(c: RulesColumn): RuleColumn =
  RuleColumn(ord(c))

static:
  doAssert ord(RuleColumn.high) == ord(RulesColumn.high)

proc hidden*(ui: var RulesUi) =
  ## The window is not drawn: it has no focus and no tick.
  ui.focus.blur()
  ui.ticked.clear()

func focused*(ui: RulesUi): bool {.inline.} =
  ## Whether Trace rules had keyboard focus at the end of the last frame.
  ui.focus.focused

proc refresh(ui: var RulesUi; st: AppState) =
  ## Reads the rows again when the rules or the sort changed.
  let built = (st.rulesRevision, st.traceRules.len, ui.descending, ui.sortBy)
  if built != ui.built:
    ui.built = built
    ui.rows = ruleRows(st.traceRules)
    ui.rows.sortRows(ui.sortBy, ui.descending)

proc syncSort(ui: var RulesUi; st: AppState; specs: ptr ImGuiTableSortSpecs;
    commands: var seq[Command]; pressed: bool) =
  ## Sets `ui.sortBy` and `ui.descending` for this frame. A press on the header row that
  ## changed the sort posts `ckWindows`; until that lands the rows follow what was asked.
  ## Every other spec is read and not posted. A book that goes back to nothing puts the
  ## table back on Station. Every column is always shown, so a chosen column is in the table.
  if specs == nil or specs.SpecsCount <= 0: return
  let book = st.windows.rules.order
  let chosen = book.isSome
  let col = (if chosen: int(ruleColumn(book.get.column)) else: int(rcStation)) + TickColumns
  let step = reconcileSort(pressed, col, chosen and book.get.descending, chosen, chosen,
    specs, ColumnSort(column: int(rcStation) + TickColumns, descending: false), ui.sortChosen, true,
    int(rcStation) + TickColumns)
  ui.sortBy = RuleColumn(clamp(step.follow.column - TickColumns, 0, ord(RuleColumn.high)))
  ui.descending = step.follow.descending
  if step.post:
    commands.add Command(kind: ckWindows, window: widRules, windowPatch: WindowPatch(
      rulesOrder: some(RulesOrder(column: rulesColumn(ui.sortBy),
        descending: ui.descending))))

func stationSpec(specs: ptr ImGuiTableSortSpecs): bool =
  ## Whether `specs` already asks for Station ascending.
  if specs.isNil or specs.SpecsCount <= 0: return false
  let s = specs.Specs[]
  s.ColumnIndex == cint(ord(rcStation) + TickColumns) and
    s.SortDirection == ImGui_SortDirection_Ascending

proc holdStation(ui: var RulesUi; specs: ptr ImGuiTableSortSpecs) =
  ## An unfocused header release changed ImGui's sort. With nothing saved, put Station
  ## ascending back before the rows are read, and do not post it.
  if specs.isNil: return
  igTableSetColumnSortDirection(cint(ord(rcStation) + TickColumns),
    ImGui_SortDirection_Ascending, false)
  discard igTableGetSortSpecs()
  specs.SpecsDirty = false
  ui.sortBy = rcStation
  ui.descending = false

proc drawMoves(st: AppState; marks: var Marks; commands: var seq[Command]; focus: FocusClicks) =
  ## The station moves: a count, the failed-write or session-only line, and one row each.
  igSeparatorText("Station moves")
  marks.mark("rules.moves")
  let moves = st.stationMoves
  let unkept = st.listSync.unkept(lpMoves)
  let notice = noIdNotice(st.project.doc.id, st.inProject)
  if unkept.len > 0:
    igTextUnformatted(cstring("These moves were not kept in the project (" & unkept &
      "): they hold for this run, and the next change tries again."), nil)
    marks.mark("rules.moves.unkept")
  elif notice.len > 0:
    igTextUnformatted(notice.cstring, nil)
    marks.mark("rules.moves.session")
  if moves.len == 0:
    igTextUnformatted(MovesEmptyWords.cstring, nil)
    marks.mark("rules.moves.empty")
  else:
    igTextUnformatted(moveCountWords(moves.len).cstring, nil)
    marks.mark("rules.moves.count " & $moves.len)
    const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
      ImGui_TableFlags_Resizable.cint or ImGui_TableFlags_BordersInnerV.cint or
      ImGui_TableFlags_SizingStretchProp.cint
    if igBeginTable("##moves", cint(MoveColumns.len) + 1, flags, ImVec2_c(x: 0, y: 0), 0):
      igTableSetupScrollFreeze(0, 1)
      for c in MoveColumns: igTableSetupColumn(c.cstring, 0, 0, 0)
      igTableSetupColumn("##remove", ImGui_TableColumnFlags_NoSort.cint or
        ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(99))
      igTableHeadersRow()
      let unit = st.stationMoveUnit.abbreviation
      for i, m in moves:
        igTableNextRow(0, 0)
        igPushID_Int(cint(i))
        for k, cell in moveCells(m, unit):
          if igTableSetColumnIndex(cint(k)):
            igTextUnformatted(cell.cstring, nil)
            if k == 0: marks.mark("rules.move " & $i & " " & cell)
        if igTableSetColumnIndex(cint(MoveColumns.len)):
          if igSmallButton(RemoveLabel.cstring) and focus.acts:
            commands.add stationmovemenu.forgetCommand(m)
          marks.mark("rules.moves.remove " & $i)
          tip(MoveRemoveTip)
        igPopID()
      igEndTable()

proc groupCommand(action: TraceRulesAction; keys: seq[RuleKey]; revision: int): Command =
  Command(kind: ckTraceRulesAction, rulesAction: action, rulesKeys: keys,
    rulesRevision: revision)

proc historyWidth(text: string): float32 =
  result = igCalcTextSize(text.cstring, nil, false, -1).x + igGetStyle().FramePadding.x * 2

proc drawHistoryButton(ui: RulesUi; marks: var Marks; commands: var seq[Command];
    action: TraceRulesAction; count: int; name, said, shown, full: string) =
  igBeginDisabled(count == 0)
  if igButton(shown.cstring, ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
    commands.add groupCommand(action, @[], 0)
  marks.mark("rules." & name & " " & $count)
  marks.mark("rules." & name & ".label " & shown)
  if said.len > 0: marks.mark("rules." & name & ".said " & said)
  if shown != full: tip(full)
  igEndDisabled()

proc drawTools(ui: var RulesUi; st: AppState; marks: var Marks; commands: var seq[Command]) =
  # Group buttons apply one command for the whole selection.
  let keys = ui.ticked.selectedKeys(ui.rows)
  igTextUnformatted(selectedWords(keys.len).cstring, nil)
  marks.mark("rules.selected " & $keys.len)
  igBeginDisabled(keys.len == 0)
  igSameLine(0, -1)
  if igButton(ClearSelectionLabel.cstring, ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
    ui.ticked.clear()
  marks.mark("rules.clear")
  for (label, action, name) in [(RemoveSelectedLabel, traRemove, "removeSelected"),
      (SetOnLabel, traSetOn, "setOn"), (SetOffLabel, traSetOff, "setOff")]:
    igSameLine(0, -1)
    if igButton(label.cstring, ImVec2_c(x: 0, y: 0)) and ui.focus.acts:
      commands.add groupCommand(action, keys, ui.built[0])
    marks.mark("rules." & name)
  igEndDisabled()
  igNewLine()
  let room = igGetContentRegionAvail().x
  let spacing = igGetStyle().ItemSpacing.x
  let undos = st.rulesUndoable
  let redos = st.rulesRedoable
  let undoSaid = st.rulesUndoWords
  let redoSaid = st.rulesRedoWords
  let undoFull = historyLabel(UndoRulesLabel, undos, undoSaid)
  let redoFull = historyLabel(RedoRulesLabel, redos, redoSaid)
  var undoShown = undoFull
  var redoShown = redoFull
  if historyWidth(undoFull) + spacing + historyWidth(redoFull) > room:
    undoShown = historyLabel(UndoRulesLabel, undos)
    redoShown = historyLabel(RedoRulesLabel, redos)
  ui.drawHistoryButton(marks, commands, traUndo, undos, "undo", undoSaid, undoShown, undoFull)
  if historyWidth(undoShown) + spacing + historyWidth(redoShown) <= room:
    igSameLine(0, -1)
  ui.drawHistoryButton(marks, commands, traRedo, redos, "redo", redoSaid, redoShown, redoFull)

proc historyKeys(ui: RulesUi; st: AppState; commands: var seq[Command]) =
  if ui.focused:
    const undo = ImGui_Mod_Ctrl.cint or ImGui_Key_Z.cint
    const redo = undo or ImGui_Mod_Shift.cint
    const redoAlternate = ImGui_Mod_Ctrl.cint or ImGui_Key_Y.cint
    if igIsKeyChordPressed_Nil(undo) and st.rulesUndoable > 0:
      commands.add groupCommand(traUndo, @[], 0)
    elif (igIsKeyChordPressed_Nil(redo) or igIsKeyChordPressed_Nil(redoAlternate)) and
        st.rulesRedoable > 0:
      commands.add groupCommand(traRedo, @[], 0)

proc drawRules*(ui: var RulesUi; title: string; st: AppState;
    marks: var Marks): seq[Command] =
  ## Draws the window and returns its rule actions from buttons and focused shortcuts.
  ui.refresh(st)
  ui.ticked.syncRevision(st.rulesRevision)
  if beginClosable(awRules, title.cstring):
    ui.focus.watch()
    marks.markWindow("rules")
    if ui.focus.focused: marks.mark("rules.focused")
    ui.drawTools(st, marks, result)
    let unkept = st.listSync.unkept(lpRules)
    let notice = noIdNotice(st.project.doc.id, st.inProject)
    if ui.rows.len == 0:
      if unkept.len > 0:
        igTextUnformatted(cstring("These rules were not kept in the project (" & unkept &
          "): they hold for this run, and the next change tries again."), nil)
        marks.mark("rules.unkept")
      elif notice.len > 0:
        igTextUnformatted(notice.cstring, nil)
        marks.mark("rules.session")
      igTextUnformatted(EmptyWords.cstring, nil)
      marks.mark("rules.empty")
    else:
      igTextUnformatted(countWords(ui.rows.len).cstring, nil)
      marks.mark("rules.count " & $ui.rows.len)
      if unkept.len > 0:
        igTextUnformatted(cstring("These rules were not kept in the project (" & unkept &
          "): they hold for this run, and the next change tries again."), nil)
        marks.mark("rules.unkept")
      elif notice.len > 0:
        igTextUnformatted(notice.cstring, nil)
        marks.mark("rules.session")
      const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
        ImGui_TableFlags_Resizable.cint or ImGui_TableFlags_BordersInnerV.cint or
        ImGui_TableFlags_SizingStretchProp.cint or ImGui_TableFlags_Sortable.cint
      if igBeginTable("##rules", cint(RuleColumn.high) + TickColumns + 2, flags,
          ImVec2_c(x: 0, y: igGetContentRegionAvail().y * 0.5), 0):
        igTableSetupScrollFreeze(0, 1)
        igTableSetupColumn("##tick", ImGui_TableColumnFlags_NoSort.cint or
          ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(98))
        for c in RuleColumn:
          let first = if c == rcStation: ImGui_TableColumnFlags_DefaultSort.cint else: 0.cint
          igTableSetupColumn(($c).cstring, first, 0, ImGuiID(c))
        igTableSetupColumn("##remove", ImGui_TableColumnFlags_NoSort.cint or
          ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(99))
        igPushItemFlag(ImGui_ItemFlags_NoTabStop.cint, true)
        igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
        var pressed = false
        var held = false
        for c in RuleColumn:
          if igTableSetColumnIndex(cint(c) + TickColumns):
            igTableHeader(($c).cstring)
            if headerPressed():
              if ui.focus.acts: pressed = true
              else: held = true
            marks.mark("rules.header " & $c)
            tip("Click to sort by " & $c)
        igPopItemFlag()
        let specs = igTableGetSortSpecs()
        ui.syncSort(st, specs, result, pressed)
        if pressed: ui.heldSort = false
        elif held and st.windows.rules.order.isNone: ui.heldSort = true
        if ui.heldSort and not pressed and st.windows.rules.order.isNone:
          if specs.stationSpec: ui.heldSort = false
          else: ui.holdStation(specs)
        ui.refresh(st)
        for i, row in ui.rows:
          igTableNextRow(0, 0)
          igPushID_Int(cint(i))
          let key = ruleKey(row.rule)
          if igTableSetColumnIndex(0):
            var on = key in ui.ticked
            if igCheckbox("##tick", addr on) and ui.focus.acts:
              if on: ui.ticked.incl key
              else: ui.ticked.excl key
            marks.mark("rules.tick " & $i)
          for k, cell in [row.station, row.component, row.what, row.applies]:
            if igTableSetColumnIndex(cint(k) + TickColumns):
              igTextUnformatted(cell.cstring, nil)
              if k == 0: marks.mark("rules.row " & $i & " " & cell)
          if igTableSetColumnIndex(cint(RuleColumn.high) + TickColumns + 1):
            if igSmallButton(RemoveLabel.cstring) and ui.focus.acts:
              result.add forgetCommand(row.rule)
            marks.mark("rules.remove " & $i)
            tip(RemoveTip)
          igPopID()
        igEndTable()
    drawMoves(st, marks, result, ui.focus)
    marks.markOverflow("rules")
  else:
    ui.ticked.clear()
  ui.historyKeys(st, result)
  ui.focus.settle()
  igEnd()
