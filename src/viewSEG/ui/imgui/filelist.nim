## The "Files" window: the file list (`core/filelist`) as a table at the side
## of the main window. A folder's seismic and survey files, with their type,
## size and date; a filter box; the folders opened before, one click away; a
## refresh. Clicking a seismic file's row shows that file in the plot window
## in place of the one it shows, keeping the display settings; while the
## window has the focus, the arrow keys step to the next or previous seismic
## file and show it, Home and End to the first and last.
## Clicking a survey file's row (SPS, P1) loads it into the survey instead:
## a pin marks it once loaded. The click that only brings the window forward
## does neither (`focus`). Only the rows in view are drawn (ImGui's list
## clipper), so a folder of thousands of files costs a frame no more than a
## few.
##
## **Keys.** Tab and Shift + Tab move between the window's controls (the
## folder's drop-down, its buttons, the filter, "Follow the latest file", the list), as in
## every window; Space or Enter acts on the one Tab reached. The arrow keys,
## Page Up and Page Down (ten files) and Home and End step through the files
## wherever the focus is in the window, but in the filter box (`listkeys`).
##
## The folder is watched (`core/watch`): a file that appears is listed and
## marked new (a dot in the accent colour) until it is shown; one whose size
## or time changed at the last look is marked as being written (a spinner, in
## the warning colour), and one that ends before its last trace as
## incomplete. "Follow the latest", at the foot, shows each new file once it
## is whole; off, the plot stays on the file the user chose.
## The sort order is the window book's (`ckWindows`), not this window's own.
## A column the table does not show sorts that frame by name and leaves the book.
##
## Survey files refused because they give latitude and longitude and name no datum are
## named in a line under the folder, with "Choose system..." (`surveycrsline`).

import std/[algorithm, options, os, strutils, tables, times]
import imguin/cimgui
import ../../core/[geometry, project, recordingkind, state, traceorder, treatas]
import ../../view/[editwait, filetable, recordingwords, theme]
import chrome, focus, icons, listkeys, menus, style, surveycrsline, tablesort
from windows import awFiles, beginClosable

const NameChars = 16 ## the Name column is never narrower than this many characters

type
  FileListUi* = object
    ## The window's own state between frames.
    filter: array[FilterBytes + 1, char]                ## the input's buffer; the book's text is the truth
    filterBook: string ## the book's text as last seen; a different one is the book changing
    table: FileTable
    chosen: string ## the chosen file last frame: a new one is scrolled into view
    follow: bool
    focus: FocusClicks ## a click on a row acts only in a window that had the focus
    keys: ListFocus                                     ## the navigation's cursor follows the file shown
    nextOf: string                                      ## the chosen file the next one was found for
    nextRev: int                                        ## the list's revision then
    toldNext: string                                    ## the next file `core` was told to prepare; "" for none
    seen: tuple[entriesRev, pairsRev: int; gen: uint64] ## what `values` were made for
    controllers: seq[int64]                             ## the serials in the listing, sorted
    vibrators: seq[int]                                 ## the vibrator IDs in the listing, sorted
    signatures: int                                     ## signature files in the listing
    seismic: int                                        ## its seismic files that are not signature files
    sameDay: bool
    crsLine: SurveyCrsLine ## the survey files waiting for a coordinate system, and its chooser

  FileListOutput* = object
    ## What the window asks for.
    commands*: seq[Command]
    actions*: set[MenuAction]
    toggleFollow*: bool     ## "Follow the latest" was clicked
    toggleSignatures*: bool ## "Signature files" was clicked
    crsCode*: string
      ## the system chosen with Choose system...'s OK this frame for every survey file
      ## waiting for one (`chooseWaitingCrs`); "" for none
    needCatalog*: bool ## its chooser wants the list of coordinate systems

proc tip(text: string; dim = Rgba()) =
  ## The last item's tooltip. A line that starts "Shortcut: " is drawn in
  ## `dim` when that colour is set (the same words and dim style as the toolbar).
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igPushTextWrapPos(igGetFontSize() * 30)
    var rest = text
    while rest.len > 0:
      let nl = rest.find('\n')
      let row = if nl >= 0: rest[0 ..< nl] else: rest
      rest = if nl >= 0: rest[nl + 1 .. ^1] else: ""
      let shade = dim.a > 0 and row.startsWith("Shortcut: ")
      if shade: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(dim))
      igTextUnformatted(row.cstring, nil)
      if shade: igPopStyleColor(1)
    igPopTextWrapPos()
    igEndTooltip()

func filterText(ui: FileListUi): string = $cast[cstring](addr ui.filter[0])

proc takeFilter(ui: var FileListUi; book: string) =
  ## Puts `book` into the input's buffer when the book's text changed since the last frame
  ## (a project opened or closed, an agent's command) and the buffer does not hold it
  ## already, as after the user's own edit. While the user types, the buffer leads.
  if book != ui.filterBook:
    ui.filterBook = book
    if ui.filterText != book:
      zeroMem(addr ui.filter[0], ui.filter.len)
      if book.len > 0: copyMem(addr ui.filter[0], addr book[0], book.len)

