## An agent's strip picture of the first-break picks (`screenshot` with `strip`), headless, in
## the running frontend: with the overlay on, the picture is cut from the Seismic plot's own
## image (as `plot` takes it) with the first-break bars painted on it, to the traces with a
## pick and the time around them, so
## - it is smaller than the plot, and not blank;
## - every pick bar the plot drew lies inside it, and its pixels there are the bar's colour;
## - asked for traces 10 to 20 it is smaller, and holds the bars of those traces and no other
##   trace's;
## - all of that also with the plot turned (time across);
## - a plot zoomed away from the picks, a range with no pick, an overlay that is off, the Aux
##   window (which draws no overlay) and bad arguments are refused with a sentence;
## - while a sort is on its way (its drive hangs) it is refused: the image is the old order's;
## - each pick bar's painted length is the overlay's (the mark's length, within 2 pixels).
## It is no part of the window's frame, so another window over the plot changes nothing.
##
## Seen to fail: with the strip's rectangle taken from the plot's whole size, "the strip is
## not smaller than the plot"; with the bars not painted, "the pick bar's pixel is not the
## bar's colour"; with the check for a sort on its way removed from `shootStrip`, "a strip
## during a sort: " and no sentence.
## With the general "has a pick to show" wording, the empty range refusal failed its check
## for a pick made by the program.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[json, monotimes, options, os, strutils]
import viewSEG/core/[geometry, orientation, state, viewport]
import viewSEG/remote/[protocol, strips, tools]
import viewSEG/ui/imgui/app
import utils/[breakfiles, faultyfs, fixtures, waiting]

proc ready(f: FrameInfo): bool =
  let k = f.core.findPanel(MainPanel)
  f.core.panels[k].laidOut and f.core.tiles(k).len > 0 and f.core.jobs.active.len == 0 and
    f.markOf("plot.data").size.x > 0

proc shown(f: FrameInfo): bool =
  let i = f.core.breaksIndex(f.core.findPanel(MainPanel))
  i >= 0 and f.core.firstBreaks[i].state == bkDone and f.markOf("plot.first break key").size.x > 0

func centre(r: Rect): (int, int) = (int(r.pos.x + r.size.x / 2), int(r.pos.y + r.size.y / 2))

proc strip(f: FrameInfo; arguments: string; picture: var Picture): string =
  f.core.stripShot(f.frontend, arguments, picture)

proc origin(p: Picture): (int, int) =
  ## The pixel of the plot's image the picture starts at, as its target says.
  let at = p.target.find("image pixels from ")
  doAssert at >= 0, p.target
  let nums = p.target[at + "image pixels from ".len .. ^1].split({',', ')'})
  (parseInt(nums[0]), parseInt(nums[1]))

proc barsInside(f: FrameInfo; p: Picture; wanted: proc (trace: int): bool): int =
  ## Counts the pick bars of the frame inside the picture `p` (in the plot image's pixels);
  ## those of the traces `wanted` names must be, the others must not be, and the pixels at
  ## the centres of the bars inside are the bar's colour.
  let plot = f.markOf("plot.data")
  let (x0, y0) = p.origin
  let (w, h) = (p.shot.width, p.shot.height)
  var centres: seq[Rgba] = @[]
  for pos in 0 ..< Traces:
    let pm = f.markOf("plot.first break pick " & $pos)
    if pm.size.x > 0:
      let (cx, cy) = (pm.centre[0] - int(plot.pos.x) - x0, pm.centre[1] - int(plot.pos.y) - y0)
      let inside = cx >= 0 and cx < w and cy >= 0 and cy < h
      let trace = f.core.panels[f.core.findPanel(MainPanel)].shown[pos]
      if inside:
        # the painted bar is as long as the overlay's (the mark: its ends 1 pixel beyond)
        var run = 0
        let (bx, by) = (cx, cy)
        var x = bx
        while x >= 0 and p.shot.pixels[by * w + x] == p.shot.pixels[cy * w + cx]: (dec x; inc run)
        x = bx + 1
        while x < w and p.shot.pixels[by * w + x] == p.shot.pixels[cy * w + cx]: (inc x; inc run)
        if pm.size.x >= pm.size.y: # a bar across its trace (time down)
          doAssert abs(float(run) - (pm.size.x - 2)) <= 2.5, "the bar painted " & $run &
            " pixels long, the overlay's is " & $(pm.size.x - 2)
      doAssert inside == wanted(trace), "position " & $pos & " (trace " & $trace &
        "): inside " & $inside & " at " & $(cx, cy) & " of " & $(w, h)
      if inside:
        inc result
        centres.add p.shot.pixels[cy * w + cx]
  # the bars are painted: most pick bars' centres are one colour (the pick's), which the
  # plot's own pixels do not give
  if centres.len > 0:
    var best = 0
    for c in centres:
      var n = 0
      for d in centres:
        if c == d: inc n
      best = max(best, n)
    doAssert best * 10 >= centres.len * 8, "the pick bar's pixel is not the bar's colour: " &
      $best & " of " & $centres.len & " share one"

