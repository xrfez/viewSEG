## The tray between frames: whether the program may show its icon, why it could
## not, whether the icon was asked for, and whether the main window is hidden in
## the tray (Window > Icon in the tray, Window > Minimize to the tray). `TrayFlow`
## keeps its fields to itself; `ui/imgui/app` holds one, calls these routines
## with the main window and the application state, and acts on the tray's own
## menu (show, open file, quit) itself.

import std/options
import sdl3_nim
import ../../core/state
import ../../platform/trayhost
import shell

type
  TrayFlow* = object
    ## The tray icon's state and whether the main window is hidden in the tray.
    allowed: bool   ## `RunOptions.tray`
    problem: string ## why the tray icon could not be shown; "" for none
    tried: bool     ## the icon was asked for since the setting last changed
    asked: bool     ## the session bus was asked about a tray since then
    hidden: bool    ## the main window is hidden in the tray
    hides: int      ## times it was hidden there (tests)

func initTrayFlow*(allowed: bool): TrayFlow =
  ## The tray at start: its icon may be shown when `allowed` (`RunOptions.tray`).
  TrayFlow(allowed: allowed)

func inTray*(t: TrayFlow): bool {.inline.} =
  ## The main window is hidden in the tray.
  t.hidden

func hides*(t: TrayFlow): int {.inline.} =
  ## How many times the main window was hidden in the tray since the start.
  t.hides

func problem*(t: TrayFlow): string {.inline.} =
  ## Why the tray icon could not be shown; "" when it could or was not asked.
  t.problem

proc showMain*(t: var TrayFlow; window: ptr SDL_Window) =
  ## The main window shown, restored and in front: out of the tray, from the
  ## taskbar, from behind other windows, or when a detached window is put back
  ## into a main window that is hidden or minimised.
  let flags = SDL_GetWindowFlags(window)
  if t.hidden or (flags and SDL_WINDOW_HIDDEN) != 0:
    discard SDL_ShowWindow(window) # its SDL children (viewports) come back with it
    t.hidden = false
  if (flags and SDL_WINDOW_MINIMIZED) != 0:
    discard SDL_RestoreWindow(window)
  discard SDL_RaiseWindow(window)

proc hideInTray*(t: var TrayFlow; window: ptr SDL_Window; core: AppState) =
  ## Minimizing with Window > Minimize to the tray on: the main window and its
  ## children hidden, off the taskbar, while the tray icon is there and seen.
  ## On Linux the session bus is asked again first (a few milliseconds; the
  ## bar may have gone): a window is never hidden with no icon to bring it
  ## back.
  if core.settings.tray.minimize and trayShown() and not t.hidden and
      probeTrayHost(timeoutMs = 300) == thPresent:
    discard SDL_HideWindow(window)
    t.hidden = true
    if (SDL_GetWindowFlags(window) and SDL_WINDOW_HIDDEN) != 0: inc t.hides

proc followTray*(t: var TrayFlow; window: ptr SDL_Window; core: var AppState) =
  ## The tray icon shown or taken away as the settings say. First the
  ## session bus is asked whether anything shows tray icons here (off this
  ## thread); with nothing, no tray is made (no GTK loaded either), Messages
  ## says so once, and Window > Minimize to the tray stays off, until the
  ## setting changes.
  let want = t.allowed and core.settings.tray.icon
  if want and not trayShown() and not t.tried:
    let answer = if t.asked: trayHostAnswer() else: none(TrayHost)
    if not t.asked:
      forgetTrayHost() # an answer from before (another run, the setting on before) is old
      askTrayHost()
      t.asked = true
    elif answer.isSome:
      t.tried = true
      if answer.get != thPresent:
        t.problem = $answer.get
        core.report(sevInfo, "tray", "No icon in the system tray: " & t.problem &
          ". Window > Minimize to the tray is off while there is none.")
      else:
        t.problem = showTray()
        if t.problem.len > 0:
          core.report(sevWarning, "tray", "The icon cannot be put in the system tray: " &
            t.problem & (when defined(linux): " (a tray in Linux needs " &
              "libayatana-appindicator3)" else: ""))
  elif not want:
    t.asked = false
    t.tried = false
    t.problem = ""
    if trayShown():
      if t.hidden: t.showMain(window) # never hidden with no way back
      hideTray()
