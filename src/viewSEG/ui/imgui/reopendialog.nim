## The "Reopen with options" dialog (File > Reopen with options..., or the
## button on the Headers window's Summary): the options a file is opened
## again with, for the cases detection gets wrong. Its standard (detected,
## or named: SEG-Y, SEG-D, SEG-2), every trace header checked at the open,
## how its bytes are reached, and format-specific options for two's-complement
## mantissas and the folder of a demultiplexed SEG-D copy. Each says what it is for when
## pointed at; the dialog says what the file was opened with now. Reopen
## asks `core` for it (`ckReopen`): the file is read again, never written;
## its kills and polarity reversals stay (they are kept beside it).
##
## Labels and tooltips come from `core/reopendocs`.
##
## A modal popup: Enter reopens, Escape cancels.

import std/[os, strutils]
from ../../core/numbertext import toFloatGuarded
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[optiondocs, reopendocs, state]
from ../../core/app/reopenchoices import rfTwos, rfDemux
import ../../view/theme
import marks, placement, style

type
  ReopenUi* = object
    ## The dialog's own state between frames.
    ask: bool                 ## open the popup next frame
    path: string              ## the file it reopens
    choice: OpenChoice        ## the options as chosen so far
    twosMantissas: bool       ## the last open indexed a format that offers the mantissa choice
    now: OpenFacts            ## how the file was opened last
    demux: array[1024, char]  ## the demultiplexed copy's folder, being typed
    kind: SignatureKind       ## a vibrator signature file's kind: it has options of its own
    interval: array[32, char] ## its sample interval in us, being typed
    all: bool                 ## the options are for every file of its kind in the listing
    problem: string           ## why the interval typed cannot be used

const PopupId = "Reopen with options###reopen"

proc setInterval(ui: var ReopenUi; us: float64) =
  zeroMem(addr ui.interval[0], ui.interval.len)
  let text = reopenIntervalText(us)
  for i, c in text:
    if i < ui.interval.high: ui.interval[i] = c

proc open*(ui: var ReopenUi; path: string; current: OpenChoice; now: OpenFacts;
    kind = sgNone; twosMantissas = false) =
  ## Shows the dialog for file `path`, with the options it opens with now
  ## (`current`) and the last open's facts (`now`, `twosMantissas`). A vibrator signature file
  ## (`kind`) offers its sample interval, its force wiring (`.dat`) or its
  ## time zero (`.vib`), and whether they hold for every file of its kind in the listing.
  ui.ask = true
  ui.path = path
  ui.choice = current
  ui.now = now
  ui.twosMantissas = twosMantissas
  ui.kind = kind
  ui.all = false
  ui.problem = ""
  ui.setInterval(if current.signature.intervalUs > 0: current.signature.intervalUs
    else: (if kind == sgNone: 0.0 else: defaultIntervalUs(kind)))
  zeroMem(addr ui.demux[0], ui.demux.len)
  for i, c in current.demuxDir:
    if i < ui.demux.high: ui.demux[i] = c

func shown*(ui: ReopenUi): bool {.inline.} =
  ## Whether the dialog is asked for or open (for tests: `path` it is for).
  ui.path.len > 0

