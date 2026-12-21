## The left pane of the survey preview. Column numbers are one-based and inclusive.

import std/options
import imguin/cimgui
import parseSEG/survey/sps
from ../../core/filekinds import FileKind
from ../../core/app/surveypreview import hasSpsReading
from ../../core/app/surveyrequest import SpsChoices, initSpsChoices, withColumns
from ../../view/fieldtable import editedColumns, fieldRows
import marks

const ColumnsWidth* = 20'f32 ## Pane width in font-size units.

proc box(name, side: string; at: float32; value: int; marks: var Marks): Option[int] =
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

proc drawColumns*(kind: FileKind; p: SpsPreview; opts: SpsOptions; size: ImVec2_c;
    marks: var Marks): Option[SpsChoices] =
  ## Return the whole reading when a box loses focus or Enter accepts it.
  ## Clearing either endpoint omits the field. SEG P1 has fixed columns.
  result = none(SpsChoices)
  if igBeginChild_Str("##columns", size, ImGui_ChildFlags_Borders.cint, 0):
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
      igPushItemFlag(ImGui_ItemFlags_LiveEditOnInputScalar.cint, false)
      for row in fieldRows(p, kind, opts):
        let name = if row.relation: $row.link else: $row.point
        igPushID_Str(name.cstring)
        igAlignTextToFramePadding()
        igTextUnformatted((row.label & (if row.required: " *" else: "")).cstring, nil)
        let first = box(name, "From", left, row.columns.first, marks)
        let last = box(name, "To", right, row.columns.last, marks)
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
