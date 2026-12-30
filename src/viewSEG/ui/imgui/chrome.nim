## The shell's chrome around the docked panels: the icon toolbar under the menu
## bar, the status bar along the bottom (the running job's progress bar and
## its Cancel button, then the cursor readout: the fields the user chose,
## from `core/readout`, and whether the trace under the pointer is killed or
## its polarity reversed; a right click on the bar chooses them and their
## order), and tool buttons (a Nerd Font icon or
## a seismic `Symbol`) with tooltips that name their shortcut. The toolbar holds
## application-level actions only (open a file or a folder, the jobs, and at
## the right end the project that is open and its Project menu); display and gather
## controls belong to the plot windows, which use `symbolButton`. Also the
## sample header table that shows the look until the real header table exists.
##
## Each piece records where it drew its named parts in `Marks`, so tests can
## look at the right pixels.

import std/[algorithm, math, strutils, unicode]
import imguin/cimgui
from explainmenu import TipWidth
import ../../core/[agentlevels, geometry, jobs, pick, readout, sensors, spectrumdocs]
from ../../core/project import lastPart
import ../../view/[agentwords, jobstatus, theme]
import fonts, icons, marks, menus, plotviews, style, symbols, windows
from fittext import Ellipsis, shortenEnd, textWidth

export marks

const IconScale* = 1.3'f32
  ## toolbar icons and symbols, relative to the text size

type
  AgentSign* = object
    ## Agent control, as the status bar shows it.
    on*: bool           ## the server listens
    clients*: int       ## agents connected
    names*: seq[string] ## what they said they are
    socket*: string     ## where they connect
    lastCall*: string   ## what an agent asked last, in words ("state"); "" for nothing yet
    lingering*: bool    ## none connected, its last call a few seconds ago
    level*: AgentLevel  ## the live level, shown as a chip
    asks*: int          ## writes waiting for an answer, said on the chip

  ChromeInfo* = object
    ## Facts the status bar shows.
    themeName*: string
    scale*: float32
    agent*: AgentSign

  StatusOutput* = object
    ## What the status bar asks for.
    cancel*: JobId = NoJob     ## the job to cancel, or `NoJob`
    showJobs*: bool            ## the job field was clicked: bring the Jobs window forward
    openAgent*: bool           ## the agent level chip was clicked: Settings, at Agent
    chose*: bool               ## the user changed the readout's fields
    fields*: seq[ReadoutField] ## ... to these, in this order
    choseAmplitude*: bool      ## the user chose what the raw amplitude is read in
    amplitude*: AmplitudeIn    ## ... this
    closeRefusal*: bool        ## the warning line's close button was clicked
    showErrors*: bool          ## the unseen error's line was clicked
    fieldsWidth*: float32      ## how far the fields and notes reach uncut; pass it back

  ErrorLine* = object
    ## The newest error the user has not had in sight.
    text*: string ## "" for none
    more*: int    ## the other errors not seen

const readoutMenu = "##readoutfields"

proc tooltip(text, shortcut: string; t: Theme; marks: ptr Marks = nil; markName = "") =
  ## The last item's tooltip: `text` (one line a `\n`), then the shortcut in
  ## dim text as "Shortcut: …". A line of `text` that already starts that way
  ## is dim too. Shown on a disabled item too. `markName`, when given, is
  ## marked while the tooltip is open, with the tip's text after " tip ".
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    proc line(s: string; same = false) =
      if same: igSameLine(0, -1)
      let dim = s.startsWith("Shortcut: ")
      if dim: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
      igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
      igTextUnformatted(s.cstring, nil)
      igPopTextWrapPos()
      if dim: igPopStyleColor(1)
    var rest = text
    while rest.len > 0:
      let nl = rest.find('\n')
      let row = if nl >= 0: rest[0 ..< nl] else: rest
      rest = if nl >= 0: rest[nl + 1 .. ^1] else: ""
      line(row)
    if shortcut.len > 0: line("Shortcut: " & shortcut, same = '\n' notin text)
    if not marks.isNil and markName.len > 0: marks[].mark(markName)
    igEndTooltip()

# Keeps at least deltaE 10 against the toolbar and plot backgrounds in every bundled theme.
const SelectionOutlineStrength = 0.33'f32