proc checkStrip(f: FrameInfo) =
  let plot = f.markOf("plot.data")
  var all: Picture
  doAssert f.strip("""{"strip":{"windowMs":20},"maxSize":4096}""", all) == ""
  let (w, h) = (all.shot.width, all.shot.height)
  doAssert w > 0 and h > 0 and w <= int(plot.size.x) + 1 and h <= int(plot.size.y) + 1
  doAssert w * h < int(plot.size.x * plot.size.y) * 9 div 10,
    "the strip is not smaller than the plot: " & $(w, h) & " " & $plot.size
  doAssert "plot time" in all.target, all.target
  let picks = f.barsInside(all, proc (trace: int): bool = true)
  doAssert picks >= Traces - 4, "picks drawn: " & $picks
  var colours = 0
  for i in 1 ..< all.shot.pixels.len:
    if all.shot.pixels[i] != all.shot.pixels[0]: inc colours
  doAssert colours > 100, "a blank picture: " & $colours
  # a smaller range of traces: smaller, with the bars of those traces only
  let base = f.core.sessions[0].base
  var some: Picture
  doAssert f.strip("""{"strip":{"traces":[""" & $(base + 10) & "," & $(base + 20) &
    """],"windowMs":20},"maxSize":4096}""", some) == ""
  doAssert some.shot.width * some.shot.height < w * h div 2 and
    some.shot.width >= 4 and some.shot.height >= 4, $(some.shot.width, some.shot.height)
  doAssert f.barsInside(some, proc (trace: int): bool = trace in 10 .. 20) >= 8
  # the scaled answer is the size asked for
  var small: Picture
  doAssert f.strip("""{"strip":{},"maxSize":120}""", small) == ""
  doAssert small.maxSide == 120
  # refused with a sentence
  var none: Picture
  for (args, words) in [("""{"strip":{"traces":[900000,900010]}}""",
      "has a pick made by the program"),
      ("""{"strip":{"panel":2}}""", "no panel"), ("""{"strip":{"windowMs":-1}}""", "windowMs"),
      ("""{"strip":{"x":1}}""", "no argument"), ("""{"strip":{},"window":"plot"}""", "no argument"),
      ("""{"strip":3}""", "strip")]:
    let answer = f.strip(args, none)
    doAssert answer.len > 0 and parseJson(answer)["isError"].getBool and words in answer,
      args & " -> " & answer

proc main*() =
  faultyfs.install()
  withFixtures fx:
    let file = fx.shotSegy("strip.sgy", gHeaderOffset)
    let config = fx.dir / "config-strip"
    createDir(config)
    var stage = 0
    var wait = 0
    var since = getMonoTime()
    var failed = ""
    const Last = 8 # the stage that ends the run
    proc onFrame(f: FrameInfo) =
      if stage >= Last or failed.len > 0:
        f.stop()
        return
      inc wait
      let k = f.core.findPanel(MainPanel)
      try:
        case stage
        of 0:
          if f.ready and wait >= 3:
            # the overlay is off: the strip is refused
            var p: Picture
            let answer = f.strip("""{"strip":{}}""", p)
            doAssert answer.len > 0 and "overlay is off" in answer,
              "no sentence with the overlay off: " & answer
            var d = f.core.panels[k].layers[0].display
            d.firstBreaks = true
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            (stage, wait) = (1, 0)
        of 1:
          if f.ready and f.shown and wait >= 3: (stage, wait) = (2, 0)
        of 2:
          if wait >= 3:
            f.checkStrip()
            var d = f.core.panels[k].layers[0].display
            d.orientation = orTimeAcross
            f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
            (stage, wait) = (3, 0)
        of 3:
          if f.ready and f.shown and wait >= 8 and
              f.core.panels[k].layers[0].display.orientation == orTimeAcross:
            f.checkStrip() # turned: the same checks
            var v = f.core.panels[k].view
            v.traces = Span(lo: -0.5, hi: 3.5)
            f.showView(v)
            (stage, wait) = (4, 0)
        of 4:
          if f.ready and f.shown and wait >= 8 and
              f.core.panels[k].view.traces.hi - f.core.panels[k].view.traces.lo < 10:
            let base = f.core.sessions[0].base
            var p: Picture
            let answer = f.strip("""{"strip":{"traces":[""" & $(base + 40) & "," & $(base + 45) &
              "]}}", p)
            doAssert answer.len > 0 and "outside what the plot shows" in answer,
              "a strip outside the view: " & answer
            fault(file, fkHang, {foMapped})
            f.apply(Command(kind: ckSort, panel: MainPanel,
              order: @[SortKey(field: hfChannel, descending: true)]))
            (stage, wait) = (5, 0)
        of 5:
          if f.core.sorting(k) and wait >= 3:
            var p: Picture
            let answer = f.strip("""{"strip":{}}""", p)
            faultyfs.release(file)
            doAssert "a sort is on its way" in answer, "a strip during a sort: " & answer
            f.apply(Command(kind: ckAuxWindow, onScreen: true))
            (stage, wait) = (6, 0)
        of 6:
          # the Aux window draws no first-break overlay: its strip is refused, in words
          if wait >= 8 and f.core.auxIndex >= 0:
            var p: Picture
            let answer = f.strip("""{"strip":{"panel":""" & $int(f.core.panels[
                f.core.auxIndex].id) &
              "}}", p)
            doAssert answer.len > 0 and "overlay is off" in answer, "the Aux strip: " & answer
            (stage, wait) = (7, 0)
        else: stage = Last
      except AssertionDefect as e:
        failed = e.msg
      if overdue(wait, 400, since) and stage < Last: failed = "stage " & $stage & " did not end"
      if failed.len > 0: faultyfs.release(file) # a hung read would keep the program from ending
    let opts = RunOptions(openPaths: @[file], windowSize: (1400, 900), theme: forceDark,
      persist: true, configDir: some(config), logDir: some(fx.dir / "logs"),
      indexCacheDir: some(fx.dir / "cache"), userThemeDir: some(fx.dir / "no-user-themes"),
      assetDirs: some(@[currentSourcePath().parentDir.parentDir / "assets"]),
      onFrame: onFrame)
    doAssert run(opts) == 0
    doAssert failed.len == 0, failed
    doAssert stage == Last, "stopped at stage " & $stage

when isMainModule:
  main()
  echo "tguiagentstrip: ok"
