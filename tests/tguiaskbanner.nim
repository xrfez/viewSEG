## The ask banner in the Messages window, in the running frontend, headless, with real pointer
## events. An agent's write at level write, outside the project, is parked; the Messages window
## then shows ONE banner over its strip: the kind of write and the folder, and the buttons
## "Allow once", "Allow for this run" and "Refuse"; the status bar's agent chip says that an ask
## waits. Refuse answers it: the banner goes and nothing is written. With two asks the banner
## says "1 of 2", and the second shows once the first is answered; Allow once applies the
## parked write once.
##
## An ask whose size is not known offers no run grant: no "Allow for this run" button, and a short
## line says why. The same ask retried stays ONE ask; with more than the cap (16) waiting the
## banner shows the oldest, "1 of 16", inside the Messages window.
##
## Seen to fail: with the banner not drawn, "the banner never showed"; with the Refuse button
## answering aaOnce, "Refuse wrote the file"; with the run button drawn whatever `runOffered`
## says, "an unsized ask offered a run grant".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.
## `VIEWSEG_SCREENSHOTS=<dir>` saves ask-one.png, ask-two.png, ask-no-run.png
## and ask-many.png there.
##
## Runs alone: it clicks buttons of the Messages window, where a debug build also warns of a
##   frame over its 50-ms budget.

