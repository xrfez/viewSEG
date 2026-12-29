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
## Without mapped rows the kept tick was missing. Without the source note the key
## lost "gather again". Treating every source as changed warned on unchanged shots.
## Drawing the changed-source note in dim text lost its warning colour.
## Drawing the note unconditionally warned on unchanged shots or with picks hidden.
## Skipping the verdict send left the test waiting for its row.
## Passing a record flag lost the gather stale reason. Omitting stored rows from the
## strip gave identical pixels before and after the source changed.
## Holding the gather's read past the first frames made the fixed-frame check miss the tick.
## Seen to fail: with the strip refused for a gather, "a strip of a gather was refused"; with the
## overlay's bars not drawn for a gather, "pick bars drawn: 0".
## A hand pick on the gather stays drawn and read out while the record's own check or the
## picker has yet to make the picks. Seen to fail: with hand picks drawn only on finished picks,
## "the gather's hand pick left the plot while the record's check makes the picks"; with the
## readout gated on them, "left the readout"; with the agent's words not gated on them, "the
## agent's verdict is read out while the record's check makes the picks"; with the key's file
## taken from the program's result, "the key does not say why the gather's hand pick is gone".
##
## Needs a display: run under `env -u WAYLAND_DISPLAY xvfb-run -a -s "-screen 0 1920x1080x24"`.

