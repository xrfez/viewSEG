## The preview of a survey file in the "Import survey" window: its first lines in
## the monospaced face under a column ruler, scrolling sideways past column 80, drawn
## as the preview job returned them. The heading says the kind the job told from the
## file's head. A SEG P1's lines are shown as they are. Any other file's lines are the
## SPS reader's, each drawn by its verdict: a line the reader passes over (a header, a
## comment, a blank) dimmed; a data line with a band behind each field
## (`view/columnbands`), one colour per field; a data line with a field warning marked
## `?` and a line that does not read marked `!`, the failing fields of both underlined.
## Around them the choices the lines were read with, the header rows the reader
## proposes and its counts. A tab is shown as one marked column. A file that cannot be
## read shows why in the preview's place.
##
## The drawn rows are marked for tests, only for the lines in view:
## `join.preview.line N`, `join.preview.dim N` (passed over), `join.preview.warned N`,
## `join.preview.unread N`, `join.preview.band N <field>` and `join.preview.under N <field>`.
## The sentences are marked with their text: `join.preview.kind:`, `join.preview.settings:`,
## `join.preview.proposed:`, `join.preview.header note:` and `join.preview.count:`.

import std/[options, strutils, unicode]
import imguin/cimgui
import parseSEG/survey/sps
import ../../core/filekinds
import ../../core/app/surveypreview
import ../../view/[columnbands, theme]
import fonts, marks, style

const
  TabMark = "\xE2\x86\x92" ## "→": the one-column mark a tab is shown as
  Gutter = 6               ## cells before the text: the mark and the line number
  VisibleLines = 8         ## rows the preview shows before it scrolls
  BandAlpha = 80'u8

func shownText(line: SpsPreviewLine): string =
  ## The line as drawn: every tab is one cell, so the columns stay the reader's.
  result = line.text.replace("\t", TabMark)

func said(kind: FileKind): string =
  # The kind the preview job told from the file's head, in the window's words.
  case kind
  of fkP1: "SEG P1"
  of fkSpsSource, fkSpsReceiver, fkSpsRelation, fkSps: $kind
  else: "kind not told from its first lines"

func cellsOf(line: SpsPreviewLine): int =
  ## The cells the line takes when drawn (a tab is one).
  line.text.replace("\t", "t").runeLen

proc drawLine(line: SpsPreviewLine; read: bool; pos: ImVec2_c; cell, height: float32;
    t: Theme; marks: var Marks) =
  # One row at `pos` (the left edge of the gutter). With `read` the line is the SPS
  # reader's and is drawn by its verdict; without, it is shown as it is.
  let draw = igGetWindowDrawList()
  let x0 = pos.x + float32(Gutter) * cell
  let (sign, role) = case line.verdict
    of lvNone, lvData: (' ', rlTextDim)
    of lvWarned: ('?', rlWarning)
    of lvUnread: ('!', rlError)
  let dimmed = read and line.verdict == lvNone
  let flagged = line.verdict in {lvWarned, lvUnread}
  if not dimmed:
    for band in line.columnBands(cell):
      let colour = t.series[band.field mod t.series.len].withAlpha(BandAlpha)
      ImDrawList_AddRectFilled(draw, ImVec2_c(x: x0 + band.x0, y: pos.y),
        ImVec2_c(x: x0 + band.x1, y: pos.y + height), u32(colour), 0, 0)
      marks.markRect("join.preview.band " & $line.number & " " & line.fields[band.field].name,
        ImVec2_c(x: x0 + band.x0, y: pos.y), ImVec2_c(x: x0 + band.x1, y: pos.y + height))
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
    for c in line.text:
      if c == '\t':
        ImDrawList_AddRect(draw, ImVec2_c(x: x0 + float32(at) * cell, y: pos.y),
          ImVec2_c(x: x0 + float32(at + 1) * cell, y: pos.y + height),
          u32(t.roles[rlWarning]), 0, 0, 1)
      inc at
  let (a, b) = (ImVec2_c(x: pos.x, y: pos.y),
    ImVec2_c(x: x0 + float32(line.cellsOf) * cell, y: pos.y + height))
  marks.markRect("join.preview.line " & $line.number, a, b)
  if dimmed: marks.markRect("join.preview.dim " & $line.number, a, b)
  case line.verdict
  of lvNone, lvData: discard
  of lvWarned: marks.markRect("join.preview.warned " & $line.number, a, b)
  of lvUnread: marks.markRect("join.preview.unread " & $line.number, a, b)

