## The column map of a menu shot-log import, before anything is written.
## The question when that import's file lacks shots of the table is drawn here too.
##
## The Shot log window's Columns dialog is bound to a log already loaded, and its
## Apply checks that window's focus, which a modal does not have. This dialog is
## the same choices, drawn from the staged file. Apply accepts the map; Cancel
## discards the file. Nothing is planned until Apply.

import std/[strutils]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[geometry, optiondocs, shotlog, state]
import ../../core/app/shotimport
import ../../view/[shotlogwords, theme]
import marks, placement, style

const
  ImportMapId = "Columns###shotlog.import"
  PatternRoom = 256
  NameRoom = 64
  SentinelRoom = 1024
  Intro = "Nothing is written until Apply. Cancel discards this file."

type
  ImportMapUi* = object
    ## The dialog's draft between frames. Reset when the review changes.
    review: int
    touched: bool
    original: ShotLogMap
    draft: ShotLogMap
    width: int
    dirty: bool
    names: seq[string]
    fault: string
    nameFaults: seq[tuple[col: int, why: string]]
    note: string
    nameBufs: seq[array[NameRoom, char]]
    skip: int32
    pattern: array[PatternRoom, char]
    sentinels: array[SentinelRoom, char]

proc setText(buf: var openArray[char]; text: string) =
  var n = min(text.len, buf.len - 1)
  while n > 0 and n < text.len and (ord(text[n]) and 0xC0) == 0x80: dec n
  for i in 0 ..< n: buf[i] = text[i]
  for i in n ..< buf.len: buf[i] = '\0'

proc bufText(buf: openArray[char]): string =
  $cast[cstring](addr buf[0])

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc optionTip(option: ColumnsOption; marks: var Marks; why = "") =
  # Show the table's explanation or the reason the control is unavailable.
  let words = columnsWords(option)
  let text = if why.len > 0: why else: words.explain
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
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

proc roleCombo(col: int; role: var ColumnRole; marks: var Marks): bool =
  igSetNextItemWidth(-1)
  let open = igBeginCombo(("##role" & $col).cstring, label(role).cstring,
    ImGui_ComboFlags_HeightLargest.cint)
  marks.mark("shotlog.rolecombo " & $col)
  optionTip(coRole, marks)
  if open:
    for r in ColumnRole:
      if igSelectable_Bool(label(r).cstring, r == role, 0, ImVec2_c(x: 0, y: 0)):
        role = r
        result = true
      marks.mark("shotlog.roleitem " & $col & " " & label(r))
    igEndCombo()

proc enumCombo[T: enum](id: string; v: var T; width: float32): bool =
  igSetNextItemWidth(width)
  if igBeginCombo(id.cstring, ($v).cstring, 0):
    for x in T:
      if igSelectable_Bool(($x).cstring, x == v, 0, ImVec2_c(x: 0, y: 0)):
        v = x
        result = true
    igEndCombo()

proc fill(ui: var ImportMapUi; map: ShotLogMap; width: int; fresh: bool) =
  if fresh:
    ui.original = map
    ui.touched = false
  ui.draft = map
  ui.width = width
  while ui.draft.roles.len < width: ui.draft.roles.add crText
  if ui.draft.roles.len > width: ui.draft.roles.setLen(width)
  ui.draft.names.setLen width
  ui.nameBufs.setLen width
  for c in 0 ..< width: setText(ui.nameBufs[c], ui.draft.names[c])
  ui.skip = int32(max(0, map.skipLines))
  setText(ui.pattern, map.dateTimePattern)
  setText(ui.sentinels, sentinelsText(map.sentinels))
  ui.dirty = true

proc readDraft(ui: var ImportMapUi) =
  ui.draft.skipLines = max(0, int(ui.skip))
  ui.draft.dateTimePattern = bufText(ui.pattern).strip
  for c in 0 ..< min(ui.draft.names.len, ui.nameBufs.len):
    ui.draft.names[c] = bufText(ui.nameBufs[c]).strip
  ui.draft.sentinels = splitSentinels(bufText(ui.sentinels))

proc refresh(ui: var ImportMapUi; log: ShotLog) =
  ui.readDraft()
  ui.nameFaults = nameProblems(ui.draft)
  ui.names = columnNames(log, ui.draft, ui.width)
  ui.fault = mapFault(ui.draft)
  ui.note = timeNote(log, ui.draft)
  ui.dirty = false

proc closeStale() =
  if igIsPopupOpen_Str(ImportMapId.cstring, 0):
    if beginModal(ImportMapId).shown:
      igCloseCurrentPopup()
      endModal()

