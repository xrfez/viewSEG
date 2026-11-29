## The first-break overlay on a receiver gather and its pick strip (`screenshot` with `strip`),
## headless, in the running frontend: eight shot files of the map fixture's survey, each with
## a wavelet at its own time on the trace of one receiver; "Receiver gather" collects them, the
## overlay is turned on, and
## - the gather's job finds a pick for each trace, at the wavelet's time (within the picker's
##   tolerance), and the plot draws a pick bar for each;
## - the strip cut from the plot's image is smaller than the plot, not blank, and holds the bars
##   of the gather's traces (the picture says it is of the gather's plot);
## - the agent's `picks` table names the file each row was read from.
## `VIEWSEG_SCREENSHOTS=<dir>` saves rgbreaks.png there (the gather with the overlay on).
##
## Seen to fail: with the strip refused for a gather, "a strip of a gather was refused"; with the
## overlay's bars not drawn for a gather, "pick bars drawn: 0".
##
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[json, monotimes, options, os, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[geometry, join, receivergather, state]
import viewSEG/remote/[agenttables, protocol, strips, tools]
import viewSEG/ui/imgui/app
import utils/[fixtures, waiting]

const Shots = 8

func onsetMs(record: int): float64 = 60.0 + 40.0 * float64(record - 1)
  ## When the wavelet of the receiver's trace in shot `record` begins.

proc shotFile(path: string; record: int64) =
  ## A record of 30 channels of the map fixture's survey; channel 5 (receiver 100/105) holds a
  ## 30 Hz Ricker whose first motion is at `onsetMs`, the others noise.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. 30:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    k.srcPoint = 1000.0 + float64(record)
    k.time = 1_700_000_000.0 + float64(record * 60)
    (k.intervalUs, k.status) = (2000.0, tsLive)
    var buf = newSeq[float32](600)
    if ch == 5: buf.addRicker(2.0, onsetMs(int(record)) + 25, 30, 1.0)
    buf.addNoise(0.03, record * 100 + ch)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

func centre(r: Rect): (int, int) = (int(r.pos.x + r.size.x / 2), int(r.pos.y + r.size.y / 2))

proc main*() =
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    for record in 1 .. Shots: shotFile(dir / ("shot" & $record & ".sgy"), record)
    let sps = fx.mapSps
    let xps = fx.mapXps
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var problem = ""
    proc onFrame(f: FrameInfo) =
      inc wait
      template next(n: int) = (stage, wait, since) = (n, 0, getMonoTime())
      if f.index == 0: f.moveMouse(vec2(4, 4))
      let k = f.core.findPanel(MainPanel)
      try:
        case stage
        of 0:
          if f.core.panels[k].laidOut and f.core.tiles(k).len > 0 and wait > 5:
            f.apply Command(kind: ckJoin, joinFile: f.core.sessions[0].id, joinFiles: @[
              JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
              JoinFile(path: xps, kind: jkSps)])
            next 1
        of 1:
          if f.core.joinReport.serial > 0 and not f.core.importing and wait > 20:
            f.apply Command(kind: ckBrowse, paths: @[dir])
            next 2
        of 2:
          if not f.core.fileList.scanning and f.core.fileList.folder == dir and wait > 5:
            f.apply Command(kind: ckReceiverGather, gatherLine: 100.0, gatherPoint: 105.0,
              gatherComponent: 0, gatherFamily: sfSegy)
            next 3
        of 3:
          if wait > 8 and f.core.sessions.len == 1 and f.core.sessions[0].gathered and
              f.core.jobs.active.len == 0 and f.core.panels[k].laidOut and
              f.core.tiles(k).len > 0:
            doAssert f.core.sessions[0].len == Shots, "the gather has " &
              $f.core.sessions[0].len & " traces"
            var p: Picture
            let off = f.core.stripShot(f.frontend, """{"strip":{}}""", p)
            doAssert "overlay is off" in off, "no sentence with the overlay off: " & off
            var d = f.core.panels[k].layers[0].display
            d.firstBreaks = true
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            next 4
        of 4:
          let bi = f.core.breaksIndex(k)
          if wait > 8 and bi >= 0 and f.core.firstBreaks[bi].state == bkDone and
              f.core.jobs.active.len == 0 and f.markOf("plot.first break key").size.x > 0:
            let b = f.core.shownBreaks(k)
            doAssert b.receiverGather and b.picked == Shots, "picked " & $b.picked
            let s = f.core.sessions[0]
            for t in 0 ..< Shots:
              let name = s.gatherSource(t).extractFilename
              let record = parseInt(name[4 ..< name.high - 3])
              doAssert abs(b.pickOf(t) - onsetMs(record)) <= 12, name & ": pick " &
                $b.pickOf(t) & ", the wavelet begins at " & $onsetMs(record)
            var bars = 0
            for pos in 0 ..< Shots:
              if f.markOf("plot.first break pick " & $pos).size.x > 0: inc bars
            doAssert bars == Shots, "pick bars drawn: " & $bars
            next 5
        of 5:
          if wait > 4:
            if shots.len > 0:
              createDir(shots)
              discard f.savePng(shots / "rgbreaks.png")
            let plot = f.markOf("plot.data")
            var p: Picture
            let answer = f.core.stripShot(f.frontend,
              """{"strip":{"windowMs":20},"maxSize":4096}""",
              p)
            doAssert answer == "", "a strip of a gather was refused: " & answer
            doAssert p.shot.width > 0 and p.shot.height > 0
            doAssert p.shot.width * p.shot.height < int(plot.size.x * plot.size.y) * 9 div 10,
              "the strip is not smaller than the plot: " & $(p.shot.width, p.shot.height) &
              " " & $plot.size
            var colours = 0
            for i in 1 ..< p.shot.pixels.len:
              if p.shot.pixels[i] != p.shot.pixels[0]: inc colours
            doAssert colours > 100, "a blank picture: " & $colours
            doAssert "plot time" in p.target, p.target
            let t = f.core.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: 20)))
            doAssert t["available"].getBool, $t
            doAssert t["rows"].len == Shots and "shot" in $t["rows"][0], $t["rows"][0]
            f.stop()
        else: f.stop()
      except AssertionDefect as e:
        problem = e.msg
      if overdue(wait, 600, since) and problem.len == 0:
        problem = "stopped at stage " & $stage
      if problem.len > 0: f.stop()
    let code = run(RunOptions(openPaths: @[dir / "shot1.sgy"], windowSize: (1600, 1000),
      theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem
    doAssert stage == 5, "stopped at stage " & $stage

when isMainModule:
  main()
  echo "tguirgbreaks: ok"
