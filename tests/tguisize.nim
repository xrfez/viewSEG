## Window > Size in the running frontend, headless: a picked size is drawn at the next
## frame on every window, kept in the settings and used at the next start, while the main
## window, a floating one inside it and one outside it keep their places and pixels.
## Automatic gives the desktop's size back.
## With the original bar, "click Size at 500 pixels and 200 %" timed out.
## Always making room for » folded a bar that fit exactly. Skipping the space
## reserved for » made the same Size click time out. Always drawing » left it
## on the wide bar. Without closing a moved submenu, Escape left » open.
## Closing an absent popup tripped ImGui's popup stack assertion. Drawing a
## closed » or folded menu's contents tripped its EndMenu assertion.
##
## Seen to fail, each with one thing taken out: no viewport scales preset in `pickSize`,
## the floating windows are resized; no `sized` in `followDisplayScale`, the picked size
## is never drawn; no `pickSize` before the first window, the first window is not sized for
## the kept size; `windowDisplayScale` in `monitorOf`, "physical scales grew with the
## picked size"; the desktop's scale for the monitors, "the monitor stays at 1.0"; no check
## for an ImGui context in `pickSize`, SIGABRT at the second start.

import std/[assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
import sdl3_nim
import viewSEG/core/[geometry, settings, state]
import viewSEG/ui/imgui/[app, dpi]
import support/menutree
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

  Kept = object
    ## What a picked size must leave alone.
    main, inside, outside, outsidePixels: Rect

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc tap(f: FrameInfo; key: SimKey) =
  f.pressKey(key, true)
  f.pressKey(key, false)

proc undock(id: string) =
  igDockBuilderDockWindow(("###" & id).cstring, 0)

proc place(id: string; at: Rect) =
  let win = igFindWindowByName(("###" & id).cstring)
  igSetWindowPos_WindowPtr(win, ImVec2_c(x: at.pos.x, y: at.pos.y), ImGui_Cond_Always.cint)
  igSetWindowSize_WindowPtr(win, ImVec2_c(x: at.size.x, y: at.size.y),
    ImGui_Cond_Always.cint)

proc sdlPixels(id: string): Rect =
  let win = igFindWindowByName(("###" & id).cstring)
  let window = SDL_GetWindowFromID(SDL_WindowID(cast[uint](
    win.Viewport.internal_ImGuiViewport.PlatformHandle)))
  var x, y, w, h: cint
  doAssert SDL_GetWindowPosition(window, addr x, addr y)
  doAssert SDL_GetWindowSize(window, addr w, addr h)
  Rect(pos: vec2(x.float32, y.float32), size: vec2(w.float32, h.float32))

proc kept(f: FrameInfo): Kept =
  Kept(main: f.mainWindowRect(), inside: f.windowPlace("files").rect,
    outside: f.windowPlace("Messages").rect, outsidePixels: sdlPixels("Messages"))

proc drive(opts: RunOptions; steps: seq[Step]) =
  var at, wait = 0
  var started = false
  var since = getMonoTime()
  var failed = ""
  var o = opts
  o.onFrame = proc (f: FrameInfo) =
    if at >= steps.len or failed.len > 0:
      f.stop()
    elif not started:
      steps[at].act(f)
      started = true
      (wait, since) = (0, getMonoTime())
    else:
      inc wait
      if wait >= 5 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 300, since):
        failed = steps[at].name & " timed out at " & $f.scale & ": files " &
          $f.windowPlace("files") & ", Messages " & $f.windowPlace("Messages")
  let code = run(o)
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc titles(f: FrameInfo; prefix: string): seq[string] =
  result = @[]
  for mark in f.markNames(prefix):
    result.add mark[prefix.len..^1]

