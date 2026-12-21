## In "Import survey", the first lines of a file are drawn as the preview job returned them. They
## fill the spare height in whole rows. The ruler stays at the top and moves sideways with the
## monospaced lines past column 80. Each band spans
## its field's first through last columns. The heading shows the kind from the selected row. A SEG
## P1's lines are shown as they are. The SPS reader gives each line of any other file a verdict. A
## line it passes over (a header, a comment or a blank) is dimmed. A data line has a band behind
## each field (`view/columnbands`), matching its chip. A field warning marks the line `?` and a
## line that does not read is marked `!`. In both cases the failing fields are underlined. Above the
## lines, edit Header rows and Read as or accept the count the reader proposes. Below the lines,
## the count names the first unread line and the field that keeps it from reading, if any.
## The count is labelled "Previous reading" while those lines are held.
## The Columns pane on the left edits SPS field ranges and shows values from one line.
## A clicked record is outlined. SEG P1 has fixed columns.
## A tab is shown as one marked column. A file that cannot be read shows why in the preview's place.
##
## The drawn rows are marked for tests, only for the lines in view:
## `join.preview.line N`, `join.preview.dim N` (passed over), `join.preview.gutter <sign> N`,
## `join.preview.band N <field>` and `join.preview.under N <field>`.
## The sentences are marked with their text: `join.preview.kind:`,
## `join.preview.proposed:`, `join.preview.header note:` and `join.preview.count:`.

import std/[math, options, strutils, unicode]
import imguin/cimgui
import parseSEG/survey/sps
import ../../core/filekinds
import ../../core/app/[surveypreview, surveyrequest]
from ../../core/app/surveycolumns import PointLabels, RelationLabels
import ../../view/[columnbands, theme]
from ../../view/fieldtable import editedColumns, FieldRow, previewCount, shownLine
import columnstable, fonts, marks, style
from explainmenu import setWrappedTooltip

const
  TabMark = "\xE2\x86\x92" ## "→": the one-column mark a tab is shown as
  Gutter = 6               ## cells before the text: the mark and the line number
  RulerRows = 2

type ColumnPick* = object
  ## The preview window's clicked SPS line and selected From target. Zero follows the first data line.
  line: Natural
  selected: Option[FieldRow]

func shownText(line: SpsPreviewLine): string =
  ## The line as drawn: every tab is one cell, so the columns stay the reader's.
  result = line.text.replace("\t", TabMark)

func surveyKindLabel*(kind: FileKind): string =
  ## The file kind shown on a survey row and its preview.
  case kind
  of fkP1: "SEG P1"
  else: $kind

func cellsOf(line: SpsPreviewLine): int =
  ## The cells the line takes when drawn (a tab is one).
  line.text.replace("\t", "t").runeLen