import std/[assertions, importutils, json, monotimes, options, os, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[command, geometry, jobs, join, mapkinds, receivergather, session, state,
  viewport]
from viewSEG/core/app/pickstate import mark
from viewSEG/core/appstate import Remembered
from viewSEG/core/pathlist import `[]`
from viewSEG/core/reads/files import rememberedAt
from viewSEG/core/records/pickstore import PickVerdict
import viewSEG/remote/[agenttables, protocol, strips, tools]
import viewSEG/ui/imgui/app
import utils/[defaultproj, fixtures, waiting]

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
  privateAccess(FrameInfo)
  privateAccess(AppState)
  privateAccess(Remembered)
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    for record in 1 .. Shots: shotFile(dir / ("shot" & $record & ".sgy"), record)
    let sps = fx.mapSps
    let xps = fx.mapXps
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var markedStrip: Picture
    const Strip = """{"strip":{"windowMs":20},"maxSize":4096}"""
    var mapped = -1
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var problem = ""
    var placed = Rect() # the hand pick's dot on finished picks
    var hold = JobId(0)
    proc handShown(f: FrameInfo; what: string) =
      ## The hand pick on `mapped` stands where it stood on finished picks, and is read out.
      let dot = f.markOf("plot.first break hand dot " & $mapped)
      doAssert dot.size.x > 0, "the gather's hand pick left the plot while " & what
      doAssert dot == placed, "the gather's hand pick moved while " & what & ": " & $dot &
        " for " & $placed
      doAssert "by hand 200.0 ms" in f.pick.breaks,
        "the gather's hand pick left the readout while " & what & ": " & f.pick.breaks
      doAssert "agent:" notin f.pick.breaks,
        "the agent's verdict is read out while " & what & ": " & f.pick.breaks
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
            var d = f.core.panels[k].layers[0].display
            d.firstBreaks = true
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            next 10
        of 10:
          if f.core.breaksIndex(k) >= 0 and f.core.shownBreaks(k).state == bkDone:
            f.apply(Command(kind: ckPickVerdict, origin: coAgent, panel: MainPanel,
              trace: f.core.sessions[0].base + 4, verdict: pvGood, reason: "clear onset"))
            next 11
        of 11:
          if f.core.pickWritesOut.len == 0 and f.core.shownPickRows(k).len == 1:
            var d = f.core.panels[k].layers[0].display
            d.firstBreaks = false
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            next 12
        of 12:
          if wait > 3:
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
              if name == "shot1.sgy": mapped = t
              let record = parseInt(name[4 ..< name.high - 3])
              doAssert abs(b.pickOf(t) - onsetMs(record)) <= 12, name & ": pick " &
                $b.pickOf(t) & ", the wavelet begins at " & $onsetMs(record)
            var bars = 0
            for pos in 0 ..< Shots:
              if f.markOf("plot.first break pick " & $pos).size.x > 0: inc bars
            doAssert bars == Shots, "pick bars drawn: " & $bars
            next 5
        of 5:
          doAssert mapped >= 0
          let trace = f.core.sessions[0].base + mapped
          if f.core.replacedPick(MainPanel, trace).mark.isSome:
            if shots.len > 0:
              createDir(shots)
              discard f.savePng(shots / "rgbreaks.png")
            let plot = f.markOf("plot.data")
            var p: Picture
            let answer = f.core.stripShot(f.frontend, Strip, p)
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
            doAssert f.markNames("plot.first break key gather again").len == 0,
              "unchanged shot called changed"
            doAssert f.markOf("plot.first break kept " & $mapped).size.x > 0,
              "missing kept tick on the mapped gather trace"
            f.apply(Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
              edited: @[f.core.sessions[0].base + (mapped + 1) mod Shots], on: true))
            next 6
        of 6:
          if wait > 8 and f.markOf("plot.first break key marked 1, stale").size.x > 0:
            f.moveMouse(f.core.panels[k].view.screenAt(f.markOf("plot.data"),
              DataPoint(x: float64(mapped), tMs: 200)))
            next 7
        of 7:
          if wait > 3 and f.pick.found and f.pick.trace == mapped:
            doAssert "agent: good, clear onset" in f.pick.breaks and
              "or on another view of the trace" in f.pick.breaks, "gather readout: " & f.pick.breaks
            doAssert f.core.stripShot(f.frontend, Strip, markedStrip) == ""
            # The remembered file now has a different identity from the one gathered.
            let r = f.core.rememberedAt(f.core.sessions[0].gatherSource(mapped))
            doAssert r >= 0, "the marked shot was not remembered"
            inc f.ui.core.remembered[r].identity.quick
            next 8
        of 8:
          if wait > 5:
            doAssert f.core.shownPickRows(k).len == 0 and
              f.markNames("plot.first break kept").len == 0, "changed source kept its mark"
            var cleared: Picture
            doAssert f.core.stripShot(f.frontend, Strip, cleared) == ""
            doAssert cleared.shot.pixels != markedStrip.shot.pixels,
              "the gather strip did not lose the stored tick"
            let warningMark = "plot.first break key gather again"
            doAssert f.markNames(warningMark) == @[warningMark], "missing gather again note"
            let r = f.markOf(warningMark)
            doAssert r.size.x > 0 and f.markOf("plot.first break note").size.x >= r.size.x,
              "missing gather again note bounds"
            let pixels = f.readFrame()
            let warning = f.theme.roles[rlWarning]
            var closest = 255
            for y in int(r.pos.y)..<min(f.height, int(r.pos.y + r.size.y)):
              for x in int(r.pos.x)..<min(f.width, int(r.pos.x + r.size.x)):
                closest = min(closest, distance(pixels[y * f.width + x], warning))
            doAssert closest <= 12, "gather again note lacks the warning colour"
            var d = f.core.panels[k].layers[0].display
            d.breakShowPicks = false
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            next 9
        of 9:
          doAssert f.markNames("plot.first break key gather again").len == 0,
            "gather again shown with picks hidden"
          # A hand pick on the gather, its source as it was again; the noisy traces are asked for.
          let r = f.core.rememberedAt(f.core.sessions[0].gatherSource(mapped))
          dec f.ui.core.remembered[r].identity.quick
          var d = f.core.panels[k].layers[0].display
          d.breakShowPicks = true
          f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
          var s = f.core.settings
          s.map.filters = {mfNoisy}
          f.apply(Command(kind: ckSettings, settings: s))
          f.apply(Command(kind: ckHandPick, pickPanel: MainPanel, handPicks: @[
            HandPick(trace: f.core.sessions[0].base + mapped, fileMs: some(200.0))]))
          next 13
        of 13:
          placed = f.markOf("plot.first break hand dot " & $mapped)
          if wait > 8 and f.core.jobs.active.len == 0 and placed.size.x > 0 and
              f.core.shownBreaks(k).state == bkDone and "by hand 200.0 ms" in f.pick.breaks:
            hold = f.core.jobs.submit(JobSpec(title: "long", lane: jlBackground),
              proc (ctx: JobContext) {.gcsafe.} =
              while ctx.progress(1, 2): sleep(5))
            f.apply(Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
              edited: @[f.core.sessions[0].base + (mapped + 2) mod Shots], on: true))
            next 14
        of 14:
          if wait > 20:
            doAssert f.core.breaksIndex(k) < 0, "the record's own check does not make the picks"
            f.handShown("the record's check makes the picks")
            let r = f.core.rememberedAt(f.core.sessions[0].gatherSource(mapped))
            inc f.ui.core.remembered[r].identity.quick
            next 15
        of 15:
          if wait > 5:
            doAssert f.markOf("plot.first break hand dot " & $mapped).size.x == 0,
              "a changed source kept its hand pick"
            doAssert f.markNames("plot.first break key gather again").len == 1,
              "the key does not say why the gather's hand pick is gone"
            let r = f.core.rememberedAt(f.core.sessions[0].gatherSource(mapped))
            dec f.ui.core.remembered[r].identity.quick
            for job in f.core.jobs.active:
              if job.id != hold: f.apply(Command(kind: ckCancelJob, job: job.id))
            next 16
        of 16:
          if wait > 20:
            doAssert f.core.breaksIndex(k) >= 0 and f.core.shownBreaks(k).state == bkComputing,
              "the picks do not wait"
            f.handShown("the picks wait")
            f.apply(Command(kind: ckCancelJob, job: hold))
            f.stop()
        else: f.stop()
      except AssertionDefect as e:
        problem = e.msg
      if overdue(wait, 600, since) and problem.len == 0:
        problem = "stopped at stage " & $stage
      if problem.len > 0: f.stop()
    let config = fx.dir / "config"
    let code = run(RunOptions(openPaths: @[dir / "shot1.sgy"], windowSize: (1600, 1000),
      persist: true, configDir: some(config), project: some(makeDefaultProject(config)),
      logDir: some(fx.dir / "logs"), theme: forceDark, userThemeDir: some(fx.dir /
          "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert problem.len == 0, problem
    doAssert stage == 16, "stopped at stage " & $stage

when isMainModule:
  main()
  echo "tguirgbreaks: ok"
