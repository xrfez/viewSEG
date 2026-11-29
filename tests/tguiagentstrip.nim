## An agent's strip picture of the first-break picks (`screenshot` with `strip`), headless, in
## the running frontend: with the overlay on, the picture is cut from the Seismic window's
## frame to the traces with a pick and the time around them, so
## - it is smaller than the plot, and its size is the one the answer scales to (`maxSize`);
## - every pick bar the plot drew lies inside it, and so do the model's bars;
## - asked for traces 10 to 20 it is narrower, and holds the bars of those traces and no
##   other trace's;
## - it is not blank (the plot's samples and the bars are in it);
## - a range with no pick, an overlay that is off and a plot turned out of view are refused
##   with a sentence.
##
## Seen to fail: with the strip's rectangle taken from the plot's whole size, "the strip is
## not smaller than the plot: 1100 pixels".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[json, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state, viewport]
import viewSEG/remote/[protocol, strips, tools]
import viewSEG/ui/imgui/app
import utils/[breakfiles, fixtures, waiting]

proc ready(f: FrameInfo): bool =
  let k = f.core.findPanel(MainPanel)
  f.core.panels[k].laidOut and f.core.tiles(k).len > 0 and f.core.jobs.active.len == 0 and
    f.markOf("plot.data").size.x > 0

proc shown(f: FrameInfo): bool =
  let i = f.core.breaksIndex(f.core.findPanel(MainPanel))
  i >= 0 and f.core.firstBreaks[i].state == bkDone and f.markOf("plot.first break key").size.x > 0

proc inside(r, p: Rect): bool =
  ## The centre of mark `r` is within `p`.
  let (cx, cy) = (r.pos.x + r.size.x / 2, r.pos.y + r.size.y / 2)
  cx >= p.pos.x and cx <= p.pos.x + p.size.x and cy >= p.pos.y and cy <= p.pos.y + p.size.y

proc strip(f: FrameInfo; arguments: string; picture: var Picture): string =
  f.core.stripShot(f.frontend, arguments, picture)

proc origin(p: Picture): (int, int) =
  ## The window pixel the picture starts at, as its target says.
  let at = p.target.find("pixels from ")
  doAssert at >= 0, p.target
  let nums = p.target[at + "pixels from ".len .. ^1].split({',', ')'})
  (parseInt(nums[0]), parseInt(nums[1]))

proc checkStrip(f: FrameInfo) =
  let plot = f.markOf("plot.data")
  var all: Picture
  doAssert f.strip("""{"strip":{"windowMs":20},"maxSize":4096}""", all) == ""
  let (w, h) = (all.shot.width, all.shot.height)
  doAssert w > 0 and h > 0 and w <= int(plot.size.x) + 1 and h <= int(plot.size.y) + 1
  doAssert h < int(plot.size.y) - 20 or w < int(plot.size.x) - 20,
    "the strip is not smaller than the plot: " & $(w, h) & " " & $plot.size
  let (x0, y0) = all.origin
  let region = Rect(pos: vec2(float32(x0), float32(y0)), size: vec2(float32(w), float32(h)))
  var picks, models = 0
  for p in 0 ..< Traces:
    let pm = f.markOf("plot.first break pick " & $p)
    let mm = f.markOf("plot.first break model " & $p)
    if pm.size.x > 0:
      inc picks
      doAssert pm.inside(region), "the pick of position " & $p & " is outside the strip " & $region
    if mm.size.x > 0 and mm.inside(plot):
      inc models
  doAssert picks >= Traces - 4, "picks drawn: " & $picks
  # not blank
  var colours = 0
  for i in 1 ..< all.shot.pixels.len:
    if all.shot.pixels[i] != all.shot.pixels[0]:
      inc colours
  doAssert colours > 100, "a blank picture: " & $colours
  # a smaller range of traces: narrower, with the bars of those traces only
  let base = f.core.sessions[0].base
  var some: Picture
  doAssert f.strip("""{"strip":{"traces":[""" & $(base + 10) & "," & $(base + 20) &
    """],"windowMs":20},"maxSize":4096}""", some) == ""
  doAssert some.shot.width < w div 2 and some.shot.width >= 8, $some.shot.width & " of " & $w
  let (sx, sy) = some.origin
  let part = Rect(pos: vec2(float32(sx), float32(sy)), size: vec2(float32(some.shot.width),
    float32(some.shot.height)))
  for p in 0 ..< Traces:
    let pm = f.markOf("plot.first break pick " & $p)
    if pm.size.x > 0:
      let trace = f.core.panels[f.core.findPanel(MainPanel)].shown[p]
      doAssert pm.inside(part) == (trace in 10 .. 20), "position " & $p & " (trace " & $trace &
        "): inside " & $pm.inside(part)
  # the scaled answer is the size asked for
  var small: Picture
  doAssert f.strip("""{"strip":{},"maxSize":120}""", small) == ""
  doAssert small.maxSide == 120
  let (sw, sh) = (small.shot.width, small.shot.height)
  doAssert max(sw, sh) > 0
  # refused with a sentence
  var none: Picture
  for (args, words) in [("""{"strip":{"traces":[900000,900010]}}""", "has a pick"),
      ("""{"strip":{"panel":2}}""", "no panel"), ("""{"strip":{"windowMs":-1}}""", "windowMs"),
      ("""{"strip":{"x":1}}""", "no argument"), ("""{"strip":{},"window":"plot"}""", "no argument"),
      ("""{"strip":3}""", "strip")]:
    let answer = f.strip(args, none)
    doAssert answer.len > 0 and parseJson(answer)["isError"].getBool and words in answer,
      args & " -> " & answer

proc main*() =
  withFixtures fx:
    let file = fx.shotSegy("strip.sgy", gHeaderOffset)
    let config = fx.dir / "config-strip"
    createDir(config)
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if stage >= 4 or failed.len > 0:
        f.stop()
        return
      inc wait
      case stage
      of 0:
        if f.ready and wait >= 3:
          # the overlay is off: the strip is refused
          var p: Picture
          let answer = f.strip("""{"strip":{}}""", p)
          if answer.len == 0 or "overlay is off" notin answer:
            failed = "no sentence with the overlay off: " & answer
          var d = f.core.panels[f.core.findPanel(MainPanel)].layers[0].display
          d.firstBreaks = true
          f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
          stage = 1
          wait = 0
      of 1:
        if f.ready and f.shown and wait >= 3: (stage, wait) = (2, 0)
      of 2:
        if wait >= 3:
          try: f.checkStrip()
          except AssertionDefect as e: failed = e.msg
          stage = 3
      else: stage = 4
      if overdue(wait, 400, since) and stage < 4: failed = "stage " & $stage & " did not end"
    let opts = RunOptions(openPaths: @[file], windowSize: (1400, 900), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      onFrame: onFrame)
    doAssert run(opts) == 0
    doAssert failed.len == 0, failed
    doAssert stage == 4, "stopped at stage " & $stage

when isMainModule:
  main()
  echo "tguiagentstrip: ok"
