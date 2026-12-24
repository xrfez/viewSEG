## Files skips survey rows on arrow steps. A click, Enter or Space on a row not on the map
## opens Import survey on the row and keeps the other rows and Overwrite. A direct load pins
## the file. A row on the map keeps its load: Enter on it leaves its untick and the window's
## selection, and a click on it after its file was rewritten reads it again with the window
## closed, and a click on a row being loaded leaves the window closed. Offering nothing does
## nothing.
## With direct loading on click the window stayed closed. Resetting an open window lost
## Overwrite. Offering a row on Down opened Import survey.
## Without key activation after a focus click, Space missed second.r.
## With every survey row offered, Enter on the loaded planted.r selected it ("loaded row
## offered") and the rewritten planted.r opened the window ("window opened"); with offer's
## `paths.len > 0` check taken out, offering nothing raised IndexDefect.
## The shown file's positions are in the survey. One file of each kind (R, S, X, O) is loaded at
## a time: a second R file loaded takes the first one's place. A drop offers the files
## together in order and leaves the map alone.
##
## Seen to fail: with a second R file added to the first, "replaced" found both pinned;
## with the pin not drawn (its mark taken out), it "stopped
## before pinned"; loading a drop directly "stopped before dropped".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves files-survey.png there (survey files
## listed and loaded).

import std/[assertions, importutils, math, monotimes, options, os, sequtils, strutils]
import viewSEG/core/[geometry, jobs, state]
import viewSEG/ui/imgui/app
from viewSEG/view/surveyrows import included
from viewSEG/ui/imgui/joindialog import JoinUi, offer
import utils/[faultyfs, fixtures, waiting]

privateAccess(JoinUi)

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc shownPath(f: FrameInfo): string =
  let i = f.core.shownFile(f.core.findPanel(MainPanel))
  if i >= 0: f.core.sessions[i].path else: ""

proc said(f: FrameInfo; part: string): int =
  ## How many messages hold `part`.
  result = 0
  for entry in f.core.log:
    if part in entry.text: inc result