func sweepFilter(ui: FileListUi; st: AppState): SweepFilter =
  SweepFilter(hide: not st.settings.files.listSignatureFiles,
    controller: st.windows.files.controller.get(-1'i64),
    vibrator: st.windows.files.vibrator.get(-1))

proc refreshValues(ui: var FileListUi; f: FileList) =
  ## The listing's controllers, vibrators and counts, made again when its entries or pairs
  ## changed (a paired `.vib` takes its `.dat`'s).
  if ui.seen == (f.entriesRev, f.pairsRev, f.gen): return
  ui.seen = (f.entriesRev, f.pairsRev, f.gen)
  ui.controllers.setLen 0
  ui.vibrators.setLen 0
  ui.signatures = 0
  ui.seismic = 0
  ui.sameDay = singleDay(f)
  for e in f.entries:
    if e.kind in SignatureFileKinds:
      inc ui.signatures
      let w = sweepFacts(f, e)
      if w.controllerFrom != sfNone and w.info.controller notin ui.controllers:
        ui.controllers.add w.info.controller
      if w.info.vibrator > 0 and w.info.vibrator notin ui.vibrators:
        ui.vibrators.add w.info.vibrator
    elif e.kind.isSeismic: inc ui.seismic
  ui.controllers.sort()
  ui.vibrators.sort()

proc steppedFile*(ui: FileListUi; st: AppState; delta: int): string =
  ## The file `delta` files after the chosen one in the Files table's order and filters (before
  ## it, for a negative `delta`): what the plot's Page Down shows after a signature file's last
  ## record. "" when there is none.
  let next = ui.table.stepped(st.fileList, st.fileList.chosen, delta)
  if next != st.fileList.chosen: next else: ""

func markOf(e: FileEntry): string =
  ## The glyph before a file's name: being written, incomplete, new, or none.
  case e.status
  of fsWriting: IconLoading
  of fsShort: IconWarning
  of fsSteady: (if e.isNew: IconNew else: "")

func markColour(e: FileEntry; t: Theme): Rgba =
  if e.status == fsSteady: t.roles[rlAccent] else: t.roles[rlWarning]

func markText(e: FileEntry): string =
  ## What a file's mark means, for its tooltip.
  result = case e.status
    of fsWriting: "\nBeing written: its size or time changed at the last look. It is " &
      "not shown by \"Follow the latest\" until it stops changing."
    of fsShort: "\nIncomplete: it ends before its last trace (still being written, or " &
      "cut short)."
    of fsSteady: ""
  if e.isNew: result.add "\nNew: it appeared after the folder was listed."

proc openedText(e: FileEntry; st: AppState): string =
  ## What a file's tooltip says of the options it is opened with this run
  ## ("Reopen with options"); nothing for the defaults.
  let c = st.openChoiceOf(e.path)
  if c.isDefault: "" else: "\nOpened with options: " & choiceText(c) & "."

proc surveyText(e: FileEntry; st: AppState): string =
  ## What a survey file's row says of it, for its tooltip.
  let i = st.survey.findFile(e.path)
  if i >= 0: "\nLoaded into the survey: " & st.survey.layers[i].summary & "."
  elif st.surveyLoading(e.path): "\nBeing loaded into the survey."
  else: "\nA survey file: click to load it into the survey."

proc markRow(marks: var Marks; name: string) =
  ## Marks the row just drawn as the part of it a click reaches. The row spans the whole table,
  ## which may be wider than the panel it scrolls in, and the Name column's right edge is where
  ## a column is resized: the mark is the Name column's part in view.
  let (lo, hi) = (igGetItemRectMin(), igGetItemRectMax())
  let (pos, size) = (igGetWindowPos(), igGetWindowSize())
  let left = max(lo.x, pos.x)
  let name0 = igGetCursorScreenPos().x + igGetContentRegionAvail().x       # the cell's right edge
  let right = max(left, min(min(hi.x, pos.x + size.x), name0 - igGetFontSize()))
  marks.markRect(name, ImVec2_c(x: left, y: lo.y), ImVec2_c(x: right, y: hi.y))

proc focused(marks: var Marks) =
  ## Marks the item just drawn "files.focused" while the navigation's cursor
  ## is on it (Tab moved it there), for tests.
  if igIsItemFocused(): marks.mark("files.focused")

func folderLabel(f: FileList): string =
  if f.folder.len > 0: f.folder.extractFilename
  elif f.title.len > 0: f.title
  else: "No folder"

proc drawStar(f: FileList; st: AppState; t: Theme; side: float32; marks: var Marks;
    res: var FileListOutput) =
  ## The star: adds the folder listed to the project's data folders; filled when it is one
  ## already, and then a click removes it again (nothing on disk is touched); dimmed with
  ## why when the add would be refused. A read-only project refuses the removal in core.
  let isData = f.folder.len > 0 and st.project.doc.isDataFolder(st.project.folders, f.folder)
  let why =
    if f.folder.len == 0:
      (if f.asked.len > 1: "The list holds chosen files, not a folder" else: "No folder is listed")
    elif isData: ""
    else: st.addFolderRefusal(f.folder)
  igBeginDisabled(why.len > 0)
  if isData: igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
  let icon = if isData: IconStarFull else: IconStar
  if igButton((icon & "##datafolder").cstring, ImVec2_c(x: side, y: side)):
    res.commands.add Command(kind: ckProjectFolder,
      folderAction: if isData: faRemove else: faAdd, folderPath: f.folder)
  if isData: igPopStyleColor(1)
  igEndDisabled()
  marks.mark("files.star")
  if isData: marks.mark("files.star filled")
  if why.len > 0: marks.mark("files.star off " & why)
  focused(marks)
  tip(if why.len > 0: why
      elif isData: "Remove this folder from the project's data folders"
      else: "Make this folder a data folder of the project")

proc drawFolderRow(ui: var FileListUi; st: AppState; f: FileList; t: Theme; marks: var Marks;
    res: var FileListOutput) =
  ## The folder listed, with the folders opened before in its drop-down, the data folder
  ## star, the "open folder", the refresh and the "up one folder" buttons.
  template recent: untyped = st.settings.recentFolders
  let style = igGetStyle()
  let button = igGetFrameHeight()
  igSetNextItemWidth(max(button, igGetContentRegionAvail().x - 4 * (button + style.ItemSpacing.x)))
  let label = IconFolder & "  " & folderLabel(f)
  ui.keys.beforeFirst()
  if igBeginCombo("##folder", label.cstring, 0):
    if recent.len == 0: igTextDisabled("No folder opened yet")
    for i, d in recent:
      igPushID_Int(cint(i))
      if igSelectable_Bool(d.cstring, d == f.folder, 0, ImVec2_c(x: 0, y: 0)):
        res.commands.add Command(kind: ckBrowse, paths: @[d])
      igPopID()
    igEndCombo()
  ui.keys.afterFirst()
  marks.mark("files.folder")
  focused(marks)
  tip(if f.title.len > 0: f.title & "\nThe folders opened before are in this list."
      else: "The folders opened before are in this list.")
  igSameLine(0, -1)
  drawStar(f, st, t, button, marks, res)
  igSameLine(0, -1)
  if igButton((IconOpenFolder & "##openfolder").cstring, ImVec2_c(x: button, y: button)):
    res.actions.incl maOpenFolder
  marks.mark("files.open folder")
  focused(marks)
  tip(menuLabel(maOpenFolder) & "\nShortcut: " & shortcutName(maOpenFolder), t.roles[rlTextDim])
  igSameLine(0, -1)
  let asked = if f.folder.len > 0: @[f.folder] else: f.asked
  igBeginDisabled(asked.len == 0)
  if igButton((IconRefresh & "##refresh").cstring, ImVec2_c(x: button, y: button)):
    res.commands.add Command(kind: ckBrowse, paths: asked)
  igEndDisabled()
  marks.mark("files.refresh")
  focused(marks)
  tip("List the folder again")
  igSameLine(0, -1)
  let (up, why) =
    if f.folder.len == 0: (false, "The list holds chosen files, not a folder")
    elif f.folder.isRootDir: (false, "The folder is at the top of its drive")
    else: (true, "List the folder above this one")
  igBeginDisabled(not up)
  if igButton((IconArrowUp & "##upfolder").cstring, ImVec2_c(x: button, y: button)):
    res.commands.add Command(kind: ckBrowse, paths: @[f.folder.parentDir])
  igEndDisabled()
  marks.mark("files.up")
  focused(marks)
  tip(why)

func chooseCommand(patch: WindowPatch): Command =
  ## A drop-down choice, for the window book.
  Command(kind: ckWindows, window: widFiles, windowPatch: patch)

proc drawSweepFilters(ui: var FileListUi; st: AppState; t: Theme; marks: var Marks;
    commands: var seq[Command]) =
  ## The Controller and Vibrator drop-downs: the values seen in the listing; they combine with the
  ## name filter. A `.vib` with no known controller passes only "All". The choices are the
  ## window book's (kept in the layout): a click posts them. A choice in force is drawn whatever
  ## the listing holds and whatever the Signature files tick says, shown by its number, with
  ## "All", until the user chooses another. The program does not clear it.
  let book = st.windows.files
  let (ctl, vib) = (book.controller.get(-1'i64), book.vibrator.get(-1))
  let listed = ui.signatures > 0 and st.settings.files.listSignatureFiles
  let showCtl = listed or ctl >= 0
  let showVib = listed or vib >= 0
  if not showCtl and not showVib: return
  let w = max(5 * igGetFontSize(), (igGetContentRegionAvail().x - igGetStyle().ItemSpacing.x) / 2)
  if showCtl:
    igSetNextItemWidth(w)
    let cLabel = if ctl < 0: "All controllers" else: intToStr(int(ctl), 4)
    if igBeginCombo("##filectl", cLabel.cstring, 0):
      if igSelectable_Bool("All controllers", ctl < 0, 0, ImVec2_c(x: 0, y: 0)):
        commands.add chooseCommand(WindowPatch(controller: some(-1'i64)))
      marks.mark("files.controller all")
      for c in ui.controllers:
        if igSelectable_Bool(intToStr(int(c), 4).cstring, c == ctl, 0,
            ImVec2_c(x: 0, y: 0)):
          commands.add chooseCommand(WindowPatch(controller: some(c)))
        marks.mark("files.controller " & $c)
      igEndCombo()
    marks.mark("files.controller")
    focused(marks)
    tip("Show only this controller's sweeps. A .vib takes its controller from the .dat of its " &
      "sweep, never from the folder it is in. A .vib with no .dat has no controller.")
  if showVib:
    if showCtl: igSameLine(0, -1)
    igSetNextItemWidth(w)
    let vLabel = if vib < 0: "All vibrators" else: $vib
    if igBeginCombo("##filevib", vLabel.cstring, 0):
      if igSelectable_Bool("All vibrators", vib < 0, 0, ImVec2_c(x: 0, y: 0)):
        commands.add chooseCommand(WindowPatch(vibrator: some(-1)))
      marks.mark("files.vibrator all")
      for v in ui.vibrators:
        if igSelectable_Bool(($v).cstring, v == vib, 0, ImVec2_c(x: 0, y: 0)):
          commands.add chooseCommand(WindowPatch(vibrator: some(v)))
        marks.mark("files.vibrator " & $v)
      igEndCombo()
    marks.mark("files.vibrator")
    focused(marks)
    tip("Show only this vibrator's sweeps (the vibrator ID in the .dat's QC record; a .vib " &
      "takes it from the .dat of its sweep)")

proc cellText(text: string; pending: bool; dim: Rgba) =
  ## A cell's words; the mark of a choice no job uses yet is drawn dimmed after them.
  if pending and text.endsWith(ForcedMark):
    igTextUnformatted(text[0 ..< text.len - ForcedMark.len].cstring, nil)
    igSameLine(0, 0)
    igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(dim))
    igTextUnformatted(ForcedMark.cstring, nil)
    igPopStyleColor(1)
  else: igTextUnformatted(text.cstring, nil)

proc tipDisabled(text: string) =
  ## A tooltip on the last item, which shows on a disabled item too.
  if igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint or
      ImGui_HoveredFlags_AllowWhenDisabled.cint) and igBeginItemTooltip():
    igTextUnformatted(text.cstring, nil)
    igEndTooltip()

proc treatMenu(e: FileEntry; wait: string; commands: var seq[Command]; marks: var Marks) =
  ## The menu of a seismic file's row: what to treat it as (its kind of recording, the grouping
  ## and the sort of its traces), remembered for the file. A tick shows what the user forced;
  ## "Automatic" gives it back to what is told from the file. Both are off, with `wait` (why)
  ## in their tooltip, while the file is checked (`editsWaitTip`).
  proc say(commands: var seq[Command]; kind, grouping, sub: string) =
    commands.add Command(kind: ckTreatAs, treatPath: e.path, treatKind: kind,
      treatGrouping: grouping, treatSubSort: sub)
  proc item(marks: var Marks; words: string; ticked: bool): bool =
    result = igMenuItem_Bool(words.cstring, nil, ticked, true)
    marks.mark("files.menu.item " & words)
  let kinds = igBeginMenu("Treat as", wait.len == 0)
  marks.mark("files.menu.treat")
  if wait.len > 0: tipDisabled(wait)
  if kinds:
    if marks.item("Automatic", e.treat.kind.isNone): commands.say("automatic", "", "")
    for k in RecordingKind:
      if marks.item(kindTitle(k), e.treat.kind == some(k)): commands.say(kindName(k), "", "")
    igEndMenu()
  let order = igBeginMenu("Trace order", wait.len == 0)
  marks.mark("files.menu.order")
  if wait.len > 0: tipDisabled(wait)
  if order:
    if marks.item("Automatic", not e.treat.orderSet): commands.say("", "automatic", "automatic")
    igSeparatorText("Grouping")
    for (g, words) in [(tgNone, "None"), (tgByFlag, "By flag"), (tgByComponent, "By component")]:
      if marks.item(words, e.treat.grouping == some(g)): commands.say("", groupingName(g), "")
    igSeparatorText("Sorted")
    for (v, words) in [(tsByStation, "By station"), (tsByTime, "By time")]:
      if marks.item(words, e.treat.subSort == some(v)): commands.say("", "", subSortName(v))
    igEndMenu()

func filesColumn(c: FileColumn): FilesColumn =
  ## `c` as the window book names it.
  case c
  of fcName: fscName
  of fcType: fscType
  of fcSize: fscSize
  of fcModified: fscModified
  of fcFolder: fscFolder
  of fcTrigger: fscTrigger
  of fcController: fscController
  of fcVibrator: fscVibrator
  of fcLine: fscLine
  of fcStation: fscStation
  of fcShot: fscShot
  of fcSweepId: fscSweep
  of fcLength: fscLength
  of fcState: fscState
  of fcPair: fscPair
  of fcForce: fscForce
  of fcThd: fscThd
  of fcLimits: fscLimits
  of fcKind: fscKind
  of fcOrder: fscTraces

func fileColumn(c: FilesColumn): FileColumn =
  ## The table column `c` names.
  case c
  of fscName: fcName
  of fscType: fcType
  of fscSize: fcSize
  of fscModified: fcModified
  of fscFolder: fcFolder
  of fscTrigger: fcTrigger
  of fscController: fcController
  of fscVibrator: fcVibrator
  of fscLine: fcLine
  of fscStation: fcStation
  of fscShot: fcShot
  of fscSweep: fcSweepId
  of fscLength: fcLength
  of fscState: fcState
  of fscPair: fcPair
  of fscForce: fcForce
  of fscThd: fcThd
  of fscLimits: fcLimits
  of fscKind: fcKind
  of fscTraces: fcOrder

func columnOf(colAt: array[FileColumn, int]; index: int): FileColumn =
  ## The column set up at table index `index`, or name.
  for c in FileColumn:
    if colAt[c] == index: return c
  fcName

proc syncSort(ui: var FileListUi; st: AppState; colAt: array[FileColumn, int];
    specs: ptr ImGuiTableSortSpecs; commands: var seq[Command]; pressed: bool): FileOrder =
  ## The order the rows follow this frame. A press on the header row that
  ## changed the sort posts `ckWindows`; until that lands the rows follow what
  ## was asked. Every other spec is read and not posted. When the book's
  ## column is not in the table, this frame sorts by name and the book is left
  ## alone. A book with no order chosen leaves the table's own default.
  let chosen = st.windows.files.order.isSome
  let book = st.windows.files.order.get(FilesOrder())
  let bookCol = fileColumn(book.column)
  let at = colAt[bookCol]
  let nameAt = colAt[fcName]
  if specs == nil:
    if not chosen or at < 0: return FileOrder()
    return FileOrder(column: bookCol, descending: book.descending)
  var held = false
  let standIn = ColumnSort(column: if nameAt >= 0: nameAt else: 0, descending: false)
  let step = reconcileSort(pressed, at, book.descending, chosen, chosen and at >= 0, specs,
    standIn, held, false, 0)
  result = FileOrder(column: columnOf(colAt, step.follow.column),
      descending: step.follow.descending)
  if step.post:
    commands.add Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
      order: some(FilesOrder(column: filesColumn(result.column), descending: result.descending))))

proc footerText(f: FileList; shown, signatures: int; listed: bool; nameFilter: string;
    sweep: SweepFilter; t: Theme; colour: var Rgba): string =
  ## What the list holds, or how far the listing is, under the table: how
  ## many files are seismic and survey files, and new and being written. When a filter
  ## hides rows, the sentence names each one. `colour` is the text's colour.
  var text = ""
  colour = t.roles[rlTextDim]
  if f.error.len > 0:
    text = "Listing stopped: " & f.error
    colour = t.roles[rlWarning]
  elif f.scanning:
    text = "Listing... " & $f.entries.len & " seismic files so far"
    if f.recursive and f.looked > 0: text.add " (" & $f.looked & " files looked at)"
  elif f.title.len == 0:
    text = menuLabel(maOpenFolder) & " to list its seismic files."
  else:
    var surveys = 0
    for e in f.entries:
      if e.kind.isSurvey: inc surveys
    let hidden = if listed: 0 else: signatures # (left out of the table: still in the scan)
    let seismic = f.entries.len - surveys - signatures
    let hiding = filtersHiding(f, nameFilter, sweep)
    let hides = hiding.name or hiding.controller or hiding.vibrator
    text = f.subfoldersNote
    if hides:
      text = filtersShownWords(seismic, signatures, surveys, shown, listed, nameFilter, hiding,
        sweep.controller, sweep.vibrator)
    elif text.len == 0: text = fileCountWords(seismic, signatures, surveys, listed)
    elif surveys == 1: text.add ", 1 survey file"
    elif surveys > 1: text.add ", " & $surveys & " survey files"
    if not hides and shown < f.entries.len - hidden: text.add ", " & $shown & " shown"
    var fresh, writing = 0
    for e in f.entries:
      if e.isNew: inc fresh
      if e.status == fsWriting: inc writing
    if fresh > 0: text.add ", " & $fresh & " new"
    if writing > 0: text.add ", " & $writing & " being written"
    if f.others > 0: text.add "; " & $f.others & " other files not listed"
    if f.unreadable > 0: text.add "; " & $f.unreadable & " could not be read"
    if f.capped:
      text.add "; stopped at " & $MaxTreeFiles & " files: the list is not complete"
      colour = t.roles[rlWarning]
  text

proc subfolderRow(ui: var FileListUi; f: FileList; name: string; stop: bool; t: Theme;
    marks: var Marks; res: var FileListOutput) =
  ## A folder's row: a double-click, or Enter (or Space) on it, lists it. `stop`: it is the
  ## list's stop of Tab.
  let path = f.folder / name
  igTableNextRow(0, 0)
  discard igTableNextColumn()
  let x = igGetCursorPosX()
  igPushID_Str(name.cstring)
  if stop: ui.keys.beforeShownRow()
  pushRowTabStop(stop)
  let pressed = igSelectable_Bool("##subfolder", false, ImGui_SelectableFlags_SpanAllColumns.cint or
    ImGui_SelectableFlags_AllowDoubleClick.cint, ImVec2_c(x: 0, y: 0))
  popRowTabStop()
  ui.keys.afterRow()
  igPopID()
  # (a single click only puts the cursor on the row: its release is the press then. Dear
  # ImGui acts on Enter only while it draws that cursor, which a click does not.)
  let enter = igIsItemFocused() and (igIsKeyPressed_Bool(ImGui_Key_Enter, false) or
    igIsKeyPressed_Bool(ImGui_Key_KeypadEnter, false))
  if enter or pressed and (igIsMouseDoubleClicked_Nil(0) or not igIsMouseReleased_Nil(0)):
    res.commands.add Command(kind: ckBrowse, paths: @[path])
  marks.markRow("files.subfolder " & name)
  if igIsItemFocused(): marks.markRow("files.focused")
  tip(path & "\nA folder: double-click it, or press Enter on it, to list it.")
  igSameLine(0, 0)
  igSetCursorPosX(x)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlTextDim]))
  igTextUnformatted(IconFolder.cstring, nil)
  igPopStyleColor(1)
  igSameLine(0, -1)
  igTextUnformatted(name.cstring, nil)