proc drawLine(line: SpsPreviewLine; read, picked: bool; pos: ImVec2_c; x0, cell, height: float32;
    t: Theme; marks: var Marks) =
  # One row at `pos` (the left edge of the gutter). With `read` the line is the SPS
  # reader's and is drawn by its verdict; without, it is shown as it is.
  let draw = igGetWindowDrawList()
  let (sign, role) = case line.verdict
    of lvNone, lvData: (' ', rlTextDim)
    of lvWarned: ('?', rlWarning)
    of lvUnread: ('!', rlError)
  let dimmed = read and line.verdict == lvNone
  let flagged = line.verdict in {lvWarned, lvUnread}
  if not dimmed:
    for band in line.columnBands(cell):
      let colour = t.fieldColour(band.field)
      let a = ImVec2_c(x: x0 + band.x0, y: pos.y)
      let b = ImVec2_c(x: x0 + band.x1, y: pos.y + height)
      ImDrawList_AddRectFilled(draw, a, b, colour, 0, 0)
      let key = $line.number & " " & line.fields[band.field].name
      marks.markRect("join.preview.band " & key, a, b)
      marks.markRect("join.preview.colour " & key & " " & $colour, a, b)
  if flagged:
    for band in line.columnBands(cell):
      if line.fields[band.field].problem.len > 0:
        let y = pos.y + height - 1
        ImDrawList_AddLine(draw, ImVec2_c(x: x0 + band.x0, y: y),
          ImVec2_c(x: x0 + band.x1, y: y), u32(t.roles[role]), 2)
        marks.markRect("join.preview.under " & $line.number & " " &
          line.fields[band.field].name, ImVec2_c(x: x0 + band.x0, y: y - 1),
          ImVec2_c(x: x0 + band.x1, y: y + 1))
  let number = sign & align($line.number, Gutter - 2) & " "
  ImDrawList_AddText_Vec2(draw, pos, u32(t.roles[role]), number.cstring, nil)
  let colour = if dimmed: t.roles[rlTextDim] else: t.roles[rlText]
  let shown = line.shownText
  ImDrawList_AddText_Vec2(draw, ImVec2_c(x: x0, y: pos.y), u32(colour), shown.cstring, nil)
  if '\t' in line.text:
    var at = 0
    for r in line.text.runes:
      if r == Rune('\t'):
        ImDrawList_AddRect(draw, ImVec2_c(x: x0 + float32(at) * cell, y: pos.y),
          ImVec2_c(x: x0 + float32(at + 1) * cell, y: pos.y + height),
          u32(t.roles[rlWarning]), 0, 1, 0)
      inc at
  let (a, b) = (ImVec2_c(x: pos.x, y: pos.y),
    ImVec2_c(x: x0 + float32(line.cellsOf) * cell, y: pos.y + height))
  marks.markRect("join.preview.line " & $line.number, a, b)
  if picked:
    ImDrawList_AddRect(draw, a, b, u32(t.roles[rlAccent]), 0, 1, 0)
    marks.markRect("join.preview.picked " & $line.number, a, b)
  if dimmed: marks.markRect("join.preview.dim " & $line.number, a, b)
  marks.markRect("join.preview.gutter " & number[0] & " " & $line.number, a, b)

proc dimText(text: string; t: Theme) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc reading(opts: SpsOptions; proposed: Natural; current: bool;
    marks: var Marks): Option[SpsChoices] =
  const Labels: array[SpsReadAs, string] =
    ["Letter in column 1", "Receivers", "Sources", "Relation"]
  func edited(count: Natural; kind: SpsReadAs): Option[SpsChoices] =
    some(initSpsChoices(opts.revision, opts.pointColumns, opts.relationColumns, count, kind))

  result = none(SpsChoices)
  var count = opts.headerLines.int64
  igSetNextItemWidth(igGetFontSize() * 6)
  if igInputScalar("Header rows", ImGui_DataType_S64.cint, addr count, nil, nil, nil, 0):
    result = edited(clamp(count, 0, high(int)).int, opts.readAs)
  marks.mark("join.header")
  marks.mark("join.header " & $opts.headerLines)
  igSameLine(0, -1)
  igBeginDisabled(not current)
  if igButton(("Use " & $proposed).cstring, ImVec2_c()):
    result = edited(proposed, opts.readAs)
  igEndDisabled()
  const Hints: array[bool, string] = [
    "This count is from the previous reading. Wait for the new preview.",
    "Copy the proposed count into Header rows."]
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint):
    setWrappedTooltip(Hints[current].cstring)
  marks.mark("join.preview.proposed:Use " & $proposed)
  let disabled = (igGetItemFlags() and ImGui_ItemFlags_Disabled.cint) != 0
  marks.mark("join.proposal.disabled " & $disabled)
  igAlignTextToFramePadding()
  igTextUnformatted("Read as", nil)
  marks.mark("join.read as label")
  igSameLine(0, -1)
  igSetNextItemWidth(igGetFontSize() * 13)
  if igBeginCombo("###Read as", Labels[opts.readAs].cstring, 0):
    for choice in SpsReadAs:
      if igSelectable_Bool(Labels[choice].cstring, choice == opts.readAs, 0, ImVec2_c()):
        result = edited(opts.headerLines, choice)
      marks.mark("join.read " & $choice)
    igEndCombo()
  marks.mark("join.read as")
  marks.mark("join.read as " & $opts.readAs)

