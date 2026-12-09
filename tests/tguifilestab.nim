## Tab and Shift + Tab reach every control of the Files window, in the
## running frontend, headless: from the list back through the Vibrator and
## Controller drop-downs, Signature files and Include subfolders, forward
## again to the list, and, while the drive does not answer, through the
## Cancel and Retry buttons under the list and round to the folder.
##
## Seen to fail: with "afterLast" called straight after Follow the latest file (as it
## was), "stopped at Shift+Tab to files.vibrator"; with the first control under
## the list not taking Tab from the row, "stopped at Tab to files.cancel"; with
## Shift + Tab on the window's first control going to the list whatever is under it,
## "stopped at Shift+Tab to files.wait.retry".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, monotimes, options, os, strutils, times]
import viewSEG/core/[filelist, geometry, state]
import viewSEG/view/theme
import viewSEG/ui/imgui/app
import utils/[faultyfs, fixtures, sigfiles, vibfiles, waiting]
import parseSSDAT

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0

proc main*() =
  install()
  withFixtures fx:
    let top = fx.dir / "day"
    let big = fx.dir / "big"
    createDir(top)
    createDir(big)
    let plain = fx.vibPlainSegy()
    copyFile(plain, top / "a.sgy")
    for k in 1 .. ListBatch: copyFile(plain, big / "s" & intToStr(k, 2) & ".sgy")
    copyFile(plain, big / "zz.sgy")
    discard datFile(top, "0042_20010203040500.dat", SynthDat(serial: 4321, samples: 600,
      fileNumber: 7001, vibrator: 11, trigger: DatTime(year: 2001, month: 2, day: 3, hour: 4,
      minute: 5, second: 0)))
    var steps: seq[Step]
    var at, wait = 0
    var since = getMonoTime()
    var started, silent = false
    var failed = ""
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc click(f: FrameInfo; mark: string) =
      let p = f.markOf(mark).centre
      f.moveMouse(p)
      f.pressMouse(p, true)
      f.pressMouse(p, false)
    proc reaches(key: string; mark: string; shift = false) =
      ## One Tab (with `shift`, Shift + Tab), which must put the navigation's cursor on `mark`.
      step(key & " to " & mark, proc (f: FrameInfo) =
        let mods: set[SimMod] = if shift: {smShift} else: {}
        if shift: f.pressKey(skShift, true, mods)
        f.pressKey(skTab, true, mods)
        f.pressKey(skTab, false, mods)
        if shift: f.pressKey(skShift, false),
        proc (f: FrameInfo): bool =
        wait >= 8 and f.has("files.focused") and f.markOf("files.focused") == f.markOf(mark))
    proc tab(mark: string) = reaches("Tab", mark)
    proc back(mark: string) = reaches("Shift+Tab", mark, shift = true)

    step("listed", proc (f: FrameInfo) = f.apply(Command(kind: ckBrowse, paths: @[top])),
      proc (f: FrameInfo): bool =
      not f.core.fileList.scanning and f.has("files.row a.sgy") and f.has("files.vibrator"))
    # (the first click brings the window forward, the second puts the cursor on the row)
    step("to the window", proc (f: FrameInfo) = f.click("files.row a.sgy"),
      proc (f: FrameInfo): bool = wait >= 30)
    step("the row", proc (f: FrameInfo) = f.click("files.row a.sgy"),
      proc (f: FrameInfo): bool =
      wait >= 30 and f.markOf("files.focused") == f.markOf("files.row a.sgy"))
    back("files.vibrator")
    back("files.controller")
    back("files.signatures")
    back("files.subfolders")
    back("files.follow")
    tab("files.subfolders")
    tab("files.signatures")
    tab("files.controller")
    tab("files.vibrator")
    tab("files.row a.sgy")
    tab("files.folder") # nothing under the list
    back("files.row a.sgy")

    proc stalls(f: FrameInfo) =
      ## Once a call hangs, moves the clock past what counts as not answering.
      if hung() > 0 and not silent:
        silent = true
        advanceFsClock(StallAfter + initDuration(seconds = 1))

    # The folder, listed, stops answering the look at it: Retry alone under the list
    step("a look hangs", proc (f: FrameInfo) = fault(top, fkHang, {foList, foStat}),
      proc (f: FrameInfo): bool =
      f.stalls()
      f.has("files.wait.retry") and not f.has("files.cancel"))
    step("the row again", proc (f: FrameInfo) = f.click("files.row a.sgy"),
      proc (f: FrameInfo): bool =
      wait >= 30 and f.markOf("files.focused") == f.markOf("files.row a.sgy"))
    tab("files.wait.retry")
    tab("files.folder")
    back("files.wait.retry")
    back("files.row a.sgy")
    step("the drive answers", proc (f: FrameInfo) = release(top),
      proc (f: FrameInfo): bool = not f.has("files.wait.retry"))

    # A listing that hangs on its last file: the rows so far, with Cancel under them, and
    # the drive's Cancel and Retry
    step("a listing hangs", proc (f: FrameInfo) =
      silent = false
      fault(big / "zz.sgy", fkHang, {foStat})
      f.apply(Command(kind: ckBrowse, paths: @[big])),
      proc (f: FrameInfo): bool =
      f.stalls()
      f.has("files.cancel") and f.has("files.wait.retry") and f.has("files.row s01.sgy"))
    step("its row", proc (f: FrameInfo) = f.click("files.row s01.sgy"),
      proc (f: FrameInfo): bool =
      wait >= 30 and f.markOf("files.focused") == f.markOf("files.row s01.sgy"))
    tab("files.cancel")
    tab("files.wait.cancel")
    tab("files.wait.retry")
    tab("files.folder")
    back("files.wait.retry")
    back("files.wait.cancel")
    back("files.cancel")
    back("files.row s01.sgy")

    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if at >= steps.len:
        releaseAll()
        f.stop()
      elif not started:
        steps[at].act(f)
        started = true
        wait = 0
        since = getMonoTime()
      elif steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 200, since):
        failed = steps[at].name
        releaseAll()
        f.stop()

    let code = run(RunOptions(windowSize: (1400, 900), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, "stopped at " & failed
    doAssert at == steps.len, "ran " & $at & " of " & $steps.len & " steps"
  echo "tguifilestab: ok"

when isMainModule:
  main()
