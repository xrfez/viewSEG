## The warning line saying why a project was not opened ends with a close button, headless.
##
## A project locked by someone else is asked for at the start, so the default project opens and
## the line shows. A click on the x takes the line away while the core keeps its sentence (an
## agent's answer). Asking for the same project again is refused in words that may be the same,
## and the line is back; closed once more, a repeat in the very same words brings it back too.
## It then still goes when a project opens. Both ways of refusing are run:
## with the restart on (the folder is only looked at) and off (the program opens it itself).
## With the restart off the later sentence names the long folder and wraps: the x stays inside
## the window, at the end of the last line. `VIEWSEG_SCREENSHOTS=<dir>` saves warnclose.png there.
##
## Seen to fail: before the button existed, "no close button on the warning line"; with the line
## drawn although closed, or the click not kept, "timed out in stage 1"; with the refusals not
## counted, "timed out in stage 0"; with the closed line remembered by its words, "timed out in
## stage 3"; with no room kept for the x in the wrap width, "the x is not after the sentence,
## inside the window"; with the x left at the first line, "the x is not on the last line".
##
## Needs a display: run under the tester, which gives each file its own.

import std/[monotimes, options, os, strutils, times]
import viewSEG/core/[filesystem, geometry, projectnif, state]
import viewSEG/ui/imgui/app
import utils/waiting

const
  Line = "status.refusal"
  Close = "status.refusal.close"

proc misplaced(f: FrameInfo; line, x: Rect): string =
  ## "" when the x ends the sentence's last line, inside the window.
  if x.size.x <= 0: "no close button on the warning line"
  elif x.pos.x < line.pos.x + line.size.x or x.pos.x + x.size.x > f.width.float32:
    "the x is not after the sentence, inside the window: " & $line & " " & $x
  elif abs(x.pos.y + x.size.y - (line.pos.y + line.size.y)) > 1:
    "the x is not on the last line: " & $line & " " & $x
  else: ""

proc click(f: FrameInfo; r: Rect) =
  let at = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc run(tmp: string; relaunch: bool) =
  let asked = tmp / (repeat("i ", 100) & "end")
  let other = tmp / "other"
  for dir in [asked, other]:
    createDir(dir)
    writeFile(documentOf(dir), projectDocument(ProjectDoc(name: "kept")))
  var held = fs.lockFile(asked / LockName, initDuration())
  doAssert held.locked, held.failure
  defer: fs.unlock(held)
  let shots = getEnv("VIEWSEG_SCREENSHOTS")
  var
    stage, wait, again = 0
    began: MonoTime
    sentence, failed = ""
    finished = false
  proc look(f: FrameInfo) =
    if f.index == 0: began = getMonoTime()
    inc wait
    template next() =
      inc stage
      wait = 0
      began = getMonoTime()
    let line = f.markOf(Line)
    let x = f.markOf(Close)
    let idle = f.core.projectOpening.len == 0
    case stage
    of 0: # the start fell back to the default: the line and its x are drawn
      if idle and f.core.project.dir.len > 0 and line.size.x > 0 and wait > 5:
        sentence = f.core.openRefusal
        if "has it open" notin sentence: failed = "refused with: " & sentence
        else: failed = f.misplaced(line, x)
        if failed.len == 0:
          if shots.len > 0:
            createDir(shots)
            if not f.savePng(shots / "warnclose.png"): failed = "cannot save the screenshot"
          f.click(x)
          next()
    of 1: # the click takes the line away; the core keeps the sentence
      if line.size.x <= 0 and x.size.x <= 0:
        if f.core.openRefusal != sentence: failed = "the core lost the sentence"
        else: next()
    of 2: # it stays away
      if line.size.x > 0: failed = "the dismissed line came back by itself"
      elif wait > 10:
        f.apply Command(kind: ckOpenProject, projectPath: asked)
        next()
    of 3: # refused again: the line is back, to be closed and asked for once more
      if idle and line.size.x > 0 and wait > 5:
        failed = f.misplaced(line, x)
        if "has it open" notin f.core.openRefusal: failed = "refused with: " & f.core.openRefusal
        elif not relaunch and line.size.y < 1.5 * x.size.y:
          failed = "the sentence did not wrap: " & $line
        if failed.len > 0: discard
        elif again == 0:
          # the next refusal says these very words again
          inc again
          sentence = f.core.openRefusal
          f.click(x)
          stage = 1
          wait = 0
          began = getMonoTime()
        elif f.core.openRefusal != sentence: failed = "the repeat said other words"
        elif relaunch: finished = true
        else:
          f.apply Command(kind: ckOpenProject, projectPath: other)
          next()
    of 4: # a project that opens takes the line, as before
      if f.core.project.dir == other and line.size.x <= 0: finished = true
    else: discard
    if failed.len == 0 and not finished and overdue(wait, 300, began):
      failed = "timed out in stage " & $stage
    if finished or failed.len > 0: f.stop()
  let code = app.run(RunOptions(persist: true, relaunch: relaunch,
    configDir: some(tmp / "config"), project: some(asked), windowSize: (1280, 800),
    logDir: some(tmp / "logs"), indexCacheDir: some(tmp / "index"),
    userThemeDir: some(tmp / "no-user-themes"), onFrame: look))
  doAssert failed.len == 0, "relaunch " & $relaunch & ": " & failed
  doAssert code == 0 and finished, "relaunch " & $relaunch & ": ended in stage " & $stage

proc main*() =
  for relaunch in [false, true]:
    let tmp = getTempDir() / ("viewseg_twarnclose_" & $getCurrentProcessId() & "_" & $relaunch)
    createDir(tmp)
    try: run(tmp, relaunch)
    finally: removeDir(tmp)

when isMainModule: main()
