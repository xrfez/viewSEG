## Window > Bring all windows onto this screen covers every floating window, in the running
## frontend, headless: two analysis windows and an FFT window are put far off the screen (by
## `moveFloatingWindow`, the seam a loaded layout uses), the command runs, and each window's
## rectangle is inside the main window's work area (`new plots.room`), none larger than it.
## The command finds the windows in Dear ImGui's registry of windows, not in a list, so a new
## kind of window is covered.
##
## Seen to fail: with the command moving only the windows of the old list (the docked ones,
## "Import survey", memory, shortcuts, settings, the FFT windows), "new plot 1 is outside the
## main window".
## Gathering against the old viewport after moving the main window left the FFT outside
## or narrowed it to its minimum width. When the requested place never arrives, the frame
## limit must gather into the reported work area and finish, so a later detachment stays out.
## Keeping the FFT's usual minimum height or width made it detach in a small main window.
## With a waiting gather kept when a layout was loaded, "the gather overruled the loaded
## layout". With the main window alone off the screen the log said "Every window is on this
## screen already.". A gather not ended by its result reported again in the next frames.
##
## Needs a display: run under the tester, which gives each file its own.

import std/[assertions, monotimes, options, os, strutils]
import viewSEG/core/[analysis, geometry, screens, state]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

