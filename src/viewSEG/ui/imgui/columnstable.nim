## The left pane of the survey preview. Column numbers are one-based and inclusive.

import std/options
import imguin/cimgui
import parseSEG/survey/sps
from ../../core/filekinds import FileKind, fkSps, fkSpsRelation
from ../../core/app/surveypreview import hasSpsReading
from ../../core/app/surveyrequest import SpsChoices, initSpsChoices, problems, withColumns
from ../../view/fieldtable import editedColumns, fieldRows
from ../../view/theme import Theme, rlError
import marks, style

const ColumnsWidth* = 20'f32 ## Pane width in font-size units.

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
  if failed:
    marks.mark("join.column error " & name & " " & side)

proc drawColumns*(kind: FileKind; p: SpsPreview; opts: SpsOptions; size: ImVec2_c;
    problem: string; t: Theme; marks: var Marks): Option[SpsChoices] =
  ## Return the whole reading when a changed box loses focus or Enter accepts it.
  ## Clearing either endpoint omits the field. SEG P1 has fixed columns.
  ## Outline unreadable ranges and give the first problem below the pane.
  result = none(SpsChoices)
  var tableSize = size
  igBeginGroup()
  if problem.len > 0:
    let height = igCalcTextSize(problem.cstring, nil, false, size.x).y
    tableSize.y = max(igGetFrameHeight(), size.y - height - igGetStyle().ItemSpacing.y)
  if igBeginChild_Str("##columns", tableSize, ImGui_ChildFlags_Borders.cint, 0):
    igTextUnformatted("Columns", nil)
    if kind.hasSpsReading:
      let left = igGetStyle().WindowPadding.x + 11 * igGetFontSize()
      let right = left + 3.5 * igGetFontSize()
      igSameLine(left, 0)
      igTextUnformatted("From", nil)
      igSameLine(right, 0)
      igTextUnformatted("To", nil)
      let choices = initSpsChoices(opts.revision, opts.pointColumns, opts.relationColumns,
        opts.headerLines, opts.readAs)
      let issues = choices.problems
      let rows =
        if issues.len == 0:
          fieldRows(p, kind, opts)
        else:
          # Show the map that needs correcting even if the retained lines use the other one.
          let first = issues[0].field
          var mapKind = fkSps
          for field in SpsRelationField:
            if $field == first:
              mapKind = fkSpsRelation
              break
          fieldRows(SpsPreview(revision: p.revision), mapKind, opts)
      igPushItemFlag(ImGui_ItemFlags_LiveEditOnInputScalar.cint, false)
      for row in rows:
        let name = if row.relation: $row.link else: $row.point
        igPushID_Str(name.cstring)
        igAlignTextToFramePadding()
        igTextUnformatted((row.label & (if row.required: " *" else: "")).cstring, nil)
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
        let edit = row.columns.editedColumns(first, last)
        if edit.isSome:
          result = some(if row.relation: choices.withColumns(row.link, edit.get, p.revision)
            else: choices.withColumns(row.point, edit.get, p.revision))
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
  igEndGroup()