proc drawLines(p: SpsPreview; read: bool; rows: Positive; widest: int; cell, height: float32;
    horizontal: bool; pick: var ColumnPick; t: Theme; marks: var Marks): Option[int] =
  result = none(int)
  let style = igGetStyle()
  let visible = min(p.lines.len, rows)
  let contentHeight = float32(p.lines.len + RulerRows) * height
  let contentWidth = float32(Gutter + widest) * cell
  let bar = if horizontal: style.ScrollbarSize else: 0'f32
  let flags = if horizontal: ImGui_WindowFlags_AlwaysHorizontalScrollbar.cint else: 0.cint
  let boxHeight = ceil(float32(visible + RulerRows) * height + 2 * style.WindowPadding.y + bar)
  igSetNextWindowContentSize(ImVec2_c(x: contentWidth, y: contentHeight))
  if igBeginChild_Str("##surveypreview", ImVec2_c(x: 0, y: boxHeight),
      ImGui_ChildFlags_Borders.cint, flags):
    let origin = igGetCursorScreenPos()
    let scroll = igGetScrollY()
    let top = origin.y + scroll
    let draw = igGetWindowDrawList()
    # RenderText truncates the starting position once, even when scrolled.
    let x0 = float32(int(origin.x + float32(Gutter) * cell))
    var tens, ones: string
    for m in rulerMarks(widest, cell):
      tens.add m.tens
      ones.add m.ones
    ImDrawList_AddText_Vec2(draw, ImVec2_c(x: x0, y: top), u32(t.roles[rlTextDim]),
      tens.cstring, nil)
    ImDrawList_AddText_Vec2(draw, ImVec2_c(x: x0, y: top + height),
      u32(t.roles[rlTextDim]), ones.cstring, nil)
    marks.markRect("join.preview.ruler", ImVec2_c(x: x0, y: top),
      ImVec2_c(x: x0 + float32(widest) * cell, y: top + RulerRows.float32 * height))
    # A scroll position between rows selects the nearest whole row.
    let first = int(scroll / height + 0.5)
    let dataTop = top + RulerRows.float32 * height
    let clipMin = ImDrawList_GetClipRectMin(draw)
    let clipMax = ImDrawList_GetClipRectMax(draw)
    if read and igIsWindowHovered(ImGui_HoveredFlags_AllowWhenBlockedByActiveItem.cint) and
        igIsMouseHoveringRect(clipMin, clipMax, true):
      let row = findRow(igGetMousePos().y, dataTop, height, visible)
      if row >= 0 and p.lines[first + row].verdict != lvNone:
        let line {.cursor.} = p.lines[first + row]
        let x = igGetMousePos().x - x0
        if igIsMouseClicked_Bool(ImGui_MouseButton_Left.cint, false):
          pick.line = line.number
          if x >= 0 and x < line.cellsOf.float32 * cell:
            result = some(int(x / cell) + 1)
        let field = line.columnBands(cell).findFieldAt(x)
        if field >= 0:
          let label = if line.recordType in {'X', 'O'}: RelationLabels[SpsRelationField(field)]
            else: PointLabels[SpsPointField(field)]
          let value = line.fields[field]
          var tip = label & ", columns " & $value.columns
          if value.problem.len > 0:
            tip.add "\n" & value.problem
          setWrappedTooltip(tip.cstring)
          marks.markRect("join.preview.tip " & tip, clipMin, clipMax)
    for row in 0..<visible:
      let line {.cursor.} = p.lines[first + row]
      let y = dataTop + float32(row) * height
      drawLine(line, read, line.number == pick.line, ImVec2_c(x: origin.x, y: y),
        x0, cell, height, t, marks)
  igEndChild()

