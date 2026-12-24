## SDL3-backed shell services, behind plain Nim types: native file dialogs, the
## system light/dark theme, the window icon, and the tray icon with its menu. Only `ui/` may import SDL
## (docs/architecture.md), so these live here rather than in `platform/`.
##
## Results reach the frame loop as `ShellEvent`s on a thread-safe queue that it
## drains once per frame with `pollShellEvents`. SDL calls a dialog's callback
## later, on whatever thread it likes: the main thread during event pumping
## (Linux portal) or a short-lived thread of its own (Windows). That callback
## therefore touches no Nim heap: it copies the result into SDL-allocated memory
## and links it into a mutex-protected list, which `pollShellEvents` turns into
## events on the main thread.
##
## The window icon (`res/viewSEG-64.png`) is the 64-pixel PNG image of
## `res/viewSEG.ico`, extracted as is; replace both together.
##
## The tray (`showTray`): SDL's, with the program's icon and a menu of
## `TrayAction`s, whose clicks arrive as `seTray` events. SDL calls a tray
## entry's callback on the main thread, while events are pumped (Windows:
## the tray's window procedure; Linux: GTK's loop), so it queues the event
## directly. On Linux SDL uses AppIndicator (libayatana-appindicator through
## GTK), which needs a StatusNotifier host in the desktop's bar to be seen;
## SDL makes the tray whether or not one is there, so `askTrayHost` asks the
## session bus first (`platform/trayhost`), off the UI thread.
## Hiding the tray and `SDL_Quit` remove the icon. On Windows `platform/trayguard`
## also removes it on an unhandled Nim exception on any thread or a fatal signal
## delivered to its handler. A fault that reaches only the top-level filter (a
## worker thread's) ends the process before those handlers, so the icon can stay
## behind; one delivered as a signal runs them first.

import std/[atomics, locks, options, strutils, typedthreads]
from std/os import getEnv
import sdl3_nim
from ../../core/filekinds import SpsKinds, fkP1, surveyExtensions
import ../../platform/[trayguard, trayhost]
when defined(windows):
  import ../../platform/chrome # the tray icon's image at the notification area's size

export TrayHost

type
  SystemTheme* = enum
    ## The OS light/dark setting.
    stUnknown = "unknown", stLight = "light", stDark = "dark"

  DialogKind* = enum
    dkOpenFile = "Open file",                  ## one seismic file
    dkOpenFiles = "Open files",                ## several seismic files
    dkOpenFolder = "Open folder",              ## one folder
    dkExportSettings = "Export settings",      ## a NIF file to write (a save dialog)
    dkImportSettings = "Import settings",      ## a NIF file to read
    dkExportLayout = "Export layout",          ## a NIF file to write (a save dialog)
    dkImportLayout = "Import layout",          ## a NIF file to read
    dkExportLog = "Export messages"            ## a text file to write (a save dialog)
    dkImportEdits = "Import trace edits"       ## a CSV or NIF list to read
    dkExportEdits = "Export trace edits"       ## a CSV or NIF list to write
    dkJoinFiles = "Add survey files"           ## survey files to import: SPS or SEG P1
    dkOpenProject = "Open project"             ## a project's folder
    dkProjectPlace = "Place of the project"    ## the folder a new project is made in
    dkProjectData = "Add a data folder"        ## a data folder of a project
    dkLocateFolder = "Locate a data folder",   ## where a project's missing data folder is now
    dkExportMissing = "Export missing traces", ## a CSV file to write (a save dialog)
    dkExportQuality = "Export trace quality",  ## a CSV file to write (a save dialog)
    dkExportVibFolder = "Export vibrator QC",  ## a CSV file to write (a save dialog)
    dkOutputSource = "Output source",          ## the folder whose seismic files are written
    dkOutputDest = "Output destination",       ## the folder those files are written into
    dkShotLog = "Shot log",                    ## one shot log to import: CSV, text or TSV
    dkCutDest = "Slice destination"            ## the folder a slice by shot log is written into
    dkCutSourceFolder = "Slice source folder"  ## the folder whose recordings a slice by shot log cuts
    dkMissingFolder = "Missing traces folder"  ## the folder whose files the Missing traces window checks
    dkQualityFolder = "Trace quality folder"   ## the folder whose files the Trace quality window measures
    dkExportShotSps = "Export SPS"             ## an SPS file to write (a save dialog)
    dkOutputLog = "Output log"                 ## a text file to write (a save dialog)
    dkOutputText = "Text header file"          ## a text file or a SEG-Y file whose text header is read
    dkVibFolder = "Vibrator QC folder"         ## the folder whose signature files are judged
    dkVibFiles = "Vibrator QC files"           ## signature files to judge
    dkAddUnderlay = "Add underlay"             ## GeoTIFF files to draw under the map
    dkFindUnderlay = "Find underlay"           ## the file a missing underlay moved to

    dkExportMissingPdf = "Export missing traces PDF"
      ## A PDF file to write (a save dialog).

