## The program's look between frames: the theme in use (Window > Theme, the
## system's light or dark mode, a theme given at start), its preview while the
## pointer rests on an entry of Window > Theme, the fonts it names and the display
## scale. `Look` keeps its fields to itself; `ui/imgui/app` holds one and calls
## these routines with the application state, which keeps the settings' theme
## and the log. Fonts and styles change only between frames.

import std/[options, os]
import ../../core/state
import ../../view/theme
import fonts, frames, menus, messages, shell, style

type
  Look* = object
    ## The theme, its fonts and the display scale the frontend draws with.
    choice: ThemeChoice
    system: SystemTheme
    themes: seq[ThemeFile]       ## the theme files found, user's first
    selected: string             ## the chosen theme file's name; "" follows the system
    theme: Theme
    scale: float32
    fontDirs: seq[string]
    fonts: Fonts
    messages: Messages           ## the frontend's messages, on their way to the log
    pendingTheme: Option[string] ## picked in the menu, applied after the frame
    previewWanted: Option[string]
      ## the theme the pointer rests on in Window > Theme ("" for Follow system),
      ## drawn after the frame until the submenu closes (`followPreview`)
    previewing: bool ## `theme` is a preview of `previewName`
    previewName: string
    beforePreview: Theme ## the theme the preview replaced, to go back to
    previewKept: bool ## the preview ends with a pick of another theme
    appliedTheme: string ## the settings' theme last followed

func choice*(k: Look): ThemeChoice {.inline.} =
  ## Light, dark or the system's mode, as given at start.
  k.choice

func system*(k: Look): SystemTheme {.inline.} =
  ## The system's light or dark mode, as last told.
  k.system

func themes*(k: Look): lent seq[ThemeFile] {.inline.} =
  ## The theme files found at start, the user's first.
  k.themes

func selected*(k: Look): lent string {.inline.} =
  ## The chosen theme file's name or path; "" follows the system.
  k.selected

func theme*(k: Look): lent Theme {.inline.} =
  ## The theme drawn with now: the chosen one, or the one previewed.
  k.theme

func scale*(k: Look): float32 {.inline.} =
  ## The main window's UI scale (1 = 100 %).
  k.scale

func fonts*(k: Look): lent Fonts {.inline.} =
  ## The fonts the theme names, loaded.
  k.fonts

proc themeDirs(userDir: string; assetDirs: openArray[string]): seq[string] =
  result = @[userDir]
  for d in assetDirs:
    result.add d / "themes"

proc initLook*(choice: ThemeChoice; system: SystemTheme; selected, userThemeDir: string;
    assetDirs: openArray[string]; scale: float32): Look =
  ## The look at start: the theme files of `userThemeDir` (searched first) and
  ## of each asset folder's `themes/`, the fonts of each asset folder's
  ## `fonts/`. The theme files are read here for the menu's list; no theme is
  ## put in use and no font is loaded until `setTheme`.
  result = Look(choice: choice, system: system, selected: selected,
    themes: themeFiles(themeDirs(userThemeDir, assetDirs)), scale: scale)
  for d in assetDirs:
    result.fontDirs.add d / "fonts"

proc markFollowed*(k: var Look; core: AppState) =
  ## Takes the settings' theme now as followed already (at start, once the
  ## settings are read), so `followSettings` acts only on a change.
  k.appliedTheme = core.settings.theme

proc pickTheme(k: var Look; core: var AppState): Theme =
  ## The theme to draw with now: the selected file, else the default file for
  ## the system's (or the forced) mode, else the built-in theme.
  ## A theme named but found nowhere (one viewSEG no longer ships, such as
  ## Retro 82 and Ristretto, or a file since removed) gives way to Follow
  ## system, said once, and the settings follow the system from then on.
  let mode = resolveTheme(k.choice, k.system)
  var path = ""
  var listed = -1
  proc find(k: Look; wanted: string; path: var string; listed: var int) =
    for i, f in k.themes:
      if f.name == wanted: (path, listed) = (f.path, i)
    if path.len == 0 and fileExists(wanted):
      path = wanted
  if k.selected.len > 0:
    find(k, k.selected, path, listed)
    if path.len == 0:
      const NoLongerShipped = ["retro-82", "ristretto"] # their licences do not allow it
      k.messages.add "The theme `" & k.selected & "` is not here" &
        (if k.selected in NoLongerShipped: " (it no longer comes with viewSEG)" else: "") &
        ": following the system's theme instead. Its colors.toml in your themes folder " &
        "(viewSEG --paths) brings it back.", mlInfo
      if core.settings.theme == k.selected:
        var s = core.settings
        s.theme = ""
        core.apply Command(kind: ckSettings, settings: s)
        k.appliedTheme = ""
      k.selected = ""
  if k.selected.len == 0:
    find(k, DefaultThemeNames[mode], path, listed)
  if path.len == 0:
    result = builtinTheme(mode)
  elif listed >= 0 and themeStamp(path) == k.themes[listed].stamp:
    # As read at start, so a pick parses nothing on the UI thread; a file
    # changed since (being edited) is read again below.
    result = k.themes[listed].theme
    for p in k.themes[listed].problems:
      k.messages.add p, mlWarning
  else:
    var problems: seq[string] = @[]
    result = loadTheme(path, mode, problems) # at most `MaxThemeBytes`
    for p in problems:
      k.messages.add p, mlWarning
  k.messages.add "Theme: " & result.name & " (" &
    (if path.len > 0: path else: "built in") & ")"

