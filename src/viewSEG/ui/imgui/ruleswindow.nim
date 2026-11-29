## The Trace rules window: every trace rule of the project, one row each (station,
## component, the edit, and whether it holds in all records or from a record's time on), with
## a Remove button per row. A click on a header sorts by it (again: the other way). Remove
## sends the command the trace menu's "Remove this rule" sends. The rows are read again when
## the project's rules change (`rulesRevision`), wherever the change came from.

import imguin/cimgui
import ../../core/[state, tracerules]
import ../../view/ruleslist
import chrome, focus, marks, overflow
from windows import awRules, beginClosable

type
  RulesUi* = object
    ## The window's own state between frames.
    focus: FocusClicks                  ## a click acts only in a window that had the focus
    sortBy: RuleColumn
    descending: bool
    rows: seq[RuleRow]                  ## the rules, in the order shown
    built: (int, int, bool, RuleColumn) ## what `rows` were made from

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * 30)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc drawRules*(ui: var RulesUi; title: string; st: AppState;
    marks: var Marks): seq[Command] =
  ## The window titled `title`. A Remove is a command.
  let rules = st.project.doc.traceRules
  let built = (st.rulesRevision, rules.len, ui.descending, ui.sortBy)
  if built != ui.built:
    ui.built = built
    ui.rows = ruleRows(rules)
    ui.rows.sortRows(ui.sortBy, ui.descending)
  if beginClosable(awRules, title.cstring):
    ui.focus.watch()
    marks.markWindow("rules")
    if ui.rows.len == 0:
      igTextUnformatted(EmptyWords.cstring, nil)
      marks.mark("rules.empty")
    else:
      igTextUnformatted(countWords(ui.rows.len).cstring, nil)
      marks.mark("rules.count " & $ui.rows.len)
      const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
        ImGui_TableFlags_Resizable.cint or ImGui_TableFlags_BordersInnerV.cint or
        ImGui_TableFlags_SizingStretchProp.cint or ImGui_TableFlags_Sortable.cint
      if igBeginTable("##rules", cint(RuleColumn.high) + 2, flags,
          ImVec2_c(x: 0, y: 0), 0):
        igTableSetupScrollFreeze(0, 1)
        for c in RuleColumn:
          let first = if c == rcStation: ImGui_TableColumnFlags_DefaultSort.cint else: 0.cint
          igTableSetupColumn(($c).cstring, first, 0, ImGuiID(c))
        igTableSetupColumn("##remove", ImGui_TableColumnFlags_NoSort.cint or
          ImGui_TableColumnFlags_WidthFixed.cint, 0, ImGuiID(99))
        igPushItemFlag(ImGui_ItemFlags_NoTabStop.cint, true)
        igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
        for c in RuleColumn:
          if igTableSetColumnIndex(cint(c)):
            igTableHeader(($c).cstring)
            marks.mark("rules.header " & $c)
            tip("Click to sort by " & $c)
        igPopItemFlag()
        let specs = igTableGetSortSpecs()
        if specs != nil and specs.SpecsCount > 0:
          let spec = specs.Specs[]
          ui.sortBy = RuleColumn(clamp(int(spec.ColumnUserID), 0, int(RuleColumn.high)))
          ui.descending = spec.SortDirection == ImGui_SortDirection_Descending
          specs.SpecsDirty = false
        for i, row in ui.rows:
          igTableNextRow(0, 0)
          igPushID_Int(cint(i))
          for k, cell in [row.station, row.component, row.what, row.applies]:
            if igTableSetColumnIndex(cint(k)):
              igTextUnformatted(cell.cstring, nil)
              if k == 0: marks.mark("rules.row " & $i & " " & cell)
          if igTableSetColumnIndex(cint(RuleColumn.high) + 1):
            if igSmallButton(RemoveLabel.cstring) and ui.focus.acts:
              result.add forgetCommand(row.rule)
            marks.mark("rules.remove " & $i)
            tip(RemoveTip)
          igPopID()
        igEndTable()
    marks.markOverflow("rules")
  ui.focus.settle()
  igEnd()