proc tip(text: string) =
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(text.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc dim(t: Theme; text: string) =
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igPushTextWrapPos(igGetFontSize() * 34)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc reopenOptions*(ui: ReopenUi; state: AppState): seq[OptionDoc] =
  ## The open dialog's option rows, including edits that have yet to be applied.
  ## While closed, gives the starting options for the file shown in Seismic.
  if ui.shown:
    result = reopenDocs(ui.choice, ui.now, ui.kind, $cast[cstring](addr ui.interval[0]), ui.all,
      twosMantissas = ui.twosMantissas)
  else:
    result = state.reopenDocs

proc drawSignatureOptions(ui: var ReopenUi; t: Theme; marks: var Marks): seq[Command] =
  ## The dialog's body for a vibrator signature file: it is decoded, not read as SEG-Y or SEG-D,
  ## so only what the decoding may be told is offered.
  let name = ui.path.extractFilename
  let dat = ui.kind == sgDat
  let interval = if dat: roDatInterval else: roVibInterval
  let all = if dat: roDatAll else: roVibAll
  igPushTextWrapPos(igGetFontSize() * 34)
  igTextUnformatted((name & " is decoded again with these options, in the windows that show " &
    "it. The file is only read, never changed.").cstring, nil)
  igPopTextWrapPos()
  igSpacing()
  igAlignTextToFramePadding()
  igTextUnformatted(reopenWords(interval).label.cstring, nil)
  igSameLine(0, -1)
  igSetNextItemWidth(igGetFontSize() * 8)
  discard igInputText("##interval", cast[cstring](addr ui.interval[0]), csize_t(ui.interval.len),
    0, nil, nil)
  marks.mark("reopen.interval")
  tip(reopenWords(interval).explain)
  if dat:
    var swap = ui.choice.signature.swapForces
    if igCheckbox(reopenWords(roSwap).label.cstring, addr swap):
      ui.choice.signature.swapForces = swap
    marks.mark("reopen.swap")
    tip(reopenWords(roSwap).explain)
  else:
    var first = ui.choice.signature.fromFirstFrame
    if igCheckbox(reopenWords(roFirstFrame).label.cstring, addr first):
      ui.choice.signature.fromFirstFrame = first
    marks.mark("reopen.firstframe")
    tip(reopenWords(roFirstFrame).explain)
  igSpacing()
  igCheckbox((reopenWords(all).label & "##all").cstring, addr ui.all)
  marks.mark("reopen.all")
  tip(reopenWords(all).explain)
  if ui.problem.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
    igTextUnformatted(ui.problem.cstring, nil)
    igPopStyleColor(1)
    marks.mark("reopen.problem")
  igSpacing()
  igSeparator()
  let enter = igIsKeyPressed_Bool(ImGui_Key_Enter, false) and not igGetIO_Nil().WantTextInput
  if igButton(reopenWords(roDecode).label.cstring, ImVec2_c(x: 0, y: 0)) or enter:
    let typed = ($cast[cstring](addr ui.interval[0])).strip
    var us = 0.0
    var good = true
    if typed.len > 0:
      try:
        us = toFloatGuarded(typed)
      except ValueError:
        good = false
      good = good and us > 0 and us < Inf
    if not good:
      ui.problem = "The sample interval must be a number of microseconds above 0."
    else:
      ui.choice.signature.intervalUs = if us == defaultIntervalUs(ui.kind): 0.0 else: us
      result.add Command(kind: ckReopen, reopenPath: ui.path, openChoice: ui.choice,
        reopenAll: ui.all, reopenHidden: {rfTwos, rfDemux})
      ui.path = ""
      igCloseCurrentPopup()
  marks.mark("reopen.reopen")
  tip(reopenWords(roDecode).explain)
  igSameLine(0, -1)
  if igButton(reopenWords(roSignatureDefaults).label.cstring, ImVec2_c(x: 0, y: 0)):
    ui.choice = OpenChoice()
    ui.setInterval(defaultIntervalUs(ui.kind))
    ui.problem = ""
  marks.mark("reopen.defaults")
  tip(reopenWords(roSignatureDefaults).explain)
  igSameLine(0, -1)
  if igButton(reopenWords(roSignatureCancel).label.cstring, ImVec2_c(x: 0, y: 0)) or
      igIsKeyPressed_Bool(ImGui_Key_Escape, false):
    ui.path = ""
    igCloseCurrentPopup()
  marks.mark("reopen.cancel")
  igEndPopup()

proc drawReopen*(ui: var ReopenUi; t: Theme; marks: var Marks): seq[Command] =
  ## The dialog, when asked for: Reopen gives the `ckReopen` to apply.
  if ui.ask:
    igOpenPopup_Str(PopupId, 0)
    ui.ask = false
  igSetNextWindowSize(ImVec2_c(x: igGetFontSize() * 36, y: 0), ImGui_Cond_Appearing.cint)
  centreModal(PopupId)
  if not igBeginPopupModal(PopupId, nil, ImGui_WindowFlags_AlwaysAutoResize.cint):
    ui.path = ""
    return
  marks.markWindow("reopen")
  if ui.kind != sgNone:
    return ui.drawSignatureOptions(t, marks)
  igPushTextWrapPos(igGetFontSize() * 34)
  igTextUnformatted((ui.path.extractFilename & " is read again with these options, in " &
    "the windows that show it; its kills and polarity reversals stay. The file is only " &
    "read, never changed.").cstring, nil)
  igPopTextWrapPos()
  igSpacing()
  igAlignTextToFramePadding()
  igTextUnformatted(reopenWords(roStandard).label.cstring, nil)
  for s in StandardChoice:
    igSameLine(0, -1)
    let o = ReopenStandards[s]
    let label = reopenWords(o).label & "##standard" & $ord(s)
    if igRadioButton_Bool(label.cstring, ui.choice.standard == s): ui.choice.standard = s
    marks.mark("reopen.standard " & $s)
    tip(reopenWords(o).explain)
  dim(t, reopenStandardNow(ui.now))
  igSpacing()
  var verify = ui.choice.verifyAll
  if igCheckbox(reopenWords(roVerify).label.cstring, addr verify): ui.choice.verifyAll = verify
  marks.mark("reopen.verify")
  tip(reopenWords(roVerify).explain)
  let hidden = hiddenReopenFields(ui.choice.standard, ui.now, ui.twosMantissas)
  if rfTwos notin hidden:
    discard igCheckbox(reopenWords(roTwos).label.cstring, addr ui.choice.twosComplement)
    marks.mark("reopen.twos")
    tip(reopenWords(roTwos).explain)
  igSpacing()
  igAlignTextToFramePadding()
  igTextUnformatted(reopenWords(roReading).label.cstring, nil)
  for a in AccessChoice:
    let o = ReopenAccess[a]
    let label = reopenWords(o).label & "##access" & $ord(a)
    if igRadioButton_Bool(label.cstring, ui.choice.access == a): ui.choice.access = a
    marks.mark("reopen.access " & $a)
    tip(reopenWords(o).explain)
  dim(t, reopenReadingNow(ui.now))
  if rfDemux notin hidden:
    igSpacing()
    igTextUnformatted(reopenWords(roDemux).label.cstring, nil)
    igSetNextItemWidth(igGetFontSize() * 34)
    discard igInputTextWithHint("##demux", ReopenDemuxHint,
      cast[cstring](addr ui.demux[0]), csize_t(ui.demux.len), 0, nil, nil)
    ui.choice.demuxDir = $cast[cstring](addr ui.demux[0])
    marks.mark("reopen.demux")
    tip(reopenWords(roDemux).explain)
  igSpacing()
  igSeparator()
  let enter = igIsKeyPressed_Bool(ImGui_Key_Enter, false) and
    not igGetIO_Nil().WantTextInput
  if igButton(reopenWords(roReopen).label.cstring, ImVec2_c(x: 0, y: 0)) or enter:
    result.add Command(kind: ckReopen, reopenPath: ui.path, openChoice: ui.choice,
      reopenHidden: hidden)
    ui.path = ""
    igCloseCurrentPopup()
  marks.mark("reopen.reopen")
  tip(reopenWords(roReopen).explain)
  igSameLine(0, -1)
  if igButton(reopenWords(roDefaults).label.cstring, ImVec2_c(x: 0, y: 0)):
    var defaults = OpenChoice()
    if rfTwos in hidden: defaults.twosComplement = ui.choice.twosComplement
    if rfDemux in hidden: defaults.demuxDir = ui.choice.demuxDir
    else: ui.demux[0] = '\0'
    ui.choice = defaults
  marks.mark("reopen.defaults")
  tip(reopenWords(roDefaults).explain)
  igSameLine(0, -1)
  if igButton(reopenWords(roCancel).label.cstring, ImVec2_c(x: 0, y: 0)) or igIsKeyPressed_Bool(
      ImGui_Key_Escape, false):
    ui.path = ""
    igCloseCurrentPopup()
  marks.mark("reopen.cancel")
  tip(reopenWords(roCancel).explain)
  igEndPopup()
