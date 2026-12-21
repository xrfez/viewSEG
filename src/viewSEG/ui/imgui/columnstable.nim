## The left pane of the survey preview. Column numbers are one-based and inclusive.

import std/options
import imguin/cimgui
import parseSEG/survey/sps
from ../../core/filekinds import FileKind
from ../../core/app/surveypreview import hasSpsReading
from ../../core/app/surveyrequest import SpsChoices, atSpecification, backToSpecification,
  initSpsChoices, problems, withColumns
from ../../view/fieldtable import editedColumns, FieldRow, fieldRows
from ../../view/columnbands import fieldColour
from ../../view/theme import Theme, rlError
import marks, style

type ColumnField* = object
  ## Stable identity of a point or relation field in the Columns pane.
  relation: bool
  point: SpsPointField
  link: SpsRelationField

func identity(row: FieldRow): ColumnField =
  if row.relation:
    result = ColumnField(relation: true, link: row.link)
  else:
    result = ColumnField(point: row.point)

const ColumnsWidth* = 27'f32 ## Pane width in font-size units.

proc box(name, side: string; at: float32; value: int; failed: bool;
    marks: var Marks): Option[int] =
  const Flags = ImGui_InputTextFlags_ParseEmptyRefVal.cint or
    ImGui_InputTextFlags_DisplayEmptyRefVal.cint
  var number = value.int64
  igSameLine(at, 0)
  igSetNextItemWidth(3 * igGetFontSize())
  if igInputScalar(("##" & side).cstring, ImGui_DataType_S64.cint, addr number, nil, nil,
      nil, Flags):
    result = some(clamp(number, low(int), high(int)).int)
  else:
    result = none(int)
  marks.mark("join.column " & name & " " & side)
  marks.mark("join.column box " & name & " " & side & " " & $value)
  if failed:
    marks.mark("join.column error " & name & " " & side)