proc drawRows(ui: var FileListUi; st: AppState; f: FileList; t: Theme; marks: var Marks;
    res: var FileListOutput) =
  ## The table: the folders inside the folder listed, then the files sorted as its headers
  ## say, with only the rows in view drawn.
  # The name takes the room the others leave; a column can be hidden from
  # the headers' context menu.
  const flags = ImGui_TableFlags_RowBg.cint or ImGui_TableFlags_ScrollY.cint or
    ImGui_TableFlags_Sortable.cint or ImGui_TableFlags_Resizable.cint or
    ImGui_TableFlags_Hideable.cint or ImGui_TableFlags_BordersInnerV.cint or
    ImGui_TableFlags_SizingFixedFit.cint
  # one line under the table, two while it has a button (Cancel) or
  # signature files; while a filter hides rows the lines its wrapped sentence takes (and the
  # button's), at most FooterFilterLines
  let button = f.scanning and f.job != NoJob
  let hiding = filtersHiding(f, ui.filterText, ui.sweepFilter(st))
  let hides = hiding.name or hiding.controller or hiding.vibrator
  var lines = if button or ui.signatures > 0: 2 else: 1
  if hides:
    var colour: Rgba
    let text = footerText(f, ui.table.rows.len, ui.signatures,
      st.settings.files.listSignatureFiles, ui.filterText, ui.sweepFilter(st), t, colour)
    let wrapped = igCalcTextSize(text.cstring, nil, false, igGetContentRegionAvail().x)
    let needed = int(wrapped.y / igGetTextLineHeight() + 0.5) + (if button: 1 else: 0)
    lines = max(lines, min(needed, FooterFilterLines))
  let footer = igGetTextLineHeightWithSpacing() * lines.float32 + igGetStyle().ItemSpacing.y
  let tree = f.recursive # the Folder column is there while subfolders are included
                         # A signature file's columns are there while the listing holds one and the tick is on. A
                         # listing of signature files alone starts sorted by Trigger: its own table, so that the sort
                         # the user chose in a mixed listing is not taken over.
  let sweeps = ui.signatures > 0 and st.settings.files.listSignatureFiles
  let only = sweeps and ui.seismic == 0
  var heads = @["Name"]
  if tree: heads.add "Folder"
  heads.add ["Type", "Kind", "Order", "Size", "Modified"]
  if sweeps:
    for c in SweepColumns: heads.add $c
  let id = "##files" & (if tree: "tree" else: "") & (if only: "only" elif sweeps: "sweep" else: "")
  # The columns after Name are as wide as their words; Name takes the rest, never fewer than
  # `NameChars` characters: a panel too narrow for that scrolls sideways. (A table of the sweeps'
  # columns always does: the room a narrow window has is not enough.)
  let em = igGetFontSize()
  let arrow = 1.2 * em # the sort arrow beside a header
  proc textWidth(s: string): float32 = igCalcTextSize(s.cstring, nil, false, -1).x
  # (the widest word the column can show, "?" and its title included, and the sort arrow)
  var kindWidth = max(textWidth("?"), textWidth("Kind")) + arrow
  for k in RecordingKind: kindWidth = max(kindWidth, textWidth(kindShort(k) & ForcedMark) + arrow)
  var orderWidth = max(textWidth("?"), textWidth("Order")) + arrow
  for g in TraceGrouping:
    for o in TraceSubSort: orderWidth = max(orderWidth,
      textWidth(orderShort(TraceOrder(grouping: g, subSort: o)) & ForcedMark) + arrow)
  let cell = 2 * igGetStyle().CellPadding.x + 1 # its padding and the border between columns
  var needed = textWidth("0".repeat(NameChars)) + cell
  if tree: needed += textWidth("0".repeat(NameChars div 2)) + cell
  if not sweeps:
    let typeWidth = max(textWidth(if ui.signatures > 0: $fkDat else: $fkSegd),
      textWidth("Type") + arrow)
    needed += typeWidth + kindWidth + orderWidth + max(textWidth("999.9 MB"), textWidth("Size") +
        arrow) +
      max(textWidth("2026-10-20"), textWidth("Modified") + arrow) + 5 * cell
  let room = igGetContentRegionAvail().x
  let scroll = sweeps or room < needed
  let tableFlags = if scroll: flags or ImGui_TableFlags_ScrollX.cint else: flags
  let inner = if scroll and not sweeps: needed else: 0'f32
  if not igBeginTable(id.cstring, cint(heads.len), tableFlags, ImVec2_c(x: 0, y: -footer), inner):
    return
  igTableSetupScrollFreeze(0, 1)
  var colAt: array[FileColumn, int]
  var nextCol = 0
  for c in FileColumn: colAt[c] = -1
  template place(col: FileColumn; body: untyped) =
    colAt[col] = nextCol
    inc nextCol
    body
  place fcName:
    igTableSetupColumn("Name", (if only: 0 else: ImGui_TableColumnFlags_DefaultSort.cint) or
      (if sweeps: ImGui_TableColumnFlags_WidthFixed.cint
        else: ImGui_TableColumnFlags_WidthStretch.cint) or
      ImGui_TableColumnFlags_NoHide.cint, (if sweeps: 11 * em else: 2'f32), 0)
  if tree:
    place fcFolder:
      igTableSetupColumn("Folder", ImGui_TableColumnFlags_WidthStretch.cint, 1, 4)
  # With a signature file's columns the name says what a Type column would, and the size and the
  # time of the file are for the column chooser: the room goes to the sweep.
  let hide = if sweeps: ImGui_TableColumnFlags_DefaultHide.cint else: 0.cint
  place fcType:
    igTableSetupColumn("Type", hide, 0, 1)
  # (the room the longest word of the column needs, and the sort arrow's)
  place fcKind:
    igTableSetupColumn("Kind", hide or ImGui_TableColumnFlags_WidthFixed.cint, kindWidth,
      uint32(ord(fcKind)))
  place fcOrder:
    igTableSetupColumn("Order", hide or ImGui_TableColumnFlags_WidthFixed.cint, orderWidth,
      uint32(ord(fcOrder)))
  place fcSize:
    igTableSetupColumn("Size", ImGui_TableColumnFlags_PreferSortDescending.cint or hide, 0, 2)
  place fcModified:
    igTableSetupColumn("Modified", ImGui_TableColumnFlags_PreferSortDescending.cint or hide, 0, 3)
  if sweeps:
    for c in SweepColumns:
      # the first three are shown, the rest hidden until the column chooser shows them
      var flags = ImGui_TableColumnFlags_WidthFixed.cint
      var width = 0'f32
      case c
      of fcTrigger:
        width = (if ui.sameDay: 9 * em else: 14 * em)
        if only: flags = flags or ImGui_TableColumnFlags_DefaultSort.cint
      of fcController, fcVibrator: width = 5 * em
      of fcLength, fcState, fcLimits: width = 7 * em
      else: width = 5.5 * em
      if c notin {fcTrigger, fcController, fcVibrator}:
        flags = flags or ImGui_TableColumnFlags_DefaultHide.cint
      place c:
        igTableSetupColumn(($c).cstring, flags, width, uint32(ord(c)))
  igPushItemFlag(ImGui_ItemFlags_NoTabStop.cint, true) # the list is one stop of Tab
  igTableNextRow(ImGui_TableRowFlags_Headers.cint, 0)
  var pressed = false
  for c, name in heads:
    if igTableSetColumnIndex(cint(c)):
      igTableHeader(name.cstring)
      if headerPressed(): pressed = true
      tip("Click to sort by " & name)
  igPopItemFlag()
  let order = ui.syncSort(st, colAt, igTableGetSortSpecs(), res.commands, pressed)
  ui.table.update(f, ui.filterText, order, ui.sweepFilter(st))
  let chosenRow = ui.table.chosenRow(f, f.chosen)
  let today = getTime()
  ui.keys.beforeRows()
  let clipper = ImGuiListClipper_ImGuiListClipper()
  # (no rows for several folders listed at once: a name alone would not say which one's)
  let dirs = if f.folder.len > 0: f.subfolders.len else: 0
  ImGuiListClipper_Begin(clipper, cint(dirs + ui.table.rows.len), -1)
  if ui.follow and chosenRow >= 0:
    ImGuiListClipper_IncludeItemByIndex(clipper, cint(dirs + chosenRow))
  elif chosenRow < 0 and dirs > 0:
    ImGuiListClipper_IncludeItemByIndex(clipper, 0)
  while ImGuiListClipper_Step(clipper):
    for i in clipper.DisplayStart.int ..< min(clipper.DisplayEnd.int, dirs):
      # with no file shown here, the first folder is where Tab enters the list
      ui.subfolderRow(f, f.subfolders[i], i == 0 and chosenRow < 0, t, marks, res)
    for r in max(clipper.DisplayStart.int - dirs, 0) ..< clipper.DisplayEnd.int - dirs:
      template e: untyped = f.entries[ui.table.rows[r]]
      igTableNextRow(0, 0)
      discard igTableNextColumn()
      let failed = e.path in f.failed
      let x = igGetCursorPosX()
      igPushID_Int(cint(r))
      let survey = e.kind.isSurvey
      let shown = r == chosenRow
      if shown: ui.keys.beforeShownRow()
      pushRowTabStop(shown)
      if igSelectable_Bool("##row", e.path == f.chosen,
          ImGui_SelectableFlags_SpanAllColumns.cint, ImVec2_c(x: 0, y: 0)) and
          e.path != f.chosen and ui.focus.acts:
        res.commands.add(if survey: Command(kind: ckLoadSurvey, paths: @[e.path])
          else: Command(kind: ckShowFile, panel: MainPanel, path: e.path))
      popRowTabStop()
      if e.kind.isSeismic and igBeginPopupContextItem("##filemenu",
          ImGui_PopupFlags_MouseButtonRight.cint):
        marks.mark("files.menu " & e.name)
        treatMenu(e, st.editsWaitTip(e.path), res.commands, marks)
        igEndPopup()
      ui.keys.afterRow()
      igPopID()
      marks.markRow("files.row " & e.name)
      if igIsItemFocused(): marks.markRow("files.focused")
      if r == chosenRow and ui.follow:
        if not igIsItemVisible(): igSetScrollHereY(0.5)
        ui.follow = false
      tip(e.path & "\n" & sizeText(e.size) & ", modified " & dateText(e.modified) &
        (if kindTip(e).len > 0: "\n" & kindTip(e) else: "") &
        (if orderTip(e).len > 0: "\n" & orderTip(e) else: "") & markText(e) &
        (if survey: surveyText(e, st) else: openedText(e, st)) &
        (if failed: "\nIt could not be " & (if survey: "loaded" else: "opened") &
          ": Messages says why." else: ""))
      # The mark and the name, over the row's selectable.
      igSameLine(0, 0)
      igSetCursorPosX(x)
      let mark = markOf(e)
      if mark.len > 0:
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(markColour(e, t)))
        igTextUnformatted(mark.cstring, nil)
        igPopStyleColor(1)
        marks.mark("files.mark " & e.name)
        igSameLine(0, -1)
      if survey and st.survey.findFile(e.path) >= 0:
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
        igTextUnformatted(IconLocation.cstring, nil)
        igPopStyleColor(1)
        marks.mark("files.loaded " & e.name)
        igSameLine(0, -1)
      let badge = st.compareBadge(e.path)
      if 'A' in badge:
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
        igTextUnformatted("A", nil)
        igPopStyleColor(1)
        marks.mark("files.compareA " & e.name)
        igSameLine(0, -1)
      if 'B' in badge:
        igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.series[1]))
        igTextUnformatted("B", nil)
        igPopStyleColor(1)
        marks.mark("files.compareB " & e.name)
        igSameLine(0, -1)
      let dim = e.status == fsWriting
      if failed or dim:
        igPushStyleColor_Vec4(ImGui_Col_Text.cint,
          vec4(if failed: t.roles[rlError] else: t.roles[rlTextDim]))
      igTextUnformatted(e.name.cstring, nil)
      if failed or dim: igPopStyleColor(1)
      if tree:
        discard igTableNextColumn()
        igTextUnformatted(e.folder.cstring, nil)
      discard igTableNextColumn()
      igTextUnformatted(typeText(e).cstring, nil)
      discard igTableNextColumn()
      cellText(kindText(e), e.kindPending, t.roles[rlTextDim])
      discard igTableNextColumn()
      cellText(orderText(e), e.orderPending, t.roles[rlTextDim])
      discard igTableNextColumn()
      let size = sizeText(e.size)
      let w = igCalcTextSize(size.cstring, nil, false, -1).x
      igSetCursorPosX(igGetCursorPosX() + max(0, igGetContentRegionAvail().x - w))
      igTextUnformatted(size.cstring, nil)
      discard igTableNextColumn()
      igTextUnformatted(shortDateText(e.modified, today).cstring, nil)
      if sweeps:
        for c in SweepColumns:
          discard igTableNextColumn()
          let cell = sweepCell(f, e, c, ui.sameDay)
          if cell.text.len > 0:
            let colour = if cell.warn: t.roles[rlWarning] elif cell.muted: t.roles[rlTextDim]
              else: t.roles[rlText]
            igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
            igTextUnformatted(cell.text.cstring, nil)
            igPopStyleColor(1)
            marks.mark("files.cell " & $c & " " & e.name)
          if cell.tip.len > 0 and igIsItemHovered(ImGui_HoveredFlags_ForTooltip.cint) and
              igBeginItemTooltip():
            igTextUnformatted(cell.tip.cstring, nil)
            igEndTooltip()
  ImGuiListClipper_End(clipper)
  ImGuiListClipper_destroy(clipper)
  igEndTable()
  marks.mark("files.table")