func pickerName*(kind: DialogKind): string =
  ## The stable name the settings keep a picker's last folder under: it never
  ## follows the enum's order or its labels, so a new dialog shifts nothing.
  case kind
  of dkOpenFile: "openFile"
  of dkOpenFiles: "openFiles"
  of dkOpenFolder: "openFolder"
  of dkExportSettings: "exportSettings"
  of dkImportSettings: "importSettings"
  of dkExportLayout: "exportLayout"
  of dkImportLayout: "importLayout"
  of dkExportLog: "exportMessages"
  of dkImportEdits: "importEdits"
  of dkExportEdits: "exportEdits"
  of dkJoinFiles: "joinFiles"
  of dkOpenProject: "openProject"
  of dkProjectPlace: "projectPlace"
  of dkProjectData: "projectData"
  of dkLocateFolder: "locateFolder"
  of dkExportMissing: "exportMissing"
  of dkExportMissingPdf: "exportMissingPdf"
  of dkExportQuality: "exportQuality"
  of dkExportVibFolder: "exportVibFolder"
  of dkOutputSource: "outputSource"
  of dkOutputDest: "outputDest"
  of dkShotLog: "shotLog"
  of dkCutDest: "cutDest"
  of dkCutSourceFolder: "cutSourceFolder"
  of dkMissingFolder: "missingFolder"
  of dkExportShotSps: "exportShotSps"
  of dkOutputLog: "outputLog"
  of dkOutputText: "outputText"
  of dkQualityFolder: "qualityFolder"
  of dkVibFolder: "vibFolder"
  of dkVibFiles: "vibFiles"
  of dkAddUnderlay: "addUnderlay"
  of dkFindUnderlay: "findUnderlay"

func isFolderDialog*(kind: DialogKind): bool =
  ## Whether the dialog chooses a folder (its answer is the place to remember).
  kind in {dkOpenFolder, dkOpenProject, dkProjectPlace, dkProjectData, dkLocateFolder,
    dkOutputSource, dkOutputDest, dkCutDest, dkCutSourceFolder, dkMissingFolder,
    dkQualityFolder, dkVibFolder}

func isSaveDialog*(kind: DialogKind): bool =
  ## Whether the dialog names a file to write.
  kind in {dkExportSettings, dkExportLayout, dkExportLog, dkExportEdits, dkExportMissing,
    dkExportMissingPdf, dkExportQuality, dkExportVibFolder, dkExportShotSps, dkOutputLog}

type
  ShellEventKind* = enum
    sePathsChosen,  ## a dialog returned `paths` (at least one)
    seCancelled,    ## a dialog was closed without a choice
    seDialogFailed, ## a dialog could not be shown; `error` says why
    seThemeChanged  ## the OS switched to `theme`
    seTray          ## an entry of the tray's menu was clicked: `action`

  TrayAction* = enum
    ## The tray menu's entries, in order; the string is the label.
    taShow = "Show viewSEG", taOpenFile = "Open file...", taQuit = "Quit"

  ShellEvent* = object
    ## Something the OS shell reports to the application.
    case kind*: ShellEventKind
    of sePathsChosen, seCancelled, seDialogFailed:
      dialog*: DialogKind
      paths*: seq[string]
      error*: string
    of seThemeChanged:
      theme*: SystemTheme
    of seTray:
      action*: TrayAction

  ShellQueue* = object
    ## A FIFO of shell events: any Nim thread pushes, the frame loop drains.
    lock: Lock
    items: seq[ShellEvent]