proc drawColumns*(kind: FileKind; p: SpsPreview; lineIndex: int; opts: SpsOptions; size: ImVec2_c;
    problem: string; t: Theme; marks: var Marks; selected: var Option[ColumnField];
    target: var Option[FieldRow]): Option[SpsChoices] =
  ## Return the whole reading when a changed box loses focus, Enter accepts it, or Back
  ## restores the specification's ranges and clears the fixed header count.
  ## Dim Back for standard ranges with no fixed header count, including explicit ranges.
  ## Clearing either endpoint omits the field. SEG P1 has fixed columns.
  ## Outline unreadable ranges and give the first problem below the pane.
  ## Click a name to toggle the From target. Escape clears it while Columns has focus.
  ## Put the selected field's current range in `target`, including a same-frame edit.
  ## Match each field label to its preview band with a colour chip.
  ## Show values and reader diagnostics for the line at `lineIndex`, or no line at -1.
  result = none(SpsChoices)
  target = none(FieldRow)
  let read = kind.hasSpsReading
  let choices = initSpsChoices(opts.revision, opts.pointColumns, opts.relationColumns,
    opts.headerLines, opts.readAs)
  let buttonHeight = float32(ord(read)) * igGetFrameHeightWithSpacing()
  let problemHeight = if problem.len == 0: 0'f32
    else: igCalcTextSize(problem.cstring, nil, false, size.x).y + igGetStyle().ItemSpacing.y
  let tableSize = ImVec2_c(x: size.x, y: max(igGetFrameHeight(), size.y - buttonHeight -
    problemHeight))
  igBeginGroup()
  if igBeginChild_Str("##columns", tableSize, ImGui_ChildFlags_Borders.cint, 0):
    let title = if lineIndex >= 0: "Columns (line " & $p.lines[lineIndex].number & ")"
      else: "Columns"
    igTextUnformatted(title.cstring, nil)
    marks.mark("join.columns.title " & title)
    if read:
      if lineIndex >= 0 and p.lines[lineIndex].problem.len > 0:
        igPushTextWrapPos(0)
        igTextUnformatted(p.lines[lineIndex].problem.cstring, nil)
        igPopTextWrapPos()
      let left = igGetStyle().WindowPadding.x + 11 * igGetFontSize()
      let right = left + 3.5 * igGetFontSize()
      let valueAt = right + 3.5 * igGetFontSize()
      igSetCursorPosX(left)
      igTextUnformatted("From", nil)
      igSameLine(right, 0)
      igTextUnformatted("To", nil)
      igSameLine(valueAt, 0)
      igTextUnformatted("Value", nil)
      let issues = choices.problems
      var relationMap = none(bool)
      if issues.len > 0:
        # Show the map that needs correcting even if the retained lines use the other one.
        let first = issues[0].field
        relationMap = some(false)
        for field in SpsRelationField:
          if $field == first:
            relationMap = some(true)
            break
      let rows = fieldRows(p, kind, opts, lineIndex, relationMap)
      var wanted = selected
      selected = none(ColumnField)
      # Route Escape to Columns before ImGui uses it to leave the child window.
      if wanted.isSome and igShortcut_Nil(ImGui_Key_Escape.cint,
          ImGui_InputFlags_RouteFocused.cint):
        wanted = none(ColumnField)
      igPushItemFlag(ImGui_ItemFlags_LiveEditOnInputScalar.cint, false)
      for i, row in rows:
        let name = if row.relation: $row.link else: $row.point
        let colour = u32(t.fieldColour(i))
        let pos = igGetCursorScreenPos()
        let side = igGetFontSize() * 0.7'f32
        let a = ImVec2_c(x: pos.x, y: pos.y + (igGetFrameHeight() - side) / 2)
        let b = ImVec2_c(x: a.x + side, y: a.y + side)
        ImDrawList_AddRectFilled(igGetWindowDrawList(), a, b, colour, 0, 0)
        marks.markRect("join.column chip " & name & " " & $colour, a, b)
        igSetCursorPosX(igGetCursorPosX() + igGetFontSize())
        igPushID_Str(name.cstring)
        igAlignTextToFramePadding()
        let caption = row.label & (if row.required: " *" else: "")
        let field = some(row.identity)
        let active = wanted == field
        if igSelectable_Bool(caption.cstring, active, 0, ImVec2_c(x: 9.5 * igGetFontSize())):
          wanted = if active: none(ColumnField) else: field
        marks.mark("join.column name " & name)
        if active:
          marks.mark("join.column selected " & name)
        var failed = false
        for issue in issues:
          if name == issue.field or name == issue.other:
            failed = true
            break
        if failed:
          igPushStyleVar_Float(ImGui_StyleVar_FrameBorderSize.cint, 1)
          igPushStyleColor_Vec4(ImGui_Col_Border.cint, vec4(t.roles[rlError]))
        let first = box(name, "From", left, row.columns.first, failed, marks)
        let last = box(name, "To", right, row.columns.last, failed, marks)
        if failed:
          igPopStyleColor(1)
          igPopStyleVar(1)
        igSameLine(valueAt, 0)
        igAlignTextToFramePadding()
        igPushTextWrapPos(0)
        igTextUnformatted(row.valueText.cstring, nil)
        marks.mark("join.column value " & name & " " & row.valueText)
        if row.reason.len > 0:
          igSetCursorPosX(valueAt)
          igTextUnformatted(row.reason.cstring, nil)
          marks.mark("join.column reason " & name & " " & row.reason)
        igPopTextWrapPos()
        let edit = row.columns.editedColumns(first, last)
        if edit.isSome:
          result = some(if row.relation: choices.withColumns(row.link, edit.get, p.revision)
            else: choices.withColumns(row.point, edit.get, p.revision))
        if wanted == field:
          selected = field
          var current = row
          current.columns = edit.get(row.columns)
          target = some(current)
        igPopID()
      igPopItemFlag()
    else:
      const Note = "SEG P1 is read in the format's fixed columns; they cannot be changed here."
      igPushTextWrapPos(0)
      igTextUnformatted(Note, nil)
      igPopTextWrapPos()
      marks.mark("join.columns:" & Note)
  igEndChild()
  if problem.len > 0:
    igPushTextWrapPos(igGetCursorPosX() + size.x)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlError]))
    igTextUnformatted(problem.cstring, nil)
    igPopStyleColor(1)
    igPopTextWrapPos()
    marks.mark("join.columns.problem " & problem)
  if read:
    igBeginDisabled(choices.atSpecification)
    if igButton("Back to the specification", ImVec2_c()):
      result = some(choices.backToSpecification)
    igEndDisabled()
    let disabled = (igGetItemFlags() and ImGui_ItemFlags_Disabled.cint) != 0
    marks.mark("join.columns.back.disabled " & $disabled)
  igEndGroup()