proc footer(f: FileList; shown, signatures: int; listed: bool; nameFilter: string;
    sweep: SweepFilter; t: Theme; marks: var Marks; keys: var ListFocus;
    res: var FileListOutput) =
  ## The sentence of `footerText` under the table, with Cancel while the folder is listed.
  var colour = t.roles[rlTextDim]
  let text = footerText(f, shown, signatures, listed, nameFilter, sweep, t, colour)
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(colour))
  igTextWrapped("%s", text.cstring)
  marks.mark("files.footer.text " & text)
  igPopStyleColor(1)
  if f.scanning and f.job != NoJob:
    if igSmallButton("Cancel##filescan"):
      res.commands.add Command(kind: ckCancelJob, job: f.job)
    keys.underList()
    marks.mark("files.cancel")
    focused(marks)
    tip("Stop listing the folder: what was found stays listed")

proc handleKeys(ui: var FileListUi; f: FileList; res: var FileListOutput) =
  ## Up / Down, Page Up / Down, Home / End while the window has the focus
  ## and no text box has the keyboard: the next file is shown.
  let step = stepOf("files keys")
  ui.keys.stepped(step)
  let delta = case step
    of lsNone: 0
    of lsNext: 1
    of lsPrevious: -1
    of lsPageDown: 10
    of lsPageUp: -10
    of lsFirst: -high(int32)
    of lsLast: high(int32)
  if delta != 0:
    let next = ui.table.stepped(f, f.chosen, delta)
    if next.len > 0 and next != f.chosen:
      res.commands.add Command(kind: ckShowFile, panel: MainPanel, path: next)