proc initShellQueue*(q: var ShellQueue) =
  initLock(q.lock)
  q.items = @[]

proc deinitShellQueue*(q: var ShellQueue) =
  deinitLock(q.lock)

proc push*(q: var ShellQueue; ev: sink ShellEvent) =
  ## Appends `ev`; safe from any Nim thread.
  withLock q.lock:
    q.items.add ev

proc drain*(q: var ShellQueue): seq[ShellEvent] =
  ## Every queued event, oldest first, leaving the queue empty.
  withLock q.lock:
    result = move(q.items)

# ------------------------------------------------- dialog results, C side --
# What a dialog callback hands over: one SDL_malloc block per result, with the
# strings packed after the header as NUL-terminated runs.

type
  Pending = object
    next: ptr Pending
    dialog: DialogKind
    outcome: ShellEventKind
    count: int ## strings in `text`: paths, or 1 for the error
    text: UncheckedArray[char]

var
  pendingLock: Lock
  pendingHead, pendingTail: ptr Pending
  events: ShellQueue
initLock(pendingLock)
events.initShellQueue()

# Only a signal crosses SDL. The payload stays in the shell queue even
# when SDL cannot accept more events and the loop must poll it anyway.
let shellWake = SDL_RegisterEvents(1)

var wakeWanted: Atomic[bool]
wakeWanted.store(true)

{.push stackTrace: off, checks: off.}
proc wakeWindow() {.raises: [], gcsafe.} =
  ## Wakes the frame loop's wait. It runs on threads Nim does not know (a dialog
  ## callback), so it is in this block with its caller. Nothing is pushed
  ## while `wakeWanted` is off: no wait is there to wake.
  if wakeWanted.load:
    var event = SDL_Event(type_field: shellWake)
    discard SDL_PushEvent(addr event)

proc enqueueResult(dialog: DialogKind; filelist: ptr UncheckedArray[cstring];
    errorText: cstring) {.raises: [], gcsafe.} =
  ## Copies a dialog result into C memory and links it into the pending list.
  ## No Nim allocation: it may run on a thread Nim does not know.
  let errorText = if errorText.isNil: cstring"" else: errorText
  var
    outcome = sePathsChosen
    count = 0
    bytes = 0
  if filelist.isNil:
    outcome = seDialogFailed
    count = 1
    bytes = errorText.len + 1
  else:
    while not filelist[count].isNil:
      bytes += filelist[count].len + 1
      inc count
    if count == 0:
      outcome = seCancelled
  let p = cast[ptr Pending](SDL_malloc(csize_t(sizeof(Pending) + bytes)))
  if not p.isNil:
    p.next = nil
    p.dialog = dialog
    p.outcome = outcome
    p.count = count
    var at = 0
    for i in 0 ..< count:
      let s = if filelist.isNil: errorText else: filelist[i]
      let n = s.len + 1
      copyMem(addr p.text[at], s, n)
      at += n
    withLock pendingLock:
      if pendingTail.isNil:
        pendingHead = p
      else:
        pendingTail.next = p
      pendingTail = p
    wakeWindow()

proc onDialogResult(userdata: pointer; filelist: ptr cstring; filter: cint) {.cdecl.} =
  ## SDL's dialog callback. `filelist` is nil on error, empty when cancelled.
  enqueueResult(DialogKind(cast[int](userdata)), cast[ptr UncheckedArray[cstring]](filelist),
    if filelist.isNil: SDL_GetError() else: nil)
{.pop.}

proc takePending(): seq[ShellEvent] =
  ## Converts the pending dialog results into events (main thread).
  var p: ptr Pending
  withLock pendingLock:
    p = pendingHead
    pendingHead = nil
    pendingTail = nil
  result = @[]
  while not p.isNil:
    var strings: seq[string]
    var at = 0
    for _ in 0 ..< p.count:
      let s = cast[cstring](addr p.text[at])
      strings.add $s
      at += s.len + 1
    case p.outcome
    of seDialogFailed:
      result.add ShellEvent(kind: seDialogFailed, dialog: p.dialog,
        error: if strings.len > 0 and strings[0].len > 0: strings[0] else: "unknown error")
    of seCancelled:
      result.add ShellEvent(kind: seCancelled, dialog: p.dialog)
    else:
      result.add ShellEvent(kind: sePathsChosen, dialog: p.dialog, paths: strings)
    let next = p.next
    SDL_free(p)
    p = next