proc main*() =
  withFixtures fx:
    var steps: seq[Step] = @[]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc after(n: int): proc (f: FrameInfo): bool =
      var frames = 0
      result = proc (f: FrameInfo): bool =
        inc frames
        frames >= n
    proc inside(f: FrameInfo; name: string) =
      let room = f.markOf("new plots.room")
      let r = f.markOf(name)
      doAssert r.size.x > 0, name & " is not shown"
      doAssert r.pos.x >= room.pos.x - 1 and r.pos.y >= room.pos.y - 1 and
        r.pos.x + r.size.x <= room.pos.x + room.size.x + 1 and
        r.pos.y + r.size.y <= room.pos.y + room.size.y + 1,
        name & " is outside the main window: " & $r & " in " & $room

    step("the record", noop, proc (f: FrameInfo): bool =
      let p = f.core.panels[f.core.findPanel(MainPanel)]
      p.laidOut and p.shown.len > 0)
    step("two plots and an FFT", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenPlot, plotView: avEnvelope, plotTraces: @[0]))
      f.apply(Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[1]))
      f.apply(Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: @[2])),
      proc (f: FrameInfo): bool =
        f.core.plots.len == 2 and f.core.spectra.len >= 2 and
          f.markOf("new plot 2").size.x > 0 and f.markOf("fft 1").size.x > 0)
    proc putOff(f: FrameInfo) =
      doAssert f.moveFloatingWindow("Envelope", 9000, 7000), "no envelope window"
      doAssert f.moveFloatingWindow("Spectrogram", -4000, -3000), "no spectrogram window"
      doAssert f.moveFloatingWindow("FFT", 6000, -2000), "no FFT window"
    step("put off the screen", putOff, after(10))
    step("brought back", proc (f: FrameInfo) =
      f.bringAllWindows()
      doAssert(not f.windowPlace("fft-1").apart, "Bring all waited with the main window in place"),
      after(12))
    step("every window is in the main window", noop, proc (f: FrameInfo): bool =
      f.inside("new plot 1")
      f.inside("new plot 2")
      f.inside("fft 1")
      true)
    var fftWidth: float32
    step("main window off the screen", proc (f: FrameInfo) =
      f.moveMainWindow(-2000, 80), after(5))
    step("FFT on the remaining screen", proc (f: FrameInfo) =
      doAssert f.mainWindowRect.pos == vec2(-2000, 80), "the main window did not move off screen"
      doAssert(f.moveFloatingWindow("FFT", 520, 220), "no FFT window"), after(5))
    step("bring all after losing a screen", proc (f: FrameInfo) =
      let fft = f.windowPlace("fft-1")
      doAssert fft.apart and fft.rect.inside(f.screens[0]), "the FFT is not on the remaining screen"
      fftWidth = fft.rect.size.x
      f.bringAllWindows(), after(5))
    step("keep the FFT's width", noop, proc (f: FrameInfo): bool =
      let fft = f.windowPlace("fft-1")
      doAssert f.mainWindowRect.inside(f.screens[0]), "Bring all left the main window off screen"
      doAssert fft.shown and not fft.apart, "Bring all left the FFT detached: " & $fft.rect
      f.inside("fft 1")
      doAssert fft.rect.size.x == fftWidth, "Bring all narrowed the FFT: " & $fft.rect
      true)
    step("detach after gathering", proc (f: FrameInfo) =
      doAssert(f.moveFloatingWindow("FFT", 1700, 220), "no FFT window"), after(5))
    step("gather has finished", proc (f: FrameInfo) =
      doAssert f.windowPlace("fft-1").apart, "a completed gather took the FFT again"
      f.moveMainWindow(-2000, 80), after(5))
    step("desktop uses a different place", proc (f: FrameInfo) =
      f.bringAllWindows()
      f.moveMainWindow(80, 80), after(6))
    step("gather even without the requested place", noop, proc (f: FrameInfo): bool =
      doAssert f.mainWindowRect.pos == vec2(80, 80), "the desktop's different place did not arrive"
      doAssert not f.windowPlace("fft-1").apart, "Bring all kept waiting for the requested place"
      f.inside("fft 1")
      true)
    step("make the main window short and narrow", proc (f: FrameInfo) =
      f.resizeWindow(480, 450), after(5))
    step("gather into the small work area", proc (f: FrameInfo) =
      doAssert f.mainWindowRect.size.x < 510, "the main window is still wide enough for the FFT"
      doAssert f.windowPlace("fft-1").apart, "the small main window still holds the FFT"
      f.bringAllWindows(), after(5))
    var small: Vec2
    step("detach the gathered FFT", proc (f: FrameInfo) =
      let fft = f.windowPlace("fft-1")
      doAssert fft.shown and not fft.apart, "the FFT did not fit the small work area: " & $fft.rect
      f.inside("fft 1")
      small = fft.rect.size
      doAssert(f.moveFloatingWindow("FFT", 1000, 180), "no FFT window"), after(5))
    step("use the usual minimum once detached", proc (f: FrameInfo) =
      let fft = f.windowPlace("fft-1")
      doAssert fft.apart and fft.rect.size.x > small.x and fft.rect.size.y > small.y,
        "the detached FFT kept the lower minimum: " & $fft.rect
      f.bringAllWindows(), after(5))
    step("main window off the screen again", proc (f: FrameInfo) =
      f.moveMainWindow(-2000, 80), after(5))
    step("the FFT stays on the screen", proc (f: FrameInfo) =
      doAssert(f.moveFloatingWindow("FFT", 1000, 180), "no FFT window"), after(5))
    var outside: Rect
    step("load it while the gather waits", proc (f: FrameInfo) =
      let fft = f.windowPlace("fft-1")
      doAssert fft.apart and fft.rect.inside(f.screens[0]), "the FFT is not on the remaining screen"
      outside = fft.rect
      f.bringAllWindows()
      f.arrangeWindows(f.layoutText), after(12))
    step("the loaded layout's place stands", proc (f: FrameInfo) =
      doAssert f.mainWindowRect.inside(f.screens[0]), "Bring all left the main window off screen"
      let fft = f.windowPlace("fft-1")
      doAssert fft.apart and fft.rect == outside,
        "the gather overruled the loaded layout: " & $fft.rect & ", saved at " & $outside
      f.bringAllWindows(), after(5))
    step("only the main window off the screen", proc (f: FrameInfo) =
      doAssert not f.windowPlace("fft-1").apart, "Bring all left the FFT outside"
      f.moveMainWindow(-3000, 80), after(5))
    var logged = 0
    step("bring the main window alone", proc (f: FrameInfo) =
      doAssert f.mainWindowRect.pos == vec2(-3000, 80), "the main window did not move off screen"
      logged = f.core.log.len
      f.bringAllWindows(), after(6))
    step("the main window is named", proc (f: FrameInfo) =
      doAssert f.core.log.len == logged + 1, "Bring all did not log one line"
      doAssert f.core.log[f.core.log.len - 1].text == "Brought onto this screen: the main window.",
        "Bring all did not name the main window: " & f.core.log[f.core.log.len - 1].text
      f.bringAllWindows()
      doAssert(f.core.log[f.core.log.len - 1].text == "Every window is on this screen already.",
        "Bring all moved a window again: " & f.core.log[f.core.log.len - 1].text), after(2))
    step("use coordinates local to the main window", proc (f: FrameInfo) =
      f.keepInMainWindow(), after(4))
    step("gather immediately in local coordinates", proc (f: FrameInfo) =
      doAssert f.mainWindowRect.pos == vec2(0, 0), "the viewport still uses desktop coordinates"
      let before = f.core.log.len
      doAssert f.moveFloatingWindow("FFT", 4000, 3000), "no FFT window"
      f.bringAllWindows()
      doAssert f.core.log.len == before + 1,
        "Bring all waited with the viewport in local coordinates"
      doAssert(f.core.log[before].text.startsWith("Brought onto this screen:"),
        "Bring all did not log the moved windows")
      logged = f.core.log.len, after(5))
    step("the result is logged once", proc (f: FrameInfo) =
      doAssert(f.core.log.len == logged, "a finished gather reported again: " &
        f.core.log[f.core.log.len - 1].text), after(2))

    var at = 0
    var started = false
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        (wait, since) = (0, getMonoTime())
      else:
        inc wait
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(openPaths: @[fx.spectrumSegy()],
      windowSize: (1400, 900), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguibringwindows: ok"

when isMainModule: main()
