## The main window docks panels. View shows, hides and brings them forward.
## Window manages their layout: all put back as at a first start (`resetWindows`, in `app`), all
## brought onto the main window's screen, a window that a layout does not
## know docked beside its neighbours and shown, and the windows a layout
## puts off every screen brought back at start. The rules on screens are
## `core/screens`; this module asks SDL for the screens and moves Dear
## ImGui's windows.
##
## Which windows are hidden is part of the layout, kept in Dear ImGui's own
## text in a section of the program's own, which Dear ImGui writes and reads
## through a settings handler (`installHandler`):
##
## ```
## [viewSEG][Windows]
## Hidden=jobs,records
## Shortcuts=1
## Scale=2.0,map
## ```
##
## `Shortcuts` is whether Help > Keyboard shortcuts is open (1 or 0). A
## layout that does not say is closed. Each `Scale` line gives the UI scale that an undocked
## window's pixels are in: that of the screen it stands on, or stood on when it was closed.
## While the desktop has not told a screen's scale, a window there keeps the scale it was
## loaded with, or has none. `scaledLayout` brings a layout to the scales of now before
## Dear ImGui reads it.
##
## A layout without the windows section (a preset or older layout) shows
## every window, and so does one that does not name a window (one a later
## build added): a window is hidden only when a layout says so. The live
## spectrum panel (`OffUnlessNamed`) works while it is on screen, so a layout
## from before it came keeps it hidden until View > Windows > Spectrum shows it. The Aux
## window, Missing traces, Trace quality and Vibrator QC (`ClosedAtStart`) are
## closed unless a layout shows them, also at a first start and after Reset the
## windows. Missing traces, Trace quality, Vibrator QC and Output, the first time
## each is opened, dock as a tab beside the Seismic window.

import std/[math, options, strscans, strutils, tables]
import sdl3_nim
import imguin/cimgui
import ../../core/[geometry, screens]
from ../../core/numbertext import toFloatGuarded
from dpi import knownScale

type
  AppWindow* = enum
    ## The windows the main window docks, by
    ## the IDs their titles end with (`"###plot"`): what layouts store.
    awSeismic = "plot", awFiles = "files", awRecords = "records", awMap = "map",
    awHeaders = "headers", awJobs = "jobs", awMessages = "Messages", awSpectrum = "spectrum",
    awAux = "aux", awMissing = "missing", awQuality = "quality",
    awVibFolder = "vibfolder", awOutput = "output", awShotLog = "shotlog",
    awRules = "rules"

  ScaledPlacement = object
    points, fitted: Rect # both relative to the main viewport, in points and pixels respectively

  KeptWindow = object
    ## One section of a layout text, as far as its window's pixels go.
    name: string   # "" for a section that is no window's
    past: int      # the line after the section
    undocked: bool # neither in a dock nor a child
    outside: bool  # in a viewport of its own
    readable: bool # every pair of numbers in it is one
    place: Rect    # from the corner of its viewport
    corner: Vec2   # that viewport's place on the desktop, when `outside`

  ScaleLine = object
    ## A valid `Scale=` line of the windows section.
    index: int # of the line in the text
    name: string
    scale: float32

  WindowsUi* = object
    ## The windows' state between frames.
    hidden*: set[AppWindow] =
      {awAux, awMissing, awQuality, awVibFolder, awOutput, awShotLog, awRules}
      ## not drawn (the same set as `ClosedAtStart`)
    front: set[AppWindow]   ## brought forward when next drawn
    scaled: Table[ImGuiID, ScaledPlacement]
    refit: bool             # the next frame sees the work area left by the rescaled bars
    scales: OrderedTable[string, float32]
      # by name, the scale each undocked window's pixels were last read or written in
    unknown: set[AppWindow] ## the layout arranged last does not name them
    placeAux: bool = true
      # dock the Aux window to the right the next time it is shown with no dock
      # node (a first open, and after Reset the windows)
    placeMissing: bool = true
      # dock Missing traces beside the Seismic window the next time it is shown
      # with no dock node (a first open, and after Reset the windows)
    placeQuality: bool = true
      # dock Trace quality beside the Seismic window the next time it is shown
      # with no dock node (a first open, and after Reset the windows)
    placeVibFolder: bool = true
      # dock Vibrator QC beside the Seismic window the next time it is shown
      # with no dock node (a first open, and after Reset the windows)
    placeOutput: bool = true
      # dock Output beside the Seismic window the next time it is shown with no
      # dock node (a first open, and after Reset the windows)
    placeRules: bool = true
      # dock Trace rules beside the Seismic window the next time it is shown with no
      # dock node (a first open, and after Reset the windows)
    placeShotLog: bool = true
      # dock the Shot log beside Jobs and Messages the next time it is shown with no
      # dock node (a first open, and after Reset the windows)
    untold: bool # a window was shown, hidden or docked since `takeChange`
    shortcutsOpen*: bool ## Help > Keyboard shortcuts is open
    dockspace*: ImGuiID ## the main window's dockspace