proc drawFileList*(ui: var FileListUi; title: string; st: AppState; t: Theme;
    marks: var Marks): FileListOutput =
  ## The window, docked or floating like any other, titled `title`. Returns
  ## the commands and actions it asks for.
  # Tab moves between the controls (Dear ImGui's navigation); the arrow keys
  # step through the files (`listkeys`).
  ui.takeFilter(st.windows.files.filter)
  if beginClosable(awFiles, title.cstring):
    ui.focus.watch()
    marks.markWindow("files")
    template f: untyped = st.fileList # a view: a copy would take every entry each frame
    if f.chosen != ui.chosen:
      ui.chosen = f.chosen
      ui.follow = true
    ui.drawFolderRow(st, f, t, marks, result)
    ui.crsLine.drawSurveyCrsLine(st, t, marks)
    # The filter, then "Follow the latest" at the row's end.
    let following = st.settings.files.followLatest
    let label = IconFollow & " " & FollowWords
    let style = igGetStyle()
    let w = igCalcTextSize(label.cstring, nil, false, -1).x + 2 * style.FramePadding.x
    igSetNextItemWidth(max(4 * igGetFontSize(), igGetContentRegionAvail().x - w -
      style.ItemSpacing.x))
    if igInputTextWithHint("##filter", (IconFilter & "  Filter by name").cstring,
        cast[cstring](addr ui.filter[0]), csize_t(ui.filter.len), 0, nil, nil):
      # the user's edit, and only that, goes to the book; until it lands the rows follow
      # the buffer
      let typed = ui.filterText
      if typed != st.windows.files.filter:
        result.commands.add Command(kind: ckWindows, window: widFiles,
          windowPatch: WindowPatch(filter: some(typed)))
    marks.mark("files.filter")
    focused(marks)
    tip("Show only the files whose names (or, with the subfolders included, whose " &
      "subfolders) hold every word typed here")
    igSameLine(0, -1)
    if following: # drawn selected, as the plot's toggles are
      igPushStyleColor_Vec4(ImGui_Col_Button.cint, vec4(t.roles[rlSelection]))
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
    if igButton(label.cstring, ImVec2_c(x: 0, y: 0)): result.toggleFollow = true
    if following: igPopStyleColor(2)
    marks.mark("files.follow")
    focused(marks)
    tip(FollowWords & ": " & (if following: "on" else: "off") & ".\n" & FollowHelp)
    var subs = st.includesSubfolders
    if igCheckbox("Include subfolders##filesubs", addr subs):
      result.commands.add Command(kind: ckSubfolders, subfolders: subs)
    marks.mark("files.subfolders")
    focused(marks)
    tip("List the seismic files of every folder below this one too, with the folder " &
      "each is in shown in the Folder column. Kept with the project when one is open, " &
      "else in the settings.")
    ui.refreshValues(f)
    if ui.signatures > 0 or not st.settings.files.listSignatureFiles:
      igSameLine(0, -1)
      var listed = st.settings.files.listSignatureFiles
      if igCheckbox("Signature files##filesigs", addr listed): result.toggleSignatures = true
      marks.mark("files.signatures")
      focused(marks)
      tip("List a vibrator controller's .dat and .vib signature files, step through them and " &
        "follow them like seismic files. Off: they stay in the scan, counted, and are left out " &
        "of the table, the arrow keys and Follow the latest; an explicit open always works.")
    ui.drawSweepFilters(st, t, marks, result.commands)
    ui.keys.afterLast()
    ui.drawRows(st, f, t, marks, result)
    footer(f, ui.table.rows.len, ui.signatures, st.settings.files.listSignatureFiles,
      ui.filterText, ui.sweepFilter(st), t, marks, ui.keys, result)
    marks.mark("files.footer")
    let wait = st.listingWait()
    if wait.kind != wkNone:
      # The folder's drive does not answer: said, with Cancel and Retry.
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlWarning]))
      igTextWrapped("%s", (IconWarning & "  " & wait.words).cstring)
      igPopStyleColor(1)
      marks.mark("files.wait")
      if wait.job != NoJob:
        if igSmallButton("Cancel##filewait"):
          result.commands.add Command(kind: ckCancelJob, job: wait.job)
        ui.keys.underList()
        marks.mark("files.wait.cancel")
        focused(marks)
        tip("Stop listing the folder")
        igSameLine(0, -1)
      if igSmallButton((IconRefresh & " Retry##filewait").cstring):
        result.commands.add Command(kind: ckRetry, panel: NoPanel)
      ui.keys.underList()
      marks.mark("files.wait.retry")
      focused(marks)
      tip("List the folder again")
    ui.keys.afterControls()
    ui.handleKeys(f, result)
    # The file a step down would show, prepared in the background (core
    # decides whether, by the setting); found again when the choice changes,
    # or while there was none yet and the list changed.
    if f.chosen.len > 0 and (f.chosen != ui.nextOf or
        (ui.toldNext.len == 0 and f.revision != ui.nextRev)):
      ui.nextOf = f.chosen
      ui.nextRev = f.revision
      let next = ui.table.stepped(f, f.chosen, 1)
      ui.toldNext = if next != f.chosen: next else: ""
      if ui.toldNext.len > 0:
        result.commands.add Command(kind: ckPrepare, panel: MainPanel, path: ui.toldNext)
  ui.focus.settle()
  igEnd()
  # Outside the window, so a collapsed one keeps it drawn.
  result.crsCode = ui.crsLine.drawSurveyCrsChooser(st, t, marks, result.needCatalog)

proc pollGridFolders*(ui: var FileListUi; st: var AppState) =
  ## Handles the coordinate-system chooser's grid job results while it is closed.
  ui.crsLine.pollGridFolders(st)