proc flushPending() =
  ## Moves the pending dialog results into the queue, so that they keep their
  ## place before any event queued after them.
  for ev in takePending():
    events.push ev

proc pollShellEvents*(): seq[ShellEvent] =
  ## Every shell event since the last call, oldest first. Call it once per frame
  ## on the main thread.
  flushPending()
  events.drain()

proc wakeWhenWaiting*(wanted: bool) =
  ## Whether a shell event also wakes the frame loop's wait. The loop turns it
  ## off when it never waits (idle drawing off, or a test drives the frames).
  wakeWanted.store(wanted)

proc postShellEvent*(ev: sink ShellEvent) =
  ## Queues `ev`, always, and signals SDL to wake the frame loop's wait only
  ## while `wakeWhenWaiting` is on. Safe from any Nim thread.
  flushPending()
  events.push ev
  wakeWindow()

# ---------------------------------------------------------------- dialogs --

const
  # .sps names no kind (its records do), so the extension table leaves it out.
  spsFilterPatterns = "sps;" & surveyExtensions(SpsKinds).join(";")
  p1FilterPatterns = surveyExtensions({fkP1}).join(";")
  surveyFilterPatterns = spsFilterPatterns & ";" & p1FilterPatterns

let seismicFilters = [
  SDL_DialogFileFilter(name: "Seismic and survey files",
    pattern: "sgy;segy;sgd;segd;sg2;dat;vib;" & surveyFilterPatterns),
  SDL_DialogFileFilter(name: "Seismic and signature files",
    pattern: "sgy;segy;sgd;segd;sg2;dat;vib"),
  SDL_DialogFileFilter(name: "Survey files (SPS, SEG P1)", pattern: surveyFilterPatterns),
  SDL_DialogFileFilter(name: "Vibrator signature files (*.dat, *.vib)", pattern: "dat;vib"),
  SDL_DialogFileFilter(name: "SEG-Y (*.sgy, *.segy)", pattern: "sgy;segy"),
  SDL_DialogFileFilter(name: "SEG-D (*.sgd, *.segd)", pattern: "sgd;segd"),
  SDL_DialogFileFilter(name: "SEG-2 (*.sg2)", pattern: "sg2"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]
  ## Module-lifetime storage: SDL reads the filters until the callback runs.
  ## Patterns match case-insensitively on every platform SDL supports.

let signatureFilters = [
  SDL_DialogFileFilter(name: "Vibrator signature files (*.dat, *.vib)", pattern: "dat;vib"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let nifFilters = [
  SDL_DialogFileFilter(name: "viewSEG settings and layouts (*.nif)", pattern: "nif"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let joinFilters = [
  SDL_DialogFileFilter(name: "Survey files (SPS, SEG P1)",
    pattern: surveyFilterPatterns & ";txt;tsv"),
  SDL_DialogFileFilter(name: "SPS files", pattern: spsFilterPatterns),
  SDL_DialogFileFilter(name: "SEG P1 files", pattern: p1FilterPatterns),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let editsFilters = [
  SDL_DialogFileFilter(name: "Trace edits (*.csv, *.nif)", pattern: "csv;nif"),
  SDL_DialogFileFilter(name: "CSV table (*.csv)", pattern: "csv"),
  SDL_DialogFileFilter(name: "viewSEG trace edits (*.nif)", pattern: "nif"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let logFilters = [
  SDL_DialogFileFilter(name: "Text (*.log, *.txt)", pattern: "log;txt"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let csvFilters = [
  SDL_DialogFileFilter(name: "CSV table (*.csv)", pattern: "csv"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let pdfFilters = [
  SDL_DialogFileFilter(name: "PDF (*.pdf)", pattern: "pdf"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let spsFilters = [
  SDL_DialogFileFilter(name: "SPS (*.sps, *.s01)", pattern: "sps;s01"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let underlayFilters = [
  SDL_DialogFileFilter(name: "GeoTIFF (*.tif, *.tiff)", pattern: "tif;tiff"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let textHeaderFilters = [
  SDL_DialogFileFilter(name: "Text or SEG-Y files", pattern: "txt;text;hdr;sgy;segy"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

let shotLogFilters = [
  SDL_DialogFileFilter(name: "Shot log (*.csv, *.txt, *.tsv)", pattern: "csv;txt;tsv"),
  SDL_DialogFileFilter(name: "All files", pattern: "*")]

var startAt: string
  ## where the last dialog started: SDL may read it until the dialog is shown

const DialogParentEnvVar* = "VIEWSEG_DIALOG_PARENT"
  ## `none` opens dialogs without a parent window and `window` always gives them
  ## one. Unset, the desktop decides: see `wantsParent`.

func wantsParent(setting, videoDriver: string; waylandSession: bool): bool =
  ## Whether dialogs get a parent window. `setting` is the value of
  ## `DialogParentEnvVar`. Left to the desktop, an X11 window on a Wayland desktop
  ## (the app under Xwayland) gets none: the portal's dialog cannot attach to it and
  ## is then drawn with an outline larger than its box.
  case setting.strip.toLowerAscii
  of "none": false
  of "window": true
  else: not (waylandSession and videoDriver == "x11")

proc showDialog*(kind: DialogKind; parentWindowId = 0'u32; location = "") =
  ## Opens the native dialog for `kind` and returns at once; the outcome arrives
  ## later from `pollShellEvents`. The dialog is modal to the window with SDL id
  ## `parentWindowId` (0 for none), where the desktop can attach it (`wantsParent`),
  ## and starts in the folder or at the file `location` ("" for the desktop's
  ## choice; not every desktop honours it). Main thread only.
  let
    waylandSession = getEnv("WAYLAND_DISPLAY").len > 0 or
      getEnv("XDG_SESSION_TYPE") == "wayland"
    attach = parentWindowId != 0 and wantsParent(getEnv(DialogParentEnvVar),
      $SDL_GetCurrentVideoDriver(), waylandSession)
    parent = if attach: SDL_GetWindowFromID(parentWindowId) else: nil
    userdata = cast[pointer](kind.int)
  startAt = location
  let at = if startAt.len > 0: startAt.cstring else: nil
  case kind
  of dkOpenFile, dkOpenFiles:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr seismicFilters[0],
      seismicFilters.len.cint, at, kind == dkOpenFiles)
  of dkOpenFolder, dkOpenProject, dkProjectPlace, dkProjectData, dkLocateFolder,
      dkOutputSource, dkOutputDest, dkCutDest, dkCutSourceFolder, dkMissingFolder,
      dkQualityFolder, dkVibFolder:
    SDL_ShowOpenFolderDialog(onDialogResult, userdata, parent, at, false)
  of dkImportSettings, dkImportLayout:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr nifFilters[0],
      nifFilters.len.cint, at, false)
  of dkExportSettings, dkExportLayout:
    SDL_ShowSaveFileDialog(onDialogResult, userdata, parent, addr nifFilters[0],
      nifFilters.len.cint, at)
  of dkExportLog, dkOutputLog:
    SDL_ShowSaveFileDialog(onDialogResult, userdata, parent, addr logFilters[0],
      logFilters.len.cint, at)
  of dkImportEdits:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr editsFilters[0],
      editsFilters.len.cint, at, false)
  of dkExportEdits:
    SDL_ShowSaveFileDialog(onDialogResult, userdata, parent, addr editsFilters[0],
      editsFilters.len.cint, at)
  of dkJoinFiles:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr joinFilters[0],
      joinFilters.len.cint, at, true)
  of dkVibFiles:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr signatureFilters[0],
      signatureFilters.len.cint, at, true)
  of dkAddUnderlay:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr underlayFilters[0],
      underlayFilters.len.cint, at, true)
  of dkFindUnderlay:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr underlayFilters[0],
      underlayFilters.len.cint, at, false)
  of dkExportMissing, dkExportQuality, dkExportVibFolder:
    SDL_ShowSaveFileDialog(onDialogResult, userdata, parent, addr csvFilters[0],
      csvFilters.len.cint, at)
  of dkExportMissingPdf:
    SDL_ShowSaveFileDialog(onDialogResult, userdata, parent, addr pdfFilters[0],
      pdfFilters.len.cint, at)
  of dkExportShotSps:
    SDL_ShowSaveFileDialog(onDialogResult, userdata, parent, addr spsFilters[0],
      spsFilters.len.cint, at)
  of dkOutputText:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr textHeaderFilters[0],
      textHeaderFilters.len.cint, at, false)
  of dkShotLog:
    SDL_ShowOpenFileDialog(onDialogResult, userdata, parent, addr shotLogFilters[0],
      shotLogFilters.len.cint, at, false)

# ------------------------------------------------------------------ theme --

proc systemTheme*(): SystemTheme =
  ## The OS light/dark setting now. Main thread only.
  case SDL_GetSystemTheme()
  of SDL_SYSTEM_THEME_LIGHT: stLight
  of SDL_SYSTEM_THEME_DARK: stDark
  else: stUnknown

proc noteSdlEvent*(eventType: uint32) =
  ## Lets the shell see the type of each SDL event the frame loop polls; a
  ## system theme change becomes a `seThemeChanged` event.
  if eventType == SDL_EVENT_SYSTEM_THEME_CHANGED.uint32:
    postShellEvent ShellEvent(kind: seThemeChanged, theme: systemTheme())

# ------------------------------------------------------------------ icons --

const
  iconPng = staticRead("../../../../res/viewSEG-64.png")
  iconFile = staticRead("../../../../res/viewSEG.ico") ## the executable's icon, every size

proc setIconHints*() =
  ## Windows: SDL takes the window and taskbar icons from the executable's
  ## icon resource 1 (`platform/winres`). Call before creating a window.
  discard SDL_SetHint(SDL_HINT_WINDOWS_INTRESOURCE_ICON, "1")
  discard SDL_SetHint(SDL_HINT_WINDOWS_INTRESOURCE_ICON_SMALL, "1")

proc setWindowIcon*(windowId: uint32): bool =
  ## Sets the window icon from the embedded PNG (X11; elsewhere the OS takes it
  ## from the executable or the .desktop file). False, with SDL's error in
  ## `SDL_GetError`, when the image or the window is unusable.
  let window = SDL_GetWindowFromID(windowId)
  let io = SDL_IOFromConstMem(iconPng.cstring, iconPng.len.csize_t)
  let icon = if io.isNil: nil else: SDL_LoadPNG_IO(io, true)
  if window.isNil or icon.isNil:
    result = false
  else:
    result = SDL_SetWindowIcon(window, icon)
  if not icon.isNil:
    SDL_DestroySurface(icon)

# ------------------------------------------------------------------- tray --

const
  TrayTooltip = "viewSEG"
  TrayWindowClass = "SDL_TRAY" ## the class of SDL's hidden tray window on Windows

var
  tray: ptr SDL_Tray
  trayEntries: array[TrayAction, ptr SDL_TrayEntry]
  traysMade = 0 ## trays made in this run (SDL's icon ids grow with each)

proc onTrayEntry(userdata: pointer; entry: ptr SDL_TrayEntry) {.cdecl.} =
  ## SDL's tray callback (main thread, during event pumping).
  postShellEvent ShellEvent(kind: seTray, action: TrayAction(cast[int](userdata)))

proc dropTrayIcons() {.nimcall, gcsafe, raises: [].} =
  ## The last thing done on a fatal signal: the tray icon taken away.
  discard removeTrayIcons()

var
  hostThread: Thread[void]
  hostAnswer: Atomic[int] ## -2 never asked, -1 asking, else a `TrayHost`
  hostThreadUsed = false
hostAnswer.store -2

proc askHost() {.thread.} =
  hostAnswer.store ord(probeTrayHost())

proc askTrayHost*() =
  ## Starts asking whether a tray icon would be seen (`platform/trayhost`),
  ## off this thread; `trayHostAnswer` gives the answer. Nothing when a
  ## question is still out. On Windows the answer is there at once.
  if hostAnswer.load != -1:
    when defined(windows) or defined(macosx):
      hostAnswer.store ord(thPresent)
    else:
      if hostThreadUsed: joinThread(hostThread) # the last question's, long done
      hostAnswer.store -1
      createThread(hostThread, askHost)
      hostThreadUsed = true

proc trayHostAnswer*(): Option[TrayHost] =
  ## The answer to the last `askTrayHost`; none while it is out or never asked.
  let a = hostAnswer.load
  if a >= 0: some(TrayHost(a)) else: none(TrayHost)

proc forgetTrayHost*() =
  ## Drops the last answer: `trayHostAnswer` is none until the next
  ## `askTrayHost` answers (the bar may have come or gone since).
  if hostAnswer.load >= 0: hostAnswer.store -2

proc trayShown*(): bool =
  ## The tray icon is there.
  not tray.isNil

proc showTray*(): string =
  ## Puts the program's icon in the tray, with its menu (`TrayAction`);
  ## nothing when it is there. Returns "" or why it cannot be shown (no
  ## AppIndicator library). Main thread. Ask `askTrayHost` first: SDL makes a
  ## tray on Linux whether or not anything will show it.
  result = ""
  if tray.isNil:
    # Windows: the icon file's own image at the notification area's size
    # (SDL's default is the 32-pixel icon, scaled down by the shell); elsewhere
    # SDL writes the image to a file for AppIndicator, which scales it.
    var icon: ptr SDL_Surface = nil
    let png = when defined(windows): iconImage(iconFile, trayIconSize()) else: iconPng
    if png.len > 0:
      let io = SDL_IOFromConstMem(png.cstring, png.len.csize_t)
      if not io.isNil: icon = SDL_LoadPNG_IO(io, true)
    tray = SDL_CreateTray(icon, TrayTooltip)
    if not icon.isNil: SDL_DestroySurface(icon)
    if tray.isNil:
      let why = $SDL_GetError()
      result = if why.len > 0: why else: "this desktop has no tray"
    else:
      let menu = SDL_CreateTrayMenu(tray)
      for a in TrayAction:
        if a == taQuit:
          discard SDL_InsertTrayEntryAt(menu, -1, nil, SDL_TRAYENTRY_BUTTON) # a separator
        trayEntries[a] = SDL_InsertTrayEntryAt(menu, -1, cstring($a), SDL_TRAYENTRY_BUTTON)
        if not trayEntries[a].isNil:
          SDL_SetTrayEntryCallback(trayEntries[a], onTrayEntry, cast[pointer](a.int))
      when defined(windows):
        inc traysMade
        let entries = ord(TrayAction.high) + 2 # the actions and the separator
        prepareTrayRemoval(TrayWindowClass, trayIdBound(traysMade, entries))
        guardFatalSignals(dropTrayIcons)
        guardUnhandled(dropTrayIcons)

proc hideTray*() =
  ## Takes the icon out of the tray; nothing when it is not there. Main
  ## thread. (`SDL_Quit` does it too.)
  if not tray.isNil:
    forgetTrayRemoval() # before its window goes
    SDL_DestroyTray(tray)
    tray = nil
    for a in TrayAction: trayEntries[a] = nil

proc trayMenu*(): seq[string] =
  ## The labels of the tray menu's entries as SDL holds them, "" for a
  ## separator; none while the tray is hidden.
  result = @[]
  if not tray.isNil:
    var n: cint = 0
    let entries = SDL_GetTrayEntries(SDL_GetTrayMenu(tray), addr n)
    if not entries.isNil:
      let list = cast[ptr UncheckedArray[ptr SDL_TrayEntry]](entries)
      for i in 0 ..< n.int:
        let label = SDL_GetTrayEntryLabel(list[i])
        result.add(if label.isNil: "" else: $label)

proc clickTray*(a: TrayAction) =
  ## Clicks entry `a` of the tray menu as the user would (tests); its event
  ## comes from `pollShellEvents`.
  if not trayEntries[a].isNil:
    SDL_ClickTrayEntry(trayEntries[a])