proc main*() =
  block offerNothing:
    var j = JoinUi()
    j.offer(newSeq[string]())
    doAssert not j.shown and not j.bringUp and j.added.len == 0, "offering nothing did something"

  withFixtures fx:
    let dir = fx.dir / "line 3"
    createDir(dir)
    let sps = fx.plantedSps()
    for p in [sps.r, sps.s, fx.surveyP1(), fx.surveySegy()]:
      copyFile(p, dir / p.extractFilename)
    let second = dir / "second.r"
    copyFile(sps.r, second)
    let shown = dir / "survey-clean.sgy"
    let last = dir / "z.sgy"
    copyFile(shown, last)
    let first = dir / "planted.r"
    let big = dir / "big.r"
    moveFile(fx.bigSps(400, 500), big)
    faultyfs.install()
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var
      stage = 0
      wait = 0          # frames since the stage began, at `since`
      since = getMonoTime()
      at: Vec2
      reached: seq[string]
      lines: seq[Message]
      kinds: seq[string]
      stayed = true
      saved = false
      pinned = true     # the first R file still pinned when the second is
      once = false
      rewritten = false # planted.r rewritten and seen so in Files
      tipped = false    # its tooltip said what its click does
      holdingBig = false
    proc next(f: FrameInfo; what: string) =
      reached.add what
      inc stage
      (wait, since) = (0, getMonoTime())
    proc click(f: FrameInfo; mark: string) =
      let pos = f.markOf(mark).centre
      f.moveMouse(pos)
      f.pressMouse(pos, true)
      f.pressMouse(pos, false)
    proc key(f: FrameInfo; k: SimKey) =
      f.pressKey(k, true)
      f.pressKey(k, false)
    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if stage > 2 and f.shownPath != shown: stayed = false
      case stage
      of 0: # listed, the seismic file shown, its positions read
        if not f.core.fileList.scanning and f.shownPath == shown and
            f.core.survey.layers.len == 1 and f.markOf("files.row planted.r").size.x > 0:
          for e in f.core.fileList.entries: kinds.add e.name & " " & $e.kind
          f.next "listed"
      of 1:
        if wait == 3: f.click("files.row survey-clean.sgy")
        if wait == 9: f.key(skDown)
        doAssert not f.joinWindow.shown, "Down opened Import survey"
        if f.shownPath == last: f.next "stepped across P1"
      of 2:
        if wait == 3: f.key(skUp)
        doAssert not f.joinWindow.shown, "Up opened Import survey"
        if f.shownPath == shown: f.next "stepped back"
      of 3:
        if wait == 4: f.click("files.row planted.r")
        if wait == 12:
          doAssert f.joinWindow.shown, "click did not open Import survey"
          doAssert f.markOf("join.row planted.r").size.x > 0
          doAssert f.markOf("join.selected planted.r").size.x > 0
          doAssert f.core.survey.findFile(first) < 0
          for job in f.core.jobs.list:
            doAssert job.spec.title != "Load planted.r", "click queued a load"
          f.apply Command(kind: ckLoadSurvey, paths: @[first])
          f.next "clicked"
      of 4:
        if f.markOf("files.loaded planted.r").size.x > 0 and
            f.markOf("join.survey planted.r").size.x > 0:
          f.next "pinned"
      of 5:
        if wait == 4: f.click("join.survey planted.r")
        if wait == 9:
          doAssert f.markOf("join.overwrite").size.x > 0
          f.click("join.overwrite")
        if wait == 15: f.click("join.select planted.r")
        if wait == 21:
          doAssert not f.joinWindow.ticks.included(first)
          doAssert f.joinWindow.linesHidden
          doAssert f.markOf("join.replacement").size.x > 0
          # The window starts over Files. Drag its title to uncover the rows.
          let pos = f.markOf("join").pos
          at = vec2(pos.x + 120, pos.y + 10)
          f.moveMouse(at)
        if wait == 23: f.pressMouse(at, true)
        if wait == 26: f.moveMouse(vec2(at.x + 380, at.y))
        if wait == 29: f.pressMouse(vec2(at.x + 380, at.y), false)
        if wait == 34:
          doAssert f.markOf("join").pos.x > f.markOf("files.row second.r").centre.x
          f.click("files.row second.r")
        if wait == 40: f.click("files.row second.r")
        if wait == 48:
          doAssert f.markOf("join.row planted.r").size.x > 0
          doAssert f.markOf("join.row second.r").size.x > 0, "second row missing"
          doAssert f.markOf("join.selected second.r").size.x > 0, "second preview hidden"
          doAssert not f.joinWindow.ticks.included(first), "first tick changed"
          doAssert f.markOf("join.replacement").size.x > 0, "Overwrite lost"
          f.next "added"
      of 6: # on the map and unticked: Enter reads it as a load does, and offers nothing
        if wait == 3: f.click("files.row planted.r")
        if wait == 8:
          doAssert f.markOf("files.focused") == f.markOf("files.row planted.r")
          f.key(skEnter)
        if wait == 15:
          doAssert f.said("planted.r is loaded already, as it is now.") == 1, "no load sent"
          doAssert f.joinWindow.selected == second, "loaded row offered"
          doAssert not f.joinWindow.ticks.included(first), "loaded row ticked again"
          doAssert f.joinWindow.added.len == 1, "duplicate row"
          f.next "planted.r"
      of 7: # not on the map: Space offers it
        if wait == 3: f.click("join.select planted.r")
        if wait == 8:
          doAssert f.joinWindow.selected == first
          f.click("files.row second.r")
        if wait == 13:
          doAssert f.markOf("files.focused") == f.markOf("files.row second.r")
          f.key(skSpace)
        if wait == 20:
          doAssert f.markOf("join.selected second.r").size.x > 0, "key missed second.r"
          doAssert f.joinWindow.added.len == 1, "duplicate row"
          f.next "second.r"
      of 8:
        if wait == 3: f.click("join.close")
        if not f.joinWindow.shown: f.next "closed"
      of 9: # rewritten on disk: a click on its row reads it again, the window stays closed
        doAssert not f.joinWindow.shown, "window opened"
        if wait == 1:
          let text = readFile(first)
          rewriteFile(first, text[0 ..< text.rfind('\n', last = text.len - 2) + 1])
        let i = f.core.fileList.find(first)
        if wait > 1 and not rewritten and i >= 0 and
            f.core.fileList.entries[i].size == getFileSize(first):
          doAssert f.said("Loaded planted.r (") == 1, "read again before the click"
          rewritten = true
          (wait, since) = (1, getMonoTime())
        if rewritten and wait in [4, 10]: f.click("files.row planted.r")
        for m in f.markNames("files.tooltip " & first):
          if "Click to read it again if it changed on disk." in m: tipped = true
        if rewritten and tipped and f.said("Loaded planted.r (") == 2 and
            f.core.survey.findFile(first) >= 0:
          f.next "read again"
      of 10: # a second R file loaded: it takes the first one's place
        if wait == 1: f.apply Command(kind: ckLoadSurvey, paths: @[second])
        if wait > 1 and f.core.survey.findFile(second) >= 0 and f.core.jobs.active.len == 0 and
            f.markOf("files.loaded second.r").size.x > 0:
          pinned = f.markOf("files.loaded planted.r").size.x > 0
          once = f.core.survey.findFile(dir / "planted.r") < 0
          f.next "replaced"
      of 11: # clicked while it is being loaded: the load says so, the window stays closed
        if wait == 1:
          fault(big, fkHang, {foRead})
          holdingBig = true
          f.apply Command(kind: ckLoadSurvey, paths: @[big])
          f.click("files.row big.r")
        let refused = f.said("big.r is already being loaded.") +
          f.said("Survey work is running") == 1
        if holdingBig and (refused or f.joinWindow.shown):
          release(big)
          holdingBig = false
        doAssert not f.joinWindow.shown, "loading row offered"
        if refused and f.core.survey.findFile(big) >= 0:
          f.next "clicked while loading"
      of 12: # dropped: the other survey files, from where the fixtures are
        if wait == 2:
          if shots.len > 0:
            createDir(shots)
            saved = f.savePng(shots / "files-survey.png")
          f.dropPaths([sps.s, sps.x, fx.surveyP1()])
        if wait > 2 and f.joinWindow.shown:
          let dropped = @[sps.s, sps.x, fx.surveyP1()]
          doAssert f.joinWindow.added.mapIt(it.path).filterIt(it in dropped) == dropped
          doAssert f.joinWindow.selected == dropped[0]
          for path in dropped:
            doAssert f.joinWindow.ticks.included(path)
            doAssert f.core.survey.findFile(path) < 0, "a dropped file reached the map"
          lines = f.messages
          f.next "dropped"
          f.stop()
      else: discard
      if overdue(wait, 3000, since): # given up: the checks below say what is missing
        if holdingBig: release(big)
        lines = f.messages
        f.stop()

    let code = run(RunOptions(openPaths: @[dir], windowSize: (1600, 1000),
      persist: true, configDir: some(fx.dir / "config"),
      indexCacheDir: some(fx.dir / "cache"), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    const order = ["listed", "stepped across P1", "stepped back", "clicked", "pinned",
      "added", "planted.r", "second.r", "closed", "read again", "replaced", "clicked while loading", "dropped"]
    for i, s in order:
      doAssert reached.len > i, "stopped before \"" & s & "\": reached " & $reached &
        "; Messages: " & $lines
    doAssert kinds == @["big.r SPS R", "planted.r SPS R", "planted.s SPS S", "second.r SPS R",
      "survey-clean.sgy SEG-Y", "survey.p1 P1", "z.sgy SEG-Y"], $kinds
    doAssert once and not pinned, "the first R file stayed with the second: " & $(once, pinned)
    doAssert stayed, "the plot left the seismic file"
    var said = false
    for m in lines:
      if "Loaded planted.r (SPS R)" in m.text: said = true
    doAssert said, $lines
    if shots.len > 0:
      doAssert saved, "no screenshot"
      echo "tguisurvey: saved ", shots / "files-survey.png"
    echo "tguisurvey: ", reached.len, " steps: ", reached.join(", ")

when isMainModule:
  main()
