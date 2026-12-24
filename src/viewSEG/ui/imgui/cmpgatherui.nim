## Enters the fold-map bin and component for a CMP gather.

import std/[options, strutils]
import imguin/cimgui
from processSEG/stack/binning import Binning, crosslines, inlines, location
import ../../core/[components, filekinds, state, surveyunit]
from ../../core/app/cmpgathers import CmpGatherSurvey
import mapwindow, marks

const
  Title = "CMP gather###cmp.gather"
  Mark = "cmp.gather"
  Components = [(ckOther, "All components"), (ckHydrophone, "Hydrophone"),
    (ckVertical, "Vertical"), (ckInline, "Inline"), (ckCrossline, "Crossline")]

type
  BinText = array[32, char]
const FirstBin = block:
  var text: BinText
  text[0] = '1'
  text

type
  CmpGatherUi* = object
    ## The dialog's inputs, kept between openings for this run.
    asked: bool
    inline, crossline: BinText = FirstBin
    component: int
    filesFor: Option[tuple[gen: uint64; rev: int]]
    hasFiles: bool

proc ask*(ui: var CmpGatherUi) =
  ## Opens the CMP gather dialog on the next draw.
  ui.asked = true

func wholeNumber(text: string): Option[int] =
  try:
    result = some(parseInt(text))
  except ValueError:
    result = none(int)

proc binInput(text: var BinText; label, field: string; marks: var Marks): Option[int] =
  igSetNextItemWidth(igGetFontSize() * 9)
  let buffer = cast[cstring](addr text[0])
  discard igInputText(label.cstring, buffer, csize_t(text.len), 0, nil, nil)
  marks.mark(Mark & "." & field)
  marks.mark(Mark & "." & field & "." & $buffer)
  result = wholeNumber($buffer)

func rangeText(firstInline, firstCrossline, inlines, crosslines: int): string =
  "Survey grid: inline " & $firstInline & " to " & $(firstInline + inlines - 1) &
    ", crossline " & $firstCrossline & " to " & $(firstCrossline + crosslines - 1) & "."

proc line(marks: var Marks; name, words: string) =
  ## Draws `words` wrapped, and marks the line both as `name` and with its words.
  igTextWrapped("%s", words.cstring)
  marks.mark(name)
  marks.mark(name & "." & words)

proc gridRange(st: AppState; map: MapUi; grid: Option[Binning]): string =
  let fold = map.surveyFold(st)
  if not fold.isNil:
    result = rangeText(int(fold.firstInline), int(fold.firstCrossline), fold.inlines,
      fold.crosslines)
  elif grid.isSome:
    let origin = grid.get.location(0)
    result = rangeText(int(origin.inline), int(origin.crossline), grid.get.inlines,
      grid.get.crosslines)

proc refusal(ui: var CmpGatherUi; st: AppState; surveyWhy: string): string =
  result = surveyWhy
  if result.len == 0:
    template files: untyped = st.fileList
    let revision = (gen: files.gen, rev: files.entriesRev)
    if ui.filesFor != some(revision):
      ui.filesFor = some(revision)
      ui.hasFiles = false
      for i in 0..<files.entries.len:
        if files.entries[i].kind in SeismicKinds - SignatureFileKinds:
          ui.hasFiles = true
          break
    if not ui.hasFiles: result = GatherNoFiles
  if result.len > 0:
    if not result.endsWith('.'): result.add '.'

proc draw*(ui: var CmpGatherUi; st: AppState; map: MapUi; marks: var Marks): Option[Command] =
  ## Draws the modal and returns the command when Gather or Enter submits a valid request.
  if ui.asked:
    igOpenPopup_Str(Title.cstring, 0)
    ui.asked = false
  if igIsPopupOpen_Str(Title.cstring, 0):
    let vp = igGetMainViewport()
    let width = min(igGetFontSize() * 35, vp.WorkSize.x * 0.93)
    igSetNextWindowPos(ImVec2_c(x: vp.WorkPos.x + vp.WorkSize.x / 2,
      y: vp.WorkPos.y + vp.WorkSize.y / 2), ImGui_Cond_Always.cint, ImVec2_c(x: 0.5, y: 0.5))
    igSetNextWindowSize(ImVec2_c(x: width, y: 0), ImGui_Cond_Always.cint)
    let flags = ImGui_WindowFlags_AlwaysAutoResize.cint or ImGui_WindowFlags_NoMove.cint
    if igBeginPopupModal(Title.cstring, nil, flags):
      marks.markWindow(Mark)
      let escape = igIsKeyPressed_Bool(ImGui_Key_Escape, false)
      const description = "Collects the traces of the listed files whose midpoint lies in this " &
        "bin, sorted by offset."
      marks.line(Mark & ".description", description)
      let survey = st.survey(CmpGatherSurvey)
      let range = gridRange(st, map, survey.grid)
      if range.len > 0:
        marks.line(Mark & ".range", range)
      let il = binInput(ui.inline, "Inline", "inline", marks)
      let xl = binInput(ui.crossline, "Crossline", "crossline", marks)
      igSetNextItemWidth(igGetFontSize() * 12)
      let choosing = igBeginCombo("Component", Components[ui.component][1].cstring, 0)
      marks.mark(Mark & ".component")
      marks.mark(Mark & ".selected." & Components[ui.component][1])
      if choosing:
        for i, (_, label) in Components:
          if igSelectable_Bool(label.cstring, i == ui.component, 0, ImVec2_c()):
            ui.component = i
          marks.mark(Mark & ".component." & label)
        igEndCombo()

      var why = ui.refusal(st, survey.refusal)
      if why.len == 0:
        if il.isNone or xl.isNone: why = "Enter whole numbers for inline and crossline."
      if why.len > 0:
        igTextWrapped("%s", why.cstring)
        marks.mark(Mark & ".reason." & why)
      else:
        let unit = survey.unit
        if unit != suNotGiven:
          igTextWrapped("%s", ("Offset in " & $unit & ".").cstring)
      igSeparator()
      let ready = why.len == 0
      igBeginDisabled(not ready)
      let gather = igButton("Gather", ImVec2_c())
      marks.mark(Mark & ".submit")
      if (igGetItemFlags() and ImGui_ItemFlags_Disabled.cint) == 0:
        marks.mark(Mark & ".ready")
      igEndDisabled()
      igSameLine(0, -1)
      let cancel = igButton("Cancel", ImVec2_c())
      marks.mark(Mark & ".cancel")
      if cancel or escape:
        igCloseCurrentPopup()
      elif ready and (gather or (not choosing and
          (igIsKeyPressed_Bool(ImGui_Key_Enter, false) or
           igIsKeyPressed_Bool(ImGui_Key_KeypadEnter, false)))):
        result = some(Command(kind: ckCmpGather, cmpInline: il.get, cmpCrossline: xl.get,
          cmpKind: Components[ui.component][0]))
        igCloseCurrentPopup()
      igEndPopup()