proc drawImportMap*(ui: var ImportMapUi; offer: MapOffer; t: Theme; marks: var Marks):
    seq[Command] =
  ## The map of a staged menu import, until Apply or Cancel. Apply sends
  ## `ckImportShotLog` with `logAcceptMap`; Cancel sends `logDropMap`. A modal
  ## has no window focus, so the buttons are not gated on it. The draft survives
  ## another popup taking its place.
  if not offer.open or offer.log == nil:
    closeStale()
    ui.review = 0
    return
  if ui.review != offer.review: ui.fill(offer.map, offer.log.width, fresh = true)
  ui.review = offer.review
  if ui.dirty or ui.names.len != ui.width: ui.refresh(offer.log)
  if not igIsPopupOpen_Str(ImportMapId.cstring, 0) and levelFree():
    igOpenPopup_Str(ImportMapId.cstring, 0)
  centreModal(ImportMapId)
  let vp = igGetMainViewport()
  igSetNextWindowSize(ImVec2_c(x: min(igGetFontSize() * 52, vp.WorkSize.x - 40),
    y: min(igGetFontSize() * 36, vp.WorkSize.y - 40)), ImGui_Cond_Appearing.cint)
  let modal = beginModal(ImportMapId)
  var cancelled = modal.dismissed
  defer:
    if cancelled:
      result.add Command(kind: ckImportShotLog, logDropMap: true, logReview: offer.review)
  if not modal.shown: return
  marks.markWindow("shotlog.import")
  igTextWrapped("%s", ("Columns of " & offer.name & ". " & Intro).cstring)
  let log = offer.log
  let width = ui.width
  let fault = ui.fault
  for r in duplicateRoles(ui.draft.roles):
    wrapped(duplicateSentence(r), t.roles[rlWarning])
    marks.mark("shotlog.duplicate " & label(r))
  igAlignTextToFramePadding()
  igTextUnformatted(columnsWords(coDelimiter).label.cstring, nil)
  igSameLine(0, -1)
  if enumCombo("##delim", ui.draft.delimiter, igGetFontSize() * 8):
    ui.touched = true
    ui.dirty = true
  marks.mark("shotlog.delimiter")
  optionTip(coDelimiter, marks)
  igSameLine(0, -1)
  igTextUnformatted(columnsWords(coSkip).label.cstring, nil)
  igSameLine(0, -1)
  igSetNextItemWidth(igGetFontSize() * 6)
  if igInputInt("##skip", addr ui.skip, 1, 10, 0):
    ui.touched = true
    ui.dirty = true
  if ui.skip < 0: ui.skip = 0
  marks.mark("shotlog.skip")
  optionTip(coSkip, marks)
  igSameLine(0, -1)
  var header = ui.draft.hasHeader
  if igCheckbox(columnsWords(coHeader).label.cstring, addr header):
    ui.draft.hasHeader = header
    ui.touched = true
    ui.dirty = true
  marks.mark("shotlog.header")
  optionTip(coHeader, marks)
  igAlignTextToFramePadding()
  igTextUnformatted(columnsWords(coClock).label.cstring, nil)
  igSameLine(0, -1)
  if enumCombo("##clock", ui.draft.clock, igGetFontSize() * 6):
    ui.touched = true
    ui.dirty = true
  marks.mark("shotlog.clock")
  optionTip(coClock, marks)
  igAlignTextToFramePadding()
  igTextUnformatted(columnsWords(coPattern).label.cstring, nil)
  igSameLine(0, -1)
  let current = bufText(ui.pattern).strip
  var preview = PresetsHint
  for p in TimePresets:
    if p.pattern == current: preview = p.label
  let presetWidth = igGetFontSize() * 13
  igSetNextItemWidth(-(presetWidth + igGetStyle().ItemSpacing.x))
  if igInputText("##pattern", cast[cstring](addr ui.pattern[0]),
      csize_t(ui.pattern.len), 0, nil, nil):
    ui.touched = true
    ui.dirty = true
  marks.mark("shotlog.pattern")
  marks.mark("shotlog.patterntext " & current)
  optionTip(coPattern, marks)
  igSameLine(0, -1)
  igSetNextItemWidth(presetWidth)
  if igBeginCombo("##presets", preview.cstring, 0):
    for p in TimePresets:
      if igSelectable_Bool(p.label.cstring, p.pattern == current, 0, ImVec2_c(x: 0, y: 0)):
        setText(ui.pattern, p.pattern)
        ui.touched = true
        ui.dirty = true
      marks.mark("shotlog.presetitem " & p.label)
    igEndCombo()
  marks.mark("shotlog.presets")
  optionTip(coPresets, marks)
  if ui.note.len > 0:
    dim(ui.note, t)
    marks.mark("shotlog.timenote " & ui.note)
    tip(TimeSourceTip)
  igTextUnformatted(columnsWords(coSentinels).label.cstring, nil)
  if igInputTextMultiline("##sentinels", cast[cstring](addr ui.sentinels[0]),
      csize_t(ui.sentinels.len), ImVec2_c(x: -1, y: igGetTextLineHeight() * 4), 0, nil, nil):
    ui.touched = true
    ui.dirty = true
  marks.mark("shotlog.sentinels")
  optionTip(coSentinels, marks)
  let tableH = max(igGetTextLineHeight() * 6,
    igGetContentRegionAvail().y - igGetFrameHeightWithSpacing())
  if igBeginTable("shotlog.importcols", 4, ImGui_TableFlags_RowBg.cint or
      ImGui_TableFlags_BordersInnerV.cint or ImGui_TableFlags_ScrollY.cint or
      ImGui_TableFlags_SizingStretchProp.cint, ImVec2_c(x: 0, y: tableH), 0):
    igTableSetupColumn("Column", 0, 0, 0)
    igTableSetupColumn("First values", 0, 0, 1)
    igTableSetupColumn(columnsWords(coRole).label.cstring, 0, 0, 2)
    igTableSetupColumn(columnsWords(coName).label.cstring, 0, 0, 3)
    igTableHeadersRow()
    for c in 0 ..< width:
      igTableNextRow(0, 0)
      igPushID_Int(cint(c))
      discard igTableNextColumn()
      let name = log.columnName(c)
      igTextUnformatted((if name.len > 0: name else: "Column " & $(c + 1)).cstring, nil)
      marks.mark("shotlog.role " & $c & " " & label(ui.draft.roles[c]))
      discard igTableNextColumn()
      var sample = ""
      for r in 0 ..< min(3, log.len):
        if r > 0: sample.add " | "
        sample.add log.cell(r, c)
      igTextUnformatted(sample.cstring, nil)
      discard igTableNextColumn()
      let was = ui.draft.roles[c]
      if roleCombo(c, ui.draft.roles[c], marks):
        ui.touched = true
        ui.dirty = true
        if ui.draft.roles[c] == crTime and was != crTime and
            bufText(ui.pattern).isEmptyOrWhitespace:
          ui.readDraft()
          setText(ui.pattern, epochPreset(log, ui.draft, c))
      discard igTableNextColumn()
      if ui.draft.roles[c] == crText:
        igSetNextItemWidth(-1)
        let hint = if c < ui.names.len: ui.names[c] else: ""
        if igInputTextWithHint(("##name" & $c).cstring, hint.cstring,
            cast[cstring](addr ui.nameBufs[c][0]), csize_t(NameRoom), 0, nil, nil):
          ui.touched = true
          ui.dirty = true
        marks.mark("shotlog.name " & $c)
        marks.mark("shotlog.nametext " & $c & " " & bufText(ui.nameBufs[c]))
        optionTip(coName, marks)
        for bad in ui.nameFaults:
          if bad.col == c:
            wrapped(bad.why, t.roles[rlWarning])
            marks.mark("shotlog.nameproblem " & $c)
      igPopID()
    igEndTable()
  igBeginDisabled(fault.len > 0)
  if igButton(ApplyButton.cstring, ImVec2_c(x: 0, y: 0)) and fault.len == 0:
    if ui.touched: ui.readDraft()
    let map = if ui.touched: ui.draft else: ui.original
    result.add Command(kind: ckImportShotLog, logAcceptMap: true, logReview: offer.review,
      logMap: map)
    igCloseCurrentPopup()
  igEndDisabled()
  marks.mark("shotlog.apply")
  optionTip(coApply, marks, fault)
  igSameLine(0, -1)
  if igButton(CancelButton.cstring, ImVec2_c(x: 0, y: 0)):
    cancelled = true
    igCloseCurrentPopup()
  marks.mark("shotlog.cancel")
  optionTip(coCancel, marks)
  igSameLine(0, -1)
  if igButton(GuessButton.cstring, ImVec2_c(x: 0, y: 0)):
    ui.fill(guessMap(log.text), width, fresh = false)
    ui.touched = true
  marks.mark("shotlog.guess")
  optionTip(coGuess, marks)
  endModal()