const
  WindowNames*: array[AppWindow, string] = ["Seismic", "Files", "Records", "Map", "Headers",
    "Jobs", "Messages", "Spectrum", "Aux", "Missing traces", "Trace quality",
    "Vibrator QC", "Output", "Shot log", "Trace rules"]
    ## window names (the Seismic window's title follows
    ## what it shows: `windowTitle`)
  AlwaysShown* = {awSeismic} ## the plot: brought forward, never hidden
  OffUnlessNamed* =
    {awSpectrum, awAux, awMissing, awQuality, awVibFolder, awOutput, awShotLog, awRules}
    ## hidden when a layout does not name them (it was written before they came,
    ## or it never opened a window that stays closed until asked)
  ClosedAtStart* =
    {awAux, awMissing, awQuality, awVibFolder, awOutput, awShotLog, awRules}
    ## hidden until opened: a first start, a layout that does not say, and Reset the
    ## windows. The Aux window shows a second plot, which most work does not want;
    ## View > Grids opens the reports, Shot log and Trace rules. Importing a shot log
    ## also opens Shot log. File > Output... opens Output.
  SectionHeader = "[viewSEG][Windows]"
  neighbours: array[AppWindow, seq[AppWindow]] = [awSeismic: @[], awFiles: @[awRecords],
    awRecords: @[awFiles], awMap: @[awHeaders], awHeaders: @[awMap], awJobs: @[awMessages],
    awMessages: @[awJobs], awSpectrum: @[awMap, awHeaders], awAux: @[awSeismic],
    awMissing: @[awSeismic], awQuality: @[awSeismic], awVibFolder: @[awSeismic],
    awOutput: @[awSeismic], awShotLog: @[awMessages, awJobs, awHeaders, awSeismic],
    awRules: @[awSeismic]]
    ## where a window a layout does not know is docked (as a tab): beside
    ## the first of these that is docked, as in the default layout; else
    ## beside the plot

func hiddenSection*(hidden: set[AppWindow]): string =
  ## The layout text's section that says which windows are hidden.
  var ids: seq[string]
  for w in hidden - AlwaysShown: ids.add $w
  SectionHeader & "\nHidden=" & ids.join(",") & "\n\n"

func hiddenOf*(value: string): set[AppWindow] =
  ## The windows named in a `Hidden=` line's value (IDs, by commas); names
  ## not known (a later build's windows) and the plot are left out.
  result = {}
  for id in value.split(','):
    for w in AppWindow:
      if id.strip == $w and w notin AlwaysShown: result.incl w

func named*(text: string; w: AppWindow): bool =
  ## Whether the layout text `text` holds window `w`'s place.
  ("[Window][" & $w & "]") in text or ("[Window][###" & $w & "]") in text

func readPair(line, key: string; pair: var Vec2): bool =
  ## Reads `line`'s whole numbers "x,y" after `key`. False when they are not that the way
  ## Dear ImGui reads them (no `_` in a number), or not the 16-bit ones it keeps.
  const Kept = low(int16).int..high(int16).int
  var x, y: int
  result = false
  if '_' notin line:
    try:
      if scanf(line.substr(key.len), "$i,$i$.", x, y):
        result = x in Kept and y in Kept
        if result: pair = vec2(x.float32, y.float32)
    except ValueError:
      discard # a number too large for an int

func keptWindow(lines: openArray[string]; first: int): KeptWindow =
  ## The section of a layout text that starts at `first`.
  const windowKey = "[Window]["
  result = KeptWindow(past: first + 1, readable: true)
  var header = lines[first]
  header.stripLineEnd()
  if header.startsWith(windowKey) and header.endsWith("]"):
    result.name = header.substr(windowKey.len, header.high - 1)
  result.undocked = result.name.len > 0
  var inside = true
  while inside and result.past < lines.len:
    var line = lines[result.past]
    line.stripLineEnd()
    if line.startsWith("["):
      inside = false
    else:
      if line.startsWith("DockId=") or line.startsWith("IsChild=1"):
        result.undocked = false
      elif line.startsWith("ViewportPos="):
        result.outside = true
        result.readable = line.readPair("ViewportPos=", result.corner) and result.readable
      elif line.startsWith("Pos="): # Dear ImGui leaves out a place of 0,0
        result.readable = line.readPair("Pos=", result.place.pos) and result.readable
      elif line.startsWith("Size="):
        result.readable = line.readPair("Size=", result.place.size) and result.readable
      inc result.past