proc checkNarrowMenus(opts: RunOptions; desktop = false) =
  var steps: seq[Step]
  proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
    steps.add Step(name: name, act: act, done: done)
  proc noop(f: FrameInfo) = discard
  proc resize(width: int) =
    step("main window is " & $width & " pixels wide", proc (f: FrameInfo) =
      f.resizeWindow(width, 700), proc (f: FrameInfo): bool = f.windowSize == (width, 700))
  proc openMenu(title: string) =
    step("open " & title, proc (f: FrameInfo) = f.click(f.markOf("menu." & title).centre),
      proc (f: FrameInfo): bool =
      if title == OverflowMenu: f.markNames("menu-overflow.").len > 0
      else: f.markNames("menu-label.").len > 0)
  proc closed(f: FrameInfo): bool =
    not igIsPopupOpen_Str(nil, ImGui_PopupFlags_AnyPopup.cint)

  var all: seq[string] = @[]
  for (title, _) in Menus:
    all.add title
  var wideRight: float32
  var folded: seq[string] = @[]
  let sizes = if desktop: @[(uiAutomatic, 2'f32)] else:
    @[(ui100, 1'f32), (ui150, 1.5'f32), (ui200, 2'f32)]
  proc checkWidth(width: int; scale: float32) =
    let name = $width & " pixels at " & $int(scale * 100) & " %"
    resize(width)
    step("titles at " & name, noop, proc (f: FrameInfo): bool =
      let bar = f.titles("menu-title.")
      if width == 1600:
        let last = f.markOf("menu.Help")
        wideRight = last.pos.x + last.size.x
      let more = wideRight > width.float32
      let visible = bar.len - ord(more)
      doAssert visible in 0..all.len, name & ": wrong number of bar titles " & $bar
      let expected = all[0..<visible] & (if more: @[OverflowMenu] else: @[])
      doAssert bar == expected, name & ": wrong bar titles " & $bar
      if not more:
        doAssert bar == all, name & ": titles folded with room left"
      for title in bar:
        let r = f.markOf("menu." & title)
        doAssert r.pos.x >= 0 and r.pos.x + r.size.x <= width.float32,
          name & ": " & title & " is clipped"
      folded = all[visible..^1]
      true)
    step("remaining titles at " & name, proc (f: FrameInfo) =
      if folded.len > 0: f.click(f.markOf("menu." & OverflowMenu).centre),
      proc (f: FrameInfo): bool =
      doAssert f.titles("menu-overflow.") == folded, name & ": wrong folded titles"
      true)
    step("close menus at " & name, proc (f: FrameInfo) =
      if folded.len > 0: f.tap(skEscape), closed)

  proc setSize(size: UiSize; scale: float32) =
    step("scale " & $scale, proc (f: FrameInfo) =
      f.apply(Command(kind: ckUiSize, uiSize: size)), proc (f: FrameInfo): bool =
      f.scale == scale and f.core.settings.uiSize == size)

  for (size, scale) in sizes:
    setSize(size, scale)
    checkWidth(1600, scale)
    step("exact fit at " & $scale, proc (f: FrameInfo) =
      f.resizeWindow(int(ceil(wideRight)), 700), proc (f: FrameInfo): bool =
      doAssert f.titles("menu-title.") == all, "titles folded even though the full bar fits"
      true)
    for width in [400, 500, 640, 900]:
      checkWidth(width, scale)

  if desktop:
    resize(500)
    openMenu(OverflowMenu)
    openMenu("Window")
    step("the desktop's 200 % shows in Size", proc (f: FrameInfo) =
      f.moveMouse(f.markOf("menu.Size").centre), proc (f: FrameInfo): bool =
      f.markOf("menu-label.Automatic (200 %)").size.x > 0)
  else:
    openMenu("Window")
    resize(500)
    step("Window left the bar", noop, proc (f: FrameInfo): bool =
      doAssert f.closed, "Window's old bar popup stayed open after shrinking"
      true)
    openMenu(OverflowMenu)
    openMenu("Window")
    resize(900)
    step("» left the bar", noop, proc (f: FrameInfo): bool =
      doAssert f.closed, "the old » popup stayed open after growing"
      true)
    resize(400)
    openMenu(OverflowMenu)
    openMenu("View")
    resize(500)
    step("View moved to the bar while » still fits", noop, proc (f: FrameInfo): bool =
      doAssert "View" in f.titles("menu-title.") and not f.closed
      doAssert f.markNames("menu-label.").len == 0
      doAssert igGetCurrentContext().OpenPopupStack.Size == 1,
        "View's old submenu retained focus"
      true)
    step("close » and move the pointer away", proc (f: FrameInfo) =
      f.tap(skEscape)
      f.moveMouse(vec2(10, 680)), closed)

    openMenu(OverflowMenu)
    step("move the pointer away from the keyboard target", proc (f: FrameInfo) =
      f.moveMouse(vec2(10, 680)), proc (f: FrameInfo): bool = not f.inputWaiting)
    step("Down selects a folded title", proc (f: FrameInfo) = f.tap(skDown),
      proc (f: FrameInfo): bool = not f.inputWaiting)
    step("Right opens a folded menu", proc (f: FrameInfo) = f.tap(skRight),
      proc (f: FrameInfo): bool = f.markNames("menu-label.").len > 0)
  drive(opts, steps)

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    let opts = RunOptions(windowSize: (900, 700), theme: forceDark, persist: true,
      configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]))
    var steps: seq[Step]
    var before: Kept
    var bar = 0'f32
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard

    proc pick(percent: int; automatic: string; wanted: float32; size: UiSize) =
      let entry = "menu.size." & $percent
      step("Window opens for " & entry, proc (f: FrameInfo) =
        f.click(f.markOf("menu.Window").centre), proc (f: FrameInfo): bool =
        f.markOf("menu.Size").size.x > 0)
      step("Size opens for " & entry, proc (f: FrameInfo) =
        f.moveMouse(f.markOf("menu.Size").centre), proc (f: FrameInfo): bool =
        result = f.markOf(entry).size.x > 0
        if result:
          doAssert f.markOf("menu-label." & automatic).size.x > 0,
            "no entry " & automatic & " among " & $f.markNames("menu-label.")
          let first = f.markOf("menu.size.0")
          doAssert first.pos.y < f.markOf("menu.size.100").pos.y, "Automatic is not first")
      step("Window > Size " & $percent & " %", proc (f: FrameInfo) =
        f.click(f.markOf(entry).centre), proc (f: FrameInfo): bool =
        f.scale == wanted and f.markOf("menu.Size").size.x == 0 and
          f.core.settings.uiSize == size)
      step("nothing moved at " & entry, noop, proc (f: FrameInfo): bool =
        result = true
        doAssert f.kept == before, "at " & entry & " the windows are " & $f.kept &
          ", were " & $before
        let monitors = igGetPlatformIO_Nil().Monitors
        doAssert monitors.Data[].DpiScale == wanted,
          "the monitor stays at " & $monitors.Data[].DpiScale
        doAssert monitorOf(igGetMainViewport()).displayScale == 1,
          "physical scales grew with the picked size"
        let height = f.markOf("menu.Window").size.y
        doAssert abs(height / bar - wanted) < 0.25,
          "the menu bar is " & $height & " at " & $wanted & ", was " & $bar)

    step("started", noop, proc (f: FrameInfo): bool = f.markOf("menu.Window").size.x > 0)
    step("undocked", proc (f: FrameInfo) =
      f.moveMainWindow(40, 40)
      undock("files")
      undock("Messages"), proc (f: FrameInfo): bool =
      not f.windowPlace("files").docked and not f.windowPlace("Messages").docked)
    step("floating", proc (f: FrameInfo) =
      place("files", Rect(pos: vec2(140, 200), size: vec2(360, 300)))
      place("Messages", Rect(pos: vec2(1100, 200), size: vec2(320, 300))),
      proc (f: FrameInfo): bool =
      f.windowPlace("Messages").apart and not f.windowPlace("files").apart)
    step("settled", noop, proc (f: FrameInfo): bool =
      before = f.kept
      bar = f.markOf("menu.Window").size.y
      true)
    pick(200, "Automatic (100 %)", 2, ui200)
    step("main window is 500 pixels wide at 200 %", proc (f: FrameInfo) =
      f.resizeWindow(500, 700), proc (f: FrameInfo): bool = f.windowSize == (500, 700))
    step("open the narrow menu bar", proc (f: FrameInfo) =
      let more = f.markOf("menu." & OverflowMenu)
      if more.size.x > 0: f.click(more.centre), proc (f: FrameInfo): bool = true)
    step("open Window at 500 pixels and 200 %", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Window").centre), proc (f: FrameInfo): bool = true)
    step("click Size at 500 pixels and 200 %", proc (f: FrameInfo) =
      f.click(f.markOf("menu.Size").centre), proc (f: FrameInfo): bool =
      f.markOf("menu.size.100").size.x > 0)
    step("pick 100 % from the narrow menu bar", proc (f: FrameInfo) =
      f.click(f.markOf("menu.size.100").centre), proc (f: FrameInfo): bool =
      f.scale == 1 and f.core.settings.uiSize == ui100)
    step("restore the wide window", proc (f: FrameInfo) =
      f.resizeWindow(900, 700), proc (f: FrameInfo): bool = f.kept == before)
    pick(0, "Automatic (100 %)", 1, uiAutomatic)
    step("an agent's size", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUiSize, uiSize: ui150)), proc (f: FrameInfo): bool =
      f.scale == 1.5 and f.kept == before)
    pick(200, "Automatic (100 %)", 2, ui200)
    step("the size kept", proc (f: FrameInfo) =
      f.apply(Command(kind: ckUiSize, uiSize: ui175)), proc (f: FrameInfo): bool =
      f.scale == 1.75 and f.kept == before)
    drive(opts, steps)

    # The next start draws at the kept size from its first frame, and a first window is
    # sized for it.
    let saved = readFile(config / SettingsFileName)
    doAssert "(size percent175)" in saved, saved
    let fresh = fx.dir / "fresh"
    createDir(fresh)
    writeFile(fresh / SettingsFileName, "(settings (version 1) (size percent200))\n")
    var again = opts
    again.configDir = some(fresh)
    again.windowSize = (400, 300)
    steps.setLen 0
    var first = true
    step("kept size at a start", noop, proc (f: FrameInfo): bool =
      if first:
        first = false
        doAssert f.scale == 2, "the first frames are at " & $f.scale
        doAssert f.mainWindowRect().size == vec2(800, 600),
          "the first window is " & $f.mainWindowRect().size
      true)
    drive(again, steps)

    again.persist = false
    again.windowSize = (900, 700)
    checkNarrowMenus(again)
    when defined(linux):
      const variable = "SDL_VIDEO_X11_SCALING_FACTOR"
      let hadScale = existsEnv(variable)
      let prior = getEnv(variable)
      putEnv(variable, "2")
      doAssert SDL_SetEnvironmentVariable(SDL_GetEnvironment(), variable, "2", true)
      defer:
        # SDL_Quit frees its environment object, so get the current one again.
        if hadScale:
          putEnv(variable, prior)
          doAssert SDL_SetEnvironmentVariable(SDL_GetEnvironment(), variable, prior.cstring, true)
        else:
          delEnv(variable)
          doAssert SDL_UnsetEnvironmentVariable(SDL_GetEnvironment(), variable)
      checkNarrowMenus(again, desktop = true)

when isMainModule:
  main()