proc toolButton(id: string; size: float32; selected: bool; t: Theme;
    width = 0.0'f32): (bool, ImVec2_c) =
  ## A square button with hover and pressed fills and a thin outline while selected.
  ## `width`, when given, makes it that wide (`size` high). Returns whether it
  ## was clicked and its top-left corner.
  let pos = igGetCursorScreenPos()
  let w = if width > 0: width else: size
  let clicked = igInvisibleButton(id.cstring, ImVec2_c(x: w, y: size), 0)
  let selection = t.roles[rlSelection]
  let bg = if igIsItemActive(): t.roles[rlActive]
           elif igIsItemHovered(0): t.roles[rlHover]
           elif selected: selection.withAlpha(selection.a div 2)
           else: Rgba()
  let corner = ImVec2_c(x: pos.x + w, y: pos.y + size)
  let dl = igGetWindowDrawList()
  let rounding = igGetStyle().FrameRounding
  if bg.a > 0:
    ImDrawList_AddRectFilled(dl, pos, corner, u32(bg), rounding, 0)
  if selected:
    # Keep the selection visible through both interaction fills.
    let text = t.roles[rlText]
    let outline = text.withAlpha(uint8(round(text.a.float32 * SelectionOutlineStrength)))
    let scale = igGetFontSize() / t.metrics.fontSize
    ImDrawList_AddRect(dl, pos, corner, u32(outline), rounding, max(1'f32, round(scale)), 0)
  (clicked, pos)

proc iconButton*(icon, text, shortcut: string; size: float32; t: Theme;
    marks: var Marks; selected = false; tipText = ""; enabled = true; markName = "";
    badge = false; count = ""): bool =
  ## A toolbar button showing a Nerd Font `icon`, centred. `tipText` replaces
  ## the tooltip built from `text` and `shortcut`. A button that is not
  ## `enabled` is drawn dim and does not click, and its tooltip still shows.
  ## `markName` replaces the mark "tool." and `text`. `badge` draws a small
  ## warning sign at its corner (a finding the button's popover holds); it is
  ## marked `markName` and " warning". A nonempty `count` labels the top right
  ## corner. Selection adds a soft fill and a thin outline around the usual glyph and count.
  if not enabled: igBeginDisabled(true)
  let (clicked, pos) = toolButton("##" & text, size, selected, t)
  if not enabled: igEndDisabled()
  let mark = if markName.len > 0: markName else: "tool." & text
  marks.mark(mark)
  # Codicons sit small in their em box: draw them at two thirds of the button
  let (font, px) = (igGetFont(), round(size * 0.68))
  let ts = ImFont_CalcTextSizeA(font, px, high(float32), 0, icon.cstring, nil, nil)
  let col = if not enabled: t.roles[rlTextDim] else: t.roles[rlText]
  ImDrawList_AddText_FontPtr(igGetWindowDrawList(), font, px,
    ImVec2_c(x: round(pos.x + (size - ts.x) / 2), y: round(pos.y + (size - ts.y) / 2)),
    u32(col), icon.cstring, nil, 0, nil)
  if badge:
    let bpx = round(size * 0.46)
    let bs = ImFont_CalcTextSizeA(font, bpx, high(float32), 0, IconWarning.cstring, nil, nil)
    let at = ImVec2_c(x: round(pos.x + size - bs.x), y: round(pos.y))
    ImDrawList_AddText_FontPtr(igGetWindowDrawList(), font, bpx, at,
      u32(t.roles[rlWarning]), IconWarning.cstring, nil, 0, nil)
    marks.markRect(mark & " warning", at, ImVec2_c(x: at.x + bs.x, y: at.y + bs.y))
  if count.len > 0:
    let bpx = round(size * 0.43)
    let bs = ImFont_CalcTextSizeA(font, bpx, high(float32), 0, count.cstring, nil, nil)
    let at = ImVec2_c(x: pos.x + size - bs.x, y: pos.y)
    let corner = ImVec2_c(x: pos.x + size, y: pos.y + bs.y)
    ImDrawList_AddRectFilled(igGetWindowDrawList(), at, corner, u32(t.roles[rlBar]), 2, 0)
    ImDrawList_AddText_FontPtr(igGetWindowDrawList(), font, bpx, at,
      u32(col), count.cstring, nil, 0, nil)
    marks.markRect("count." & text & "." & count, at, corner)
  let tip = if tipText.len > 0: tipText else: text
  let tipMark = if markName.len == 0: ""
                else: markName & " tip" & (if tip.len > 0: " " & tip.replace("\n", " | ") else: "")
  tooltip(tip, shortcut, t, addr marks, tipMark)
  clicked

proc wordButton*(text: string; size: float32; t: Theme; marks: var Marks; markName: string;
    selected = false; enabled = true; tipText = ""): bool =
  ## A button `size` high showing the word `text`, for a row of icon buttons: it has a push
  ## button's frame, and the icon buttons' fill and outline while `selected`. One that is not
  ## `enabled` is drawn dim and does not click, and its tooltip still shows. Marked `markName`.
  let style = igGetStyle()
  let pos = igGetCursorScreenPos()
  let ts = igCalcTextSize(text.cstring, nil, false, -1)
  let width = round(ts.x + 2 * style.FramePadding.x)
  let dl = igGetWindowDrawList()
  ImDrawList_AddRectFilled(dl, pos, ImVec2_c(x: pos.x + width, y: pos.y + size),
    igGetColorU32_Col(ImGui_Col_Button.cint, 1), style.FrameRounding, 0)
  if not enabled: igBeginDisabled(true)
  result = toolButton("##" & text, size, selected, t, width)[0]
  if not enabled: igEndDisabled()
  marks.mark(markName)
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: round(pos.x + (width - ts.x) / 2),
    y: round(pos.y + (size - ts.y) / 2)),
    u32(t.roles[if enabled: rlText else: rlTextDim]), text.cstring, nil)
  tooltip(tipText, "", t, addr marks, markName & " tip")

type
  ControlLine* = object
    ## A control line with the Freeze pin reserved at the right of its first row.
    left*, top*, right*, rowRight*, size*: float32

proc freezeWidth(size: float32): float32 =
  ## The Freeze pin's width: its icon's square, the word after it and a
  ## frame's padding at the end.
  let style = igGetStyle()
  round(size + style.ItemSpacing.x + igCalcTextSize(FreezeLabel, nil, false, -1).x +
    style.FramePadding.x)

proc beginControlLine*(): ControlLine =
  ## The line about to be drawn: Freeze's width is kept at its right, and
  ## `rowRight` is as far as another control on that first row may reach.
  let pos = igGetCursorScreenPos()
  let style = igGetStyle()
  let size = round(igGetFontSize() * IconScale + 2 * style.FramePadding.y)
  let right = pos.x + igGetContentRegionAvail().x
  ControlLine(left: pos.x, top: pos.y, right: right, size: size,
    rowRight: right - freezeWidth(size) - style.ItemSpacing.x)

proc fitsBefore*(line: ControlLine; width, gap: float32): bool =
  ## Whether a control of `width`, `gap` after the previous item, fits on
  ## that item's line: before the Freeze pin on the first row, else before
  ## the window's right edge.
  # (a text aligned to the frame padding starts that far down on the first row)
  let first = igGetItemRectMin().y <= line.top + igGetStyle().FramePadding.y + 1
  let edge = if first: line.rowRight else: line.right
  igGetItemRectMax().x + gap + width <= edge

proc drawFreeze*(line: ControlLine; id, tipText, mark: string; frozen: bool; t: Theme;
    marks: var Marks): bool =
  ## The pin at the right end of the first row, its icon and the word
  ## "Freeze", with a soft fill and a thin outline while `frozen` and the supplied `tipText`.
  ## Leaves the cursor at the left below the line.
  let after = igGetCursorScreenPos()
  let width = freezeWidth(line.size)
  igSetCursorScreenPos(ImVec2_c(x: line.right - width, y: line.top))
  let (clicked, pos) = toolButton("##freeze" & id, line.size, frozen, t, width)
  marks.mark(mark)
  let (font, px) = (igGetFont(), round(line.size * 0.68))
  let ts = ImFont_CalcTextSizeA(font, px, high(float32), 0, IconPin.cstring, nil, nil)
  let col = t.roles[rlText]
  ImDrawList_AddText_FontPtr(igGetWindowDrawList(), font, px,
    ImVec2_c(x: round(pos.x + (line.size - ts.x) / 2), y: round(pos.y + (line.size - ts.y) / 2)),
    u32(col), IconPin.cstring, nil, 0, nil)
  let word = igCalcTextSize(FreezeLabel, nil, false, -1)
  ImDrawList_AddText_FontPtr(igGetWindowDrawList(), font, igGetFontSize(),
    ImVec2_c(x: round(pos.x + line.size + igGetStyle().ItemSpacing.x),
      y: round(pos.y + (line.size - word.y) / 2)),
    u32(col), FreezeLabel.cstring, nil, 0, nil)
  tooltip(tipText, "", t)
  let y = max(after.y, line.top + line.size + igGetStyle().ItemSpacing.y)
  igSetCursorScreenPos(ImVec2_c(x: line.left, y: y))
  clicked

proc symbolButton*(sym: Symbol; size: float32; t: Theme; marks: var Marks;
    selected = false; note = ""; markPrefix = "tool."; turned = false): bool =
  ## A tool button showing a seismic symbol, for a plot window's own controls,
  ## `turned` with a plot whose time runs across; its mark is `markPrefix`
  ## and the symbol's name. Selection adds a soft fill and a thin outline around the symbol.
  let (clicked, pos) = toolButton("##" & $sym, size, selected, t)
  marks.mark(markPrefix & $sym)
  let inset = round(size * 0.17)
  drawSymbol(igGetWindowDrawList(), sym, ImVec2_c(x: pos.x + inset, y: pos.y + inset),
    size - 2 * inset, symbolColours(t), turned)
  tooltip($sym & note, "", t)
  clicked

const
  ButtonGap = 2'f32          ## between buttons of one group
  GroupGap = 14'f32          ## between groups, as on the Seismic strip
  DividerSide = 6.5'f32      ## the room each side of a divider between toolbar groups
  DividerShare = 0.6'f32     ## a divider's height, of the buttons'
  DividerStrength = 0.55'f32 ## a divider's opacity, of the theme's border colour

type
  ToolbarResult* = object
    ## What the toolbar asks for.
    pickedWindows*: set[AppWindow] ## window buttons picked just like their View ticks
    toggleJoin*: bool              ## Imported Survey was picked
    actions*: set[MenuAction]
    openProject*: string           ## a recent project chosen from the Project menu's list
    vendorMap*: string             ## a vendor map rule chosen there; "" for none
    backupDatabase*: bool          ## Project > Database > Backup was clicked there
    importDatabase*: bool          ## Project > Database > Import was clicked there
    projectPopup*: bool            ## the toolbar's Project menu is open this frame
    fft*: bool                     ## FFT of the Seismic window's selection
    plot*: bool                    ## a New plot view of that selection
    plotView*: AnalysisView

  ProjectBar* = object
    ## The project the toolbar's right end shows. None while `open` is false.
    open*: bool
    name*: string ## the project's name
    path*: string ## its folder
    dataFolders*: int
    surveyFiles*: int

const barFlags = ImGui_WindowFlags_NoScrollbar.cint or ImGui_WindowFlags_NoSavedSettings.cint or
  ImGui_WindowFlags_NoScrollWithMouse.cint or ImGui_WindowFlags_NoDecoration.cint

proc beginBar(name: string; dir: ImGuiDir; height: float32; t: Theme): bool =
  ## A strip along an edge of the main viewport, in the bar colour, with a
  ## border line towards the panels.
  let vp = igGetMainViewport()
  igPushStyleColor_Vec4(ImGui_Col_WindowBg.cint, vec4(t.roles[rlBar]))
  igPushStyleVar_Float(ImGui_StyleVar_WindowBorderSize.cint, 0)
  igPushStyleVar_Vec2(ImGui_StyleVar_WindowPadding.cint,
    ImVec2_c(x: igGetStyle().WindowPadding.x, y: 0))
  result = igBeginViewportSideBar(name.cstring, vp, dir, height, barFlags)
  igPopStyleVar(2)
  igPopStyleColor(1)
  if result:
    let wp = igGetWindowPos()
    let ws = igGetWindowSize()
    let y = if dir == ImGui_Dir_Down: wp.y + 0.5 else: wp.y + ws.y - 0.5
    ImDrawList_AddLine(igGetWindowDrawList(), ImVec2_c(x: wp.x, y: y),
      ImVec2_c(x: wp.x + ws.x, y: y), u32(t.roles[rlBorder]), 1)

const
  Ellipsis = "…"
  NoProject = "No project"
  OpenOrCreate = "Open or create a project"
  ProjectPopup = "##projectmenu"

proc shortenMiddle(text: string; maxWidth: float32): string =
  ## `text` fitting `maxWidth`, cut in the middle with an ellipsis. "" when
  ## even the ellipsis does not fit.
  if text.len == 0 or maxWidth <= 0: return ""
  if igCalcTextSize(text.cstring, nil, false, -1).x <= maxWidth: return text
  if igCalcTextSize(Ellipsis.cstring, nil, false, -1).x > maxWidth: return ""
  let rs = text.toRunes
  var lo = 0
  var hi = rs.len
  while lo <= hi:
    let keep = (lo + hi) div 2
    let left = keep div 2
    let right = keep - left
    var candidate = $rs[0 ..< left]
    candidate.add Ellipsis
    if right > 0: candidate.add $rs[rs.len - right .. ^1]
    if igCalcTextSize(candidate.cstring, nil, false, -1).x <= maxWidth:
      result = candidate
      lo = keep + 1
    else:
      hi = keep - 1

proc drawGlyph(icon: string; box: ImVec2_c; size: float32; col: Rgba) =
  let (font, px) = (igGetFont(), round(size * 0.68))
  let ts = ImFont_CalcTextSizeA(font, px, high(float32), 0, icon.cstring, nil, nil)
  ImDrawList_AddText_FontPtr(igGetWindowDrawList(), font, px,
    ImVec2_c(x: round(box.x + (size - ts.x) / 2), y: round(box.y + (size - ts.y) / 2)),
    u32(col), icon.cstring, nil, 0, nil)

func shownName(p: ProjectBar): string =
  ## The name on the button: the project's, or its folder's. There is no unsaved
  ## mark: a project is written as it changes, and neither the title nor the menus mark that.
  if not p.open: return ""
  result = if p.name.len > 0: p.name else: lastPart(p.path)

func holdings(p: ProjectBar): string =
  ## What the project holds, in one line, from counts the state already has.
  let files = $p.surveyFiles & (if p.surveyFiles == 1: " survey file" else: " survey files")
  let folders = $p.dataFolders & (if p.dataFolders == 1: " data folder" else: " data folders")
  files & ", " & folders

func projectTip(p: ProjectBar): string =
  if not p.open: OpenOrCreate else: p.path & "\n" & holdings(p)

proc drawProjectButton(p: ProjectBar; size: float32; t: Theme; marks: var Marks;
    input: MenuInput; res: var ToolbarResult) =
  ## The right end of the toolbar: the project, or dim "No project". A click
  ## opens the Project menu's items and the button stays outlined while open.
  ## A long name is shortened in the middle. At the narrowest the icon stays
  ## and the name goes. Never wider than the
  ## room left after the other buttons, so it neither moves nor covers them.
  igSameLine(0, GroupGap)
  let room = igGetContentRegionAvail().x
  if room < 8: return
  let style = igGetStyle()
  let (gap, pad) = (style.ItemSpacing.x, style.FramePadding.x)
  var label = ""
  var iconOnly = false
  if not p.open:
    let full = igCalcTextSize(NoProject.cstring, nil, false, -1).x + 2 * pad
    if full <= room: label = NoProject
    else:
      label = shortenMiddle(NoProject, room - 2 * pad)
      if label.len == 0: return
  else:
    let name = shownName(p)
    let textRoom = room - size - gap - pad
    let least = igCalcTextSize(Ellipsis.cstring, nil, false, -1).x + 8
    if textRoom < least: iconOnly = true
    else:
      label = shortenMiddle(name, textRoom)
      if label.len == 0 or label == Ellipsis:
        iconOnly = true
        label = ""
  let textW = if label.len == 0: 0'f32
              else: igCalcTextSize(label.cstring, nil, false, -1).x
  var width = if not p.open: textW + 2 * pad
              elif iconOnly: size
              else: size + gap + textW + pad
  if width > room: width = room
  if room > width: igSetCursorPosX(igGetCursorPosX() + room - width)
  let popup = igIsPopupOpen_Str(ProjectPopup, 0)
  let (clicked, pos) = toolButton("##projectbar", size, popup, t, width)
  marks.mark("tool.project")
  if label.len > 0: marks.mark("tool.project.label:" & label)
  let col = if p.open: t.roles[rlText] else: t.roles[rlTextDim]
  if p.open: drawGlyph(IconProject, pos, size, col)
  if label.len > 0:
    let ts = igCalcTextSize(label.cstring, nil, false, -1)
    let x = if p.open: pos.x + size + gap else: pos.x + (width - ts.x) / 2
    let y = round(pos.y + (size - ts.y) / 2)
    ImDrawList_AddText_FontPtr(igGetWindowDrawList(), igGetFont(), igGetFontSize(),
      ImVec2_c(x: round(x), y: y), u32(col), label.cstring, nil, 0, nil)
    marks.markRect("tool.project.name", ImVec2_c(x: round(x), y: y),
      ImVec2_c(x: round(x) + ts.x, y: y + ts.y))
  let tip = projectTip(p)
  let corner = igGetItemRectMax()
  tooltip(tip, "", t, addr marks, "tool.project.tip:" & tip)
  if clicked: igOpenPopup_Str(ProjectPopup, 0)
  igSetNextWindowPos(ImVec2_c(x: corner.x, y: corner.y), ImGui_Cond_Appearing.cint,
    ImVec2_c(x: 1, y: 0))
  if igBeginPopup(ProjectPopup, 0):
    res.projectPopup = true
    let asked = drawProjectItems(input, marks)
    res.actions.incl asked.actions
    if asked.openProject.len > 0: res.openProject = asked.openProject
    if asked.vendorMap.len > 0: res.vendorMap = asked.vendorMap
    if asked.backupDatabase: res.backupDatabase = true
    if asked.importDatabase: res.importDatabase = true
    igEndPopup()

proc dividerSize(t: Theme): tuple[side, width: float32] =
  let scale = igGetFontSize() / t.metrics.fontSize
  result = (round(DividerSide * scale), max(1'f32, round(scale)))

proc groupDivider(t: Theme; size: float32) =
  ## The quiet line between two toolbar groups: one logical pixel wide, 60 %
  ## of the buttons' height, centred on them, in the theme's border colour at
  ## reduced strength, with the same room either side. The next button follows
  ## on the same row.
  let (side, width) = dividerSize(t)
  igSameLine(0, side)
  let pos = igGetCursorScreenPos()
  igDummy(ImVec2_c(x: width, y: size))
  var col = t.roles[rlBorder]
  col.a = uint8(round(float32(col.a) * DividerStrength))
  let inset = round(size * (1 - DividerShare) / 2)
  ImDrawList_AddRectFilled(igGetWindowDrawList(), ImVec2_c(x: pos.x, y: pos.y + inset),
    ImVec2_c(x: pos.x + width, y: pos.y + size - inset), u32(col), 0, 0)
  igSameLine(0, side)

type
  ToolKind = enum tkWindow, tkSurvey, tkArchive
  WindowTool = object
    name, icon, count: string
    selected: bool
    case kind: ToolKind
    of tkWindow: window: AppWindow
    of tkSurvey, tkArchive: discard

func describe(w: AppWindow; input: MenuInput; count = ""): WindowTool =
  WindowTool(kind: tkWindow, window: w, name: WindowNames[w], icon: windowIcons[w],
    selected: w in input.shown, count: count)

proc pick(res: var ToolbarResult; tool: WindowTool) =
  case tool.kind
  of tkWindow: res.pickedWindows.incl tool.window
  of tkSurvey: res.toggleJoin = true
  of tkArchive: res.actions.incl maReferenceArchive

proc drawWindowTools(t: Theme; size: float32; marks: var Marks; input: MenuInput;
    res: var ToolbarResult) =
  const Popup = "##moreWindows"
  let tools = [
    describe(awFiles, input), describe(awRecords, input), describe(awMap, input),
    describe(awHeaders, input), describe(awSpectrum, input), describe(awAux, input),
    describe(awMessages, input), describe(awJobs, input, $input.jobsRunning),
    describe(awShotLog, input),
    WindowTool(kind: tkSurvey, name: "Imported Survey", icon: IconSurvey,
      selected: input.joinShown),
    describe(awRules, input),
    WindowTool(kind: tkArchive, name: "Reference archive", icon: menuIcon(maReferenceArchive),
      selected: input.archiveShown),
    describe(awMissing, input), describe(awQuality, input), describe(awVibFolder, input)]
  groupDivider(t, size)
  # Keep room for a short project name, independent of the current project.
  let room = igGetContentRegionAvail().x - GroupGap - max(3 * size,
    igCalcTextSize(NoProject.cstring, nil, false, -1).x + 2 * igGetStyle().FramePadding.x)
  let (side, width) = dividerSize(t)
  let step = size + ButtonGap
  let extra = 2 * side + width - ButtonGap
  const FirstGrid = 8
  var visible = tools.len
  if visible.float32 * step - ButtonGap + extra > room:
    # The last slot is the popup. Only count the divider if a grid fits.
    let slots = max(0, int((room - size) / step))
    visible = max(min(slots, FirstGrid), int((room - size - extra) / step))
  for i in 0..<visible:
    case i
    of 0: discard
    of FirstGrid: groupDivider(t, size)
    else: igSameLine(0, ButtonGap)
    let tool = tools[i]
    if iconButton(tool.icon, tool.name, "", size, t, marks, selected = tool.selected,
        count = tool.count):
      res.pick(tool)
  if visible < tools.len:
    if visible > 0: igSameLine(0, ButtonGap)
    if iconButton("»", "More windows", "", size, t, marks):
      igOpenPopup_Str(Popup, 0)
    if igBeginPopup(Popup, 0):
      for i in visible..<tools.len:
        let tool = tools[i]
        let label = tool.icon & "  " & tool.name & "  " & tool.count
        if igMenuItem_Bool(label.cstring, nil, tool.selected, true):
          res.pick(tool)
        marks.mark("overflow." & tool.name)
      igEndPopup()

proc drawToolbar*(t: Theme; marks: var Marks; input: MenuInput;
    project: ProjectBar): ToolbarResult =
  ## The icon toolbar under the menu bar: opening files and folders, undo and
  ## redo, plots of the Seismic selection, Compare, and the View windows except Seismic.
  ## Soft button fills follow the View ticks. Jobs counts running and queued work.
  ## Extra windows go in the » popup to leave room at the right for
  ## the project that is open (or "No project"). A click on the project
  ## opens the Project menu's items. Plot buttons are greyed only while
  ## no file is open (`input.canPlot`): with no trace selected they open a window that
  ## says what to click. Compare can open without a file and is lit while open.
  let style = igGetStyle()
  let size = round(igGetFontSize() * IconScale + 2 * style.FramePadding.y + 2)
  let height = size + 2 * round(style.FramePadding.y)
  if beginBar("##toolbar", ImGuiDir_Up, height, t):
    marks.markWindow("toolbar")
    igSetCursorPosY(round((height - size) / 2))
    if iconButton(IconOpenFile, "Open file", shortcutName(maOpenFile), size, t, marks,
        tipText = menuLabel(maOpenFile)):
      result.actions.incl maOpenFile
    igSameLine(0, ButtonGap)
    if iconButton(IconOpenFolder, "Open folder", shortcutName(maOpenFolder), size, t, marks,
        tipText = menuLabel(maOpenFolder)):
      result.actions.incl maOpenFolder
    let plotsOn = input.canPlot
    igSameLine(0, ButtonGap)
    if iconButton(IconRefresh, "Reopen with options", "", size, t, marks,
        tipText = menuLabel(maReopen), enabled = input.canClose and input.canReopen):
      result.actions.incl maReopen
    igSameLine(0, ButtonGap)
    let closeTip =
      if input.canClose: "Close the file the plot window shows" else: "Close: no file is open"
    if iconButton(IconClose, "Close file", shortcutName(maClose), size, t, marks,
        tipText = closeTip, enabled = input.canClose):
      result.actions.incl maClose
    groupDivider(t, size)
    if iconButton(IconUndo, "Undo", shortcutName(maUndo), size, t, marks,
        tipText = (if input.editsWait.len > 0: input.editsWait
      elif input.undo.len > 0: "Undo " & input.undo else: menuLabel(maUndo)),
        enabled = input.undo.len > 0 and input.editsWait.len == 0, markName = "tool.Undo"):
      result.actions.incl maUndo
    igSameLine(0, ButtonGap)
    if iconButton(IconRedo, "Redo", redoShortcut(), size, t, marks,
        tipText = (if input.editsWait.len > 0: input.editsWait
      elif input.redo.len > 0: "Redo " & input.redo else: menuLabel(maRedo)),
        enabled = input.redo.len > 0 and input.editsWait.len == 0, markName = "tool.Redo"):
      result.actions.incl maRedo
    groupDivider(t, size)
    for i, e in PlotEntries:
      if i > 0: igSameLine(0, ButtonGap)
      # the shortcut is in the tip's text, so it is not appended again
      if iconButton(e.icon, e.name, "", size, t, marks, enabled = plotsOn,
          tipText = e.tip(plotsOn)):
        if e.fft: result.fft = true
        else: (result.plot, result.plotView) = (true, e.view)
    igSameLine(0, ButtonGap)
    let compare = menuLabel(maCompare)
    if iconButton(menuIcon(maCompare), compare, "", size, t, marks,
        selected = input.compareShown,
        tipText = compare & "\nOverlay two traces, from one file or from two, for QC"):
      result.actions.incl maCompare
    drawWindowTools(t, size, marks, input, result)
    drawProjectButton(project, size, t, marks, input, result)
  igEnd()

func valueChars(f: ReadoutField): int =
  ## The room a field's value takes at least, in characters, so the bar
  ## does not jump as the cursor moves.
  case f
  of rfTime: 10
  of rfTrace, rfSample, rfRecord, rfEnsemble: 6
  of rfChannel, rfInline, rfCrossline: 5
  of rfReceiver, rfSource: 12
  of rfOffset, rfSourceZ, rfReceiverZ: 8
  of rfAmplitude, rfRawAmplitude: 9
  of rfShotTime, rfCursorUtc: 23
  of rfSourceXY, rfReceiverXY, rfMidpointXY: 21
  of rfComponent: 2
  of rfStatus: 9
  of rfTraceId: 34
  of rfChannelSet: 24

proc readoutField(fonts: Fonts; f: ReadoutField; value: string; t: Theme;
    marks: var Marks; joined, ownStart: bool; rawTip: string) =
  ## One field of the readout: its caption, dim, then its value in mono,
  ## given room for `valueChars`; a value a geometry join gave (`joined`) in
  ## the accent colour.
  igSameLine(0, -1)
  igBeginGroup()
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  let name = caption(f, ownStart)
  igTextUnformatted(name.cstring, nil)
  igPopStyleColor(1)
  igSameLine(0, 6)
  fonts.withFont(frMono, 0):
    let room = igCalcTextSize(repeat('0', valueChars(f)).cstring, nil, false, -1).x
    if joined: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
    igTextUnformatted(value.cstring, nil)
    if joined: igPopStyleColor(1)
    let used = igGetItemRectSize().x
    if used < room:
      igSameLine(0, 0)
      igDummy(ImVec2_c(x: room - used, y: 1))
  igEndGroup()
  marks.mark("status." & $f)
  marks.mark("status." & $f & ".caption:" & name)
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    if f == rfRawAmplitude and rawTip.len > 0: igTextUnformatted(rawTip.cstring, nil)
    igTextUnformatted(($f & (if f == rfAmplitude: ", as displayed (after processing and " &
      "gain)" else: "") & (if joined: ", from the survey, not the trace header"
      else: "") & ". Right-click the bar to choose the fields.").cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
  igSameLine(0, 16)

proc drawReadoutMenu(fields: openArray[ReadoutField]; amplitude: AmplitudeIn;
    res: var StatusOutput) =
  ## The status bar's menu: which fields it shows, and in what order.
  igSeparatorText("Status bar fields")
  var chosen = @fields
  var changed = false
  for i, f in fields:
    igPushID_Int(cint(ord(f)))
    var on = true
    if igCheckbox("##on", addr on):
      chosen.delete(chosen.find(f))
      changed = true
    igSameLine(0, -1)
    igBeginDisabled(i == 0)
    if igArrowButton("##up", ImGui_Dir_Up) and not changed:
      swap(chosen[i], chosen[i - 1])
      changed = true
    igEndDisabled()
    igSameLine(0, 2)
    igBeginDisabled(i == fields.high)
    if igArrowButton("##down", ImGui_Dir_Down) and not changed:
      swap(chosen[i], chosen[i + 1])
      changed = true
    igEndDisabled()
    igSameLine(0, -1)
    igTextUnformatted(($f).cstring, nil)
    igPopID()
  igSeparator()
  if igBeginMenu("Add a field", fields.len < ReadoutField.high.ord + 1):
    for f in ReadoutField:
      if f notin fields and igMenuItem_Bool(($f).cstring, nil, false, true):
        chosen.add f
        changed = true
    igEndMenu()
  if igButton("Restore the defaults", ImVec2_c(x: 0, y: 0)):
    chosen = @DefaultReadout
    changed = true
  igSeparatorText("Raw amplitude in")
  for a in AmplitudeIn:
    if igMenuItem_Bool(($a).capitalizeAscii.cstring, nil, a == amplitude, true) and
        a != amplitude:
      res.choseAmplitude = true
      res.amplitude = a
  if changed:
    res.chose = true
    res.fields = chosen

proc fitted(text: string; room: float32): string =
  ## `text` cut with "..." to fit `room` pixels.
  result = text
  var n = text.runeLen
  let w = igCalcTextSize(text.cstring, nil, false, -1).x
  if w > room and n > 0:
    n = max(1, int(n.float32 * room / w))
    result = elide(text, n)
    while n > 1 and igCalcTextSize(result.cstring, nil, false, -1).x > room:
      dec n
      result = elide(text, n)

proc jobField(job: JobStatus; t: Theme; marks: var Marks; res: var StatusOutput) =
  ## The running job. Every part has a fixed place and size whatever the
  ## words: Cancel first (its place is kept, empty, for a job that cannot be
  ## cancelled), the progress bar, the percentage in a cell of its own, then
  ## the label in a cell of fixed width, cut to it. Clicking the bar or the
  ## words asks for the Jobs window.
  igSameLine(0, -1)
  if job.job != NoJob:
    let style = igGetStyle()
    let fs = igGetFontSize()
    let barW = round(fs * 22)
    let height = fs + 2 * round(style.FramePadding.y / 2)
    let cancelW = round(igCalcTextSize((IconStop & " Cancel").cstring, nil, false, -1).x +
      2 * style.FramePadding.x + 8)
    let pctW = round(igCalcTextSize("100 %".cstring, nil, false, -1).x)
    let labelW = round(fs * 30)
    let x0 = igGetCursorPosX()
    igPushStyleVar_Vec2(ImGui_StyleVar_FramePadding.cint,
      ImVec2_c(x: style.FramePadding.x, y: round(style.FramePadding.y / 2)))
    if job.cancellable:
      igBeginDisabled(job.cancelling)
      if igButton((IconStop & " Cancel##job").cstring, ImVec2_c(x: cancelW, y: height)):
        res.cancel = job.job
      igEndDisabled()
      marks.mark("status.cancel")
      tooltip("Ask this job to stop", "", t)
    else:
      igDummy(ImVec2_c(x: cancelW, y: height))
    igSameLine(x0 + cancelW + 6, 0)
    # A negative fraction draws ImGui's moving "busy" bar: progress unknown.
    let fraction = if job.fraction >= 0: job.fraction else: -float32(igGetTime())
    igProgressBar(fraction, ImVec2_c(x: barW, y: height), "")
    marks.mark("status.progress")
    if igIsItemClicked(0): res.showJobs = true
    if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
      igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
      igTextUnformatted(job.text.cstring, nil)
      igTextDisabled("Click for the Jobs window")
      igPopTextWrapPos()
      igEndTooltip()
    igPopStyleVar(1)
    let pctX = x0 + cancelW + 6 + barW + 6
    igSameLine(pctX, 0)
    if job.percent.len > 0:
      let w = igCalcTextSize(job.percent.cstring, nil, false, -1).x
      igSetCursorPosX(pctX + pctW - w)
      igTextUnformatted(job.percent.cstring, nil)
    else:
      igDummy(ImVec2_c(x: pctW, y: height))
    let labelX = pctX + pctW + 6
    igSameLine(labelX, 0)
    # The label beside the bar, so a long title never hides the bar itself.
    igTextUnformatted(job.label.fitted(labelW).cstring, nil)
    marks.mark("status.job")
    if igIsItemClicked(0): res.showJobs = true
    if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
      igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
      igTextUnformatted(job.text.cstring, nil)
      igPopTextWrapPos()
      igEndTooltip()
    igSameLine(labelX + labelW, 12)
  let others = job.others
  if others.len > 0:
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igTextUnformatted(others.cstring, nil)
    igPopStyleColor(1)
    marks.mark("status.others")
    if igIsItemClicked(0): res.showJobs = true
  igSameLine(0, 18)

func signText*(a: AgentSign): string =
  ## The sign's words: what an agent asked last while one is connected and
  ## a few seconds after ("agent: state"), else that agent control is on.
  let who = if a.clients > 1: $a.clients & " agents" else: "agent"
  let words = if (a.clients > 0 or a.lingering) and a.lastCall.len > 0: who & ": " & a.lastCall
              elif a.clients > 0: who & " connected"
              else: "agents: on"
  IconAgent & " " & words

func signColour*(a: AgentSign; t: Theme): Rgba =
  ## The sign's colour: the warning colour while an agent is connected (it
  ## may change what is shown), halfway to dim while its last call lingers,
  ## dim else.
  if a.clients > 0: t.roles[rlWarning]
  elif a.lingering: mix(t.roles[rlWarning], t.roles[rlTextDim], 0.5)
  else: t.roles[rlTextDim]

proc agentField(a: AgentSign; t: Theme; marks: var Marks; res: var StatusOutput) =
  ## The sign that agent control is on (`signText`, `signColour`).
  igSameLine(0, -1)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(a.signColour(t)))
  igTextUnformatted(a.signText.cstring, nil)
  igPopStyleColor(1)
  marks.mark("status.agent")
  if a.clients > 0: marks.mark("status.agent connected")
  elif a.lingering: marks.mark("status.agent lingering")
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(("Agent control is on: MCP clients connect through\n" & a.socket).cstring,
      nil)
    if a.names.len > 0:
      igTextUnformatted(("Connected: " & a.names.join(", ")).cstring, nil)
    igTextDisabled("Tools > Agent control turns it off. " &
      "See the Agent control guide (docs/agent-control.md).")
    igPopTextWrapPos()
    igEndTooltip()
  igSameLine(0, 8)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextUnformatted(levelChip(a.level, a.asks).cstring, nil)
  igPopStyleColor(1)
  marks.mark("status.agent level")
  if a.asks > 0: marks.mark("status.agent ask")
  if igIsItemClicked(0): res.openAgent = true
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(ChipTip.cstring, nil)
    igPopTextWrapPos()
    igEndTooltip()
  igSameLine(0, 16)

type StatusNote = object
  name, text: string
    ## The mark's name and the preferred label.
  fallback, tip: string
    ## An optional shorter label and the full readout.
  colour: Rgba
  keep: float32

func shares(wants: openArray[float32]; room: float32): seq[float32] =
  ## The widths of notes that want `wants` in `room`: a short one keeps its
  ## width, the long ones split what it leaves evenly.
  var order: seq[(float32, int)] = @[]
  for i, want in wants: order.add (want, i)
  order.sort()
  result = newSeq[float32](wants.len)
  var left = max(0'f32, room)
  for n, (want, i) in order:
    result[i] = min(want, left / float32(wants.len - n))
    left -= result[i]

proc errorWants(error: ErrorLine; t: Theme): tuple[icon, more: string; width: float32] =
  ## The parts beside an error's words, and the width the whole line wants.
  result.icon = IconError
  result.more = if error.more > 0: "+" & $error.more else: ""
  result.width = textWidth(result.icon) + 6 + textWidth(error.text.replace('\n', ' ')) +
    (if result.more.len > 0: 6 + textWidth(result.more) else: 0)

proc errorField(error: ErrorLine; width: float32; t: Theme; marks: var Marks;
    res: var StatusOutput) =
  ## The unseen error's line, `width` wide at most: the icon, the words cut at
  ## their end, and "+N" for the others. The whole of the words on hover.
  let parts = errorWants(error, t)
  let room = width - textWidth(parts.icon) - 6 -
    (if parts.more.len > 0: 6 + textWidth(parts.more) else: 0'f32)
  let shown = shortenEnd(error.text.replace('\n', ' '), room)
  igBeginGroup()
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlError]))
  igTextUnformatted(parts.icon.cstring, nil)
  igPopStyleColor(1)
  igSameLine(0, 6)
  igTextUnformatted(shown.cstring, nil)
  if parts.more.len > 0:
    igSameLine(0, 6)
    igTextUnformatted(parts.more.cstring, nil)
  igEndGroup()
  marks.mark("status.error")
  marks.mark("status.error.label:" & shown)
  if parts.more.len > 0: marks.mark("status.error.more:" & parts.more)
  if igIsItemClicked(0): res.showErrors = true
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
    igTextUnformatted(error.text.cstring, nil)
    marks.mark("status.error.tip:" & error.text)
    igPopTextWrapPos()
    igEndTooltip()

proc noteFields(notes: openArray[StatusNote]; edge, keep: float32; marks: var Marks) =
  ## Gives each note its reserved width before sharing the room up to `edge`.
  ## A shortened note ends in an ellipsis and shows whole on hover.
  const Gap = 16'f32
  var wants: seq[float32] = @[]
  for note in notes: wants.add textWidth(note.text) - note.keep
  let room = edge - igGetCursorPosX() - Gap * float32(max(0, notes.len - 1))
  let widths = shares(wants, room - keep)
  for i, note in notes:
    let width = note.keep + widths[i]
    let label = if note.fallback.len > 0 and width < wants[i] + note.keep:
        note.fallback
      else: note.text
    let shown = shortenEnd(label, width)
    let tip = if note.tip.len > 0: note.tip else: note.text
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(note.colour))
    igTextUnformatted(shown.cstring, nil)
    igPopStyleColor(1)
    marks.mark(note.name)
    marks.mark(note.name & ".label:" & shown)
    if shown != tip and igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and
        igBeginItemTooltip():
      igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
      igTextUnformatted(tip.cstring, nil)
      marks.mark(note.name & ".tip:" & tip)
      igPopTextWrapPos()
      igEndTooltip()
    igSameLine(0, Gap)

proc drawStatusBar*(fonts: Fonts; t: Theme; info: ChromeInfo; job: JobStatus;
    fields: openArray[ReadoutField]; at: Pick; marks: var Marks;
    mapCursor = ""; linkNote = ""; profileNote = ""; amplitude = aiCounts;
    refusal = ""; error = ErrorLine(); fieldsWidth = 0'f32): StatusOutput =
  ## The status strip along the bottom of the main window: the sign that
  ## agent control is on (`info.agent`), the running job, then the readout
  ## of `fields` at `at` (blank where a value is not known),
  ## or, with the pointer over the map, its coordinates (`mapCursor`); why
  ## the hover lights nothing up in the other view (`linkNote`); a sentence
  ## when the vibrator QC profile was stored (`profileNote`); a project-open
  ## warning or refusal (`refusal`) with a button that closes that line; the
  ## theme and the scale on the right, always in view: the
  ## sentences before them are cut with an ellipsis to the room left (the
  ## whole one on hover), and what else is too long is clipped there. An unseen
  ## `error` stands left of the theme, in the room the fields and notes leave;
  ## where they leave too little it keeps a share and they are cut before it.
  ## The hand-pick time keeps room at the start of its first-break note. A hand-picking
  ## refusal takes priority, with the time beside it if it fits and on hover otherwise.
  ## `fieldsWidth` is what the last call returned. A right click on the bar
  ## opens the menu that chooses the fields.
  result = StatusOutput(cancel: NoJob)
  let style = igGetStyle()
  let height = round(igGetFontSize() + 2 * style.FramePadding.y + 2)
  let firstLine = refusal.find('\n')
  let cause = if firstLine < 0: refusal else: refusal.substr(0, firstLine - 1)
  let closeWidth = igCalcTextSize(IconClose.cstring, nil, false, -1).x + 2 * style.FramePadding.x
  let wrapWidth = max(1'f32, igGetMainViewport().Size.x - 2 * style.WindowPadding.x -
    style.ItemSpacing.x - closeWidth)
  let warningHeight = if cause.len > 0:
      igCalcTextSize(cause.cstring, nil, false, wrapWidth).y + style.ItemSpacing.y
    else: 0'f32
  if beginBar("##statusbar", ImGui_Dir_Down, height + warningHeight, t):
    marks.markWindow("statusbar")
    let top = round((height - igGetFontSize()) / 2)
    if cause.len > 0:
      igSetCursorPosY(top)
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igPushTextWrapPos(igGetCursorPosX() + wrapWidth)
      igTextUnformatted(cause.cstring, nil)
      igPopTextWrapPos()
      igPopStyleColor(1)
      marks.mark("status.refusal")
      marks.mark("status.refusal.label:" & cause)
      if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
        igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
        igTextUnformatted(refusal.cstring, nil)
        marks.mark("status.refusal.tip:" & refusal)
        igPopTextWrapPos()
        igEndTooltip()
      # at the end of the sentence's last line; a small button is one line high
      igSameLine(0, -1)
      igSetCursorPosY(top + warningHeight - style.ItemSpacing.y - igGetFontSize())
      if igSmallButton((IconClose & "##refusal").cstring): result.closeRefusal = true
      marks.mark("status.refusal.close")
      if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and igBeginItemTooltip():
        igPushTextWrapPos(igGetCursorPosX() + igGetFontSize() * TipWidth)
        igTextUnformatted("Close this line (Messages keeps the sentence)", nil)
        igPopTextWrapPos()
        igEndTooltip()
    igSetCursorPosY(top + warningHeight)
    let right = info.themeName & "   " & $int(round(info.scale * 100)) & " %"
    let left = igGetCursorPosX()
    let rightX = left + igGetContentRegionAvail().x - textWidth(right)
    var edge = rightX - 16 # where the fields and notes end
    var firstBreak = StatusNote(name: "status.firstbreak", text: at.breaks,
      colour: t.roles[rlText])
    if mapCursor.len == 0 and at.handBreak.len > 0:
      if at.handRefusal.len > 0:
        firstBreak.text = at.handBreak & "  " & at.handRefusal
        firstBreak.fallback = at.handRefusal
        firstBreak.tip = at.breaks
        firstBreak.keep = min(textWidth(at.handRefusal), max(0'f32, edge - left))
      else:
        firstBreak.keep = min(textWidth(at.handBreak & Ellipsis), textWidth(at.breaks))
    let breakWidth = firstBreak.keep
    var errorX, errorWidth = 0'f32
    if error.text.len > 0:
      # After reserving the first-break note's minimum, give the error its share.
      let least = 24 * igGetFontSize()
      let reserve = if breakWidth > 0: breakWidth + 16 else: 0'f32
      let room = max(0'f32, edge - left - reserve)
      errorWidth = min(errorWants(error, t).width,
        min(room, max(least, edge - fieldsWidth - 16)))
      errorX = edge - errorWidth
      edge = errorX - 16
    let (barPos, barSize) = (igGetWindowPos(), igGetWindowSize())
    # Even when the job and readout fill the line, the first-break note may need room.
    let fieldsEdge = max(left, edge - breakWidth)
    let clipEdge = max(left, fieldsEdge - (if breakWidth > 0: 8 else: 0))
    igPushClipRect(barPos, ImVec2_c(x: barPos.x + clipEdge, y: barPos.y + barSize.y), true)
    igDummy(ImVec2_c(x: 0, y: 0))
    igSameLine(0, 0) # a note stays on this line with nothing before it
    # First: whatever else the bar holds (a job, the readout, a long note),
    # the sign that agents may act is in view.
    # The job field comes before the sign, whose words change width.
    if job.shown:
      jobField(job, t, marks, result)
    if info.agent.on:
      agentField(info.agent, t, marks, result)
    if mapCursor.len > 0:
      igTextUnformatted(mapCursor.cstring, nil)
      marks.mark("status.map")
      igSameLine(0, 16)
    else:
      for f in fields:
        readoutField(fonts, f, at.text(f), t, marks, at.joined(f), at.ownStart, at.rawTip)
    var notes: seq[StatusNote] = @[]
    template add(markName, sentence: string; role: untyped) =
      if sentence.len > 0:
        notes.add StatusNote(name: markName, text: sentence, colour: t.roles[role])
    if mapCursor.len == 0:
      if at.editNote.len > 0: igSameLine(0, -1)
      add("status.edits", at.editNote, rlWarning) # whatever the fields: the trace's edits
      if at.breaks.len > 0:
        notes.insert(firstBreak, if breakWidth > 0: 0 else: notes.len)
    add("status.link", linkNote, rlTextDim)
    add("status.profile", profileNote, rlTextDim)
    result.fieldsWidth = igGetCursorPosX()
    for note in notes: result.fieldsWidth += textWidth(note.text) + 16
    igPopClipRect()
    igPushClipRect(barPos, ImVec2_c(x: barPos.x + edge, y: barPos.y + barSize.y), true)
    igSetCursorPosX(min(igGetCursorPosX(), fieldsEdge))
    noteFields(notes, edge, breakWidth, marks)
    igPopClipRect()
    if error.text.len > 0:
      igSetCursorPosX(errorX)
      igPushClipRect(barPos, ImVec2_c(x: barPos.x + errorX + errorWidth,
        y: barPos.y + barSize.y), true)
      errorField(error, errorWidth, t, marks, result)
      igPopClipRect()
      igSameLine(0, 0)
    igSetCursorPosX(rightX)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
    igTextUnformatted(right.cstring, nil)
    igPopStyleColor(1)
    marks.mark("status.theme")
    if igIsWindowHovered(0) and igIsMouseReleased_Nil(ImGui_MouseButton_Right.cint):
      igOpenPopup_Str(readoutMenu, 0)
    # Above the bar, inside the window: placed against the monitor, a menu
    # opened from the bottom edge would become a window of its own below it.
    igSetNextWindowPos(ImVec2_c(x: igGetIO_Nil().MousePos.x, y: igGetWindowPos().y),
      ImGui_Cond_Appearing.cint, ImVec2_c(x: 0, y: 1))
    if igBeginPopup(readoutMenu, 0):
      drawReadoutMenu(fields, amplitude, result)
      igEndPopup()
  igEnd()

# ------------------------------------------------------------- tables --

proc rightAlign*(text: string) =
  ## Moves the cursor so that `text` ends at the right of the space left.
  let w = igCalcTextSize(text.cstring, nil, false, -1).x
  let avail = igGetContentRegionAvail().x
  if avail > w:
    igSetCursorPosX(igGetCursorPosX() + avail - w)
