## A window opened just before a project is made is open in that project.
##
## A new project takes the windows as the core was last told they are. Dear ImGui says that
## its layout changed a second later, so a window shown is told at once (`noteLayout`): on
## the frame after it is drawn, the arrangement names it as shown and docked.
##
## Seen to fail: with the arrangement told only when Dear ImGui says so, "the core was not
## told of the window shown".

import support/viewmenu
import std/[assertions, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/ui/imgui/app
import viewSEG/view/theme
import utils/[fixtures, waiting]

func hiddenLine(arrangement: string): string =
  for line in splitLines(arrangement):
    if line.startsWith("Hidden="): return line

func docked(arrangement, id: string): bool =
  ## Whether the window's section in Dear ImGui's layout text gives it a dock node.
  var inside = false
  for line in splitLines(arrangement):
    if line.startsWith("["): inside = line.startsWith("[Window]") and line.endsWith("[" & id & "]")
    elif inside and line.startsWith("DockId="): return true

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "config")
    let job = fx.dir / "Job"
    var opening = ViewOpening()
    var stage, wait = 0
    var problem = ""
    var since = getMonoTime()
    proc next(to: int) = (stage, wait, since) = (to, 0, getMonoTime())
    proc rulesDrawn(f: FrameInfo): bool = f.markOf("rules").size.x > 0

    let code = run(RunOptions(persist: true, configDir: some(fx.dir / "config"),
      logDir: some(fx.dir / "logs"), windowSize: (1600, 1000), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: proc (f: FrameInfo) =
        inc wait
        case stage
        of 0: # the default project is open and its own arrangement told
          if f.core.inProject and f.core.projectOpening.len == 0 and
              "rules" in f.core.arrangement.hiddenLine and wait > 5: next 1
        of 1:
          if f.rulesDrawn: next 2
          else:
            let item = f.viewItem(opening, "Grids", "menu.window.rules")
            if item.size.x > 0 and not f.inputWaiting:
              let at = vec2(item.pos.x + item.size.x / 2, item.pos.y + item.size.y / 2)
              f.moveMouse(at)
              f.pressMouse(at, true)
              f.pressMouse(at, false)
        of 2:
          let told = f.core.arrangement
          if "rules" in told.hiddenLine or not told.docked("rules"):
            problem = "the core was not told of the window shown: " & told.hiddenLine
          else:
            f.apply Command(kind: ckNewProject, projectPath: job)
            next 3
        of 3:
          if f.core.project.dir == job and f.core.projectOpening.len == 0: next 4
        of 4:
          if wait == 10:
            if not f.rulesDrawn: problem = "the new project closed the window"
            next 5
        else: discard
        if problem.len == 0 and overdue(wait, 400, since): problem = "stopped at " & $stage
        if stage == 5 or problem.len > 0: f.stop()))
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem
  echo "tguilayouttold: a window shown is told at once"

when isMainModule: main()