func keptScale(line: string): (string, float32) =
  ## The window a `Scale=` line names and its scale; ("", 0) for any other line, and for a
  ## scale outside 0.5 to 8.
  const key = "Scale="
  result = ("", 0'f32)
  let comma = line.find(',')
  if line.startsWith(key) and comma >= 0:
    try:
      let scale = toFloatGuarded(line.substr(key.len, comma - 1))
      if scale >= 0.5 and scale <= 8: result = (line.substr(comma + 1), scale.float32)
    except ValueError:
      discard

func scaleLine(name: string; scale: float32): string =
  "Scale=" & $scale & "," & name

func scaleLines(lines: openArray[string]): seq[ScaleLine] =
  ## The valid `Scale=` lines of the windows section.
  result = @[]
  var settings = false
  for i, text in lines:
    var line = text
    line.stripLineEnd()
    if line.startsWith("["):
      settings = line == SectionHeader
    elif settings:
      let (name, scale) = keptScale(line)
      if scale > 0: result.add ScaleLine(index: i, name: name, scale: scale)

func ending(line: string): string =
  ## The end of line that `line` holds.
  var body = line
  body.stripLineEnd()
  line.substr(body.len)

func scaledPixels(v: Vec2; ratio: float32): Vec2 =
  ## `v` times `ratio` in the whole 16-bit pixels Dear ImGui keeps.
  func pixel(a: float32): float32 =
    clamp(round(a * ratio), low(int16).float32, high(int16).float32)
  vec2(pixel(v.x), pixel(v.y))

func pairLine(key: string; pair: Vec2; before: string): string =
  ## The line "key=x,y" with the end of line of the line `before`.
  key & $pair.x.int & "," & $pair.y.int & before.ending

proc scaledLayout*(text: string; main: float32; work: Rect;
    outside: proc (place: Rect): float32): string =
  ## The layout `text` with each undocked window brought from the scale it was saved in to
  ## that of its screen: `main` for one inside the main window, what `outside` says for one
  ## at `place` on the desktop. The window keeps its size in UI points. One inside the main
  ## window keeps its place in points too and is then fitted into `work`, the main window's
  ## work area counted from its corner (no fit while `work` is empty); one outside keeps
  ## its place on the desktop. A window is left as it was when its screen's scale is not
  ## known (0) or is the saved one, when it has no valid `Scale` line, or when a Pos, Size
  ## or ViewportPos of it is no pair of whole numbers.
  var lines = text.splitLines(keepEol = true)
  let kept = scaleLines(lines)
  var saved, now: Table[string, float32]
  for k in kept: saved[k.name] = k.scale
  var first = 0
  while first < lines.len:
    let w = keptWindow(lines, first)
    let before = saved.getOrDefault(w.name)
    if w.undocked and w.readable and before > 0:
      let scale =
        if w.outside:
          outside(Rect(pos: vec2(w.place.pos.x + w.corner.x, w.place.pos.y + w.corner.y),
            size: w.place.size))
        else: main
      if scale > 0 and scale != before: # the same scale: not a pixel moves, nothing is fitted
        now[w.name] = scale
        var to = Rect(pos: scaledPixels(w.place.pos, scale / before),
          size: scaledPixels(w.place.size, scale / before))
        if not w.outside and work.size.x > 0 and work.size.y > 0: to = to.fitOnto(work)
        for i in first + 1 ..< w.past:
          # ViewportPos stays: scaled, it can be on another screen.
          if lines[i].startsWith("Pos="): lines[i] = pairLine("Pos=", to.pos, lines[i])
          elif lines[i].startsWith("Size="): lines[i] = pairLine("Size=", to.size, lines[i])
    first = w.past
  for k in kept:
    if k.name in now: lines[k.index] = scaleLine(k.name, now[k.name]) & lines[k.index].ending
  result = lines.join

# ------------------------------------------------- the settings handler --

type
  SettingsHandler* = object
    ## Dear ImGui's `ImGuiSettingsHandler` as its C++ header
    ## (imgui_internal.h) lays it out. imguin's `ImGuiSettingsHandler` lacks
    ## `CleanupFn` and is 8 bytes short, and Dear ImGui copies the whole C++
    ## struct from what it is handed.
    typeName: cstring
    typeHash: ImGuiID
    clearAllFn, readInitFn: proc (ctx: ptr ImGuiContext; h: ptr SettingsHandler) {.cdecl.}
    readOpenFn: proc (ctx: ptr ImGuiContext; h: ptr SettingsHandler;
        name: cstring): pointer {.cdecl.}
    readLineFn: proc (ctx: ptr ImGuiContext; h: ptr SettingsHandler; entry: pointer;
        line: cstring) {.cdecl.}
    applyAllFn: proc (ctx: ptr ImGuiContext; h: ptr SettingsHandler) {.cdecl.}
    writeAllFn: proc (ctx: ptr ImGuiContext; h: ptr SettingsHandler;
        buf: ptr ImGuiTextBuffer) {.cdecl.}
    cleanupFn: pointer ## nil: Dear ImGui then calls none
    userData: pointer

proc readInit(ctx: ptr ImGuiContext; h: ptr SettingsHandler) {.cdecl.} =
  # Before a layout is read: every window shown unless it says otherwise,
  # and the shortcut list closed unless the layout says it is open.
  let w = cast[ptr WindowsUi](h.userData)
  w.hidden = ClosedAtStart
  w.shortcutsOpen = false
  w.scales.clear()

proc readOpen(ctx: ptr ImGuiContext; h: ptr SettingsHandler;
    name: cstring): pointer {.cdecl.} =
  if name == "Windows": h.userData else: nil

proc readLine(ctx: ptr ImGuiContext; h: ptr SettingsHandler; entry: pointer;
    line: cstring) {.cdecl.} =
  let text = $line
  if text.startsWith("Hidden="):
    cast[ptr WindowsUi](entry).hidden = hiddenOf(text.substr("Hidden=".len))
  elif text.startsWith("Shortcuts="):
    cast[ptr WindowsUi](entry).shortcutsOpen = text.substr("Shortcuts=".len).strip == "1"
  else:
    let (name, scale) = keptScale(text)
    if scale > 0: cast[ptr WindowsUi](entry).scales[name] = scale

proc noteScales(ws: var WindowsUi; layout: string) =
  ## Has `scales` hold the undocked windows of `layout`, Dear ImGui's own text of now.
  let lines = layout.splitLines()
  var scales: OrderedTable[string, float32]
  var first = 0
  while first < lines.len:
    let w = keptWindow(lines, first)
    if w.undocked:
      var scale = ws.scales.getOrDefault(w.name)
      let win = igFindWindowByName(w.name.cstring)
      if win != nil:
        # A closed window has no viewport of its own any more, and one a layout has just
        # placed can still have its old one: those keep the scale they had. So does one on
        # a screen whose scale the desktop has not told: its pixels are still the saved ones.
        if win.Viewport != nil:
          let vp = addr win.Viewport.internal_ImGuiViewport
          if vp.ID == win.ViewportId:
            if knownScale(vp) > 0: scale = vp.DpiScale
      if scale > 0: scales[w.name] = scale
    first = w.past
  ws.scales = move(scales)

proc writeAll(ctx: ptr ImGuiContext; h: ptr SettingsHandler;
    buf: ptr ImGuiTextBuffer) {.cdecl.} =
  let w = cast[ptr WindowsUi](h.userData)
  var text = hiddenSection(w.hidden)
  if text.endsWith("\n\n"): text.setLen(text.len - 1)
  text.add "Shortcuts=" & (if w.shortcutsOpen: "1" else: "0") & "\n"
  # Dear ImGui's own handlers come first: `buf` holds every window's section by now.
  w[].noteScales($ImGuiTextBuffer_c_str(buf))
  for name, scale in w.scales: text.add scaleLine(name, scale) & "\n"
  text.add "\n"
  ImGuiTextBuffer_append(buf, text.cstring, nil)

proc installHandler*(w: var WindowsUi) =
  ## Has Dear ImGui read and write which windows are hidden, and the scale each undocked
  ## one is in, in its layout text. Both are kept in `w`, which must stay where it is until
  ## the context is destroyed. Once per Dear ImGui context, before a layout is
  ## loaded.
  var h = SettingsHandler(typeName: "viewSEG", typeHash: igImHashStr("viewSEG", 0, 0),
    readInitFn: readInit, readOpenFn: readOpen, readLineFn: readLine, writeAllFn: writeAll,
    userData: addr w)
  igAddSettingsHandler(cast[ptr ImGuiSettingsHandler](addr h)) # Dear ImGui keeps a copy

proc changed() =
  ## The layout changed: Dear ImGui says so (`WantSaveIniSettings`) a
  ## moment later, and the layout is saved.
  igMarkIniSettingsDirty_Nil()

proc changed(ws: var WindowsUi) =
  ## `changed`, by a window shown, hidden or docked: told this frame (`takeChange`).
  ws.untold = true
  changed()

proc takeChange*(ws: var WindowsUi): bool =
  ## Whether a window was shown, hidden or docked since the last call.
  result = ws.untold
  ws.untold = false

# ------------------------------------------------------- the windows --

proc windowOf(w: AppWindow): ptr ImGuiWindow =
  ## Dear ImGui's window `w`; nil before it was first drawn.
  igFindWindowByName(("###" & $w).cstring)

proc behind(w: AppWindow): bool =
  ## Whether `w` is docked as a tab that another tab hides.
  let win = windowOf(w)
  win != nil and win.DockIsActive and not win.DockTabIsVisible

var closeAsked: set[AppWindow] ## close buttons clicked this frame, not yet applied

proc askClose*(w: AppWindow) =
  ## Window `w`'s close button was clicked (`closeClicked` hides it).
  closeAsked.incl w

proc beginClosable*(w: AppWindow; title: cstring; flags: cint = 0): bool =
  ## `igBegin` for window `w` with a close button in its title bar (a docked tab too).
  ## Clicking it is asked of `closeClicked`; the caller still calls `igEnd`.
  var open = true
  result = igBegin(title, addr open, flags)
  if not open: askClose(w)

proc shows*(ws: WindowsUi; w: AppWindow): bool {.inline.} =
  ## Whether `w` is drawn.
  w notin ws.hidden

proc willShow*(ws: WindowsUi; w: AppWindow): bool =
  ## Whether a View tick on `w` shows it (hidden, always shown, or a
  ## tab behind another) rather than hiding it.
  w in ws.hidden or w in AlwaysShown or behind(w)

proc bringForward*(ws: var WindowsUi; w: AppWindow) =
  ## Shows `w` (when it was hidden) in front, with the focus, next frame.
  if w in ws.hidden:
    ws.hidden.excl w
    ws.changed()
  ws.front.incl w

proc reveal*(ws: var WindowsUi; w: AppWindow) =
  ## Shows `w` when it was hidden, without the focus: a text box being typed in keeps it.
  if w in ws.hidden:
    ws.hidden.excl w
    ws.changed()

proc hide*(ws: var WindowsUi; w: AppWindow) =
  ## Stops drawing `w`; its place in the layout is kept for when it is
  ## shown again. The plot is never hidden.
  if w notin AlwaysShown and w notin ws.hidden:
    ws.hidden.incl w
    ws.front.excl w
    ws.changed()

proc closeClicked*(ws: var WindowsUi) =
  ## Once a frame, after the windows are drawn: hides each window whose close button was
  ## clicked, as unticking a window under View does.
  let asked = closeAsked
  closeAsked = {}
  for w in asked: ws.hide(w)

proc picked*(ws: var WindowsUi; w: AppWindow) =
  ## Its View entry was clicked: a hidden window is shown in front, a
  ## tab hidden behind another is brought forward, a window in sight is
  ## hidden (the plot is brought forward).
  if w in ws.hidden or w in AlwaysShown or behind(w): ws.bringForward(w)
  else: ws.hide(w)

proc showAll*(ws: var WindowsUi) =
  ## Every window shown but the ones closed at start, none waiting to be placed (Reset the
  ## windows).
  if ws.hidden != ClosedAtStart: ws.changed()
  ws.hidden = ClosedAtStart
  ws.unknown = {}
  ws.placeAux = true
  ws.placeMissing = true
  ws.placeQuality = true
  ws.placeVibFolder = true
  ws.placeOutput = true
  ws.placeShotLog = true

proc arranged*(ws: var WindowsUi; text: string; docked: bool) =
  ## The layout `text` was applied (and `hidden` read from it): the windows
  ## it does not name are placed beside their neighbours when next drawn.
  ## With `docked` false the default arrangement is built: nothing to place.
  ws.unknown = {}
  if docked:
    for w in AppWindow:
      if not text.named(w):
        if w in OffUnlessNamed: ws.hidden.incl w
        ws.unknown.incl w
    # a layout that names the Aux window, Missing traces, Trace quality or
    # Vibrator QC keeps its place
    ws.placeAux = not text.named(awAux)
    ws.placeMissing = not text.named(awMissing)
    ws.placeQuality = not text.named(awQuality)
    ws.placeVibFolder = not text.named(awVibFolder)
    ws.placeOutput = not text.named(awOutput)
    ws.placeShotLog = not text.named(awShotLog)
    ws.placeRules = not text.named(awRules)

proc dockIdOf(w: AppWindow): ImGuiID =
  ## The dock node `w` is in, or was put in by the layout; 0 for none.
  result = 0
  let win = windowOf(w)
  if win != nil:
    result = win.DockId
  else:
    let s = igFindWindowSettingsByID(igImHashStr(("###" & $w).cstring, 0, 0))
    if s != nil: result = s.DockId
  if result != 0 and igDockBuilderGetNode(result) == nil: result = 0

proc beforeDrawing*(ws: var WindowsUi; w: AppWindow) =
  ## Just before `w` is drawn (its `igBegin`): brings it forward when asked;
  ## a window the layout did not know is docked beside its neighbours (or
  ## the plot), as a tab. Missing traces, Trace quality, Vibrator QC and Output,
  ## the first time, are a tab of the Seismic window and are selected.
  if w == awMissing and ws.placeMissing and dockIdOf(w) == 0:
    # first opened, and after Reset the windows: a tab beside the Seismic
    # window. A window that already has a dock node, or that the user undocked,
    # keeps that place.
    ws.unknown.excl w
    var id = dockIdOf(awSeismic)
    if id == 0:
      let centre = igDockBuilderGetCentralNode(ws.dockspace)
      if centre != nil: id = centre.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      igSetNextWindowFocus()
      ws.changed()
  elif w == awMissing and dockIdOf(w) != 0:
    ws.placeMissing = false
  if w == awQuality and ws.placeQuality and dockIdOf(w) == 0:
    ws.unknown.excl w
    var id = dockIdOf(awSeismic)
    if id == 0:
      let centre = igDockBuilderGetCentralNode(ws.dockspace)
      if centre != nil: id = centre.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      igSetNextWindowFocus()
      ws.changed()
  elif w == awQuality and dockIdOf(w) != 0:
    ws.placeQuality = false
  if w == awVibFolder and ws.placeVibFolder and dockIdOf(w) == 0:
    ws.unknown.excl w
    var id = dockIdOf(awSeismic)
    if id == 0:
      let centre = igDockBuilderGetCentralNode(ws.dockspace)
      if centre != nil: id = centre.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      igSetNextWindowFocus()
      ws.changed()
  elif w == awVibFolder and dockIdOf(w) != 0:
    ws.placeVibFolder = false
  if w == awOutput and ws.placeOutput and dockIdOf(w) == 0:
    ws.unknown.excl w
    var id = dockIdOf(awSeismic)
    if id == 0:
      let centre = igDockBuilderGetCentralNode(ws.dockspace)
      if centre != nil: id = centre.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      igSetNextWindowFocus()
      ws.changed()
  elif w == awOutput and dockIdOf(w) != 0:
    ws.placeOutput = false
  if w == awRules and ws.placeRules and dockIdOf(w) == 0:
    ws.unknown.excl w
    var id = dockIdOf(awSeismic)
    if id == 0:
      let centre = igDockBuilderGetCentralNode(ws.dockspace)
      if centre != nil: id = centre.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      igSetNextWindowFocus()
      ws.changed()
  elif w == awRules and dockIdOf(w) != 0:
    ws.placeRules = false
  if w == awShotLog and ws.placeShotLog and dockIdOf(w) == 0:
    # a tab of the wide pane under the plot (beside Jobs and Messages), else of the
    # Headers window, else of the plot's node
    ws.unknown.excl w
    var id: ImGuiID = 0
    for n in [awMessages, awJobs, awHeaders]:
      if id == 0 and ws.shows(n): id = dockIdOf(n)
    if id == 0: id = dockIdOf(awSeismic)
    if id == 0:
      let centre = igDockBuilderGetCentralNode(ws.dockspace)
      if centre != nil: id = centre.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      igSetNextWindowFocus()
      ws.changed()
  elif w == awShotLog and dockIdOf(w) != 0:
    ws.placeShotLog = false
  if w == awAux and dockIdOf(w) == 0 and (windowOf(w) == nil or ws.placeAux):
    # first opened, and after Reset the windows: a strip to the right of the
    # Seismic window, 30 % of its width (a window of its own, or a layout that
    # places it, keeps its place)
    ws.unknown.excl w
    let plot = dockIdOf(awSeismic)
    if plot != 0:
      ws.placeAux = false
      var right, left: ImGuiID
      discard igDockBuilderSplitNode(plot, ImGuiDir_Right, 0.3, addr right, addr left)
      igSetNextWindowDockID(right, ImGui_Cond_Always.cint)
      ws.changed()
  elif w == awAux and dockIdOf(w) != 0:
    ws.placeAux = false
  elif w in ws.unknown:
    ws.unknown.excl w
    var id: ImGuiID = 0
    for n in neighbours[w]:
      if id == 0 and ws.shows(n): id = dockIdOf(n)
    if id == 0:
      let central = igDockBuilderGetCentralNode(ws.dockspace)
      if central != nil: id = central.ID
    if id != 0:
      igSetNextWindowDockID(id, ImGui_Cond_Always.cint)
      ws.changed()
  if w in ws.front:
    let win = windowOf(w)
    if win == nil:
      # not drawn yet: ask for the focus now, and select its tab next frame
      igSetNextWindowFocus()
    else:
      ws.front.excl w
      # A tab gets its tab selected, as a click on it does: focus alone
      # shows it for one frame, then an older pending tab choice wins.
      if win.DockNode != nil and win.DockNode.TabBar != nil:
        win.DockNode.TabBar.NextSelectedTabId = win.TabId
      if win.Collapsed: igSetWindowCollapsed_WindowPtr(win, false, ImGui_Cond_Always.cint)
      igFocusWindow(win, 0)

# ----------------------------------------------------------- screens --

proc screensNow*(): (seq[Rect], int) =
  ## The screens' usable areas, in the desktop's coordinates, and which of
  ## them is the primary one (-1 when SDL says none).
  var list: seq[Rect]
  var primary = -1
  var count: cint
  let displays = SDL_GetDisplays(addr count)
  if displays != nil:
    let ids = cast[ptr UncheckedArray[SDL_DisplayID]](displays)
    let first = SDL_GetPrimaryDisplay()
    for i in 0 ..< count.int:
      var b: SDL_Rect
      if SDL_GetDisplayUsableBounds(ids[i], addr b) and b.w > 0 and b.h > 0:
        if ids[i] == first: primary = list.len
        list.add rect(b.x.int, b.y.int, b.w.int, b.h.int)
    SDL_free(displays)
  (list, primary)

proc rectOf(win: ptr ImGuiWindow): Rect =
  Rect(pos: vec2(win.Pos.x, win.Pos.y), size: vec2(win.Size.x, win.Size.y))

proc fitNextWindowIntoMain*(title: string; first: Rect; least = none(Vec2)) =
  ## Before Begin, raise the kept size to `least` and fit it into the main viewport's
  ## work area. Use `first` in desktop coordinates when there is no kept placement.
  let main = igGetMainViewport()
  let win = igFindWindowByName(title.cstring)
  var kept = first
  if win != nil:
    kept = Rect(pos: vec2(win.Pos.x, win.Pos.y), size: vec2(win.SizeFull.x, win.SizeFull.y))
  else:
    # A layout can supply a rectangle before the first Begin for this title.
    let saved = igFindWindowSettingsByID(igImHashStr(title.cstring, 0, 0))
    if saved != nil:
      let origin = if saved.ViewportId == 0: vec2(main.Pos.x, main.Pos.y)
                   else: vec2(saved.ViewportPos.x.float32, saved.ViewportPos.y.float32)
      let size = if saved.Size.x > 0 and saved.Size.y > 0:
                   vec2(saved.Size.x.float32, saved.Size.y.float32)
                 else: first.size
      kept = Rect(pos: vec2(origin.x + saved.Pos.x.float32, origin.y + saved.Pos.y.float32),
        size: size)
  if least.isSome:
    kept.size.x = max(kept.size.x, least.get.x)
    kept.size.y = max(kept.size.y, least.get.y)
  let work = Rect(pos: vec2(main.WorkPos.x, main.WorkPos.y),
    size: vec2(main.WorkSize.x, main.WorkSize.y))
  let fitted = kept.fitOnto(work)
  igSetNextWindowViewport(main.ID)
  igSetNextWindowPos(ImVec2_c(x: fitted.pos.x, y: fitted.pos.y), ImGui_Cond_Always.cint, ImVec2_c())
  igSetNextWindowSize(ImVec2_c(x: fitted.size.x, y: fitted.size.y), ImGui_Cond_Always.cint)

func titleText(name: string): string =
  ## A window's title as the user reads it: before its `###` ID, without
  ## the icon in front.
  result = name
  let at = result.find("##")
  if at >= 0: result.setLen at
  var i = 0
  while i < result.len and (result[i].ord >= 0x80 or result[i] == ' '): inc i
  result = result.substr(i).strip

proc apart(ids: openArray[string]): seq[(ptr ImGuiWindow, seq[string])] =
  ## The windows of the desktop's own, outside the main window, that hold
  ## the windows whose ImGui IDs are `ids` (each a window, or a group of
  ## windows docked together), with the names of those each holds.
  let main = cast[pointer](igGetMainViewport())
  for id in ids:
    let win = igFindWindowByName(("###" & id).cstring)
    if win != nil and (win.Active or win.WasActive):
      let top = if win.DockIsActive: win.RootWindowDockTree else: win
      if top != nil and cast[pointer](top.Viewport) != main and
          (top.Flags and ImGui_WindowFlags_NoMove.cint) == 0:
        var known = -1
        for i, (w, _) in result:
          if w == top: known = i
        if known < 0: result.add (top, @[titleText($win.Name)])
        else: result[known][1].add titleText($win.Name)

proc bringOnto*(screen: Rect; onlyUnreachable: bool; screens: openArray[Rect];
    ids: openArray[string]): seq[string] =
  ## Moves every window outside the main window that holds one of the
  ## windows `ids` names wholly onto `screen`, made smaller when it is
  ## larger; with `onlyUnreachable`, only those no screen of `screens` holds
  ## the top edge of. Returns the names of the windows moved.
  for (win, names) in apart(ids):
    let r = win.rectOf
    let to = r.fitOnto(screen)
    if to != r and (not onlyUnreachable or not r.reachable(screens)):
      if to.size != r.size:
        igSetWindowSize_WindowPtr(win, ImVec2_c(x: to.size.x, y: to.size.y),
          ImGui_Cond_Always.cint)
      igSetWindowPos_WindowPtr(win, ImVec2_c(x: to.pos.x, y: to.pos.y), ImGui_Cond_Always.cint)
      result.add names.join(" and ")
  if result.len > 0: changed()

proc windowNames(): seq[string] =
  ## The names of every window Dear ImGui keeps settings for: the "[Window][name]" lines of
  ## its layout text. Whatever window the program opens is in it, with no list of ours.
  for line in splitLines($igSaveIniSettingsToMemory(nil)):
    if line.startsWith("[Window][") and line.endsWith("]"):
      result.add line[9 ..< line.high]

proc floatingWindows(): seq[(ptr ImGuiWindow, string)] =
  ## Movable floating windows and modal dialogs from `windowNames`. A tab in a floating
  ## dock tree stands for the whole tree. Menus and other transient popups need no check:
  ## Dear ImGui keeps no settings for them, so `windowNames` never has them.
  const excluded = ImGui_WindowFlags_ChildWindow.cint or
    ImGui_WindowFlags_Tooltip.cint or ImGui_WindowFlags_NoMove.cint
  const noInputs = ImGui_WindowFlags_NoInputs.cint # (a combination: all of its bits)
  for name in windowNames():
    var win = igFindWindowByName(("###" & name).cstring) # a window named by its ID alone
    if win == nil: win = igFindWindowByName(name.cstring)
    if win != nil and (win.Active or win.WasActive):
      let top = if win.DockIsActive and win.RootWindowDockTree != nil: win.RootWindowDockTree
                else: win
      let flags = top.Flags
      if (flags and excluded) == 0 and (flags and noInputs) != noInputs and
          not ($win.Name).startsWith("##"):
        var known = false
        for (w, _) in result:
          if w == top: known = true
        if not known: result.add (top, titleText($win.Name))

proc frameWindows(count: ptr cint; moving: ptr ptr ImGuiWindow): ptr UncheckedArray[ptr ImGuiWindow]
    {.cdecl, importc.}

func areaOf(main: ptr ImGuiViewport): Rect =
  Rect(pos: vec2(main.WorkPos.x, main.WorkPos.y), size: vec2(main.WorkSize.x, main.WorkSize.y))

func scaledPos(points: Vec2; main: ptr ImGuiViewport; scale: float32): Vec2 =
  vec2(main.Pos.x + round(points.x * scale), main.Pos.y + round(points.y * scale))

proc fitModalSize(data: ptr ImGuiSizeCallbackData) {.cdecl.} =
  let kept = cast[ptr ScaledPlacement](data.UserData)
  let main = igGetMainViewport()
  let natural = Rect(pos: scaledPos(kept.points.pos, main, main.DpiScale),
    size: vec2(data.DesiredSize.x, data.DesiredSize.y))
  let fitted = natural.fitOnto(main.areaOf)
  igSetWindowPos_WindowPtr(igGetCurrentWindowRead(),
    ImVec2_c(x: fitted.pos.x, y: fitted.pos.y), ImGui_Cond_Always.cint)
  data.DesiredSize = ImVec2_c(x: fitted.size.x, y: fitted.size.y)
  kept.fitted = Rect(pos: vec2(fitted.pos.x - main.Pos.x, fitted.pos.y - main.Pos.y),
    size: fitted.size)

proc fitScaledModal*(win: ptr ImGuiWindow; flags: cint) =
  ## Keeps an inside auto-sized modal in the work area as its contents reflow after a
  ## scale change, until it is moved or closed. Call just before beginning the modal.
  let handler = cast[ptr SettingsHandler](igFindSettingsHandler("viewSEG"))
  if handler == nil or (flags and ImGui_WindowFlags_AlwaysAutoResize.cint) == 0: return
  let ui = cast[ptr WindowsUi](handler.userData)
  ui.scaled.withValue(win.ID, kept):
    let main = igGetMainViewport()
    let pos = vec2(win.Pos.x - main.Pos.x, win.Pos.y - main.Pos.y)
    if ui.refit:
      let size = kept.fitted.size
      igSetNextWindowSize(ImVec2_c(x: size.x, y: size.y), ImGui_Cond_Always.cint)
    elif win.WasActive and pos == kept.fitted.pos:
      let zero = ImVec2_c(x: 0, y: 0)
      igSetNextWindowSizeConstraints(zero, main.WorkSize, fitModalSize, kept)
    else:
      ui.scaled.del(win.ID)

proc beginFrame*(ui: var WindowsUi; scale: float32) =
  ## Starts the ImGui frame and fits its own floating windows when its scale changes.
  ## Call after the backends' NewFrame calls and before drawing the UI.
  let main = igGetMainViewport()
  let previous = main.DpiScale
  let changing = previous > 0 and scale != previous
  if not changing and not ui.refit:
    igNewFrame()
    return
  ui.refit = changing

  var scaling: seq[(ptr ImGuiWindow, ScaledPlacement)] = @[]
  var edited: Table[ImGuiID, ScaledPlacement]
  for (win, _) in floatingWindows():
    if win.Viewport == cast[ptr ImGuiViewportP](main):
      let pos = vec2(win.Pos.x - main.Pos.x, win.Pos.y - main.Pos.y)
      let size = vec2(win.SizeFull.x, win.SizeFull.y)
      var kept = ui.scaled.getOrDefault(win.ID)
      if not changing and (pos != kept.fitted.pos or size != kept.fitted.size):
        ui.scaled.withValue(win.ID, previousPlacement):
          edited[win.ID] = previousPlacement[]
        continue
      if pos != kept.fitted.pos:
        kept.points.pos = vec2(pos.x / previous, pos.y / previous)
      if size != kept.fitted.size:
        kept.points.size = vec2(size.x / previous, size.y / previous)
      scaling.add (win, kept)
  ui.scaled = move(edited)
  # floatingWindows serializes the layout, which clears any pending settings save.
  igMarkIniSettingsDirty_Nil()

  igNewFrame()
  let work = main.areaOf
  var count: cint
  var moving: ptr ImGuiWindow
  discard frameWindows(addr count, addr moving)
  for (win, saved) in scaling:
    var kept = saved
    let target = Rect(pos: scaledPos(kept.points.pos, main, scale),
      size: vec2(round(kept.points.size.x * scale), round(kept.points.size.y * scale)))
    let fitted = target.fitOnto(work)
    let size = ImVec2_c(x: fitted.size.x, y: fitted.size.y)
    igSetWindowSize_WindowPtr(win, size, ImGui_Cond_Always.cint)
    if moving != nil and moving.RootWindowDockTree == win:
      # ImGui measures its grip from the initial click. Reset it for the fitted position.
      let delta = igGetMouseDragDelta(ImGui_MouseButton_Left.cint, 0)
      let pos = win.Pos
      win.Pos = ImVec2_c(x: fitted.pos.x - delta.x, y: fitted.pos.y - delta.y)
      igStartMouseMovingWindow(moving)
      win.Pos = pos
    igSetWindowPos_WindowPtr(win, ImVec2_c(x: fitted.pos.x, y: fitted.pos.y),
      ImGui_Cond_Always.cint)
    kept.fitted = Rect(pos: vec2(fitted.pos.x - main.Pos.x, fitted.pos.y - main.Pos.y),
      size: fitted.size)
    ui.scaled[win.ID] = kept

proc bringAllInto*(area: Rect): seq[string] =
  ## Fits movable floating windows and modal dialogs wholly into `area`, shrinking them to
  ## fit. Reattaches detached windows to the main viewport and returns the names moved.
  ## A window that regains a larger minimum size keeps its top left corner inside `area`.
  let main = cast[ptr ImGuiViewportP](igGetMainViewport())
  for (win, name) in floatingWindows():
    let r = win.rectOf
    let to = r.fitOnto(area)
    if to != r or win.Viewport != main:
      if to.size != r.size:
        igSetWindowSize_WindowPtr(win, ImVec2_c(x: to.size.x, y: to.size.y),
          ImGui_Cond_Always.cint)
      igSetWindowPos_WindowPtr(win, ImVec2_c(x: to.pos.x, y: to.pos.y), ImGui_Cond_Always.cint)
      igSetWindowViewport(win, main)
      result.add name
  if result.len > 0: changed()

proc moveFloating*(titlePart: string; x, y: float32): bool =
  ## Puts the window whose title holds `titlePart` at (`x`, `y`) in the desktop's coordinates,
  ## taking it out of its dock first: the state a dragged window or a loaded layout leaves
  ## (tests).
  let ctx = igGetCurrentContext()
  for name in windowNames():
    var win = igFindWindowByName(("###" & name).cstring)
    if win == nil: win = igFindWindowByName(name.cstring)
    if win != nil and (win.Active or win.WasActive) and
        (win.Flags and ImGui_WindowFlags_ChildWindow.cint) == 0 and
        titlePart in titleText($win.Name) and not result:
      if win.DockIsActive: igDockContextProcessUndockWindow(ctx, win, true)
      igSetWindowPos_WindowPtr(win, ImVec2_c(x: x, y: y), ImGui_Cond_Always.cint)
      result = true