const ShotQuestionId = "Import shot log###shotlog.question"

proc drawShotQuestion*(q: ShotQuestion; marks: var Marks): seq[Command] =
  ## The question of a shot-log import whose file lacks shots of the table, open until
  ## answered: Remove, Keep, or Cancel (or Escape), as `ckAnswerShotImport`. An import
  ## an agent started is answered here too. The question waits for other popups.
  if q.asked == 0: return
  if not igIsPopupOpen_Str(ShotQuestionId.cstring, 0) and levelFree():
    igOpenPopup_Str(ShotQuestionId.cstring, 0)
  centreModal(ShotQuestionId)
  let modal = beginModal(ShotQuestionId, ImGui_WindowFlags_AlwaysAutoResize.cint)
  var answer = if modal.dismissed: ord(siaCancel) else: -1
  if modal.shown:
    marks.markWindow("shotlog.question")
    igTextWrapped("%s", importQuestion(q.name, q.missing).cstring)
    igSeparator()
    if igButton("Remove", ImVec2_c(x: 0, y: 0)): answer = ord(siaRemove)
    marks.mark("shotlog.question.remove")
    igSameLine(0, -1)
    if igButton("Keep", ImVec2_c(x: 0, y: 0)): answer = ord(siaKeep)
    marks.mark("shotlog.question.keep")
    igSameLine(0, -1)
    if igButton("Cancel", ImVec2_c(x: 0, y: 0)):
      answer = ord(siaCancel)
    marks.mark("shotlog.question.cancel")
    if answer >= 0: igCloseCurrentPopup()
    endModal()
  if answer >= 0:
    result.add Command(kind: ckAnswerShotImport, shotAsked: q.asked,
      shotAnswer: ShotImportAnswer(answer))