import std/[math, monotimes, options, os, strutils]
import viewSEG/core/[agentask, geometry, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

func centre(r: Rect): Vec2 =
  vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc has(f: FrameInfo; mark: string): bool =
  f.markOf(mark).size.x > 0

proc main*() =

  withFixtures fx:
    let outDir = fx.dir / "out"
    createDir(outDir)
    # (a refused write is refused again for ten minutes, same kind and folder: three folders)
    let (fileA, fileB, fileC) = (outDir / "a" / "a.log", outDir / "b" / "b.log",
      outDir / "c" / "c.log")
    for f in [fileA, fileB, fileC]: createDir(f.parentDir)
    var
      stage = 0
      wait = 0 # frames since the stage began
      since = getMonoTime()
      at: Vec2
      reached: seq[string]
      stuck = ""
      shown, chipSaid, countSaid, goneAfterRefuse, refusedWrote, secondShown = false
      oneAtATime, appliedOnce, bannerEnded, noCount, otherWritten = false
      noRunButton, whySaid, onceKept, retryOne, capped, manyCounted, manyInside = false
      sentence = ""
    proc shoot(f: FrameInfo; name: string) =
      if getEnv("VIEWSEG_SCREENSHOTS").len > 0:
        createDir(getEnv("VIEWSEG_SCREENSHOTS"))
        discard f.savePng(getEnv("VIEWSEG_SCREENSHOTS") / name)
    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      proc click(f: FrameInfo; mark: string): bool =
        if wait == 1:
          at = f.markOf(mark).centre
          f.moveMouse(at)
        if wait == 3: f.pressMouse(at, true)
        if wait == 5: f.pressMouse(at, false)
        wait > 7
      proc next(name: string) =
        reached.add name
        inc stage
        wait = 0
        since = getMonoTime()
      proc park(f: FrameInfo; path: string; sized = true): bool =
        for d in [path.parentDir]: createDir(d)
        f.askWrite(Command(kind: ckExportLog, docPath: path), sized)
      case stage
      of 0:
        if wait == 1: f.setAgentControl(true)
        if f.has("status.agent level") and wait > 3:
          doAssert f.park(fileA), "the write was not asked"
          next "first ask parked"
      of 1:
        if f.has("messages.ask once"):
          shown = f.has("messages.ask run") and f.has("messages.ask refuse")
          noCount = not f.has("messages.ask count")
          chipSaid = f.has("status.agent ask")
          let asks = f.core.openAsks
          if asks.len == 1: sentence = asks[0].kind & " | " & asks[0].folder
          shoot(f, "ask-one.png")
          next "banner shown"
      of 2:
        if f.click("messages.ask refuse"):
          next "refused"
      of 3:
        if wait > 3:
          goneAfterRefuse = not f.has("messages.ask once") and not f.has("status.agent ask")
          refusedWrote = fileExists(fileA)
          doAssert f.park(fileB)
          doAssert f.park(fileC)
          next "two asks parked"
      of 4:
        if f.has("messages.ask count"):
          countSaid = f.core.openAsks.len == 2
          shoot(f, "ask-two.png")
          next "one of two"
      of 5:
        if f.click("messages.ask once"):
          next "first of two allowed"
      of 6:
        # the written file comes with a later frame; the second ask shows meanwhile
        if f.core.openAsks.len == 1 and f.has("messages.ask once") and
            not f.has("messages.ask count") and fileExists(fileB):
          secondShown = true
          oneAtATime = f.core.openAsks[0].id != "" and not fileExists(fileC)
          next "second shown"
      of 7:
        if f.click("messages.ask refuse"):
          next "second refused"
      of 8:
        if wait > 3:
          bannerEnded = not f.has("messages.ask once")
          appliedOnce = fileExists(fileB)
          otherWritten = fileExists(fileC)
          doAssert f.park(outDir / "d" / "d.log", false), "the unsized write was not asked"
          next "unsized parked"
      of 9:
        if f.has("messages.ask once"):
          noRunButton = not f.has("messages.ask run") and f.has("messages.ask refuse")
          whySaid = f.has("messages.ask why")
          onceKept = f.has("messages.ask once")
          shoot(f, "ask-no-run.png")
          next "no-run banner shown"
      of 10:
        if f.click("messages.ask refuse"):
          next "unsized refused"
      of 11:
        if wait > 3:
          doAssert f.park(outDir / "e" / "e.log")
          discard f.park(outDir / "e" / "e.log") # a retry of the same ask
          retryOne = f.core.openAsks.len == 1
          for i in 0 ..< 20: discard f.park(outDir / ("m" & $i) / "m.log")
          capped = f.core.openAsks.len == 16
          next "many parked"
      of 12:
        if f.has("messages.ask count") and wait > 3:
          manyCounted = f.core.openAsks.len == 16
          let (win, ref0) = (f.markOf("messages"), f.markOf("messages.ask refuse"))
          manyInside = win.size.x > 0 and ref0.pos.y + ref0.size.y <= win.pos.y + win.size.y
          shoot(f, "ask-many.png")
          f.stop()
      else: discard
      if stage <= 12 and overdue(wait, 3000, since):
        stuck = "nothing came at stage " & $stage & ", after " & $reached
        f.stop()

    let code = run(RunOptions(windowSize: (1600, 1000), indexCacheDir: some(fx.dir / "cache"),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert stuck.len == 0, stuck
    doAssert shown, "the banner never showed its three buttons"
    doAssert noCount, "a lone ask said 1 of N"
    doAssert chipSaid, "the status chip did not say an ask waits"
    doAssert "export messages" in sentence and outDir in sentence, sentence
    doAssert goneAfterRefuse, "the banner or the chip stayed after Refuse"
    doAssert not refusedWrote, "Refuse wrote the file"
    doAssert countSaid, "two asks did not say 1 of 2"
    doAssert secondShown and oneAtATime, "the second ask did not show after the first"
    doAssert appliedOnce, "Allow once did not write the parked file"
    doAssert bannerEnded, "the banner stayed after the last answer"
    doAssert not otherWritten, "Refuse on the second ask wrote its file"
    doAssert noRunButton, "an unsized ask offered a run grant"
    doAssert whySaid, "an unsized ask did not say why there is no run grant"
    doAssert onceKept, "an unsized ask lost Allow once"
    doAssert retryOne, "the same ask retried was listed twice"
    doAssert capped, "open asks were not capped at 16"
    doAssert manyCounted, "many asks did not say 1 of 16"
    doAssert manyInside, "the banner ran out of the Messages window"
    echo "tguiaskbanner: ", reached.join(", ")

when isMainModule:
  main()
