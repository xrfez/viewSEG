## Project > Slice by shot log on a file whose detected kind is not the kind the user chose,
## headless, driven by real clicks: a wide-gap receiver file reads as time sliced and the dialog
## says why it is refused; once the user chooses "continuous" for it the dialog offers the slice
## and Cut writes the file by the chosen kind.
##
## Seen to fail: with the slice command leaving the options' `treatKind` empty (the user's kind
## not passed to the job), "the cut by the chosen kind wrote nothing".
##
## Needs a display: run under
## `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, shotlog]
import viewSEG/core/state {.all.}
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

const
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  SegLen = 3000
  ItemName = "menu.Slice by shot log..."

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)

proc click(f: FrameInfo; at: Vec2) =
  f.moveMouse(at)
  f.pressMouse(at, true)
  f.pressMouse(at, false)

proc hasMark(f: FrameInfo; name: string): bool =
  f.markOf(name).size.x > 0

proc makeWide(path: string) =
  ## One receiver, a trace of 2000 samples at 2 ms every 8 s (SEG-D: SEG-Y has no receiver
  ## line): on the step, no trace follows the one before, so it reads as time sliced.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 2000))
  for i in 0 .. 2:
    var samples = newSeq[float32](2000)
    for j in 0 ..< 2000: samples[j] = float32(i * 2000 + j)
    var k = initTraceKeys()
    k.status = tsLive
    k.record = float64(i + 1)
    k.channel = 1
    k.intervalUs = 2000
    k.t0Ms = 0
    k.time = float64(BaseUs div 1_000_000) + float64(i * 4000) * 0.002
    k.rcvLine = 1
    k.rcvPoint = 1
    w.writeTrace(k, samples)
  discard w.close()

proc writeLog(path: string): ShotLogMap =
  ## Three timed shots and one row without a time.
  var text = ""
  for (file, offsetUs) in [(101, 1_000_000'i64), (102, 2_000_000), (103, 4_000_000)]:
    text.add $file & "," & $(BaseUs + offsetUs) & "\n"
  text.add "104,\n"
  writeFile(path, text)
  result = initShotLogMap()
  result.hasHeader = false
  result.roles = @[crFileNumber, crTime]
  result.dateTimePattern = EpochMicros

proc main*() =
  withFixtures fx:
    createDir(fx.dir / "cache")
    createDir(fx.dir / "config")
    createDir(fx.dir / "logs")
    createDir(fx.dir / "in")
    createDir(fx.dir / "out")
    let rec = fx.dir / "in" / "wide.sgd"
    makeWide(rec)
    let logPath = fx.dir / "shots.csv"
    let map = writeLog(logPath)
    let hook = proc (kind: DialogKind; location: string): seq[string] =
      if kind == dkCutDest: @[fx.dir / "out"] else: @[]
    let opts = RunOptions(windowSize: (1920, 1080), theme: forceDark, persist: true,
      configDir: some(fx.dir / "config"), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      dialogs: hook)
    var steps: seq[Step]
    var wait = 0
    var since = getMonoTime()
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc why(f: FrameInfo): string =
      let names = f.markNames("cut.why ")
      if names.len > 0: names[0]["cut.why ".len .. ^1] else: ""
    step("in the main window", proc (f: FrameInfo) = f.keepInMainWindow(),
      proc (f: FrameInfo): bool = true)
    proc showBoth(f: FrameInfo) =
      f.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
      f.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    proc bothReady(f: FrameInfo): bool =
      f.core.shotLogCount == 1 and f.core.jobs.active.len == 0 and
        f.core.shownFile(f.core.findPanel(MainPanel)) >= 0
    step("a file and a log", showBoth, bothReady)
    step("Project", proc (f: FrameInfo) = f.click(f.markOf("menu.Project").centre),
      proc (f: FrameInfo): bool = f.hasMark(ItemName))
    var at = 0
    var itemClickedAt = -1
    proc openItem(f: FrameInfo): bool =
      if at != itemClickedAt and f.hasMark(ItemName) and not f.hasMark("cut"):
        itemClickedAt = at
        f.click(f.markOf(ItemName).centre)
      f.hasMark("cut")
    step("the item opens the dialog", proc (f: FrameInfo) = discard, openItem)
    proc refused(f: FrameInfo): bool =
      f.why.startsWith("This file is a time-sliced receiver gather")
    step("the detected kind refuses", proc (f: FrameInfo) = discard, refused)
    proc choose(f: FrameInfo) =
      f.apply Command(kind: ckTreatAs, treatPath: rec, treatKind: "continuous")
    proc offered(f: FrameInfo): bool = f.why.len == 0 and f.hasMark("cut.run")
    step("the chosen kind", choose, offered)
    step("a folder", proc (f: FrameInfo) = f.click(f.markOf("cut.changeFolder").centre),
      proc (f: FrameInfo): bool = f.hasMark("cut.folder " & (fx.dir / "out")))
    var lastOutcome = ""
    proc run(f: FrameInfo) = f.click(f.markOf("cut.run").centre)
    proc written(f: FrameInfo): bool =
      doAssert not f.why.startsWith("This file is a time-sliced"),
        "the dialog refused by the detected kind"
      lastOutcome = f.core.cutOutcome
      lastOutcome.len > 0 and not f.core.cutRunning
    step("Cut by the chosen kind", run, written)
    var started = false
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
        if wait >= 3 and steps[at].done(f):
          inc at
          started = false
        elif overdue(wait, 400, since):
          failed = steps[at].name
          f.stop()
    var o = opts
    o.onFrame = onFrame
    let code = run(o)
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, "the dialog did not get to: " & failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    doAssert "Written to wide_slice.sgd" in lastOutcome and
      fileExists(fx.dir / "out" / "wide_slice.sgd"), "the cut by the chosen kind wrote nothing"

when isMainModule:
  main()
