## The "Messages" window: the application's message log (`core/log`), newest
## last, one line per entry with an icon for its severity, who reported it
## and where (record, trace, header field); hovering a line shows all of it.
## Only the lines in view are drawn (ImGui's list clipper), so a log of
## thousands of parseSEG diagnostics costs no more per frame than a short one;
## the log itself is bounded.
##
## Each line starts with the time it was logged (local, HH:mm:ss); its tooltip and
## Copy give the date too.
##
## A strip over the lines: a toggle per severity (info, warnings, errors)
## with its count, **Auto-scroll** (on, the list follows new messages; off,
## it stays where the user left it), **Copy** (the lines shown, to the
## clipboard), **Clear** (empties the window; the session's log file keeps
## everything) and **Export messages...** (a text file). The toggles are settings.
## Clicking a line that names a trace shows that trace in the plot window,
## selected (opening its file first when it is no longer open), unless the
## click only brought the window forward (`focus`); a right click copies the
## line, or shows its trace.
##
## While an agent's write waits for an answer (`core/agentask`), one banner over the strip
## says what it wants to write and into which folder, with **Allow once**,
## **Allow for this run** and **Refuse**; with several waiting it shows the oldest, "1 of N".
## It is not modal. The window only reports the click (`LogOutput.askId`, `askChoice`); the
## caller answers through the core.
##
## `Messages` collects what the frontend's own parts (theme, fonts) say
## before it goes into the log.

import std/[os, strutils]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[agentask, crashlogs, geometry, log, settings]
import ../../view/[agentwords, theme]
import focus, icons, marks, menus, style
from windows import awMessages, beginClosable

type
  MessageLevel* = enum
    mlInfo = "info", mlWarning = "warning", mlError = "error"

  Message* = object
    level*: MessageLevel
    text*: string

  Messages* = object
    ## Messages waiting to go into the log.
    items*: seq[Message]

  LogView* = object
    ## The window's own state between frames.
    seen: int          ## the log's next serial when it was last drawn
    cleared: int       ## the serial from which lines are shown (Clear)
    rows: seq[int]     ## the entries shown, as serials, oldest first
    made: tuple[serial, cleared: int; hidden: set[Severity]]
      ## what `rows` was made for
    followed: bool     ## Auto-scroll was on when last drawn
    scrollY: float32   ## how far the lines were scrolled when last drawn (tests)
    focus: FocusClicks ## a click on a line acts only in a window that had the focus
    toError: bool      ## scroll to the newest error line at the next draw

  LogOutput* = object
    ## What the window asks for.
    view*: MessagesView   ## its toggles as they are now (the settings keep them)
    changed*: bool        ## ... and they changed
    exportLog*: bool      ## Export messages... was clicked: ask where
    showPath*: string     ## a line naming a trace was clicked: show it; "" for none
    showTrace*: int       ## ... this trace
    showRecord*: int      ## ... of this SEG-D record (-1: of the file)
    askId*: string        ## a button of the ask banner was clicked: the ask it answers
    askChoice*: AskAnswer ## ... and what it answers (`aaNone` for no click)
    errorSeen*: int = -1
      ## the serial of the newest error whose line was drawn in sight, or that
      ## Clear took away; -1 for none

func levelOf*(s: Severity): MessageLevel =
  ## How a log entry of severity `s` is shown.
  case s
  of sevInfo: mlInfo
  of sevWarning: mlWarning
  of sevError, sevFatal: mlError

func shown*(view: LogView): int {.inline.} =
  ## How many lines the window shows (for tests).
  view.rows.len

proc showNewestError*(view: var LogView) =
  ## The next draw scrolls to the newest error line, when errors are shown.
  view.toError = true

func scrolled*(view: LogView): float32 {.inline.} =
  ## How far the lines were scrolled when last drawn (for tests).
  view.scrollY

func severityOf*(level: MessageLevel): Severity =
  case level
  of mlInfo: sevInfo
  of mlWarning: sevWarning
  of mlError: sevError