proc dimText(text: string; t: Theme) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igPushTextWrapPos(0)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc drawSurveyPreview*(name: string; kind: FileKind; preview: Option[SpsPreview];
    problem, failure: string; opts: SpsOptions; fonts: Fonts; t: Theme; marks: var Marks) =
  ## The preview block of file `name`, as its preview job returned it: `kind` is what
  ## the job told from the file's head, `preview` its lines, `opts` the choices they were
  ## read with. `failure` (the file could not be read) or `problem` (its columns do not
  ## hold) take the place of the lines; with neither and no preview the read is under
  ## way. Lines, verdicts, counts and the proposed header rows are drawn as returned.
  if failure.len > 0 or problem.len > 0:
    igTextUnformatted(("PREVIEW " & name).cstring, nil)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igPushTextWrapPos(0)
    igTextUnformatted((if failure.len > 0: name & " cannot be read: " & failure
      else: problem).cstring, nil)
    igPopTextWrapPos()
    igPopStyleColor(1)
    marks.mark("join.preview.failed")
  elif preview.isNone:
    igTextUnformatted(("PREVIEW " & name).cstring, nil)
    dimText("Reading the first lines...", t)
    marks.mark("join.preview.reading")
  else:
    let p = preview.get
    let read = kind.hasSpsReading
    igTextUnformatted(("PREVIEW " & name & " (" & kind.said & "), " &
      (if p.truncated: "first " else: "all ") & $p.lines.len & " lines").cstring, nil)
    marks.mark("join.preview.head")
    marks.mark("join.preview.kind:" & kind.said)
    if read:
      let headerOrigin = if opts.headerLines > 0: " (saved)" else: ""
      let readAs = if opts.readAs == sraLetter: "by the letter in column 1" else:
        $opts.readAs & " (saved)"
      let revisionOrigin =
        if opts.revision != spsAuto: "saved"
        elif p.revisionDeclared: "says H00"
        else: "detected"
      let settings = "Header rows: " & $opts.headerLines & headerOrigin & "   Read as: " &
        readAs & ". SPS " & $p.revision & " (" & revisionOrigin & ")."
      dimText(settings, t)
      marks.mark("join.preview.settings:" & settings)
      let proposed = "Proposed header rows: " & $p.headerLines & "."
      dimText(proposed, t)
      marks.mark("join.preview.proposed:" & proposed)
      if p.headerOthers > 0:
        let text =
          if p.headerOthers == 1: "1 line above the data is not a header record."
          else: $p.headerOthers & " lines above the data are not header records."
        dimText(text, t)
        marks.mark("join.preview.header note:" & text)
    var widest = 80
    for line in p.lines: widest = max(widest, line.cellsOf)
    let hasFont = fonts.faces[frMono] != nil
    if hasFont: fonts.push(frMono)
    let cell = igCalcTextSize("0", nil, false, -1).x
    let height = igGetTextLineHeightWithSpacing()
    let ruler = rulerMarks(widest, cell)
    var tens, ones: string
    for m in ruler:
      tens.add m.tens
      ones.add m.ones
    let rows = float32(min(p.lines.len, VisibleLines) + 2)
    igSetNextWindowContentSize(ImVec2_c(x: float32(Gutter + widest) * cell,
      y: float32(p.lines.len + 2) * height))
    if igBeginChild_Str("##surveypreview", ImVec2_c(x: 0, y: rows * height + height),
        ImGui_ChildFlags_Borders.cint, ImGui_WindowFlags_HorizontalScrollbar.cint):
      let origin = igGetCursorScreenPos()
      let draw = igGetWindowDrawList()
      let x0 = origin.x + float32(Gutter) * cell
      ImDrawList_AddText_Vec2(draw, ImVec2_c(x: x0, y: origin.y), u32(t.roles[rlTextDim]),
        tens.cstring, nil)
      ImDrawList_AddText_Vec2(draw, ImVec2_c(x: x0, y: origin.y + height),
        u32(t.roles[rlTextDim]), ones.cstring, nil)
      marks.markRect("join.preview.ruler", ImVec2_c(x: x0, y: origin.y),
        ImVec2_c(x: x0 + float32(widest) * cell, y: origin.y + 2 * height))
      # only the rows in view are drawn and marked
      let first = max(0, int(igGetScrollY() / height) - 2)
      let last = min(p.lines.len - 1, first + VisibleLines + 4)
      for i in first..last:
        drawLine(p.lines[i], read, ImVec2_c(x: origin.x, y: origin.y + float32(i + 2) * height),
          cell, height, t, marks)
    igEndChild()
    if hasFont: fonts.pop()
    marks.mark("join.preview.box")
    if read:
      let counts = "Data lines: " & $p.dataLines & ", with warnings (?): " & $p.warnedLines &
        ".   Unread lines (!): " & $p.unreadLines & "."
      dimText(counts, t)
      marks.mark("join.preview.count:" & counts)