proc drawSurveyPreview*(name: string; kind: FileKind; preview: Option[SpsPreview];
    problem, failure: string; opts: SpsOptions; current: bool; reservedHeight: float32;
    fonts: Fonts; t: Theme; marks: var Marks; pick: var ColumnPick): Option[SpsChoices] =
  ## The preview of file `name` with the selected row's `kind`, the lines returned
  ## by the preview job and the current choices. Return the whole reading on an edit.
  ## Until the lines match the new reading (`current`), they stay visible
  ## with their proposed header count disabled and their record count labelled "Previous reading".
  ## A column problem is shown under the Columns pane while the last lines stay visible.
  ## A file read failure replaces the lines. The pane returns edits through the same reading.
  ## Hover a band to see its field, column range and any problem on that line.
  ## A record click also sets From for the selected field, following the box edit rules.
  ## Keep the clicked record in `pick` while it remains in the SPS preview.
  ## The lines fill the available height in whole rows above `reservedHeight` pixels
  ## for the controls that follow the preview. The ruler stays at the top of the box.
  let paneWidth = floor(ColumnsWidth * igGetFontSize())
  result = none(SpsChoices)
  if failure.len > 0:
    pick = ColumnPick()
    igTextUnformatted(("PREVIEW " & name).cstring, nil)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igPushTextWrapPos(0)
    igTextUnformatted((name & " cannot be read: " & failure).cstring, nil)
    igPopTextWrapPos()
    igPopStyleColor(1)
    marks.mark("join.preview.failed")
  elif preview.isNone and problem.len == 0:
    igTextUnformatted(("PREVIEW " & name).cstring, nil)
    dimText("Reading the first lines...", t)
    marks.mark("join.preview.reading")
  else:
    let empty = SpsPreview(revision: opts.revision)
    let p {.cursor.} = if preview.isSome: preview.get else: empty
    let read = kind.hasSpsReading
    let lineIndex = if read: p.shownLine(pick.line) else: -1
    let lineNumber = if lineIndex >= 0: p.lines[lineIndex].number else: 0
    if preview.isSome and pick.line != lineNumber:
      pick.line = 0
    var heading = "PREVIEW " & name & " (" & kind.surveyKindLabel & ")"
    if preview.isSome:
      heading.add ", " & (if p.truncated: "first " else: "all ") & $p.lines.len & " lines"
    igTextUnformatted(heading.cstring, nil)
    marks.mark("join.preview.head")
    marks.mark("join.preview.kind:" & kind.surveyKindLabel)
    let style = igGetStyle()
    var counts = ""
    var countsHeight = 0'f32
    if read:
      result = reading(opts, p.headerLines, current, marks)
      if p.headerOthers > 0:
        let text =
          if p.headerOthers == 1: "1 line above the data is not a header record."
          else: $p.headerOthers & " lines above the data are not header records."
        dimText(text, t)
        marks.mark("join.preview.header note:" & text)
      counts = p.previewCount
      if not current: counts = "Previous reading: " & counts
      countsHeight = igCalcTextSize(counts.cstring, nil, false,
        igGetContentRegionAvail().x).y + style.ItemSpacing.y
    var widest = 80
    for line in p.lines: widest = max(widest, line.cellsOf)
    let space = igGetContentRegionAvail()
    let paneHeight = max(3 * igGetFrameHeight(), space.y - reservedHeight - countsHeight -
      style.ItemSpacing.y)
    let edit = drawColumns(kind, p, lineIndex, opts, ImVec2_c(x: paneWidth, y: paneHeight),
      problem, t, marks, pick.selected)
    if edit.isSome: result = edit
    if preview.isSome:
      igSameLine(0, -1)
      let hasFont = fonts.faces[frMono] != nil
      if hasFont: fonts.push(frMono)
      # CalcTextSize rounds up to whole pixels. Keep the advance used by RenderText.
      let cell = ImFont_CalcTextSizeA(igGetFont(), igGetFontSize(), high(float32), 0,
        "0", nil, nil).x
      let height = ceil(igGetTextLineHeightWithSpacing())
      let room = space.y - reservedHeight - countsHeight - 2 * style.WindowPadding.y -
        style.ItemSpacing.y
      let rowsWithoutBar = max(1, int(room / height) - RulerRows)
      let vertical = p.lines.len > rowsWithoutBar
      let width = float32(Gutter + widest) * cell + 2 * style.WindowPadding.x
      let lineWidth = igGetContentRegionAvail().x
      let horizontal = width + float32(ord(vertical)) * style.ScrollbarSize > lineWidth
      let rows = max(1, int((room - float32(ord(horizontal)) * style.ScrollbarSize) /
        height) - RulerRows)
      let column = drawLines(p, read, rows, widest, cell, height, horizontal, pick, t, marks)
      if column.isSome and pick.selected.isSome:
        let row = pick.selected.get
        let choices = result.get(initSpsChoices(opts.revision, opts.pointColumns,
          opts.relationColumns, opts.headerLines, opts.readAs))
        let span = row.columns.editedColumns(column, none(int)).get
        result = some(if row.relation: choices.withColumns(row.link, span, p.revision)
          else: choices.withColumns(row.point, span, p.revision))
      if hasFont: fonts.pop()
      marks.mark("join.preview.box")
      if read:
        dimText(counts, t)
        marks.mark("join.preview.count:" & counts)