proc add*(m: var Messages; text: string; level = mlInfo) =
  ## Keeps `text` for the log.
  m.items.add Message(level: level, text: text)

func contains*(m: Messages; part: string): bool =
  ## Whether any message contains `part`.
  for it in m.items:
    if part in it.text: return true
  false

func line*(e: LogEntry): string =
  ## Entry `e` as one line of the window. One that points into a file (a
  ## parseSEG diagnostic) starts with the file's name and where in it:
  ## "survey.sgy, trace 71: expected 2000 bytes, got 1300".
  result = ""
  if e.loc.file.len > 0:
    result = e.loc.file.extractFilename
    let at = where(e.loc)
    if at.len > 0: result.add ", " & at
    result.add ": "
  result.add e.text

proc details(e: LogEntry; jumps: bool) =
  ## The tooltip of a line: the whole message, wrapped, with its time and
  ## where it points.
  if igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(e.text.cstring, nil)
    var facts = e.stamp & "   " & $e.severity
    if e.source.len > 0: facts.add "   " & e.source
    if e.loc.file.len > 0: facts.add "\n" & e.loc.file
    let at = where(e.loc)
    if at.len > 0: facts.add "\n" & at
    if e.offset >= 0: facts.add "\nbyte " & $e.offset
    if jumps: facts.add "\nClick to show this trace in the plot."
    igTextDisabled("%s", facts.cstring)
    igPopTextWrapPos()
    igEndTooltip()

func hides(hidden: set[Severity]; s: Severity): bool =
  ## Whether a line of severity `s` is hidden: errors and fatal ones go
  ## together.
  if s == sevFatal: sevError in hidden else: s in hidden

proc update(view: var LogView; log: MessageLog; hidden: set[Severity]) =
  ## The lines shown, made again when the log, Clear or a toggle changed.
  if view.made == (log.nextSerial, view.cleared, hidden): return
  view.made = (log.nextSerial, view.cleared, hidden)
  view.rows.setLen 0
  let first = log.nextSerial - log.len # the serial of log[0]
  for i in max(0, view.cleared - first) ..< log.len:
    if not hides(hidden, log[i].severity): view.rows.add first + i