proc restyle(k: var Look) =
  ## The theme on every widget and on the frames the OS draws around the
  ## windows (a theme set, a preview, a new display scale).
  applyStyle(k.theme, k.scale)
  dressWindows(lookOf(k.theme))

proc flushMessages(k: var Look; core: var AppState) =
  ## Moves what the theme and the fonts said into the log.
  for m in k.messages.items:
    core.report(severityOf(m.level), "", m.text)
  k.messages.items.setLen 0

proc setTheme*(k: var Look; core: var AppState) =
  ## Loads the theme `pickTheme` names, with its fonts, and restyles; what it
  ## says goes to `core`'s log. Between frames.
  k.theme = k.pickTheme(core)
  k.previewing = false # what is set now replaces a preview
  k.fonts.load(k.theme, k.fontDirs, k.messages)
  k.flushMessages(core)
  k.restyle()

proc rescale*(k: var Look; scale: float32): bool =
  ## Restyles for the display scale `scale` when it is new; whether it was.
  ## Between frames.
  if scale != k.scale:
    k.scale = scale
    k.restyle()
    result = true

proc systemChanged*(k: var Look; core: var AppState; system: SystemTheme) =
  ## The system switched to `system`: a theme that follows it is loaded again,
  ## else the frames the OS draws are dressed in the theme again.
  k.system = system
  if k.selected.len == 0 and resolveTheme(k.choice, system) != k.theme.mode:
    k.setTheme(core)
  else:
    dressWindows(lookOf(k.theme)) # SDL has just set the title bars to the system's mode

proc followPreview*(k: var Look; core: var AppState) =
  ## Draws the theme Window > Theme's pointer rests on, from the file as read
  ## at start (no message: its problems are said when it is picked), or
  ## goes back to the theme before once the submenu closes without a pick
  ## of another. Between frames: fonts and styles change.
  if k.previewWanted.isSome:
    let name = k.previewWanted.get
    if not k.previewing or name != k.previewName:
      let wanted = if name.len > 0: name
                   else: DefaultThemeNames[resolveTheme(k.choice, k.system)]
      for f in k.themes:
        if f.name == wanted:
          if not k.previewing: (k.beforePreview, k.previewKept) = (k.theme, false)
          (k.previewing, k.previewName, k.theme) = (true, name, f.theme)
          k.fonts.load(k.theme, k.fontDirs, k.messages)
          k.flushMessages(core)
          k.restyle()
  elif k.previewing:
    k.previewing = false
    if not k.previewKept:
      k.theme = k.beforePreview
      k.fonts.load(k.theme, k.fontDirs, k.messages)
      k.flushMessages(core)
      k.restyle()
    k.previewKept = false

proc chooseTheme(core: var AppState; name: string) =
  ## Makes theme file `name` ("" follows the system) the settings' theme;
  ## `followSettings` applies it after the frame.
  var s = core.settings
  s.theme = name
  core.apply Command(kind: ckSettings, settings: s)

proc toggleTheme*(k: Look; core: var AppState) =
  ## Switches to the default theme of the other mode (the settings' theme;
  ## `followSettings` applies it after the frame).
  let other = if k.theme.mode == tmDark: tmLight else: tmDark
  core.chooseTheme(DefaultThemeNames[other])

proc followMenu*(k: var Look; core: var AppState; menu: MenuResult) =
  ## Takes what Window > Size and Window > Theme did this frame: a picked size is
  ## kept in the settings. A picked theme becomes the settings' theme
  ## and is applied after the frame (`applyPicked`); an entry the pointer rests
  ## on is previewed after the frame (`followPreview`).
  if menu.pickedSize.isSome:
    core.apply Command(kind: ckUiSize, uiSize: menu.pickedSize.get)
  if menu.pickedTheme and menu.theme != k.selected:
    core.chooseTheme(menu.theme) # the settings' theme
    # Applied between frames (fonts and styles change), also when the
    # settings named it already (a theme given at start by name).
    k.pendingTheme = some(menu.theme)
  # Resting on an entry previews it until the submenu closes; a pick of
  # another theme replaces it (`setTheme`), any other pick goes back.
  if menu.pickedTheme:
    k.previewKept = menu.theme != k.selected
    k.previewWanted = none(string)
  elif not menu.themeMenu.open:
    k.previewWanted = none(string)
  elif menu.themeMenu.rests:
    k.previewWanted = some(menu.themeMenu.rested)

proc followSettings*(k: var Look; core: AppState) =
  ## A theme the settings name now (the menu, an import, a reset) is
  ## applied after this frame.
  let wanted = core.settings.theme
  if wanted != k.appliedTheme:
    k.appliedTheme = wanted
    if wanted != k.selected: k.pendingTheme = some(wanted)

proc applyPicked*(k: var Look; core: var AppState) =
  ## Loads the theme picked or named in the settings this frame, if any.
  ## Between frames.
  if k.pendingTheme.isSome:
    k.selected = k.pendingTheme.get
    k.pendingTheme = none(string)
    k.setTheme(core)