proc toggle(label, mark, help: string; on: bool; t: Theme; marks: var Marks): bool =
  ## A small button that is drawn selected while `on`, as the display mode buttons are (the
  ## selection colour, its text in the accent colour); off, its text is dimmed.
  if on:
    igPushStyleColor_Vec4(ImGui_Col_Button.cint, vec4(t.roles[rlSelection]))
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
  else:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  result = igSmallButton(label.cstring)
  igPopStyleColor(if on: 2 else: 1)
  marks.mark(mark)
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(help.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()

proc strip(view: var LogView; log: MessageLog; t: Theme; marks: var Marks;
    res: var LogOutput) =
  ## The toggles and buttons over the lines.
  const kinds = [(sevInfo, IconInfo, "information"), (sevWarning, IconWarning, "warnings"),
    (sevError, IconError, "errors")]
  for (sev, icon, name) in kinds:
    let n = log.count(sev) + (if sev == sevError: log.count(sevFatal) else: 0)
    let shown = sev notin res.view.hidden
    if toggle(icon & " " & $n & "##" & name, "messages." & name,
        (if shown: "Hide " else: "Show ") & name, shown, t, marks):
      if shown: res.view.hidden.incl sev else: res.view.hidden.excl sev
      res.changed = true
    igSameLine(0, 4)
  igSameLine(0, 12)
  if toggle("Auto-scroll", "messages.autoscroll", "On: the list follows new messages. " &
      "Off: it stays where you scrolled.", res.view.autoScroll, t, marks):
    res.view.autoScroll = not res.view.autoScroll
    res.changed = true
  igSameLine(0, 12)
  if igSmallButton((IconCopy & " Copy").cstring):
    var text = ""
    for serial in view.rows:
      let e = log[serial - (log.nextSerial - log.len)]
      text.add e.stamp & "  " & line(e) & "\n"
    igSetClipboardText(text.cstring)
  marks.mark("messages.copy")
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted("Copy the lines shown to the clipboard", nil)
    igPopTextWrapPos()
    igEndTooltip()
  igSameLine(0, 4)
  if igSmallButton((IconClearAll & " Clear").cstring):
    view.cleared = log.nextSerial
  marks.mark("messages.clear")
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted("Empty this window (the session's log file keeps everything)", nil)
    igPopTextWrapPos()
    igEndTooltip()
  igSameLine(0, 4)
  if igSmallButton((IconExport & " " & menuLabel(maExportLog)).cstring):
    res.exportLog = true
  marks.mark("messages.export")
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted("Write every message of this session to a text file of your choice", nil)
    igPopTextWrapPos()
    igEndTooltip()

proc banner(ask: OpenAsk; total: int; t: Theme; marks: var Marks; res: var LogOutput) =
  ## The one ask a person answers now: what an agent wants to write, and the three answers.
  ## Not modal: nothing else is blocked while it is up.
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
  igTextUnformatted(IconWarning.cstring, nil)
  igPopStyleColor(1)
  igSameLine(0, -1)
  igPushTextWrapPos(0)
  igTextUnformatted(askSentence(ask.kind, ask.folder).cstring, nil)
  igPopTextWrapPos()
  marks.mark("messages.ask")
  if total > 1:
    igTextDisabled("%s", ("1 of " & $total & ". The next shows when this one is answered.").cstring)
    marks.mark("messages.ask count")
  if igButton(AskOnceLabel.cstring, ImVec2_c(x: 0, y: 0)):
    (res.askId, res.askChoice) = (ask.id, aaOnce)
  marks.mark("messages.ask once")
  igSameLine(0, 8)
  if igButton(AskRunLabel.cstring, ImVec2_c(x: 0, y: 0)):
    (res.askId, res.askChoice) = (ask.id, aaRun)
  marks.mark("messages.ask run")
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(AskRunTip.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
  igSameLine(0, 8)
  if igButton(AskRefuseLabel.cstring, ImVec2_c(x: 0, y: 0)):
    (res.askId, res.askChoice) = (ask.id, aaRefuse)
  marks.mark("messages.ask refuse")
  igSeparator()

proc draw*(view: var LogView; log: MessageLog; title: string; t: Theme;
    settings: MessagesView; asks: openArray[OpenAsk]; marks: var Marks): LogOutput =
  ## The window, docked or floating like any other, titled `title`; the
  ## caller places it. `settings` are its toggles. `asks` are the writes waiting for an
  ## answer: the oldest is shown over the strip, with its three answers.
  ## A crash warning counts as seen once at least half the row's height is visible.
  const icon: array[MessageLevel, string] = [IconInfo, IconWarning, IconError]
  let colour: array[MessageLevel, Rgba] = [t.roles[rlInfo], t.roles[rlWarning],
    t.roles[rlError]]
  result = LogOutput(view: settings, showTrace: -1, showRecord: -1, errorSeen: -1)
  if beginClosable(awMessages, title.cstring):
    view.focus.watch()
    marks.markWindow("messages")
    if asks.len > 0: banner(asks[0], asks.len, t, marks, result)
    view.strip(log, t, marks, result)
    result.errorSeen = view.cleared - 1
    let before = view.made
    view.update(log, result.view.hidden)
    # The end is shown when auto-scroll was just switched on, or a toggle or Clear
    # changed which lines there are; new lines follow only a view already at the
    # end. A line the clipper skips is not drawn, so it cannot be marked or
    # scrolled to: the last line is included before the clipper steps.
    let jump = result.view.autoScroll and (not view.followed or
      view.made.hidden != before.hidden or view.made.cleared != before.cleared)
    if igBeginChild_Str("##lines", ImVec2_c(x: 0, y: 0), 0,
        ImGui_WindowFlags_HorizontalScrollbar.cint):
      let child = igGetCurrentWindowRead()
      if child != nil:
        marks.markWindow("messages.lines")
        marks.markRect("messages.clip", child.ClipRect.Min, child.ClipRect.Max)
      if view.rows.len == 0:
        let note = if log.len == 0: "Nothing yet. File > Open file... opens a seismic file."
                   else: "No message to show here."
        igTextDisabled("%s", note.cstring)
      let following = igGetScrollY() >= igGetScrollMaxY() - 1
      let first = log.nextSerial - log.len
      var errorRow = -1
      if view.toError:
        view.toError = false
        for r in countdown(view.rows.high, 0):
          if log[view.rows[r] - first].severity >= sevError:
            errorRow = r
            break
      let follow = errorRow < 0 and result.view.autoScroll and (jump or
        (log.nextSerial != view.seen and following))
      let clipper = ImGuiListClipper_ImGuiListClipper()
      ImGuiListClipper_Begin(clipper, view.rows.len.cint, -1)
      if follow and view.rows.len > 0:
        ImGuiListClipper_IncludeItemByIndex(clipper, cint(view.rows.high))
      if errorRow >= 0:
        ImGuiListClipper_IncludeItemByIndex(clipper, cint(errorRow))
      while ImGuiListClipper_Step(clipper):
        for r in clipper.DisplayStart ..< clipper.DisplayEnd:
          let e = log[view.rows[r] - first]
          let level = levelOf(e.severity)
          igPushID_Int(cint(view.rows[r]))
          igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour[level]))
          igTextUnformatted(icon[level].cstring, nil)
          igPopStyleColor(1)
          igSameLine(0, -1)
          igTextDisabled("%s", e.clock.cstring)
          igSameLine(0, -1)
          let text = line(e)
          let jumps = e.loc.file.len > 0 and e.loc.trace >= 0
          # (drawn as chosen while its menu is open, as it was under the pointer)
          if igSelectable_Bool(text.cstring, igIsPopupOpen_Str("##line", 0), 0,
              ImVec2_c(x: 0, y: 0)) and jumps and
              view.focus.acts:
            (result.showPath, result.showTrace, result.showRecord) = (e.loc.file, e.loc.trace,
              e.loc.record)
          # The clipper can submit row 0 just to measure its height. Even a
          # visible item may be clipped down to a few pixels.
          if igIsItemVisible():
            let top = igGetItemRectMin().y
            let bottom = igGetItemRectMax().y
            let visible = min(bottom, child.ClipRect.Max.y) - max(top, child.ClipRect.Min.y)
            if visible * 2 >= bottom - top:
              noteCrashDrawn(e.text)
              if e.severity >= sevError:
                result.errorSeen = max(result.errorSeen, view.rows[r])
          marks.mark("messages.line " & text.replace("\n", " | "))
          if r == view.rows.high: marks.mark("messages.last")
          if r == errorRow: igSetScrollHereY(0.5)
          if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint):
            details(e, jumps)
          if igBeginPopupContextItem("##line", ImGui_PopupFlags_MouseButtonRight.cint):
            if igMenuItem_Bool((IconCopy & "  Copy this line").cstring, nil, false, true):
              igSetClipboardText(text.cstring)
            if jumps and igMenuItem_Bool("Show this trace", nil, false, true):
              (result.showPath, result.showTrace, result.showRecord) = (e.loc.file, e.loc.trace,
                e.loc.record)
            igEndPopup()
          igPopID()
      ImGuiListClipper_End(clipper)
      ImGuiListClipper_destroy(clipper)
      if follow:
        igSetScrollHereY(1)
      view.followed = result.view.autoScroll
      view.seen = log.nextSerial
      view.scrollY = igGetScrollY()
    igEndChild()
    view.focus.settle()
  igEnd()
