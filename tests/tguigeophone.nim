## The group "Geophone" of the plot's Filters drop-down, driven as a user drives it, on a
## record written here (a vertical and an inline geophone, a hydrophone, an auxiliary and a
## dead trace), then on one of 100000 traces.
##
## - With no constants the tick is dim and the reason under it opens the project's Sensors.
## - The lowest frequency and the limit are typed: out of range refused with a line, "2,5"
##   taken as 2.5, emptied back to the reference's start; the tick, Raw and "No filters",
##   and the strip's words after each.
## - The first-break key says "picked as recorded" and Compare "The low end is not restored
##   here." while the plot is restored, neither when it is not.
## - With the drop-down open and nothing changing, 100000 traces are not tallied again.
## - One constant typed: the reason names the other, and a click on it opens Sensors.
## - Records of 40000 traces, stepped with the reader free and held in a read, in windows
##   1920, 1280 (there Sort wraps for the strip's words alone) and 1180 wide, the drop-down
##   closed and open: in every frame the button is lit, the strip says "Low end from 3 Hz",
##   its marks stand still and no reason shows. Another file says nothing while it waits and
##   moves nothing; one without a sample interval says so.
##
## Seen to fail, each with the one thing named taken out:
## - the click on the reason (`drawReason`): "click the reason did not happen";
## - the tick dimmed: "a tick that cannot run was taken";
## - the lowest of the "from" box, or the box's range: "from 0.05 is refused did not happen",
##   "70 dB is refused did not happen";
## - `refresh` tallying every frame: "the traces were tallied again"; `shownGen` left out of
##   its key: "the hydrophones' record did not happen";
## - the button lit, or the strip worded, while it cannot run: "on and unable to run did not
##   happen";
## - Compare's line, or the overlay's words, always drawn: "off again did not happen";
## - an unlaid plot taken for one without an interval (`geophoneRun` without `pending`):
##   "stepping records: plot.sort moved"; `tracesKnown` without the order: "a new order, held:
##   plot.sort moved"; the words of the same file not kept (`refresh`): "stepping records: no
##   strip words";
## - the words kept for another file too (`refresh` without the file, or without the choice):
##   "another file, held: words of the file before", "another choice, held: words of the choice
##   before";
## - the strip's room (`roomText`): "another file, held: plot.sort moved"; the button lit
##   while `silent`: "another file, held: lit".

import std/[math, monotimes, options, os, strutils]
import parseSEG
import viewSEG/core/[geometry, geophonefix, state]
import viewSEG/ui/imgui/app
import utils/[faultyfs, fixtures, waiting, tilefixtures]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]
template fix(f: FrameInfo): untyped = f.panel.layers[0].processing.geophone

proc has(f: FrameInfo; mark: string): bool = f.markOf(mark).size.x > 0

proc writeRecord(path: string; codes: openArray[int16]; samples: int; perRecord = int.high) =
  var w = openSeismicWriter(path, SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0),
    format: st5, measurementSystem: 1, text: @["C01 geophone window"]))
  var x = newSeq[float32](samples)
  for j in 0 ..< samples: x[j] = float32(sin(float64(j) * 0.3))
  for i, code in codes:
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (float64(1 + i div perRecord), float64(i + 1),
        0.0, 2000.0)
    k.traceCode = code
    k.status = case code
      of 2: tsDead
      of 5: tsAuxiliary
      else: tsLive
    if code in 11'i16 .. 17'i16: k.component = uint8(code)
    w.writeTrace(k, x)
  doAssert w.close().len == 0, "the record did not close"

proc runSteps(file: string; steps: seq[Step]; dir: string; size = (1500, 1000);
    watch: proc (f: FrameInfo) = nil) =
  ## Runs the program on `file` through `steps`; `watch` sees every frame.
  var at = 0
  var started = false
  var wait = 0
  var since = getMonoTime()
  var failed = ""
  proc onFrame(f: FrameInfo) =
    if f.index == 0: f.moveMouse(vec2(4, 4))
    if watch != nil: watch(f)
    if at >= steps.len or failed.len > 0:
      f.stop()
      return
    if not started:
      steps[at].act(f)
      started = true
      wait = 0
      since = getMonoTime()
    else:
      inc wait
      if wait >= 3 and steps[at].done(f):
        inc at
        started = false
      elif overdue(wait, 600, since):
        failed = steps[at].name & " did not happen"
        for e in f.core.log: echo "  log: ", e.text
        for m in f.markNames("plot."): echo "  mark: ", m
        f.stop()
  let code = run(RunOptions(openPaths: @[file], windowSize: size,
    theme: forceDark, userThemeDir: some(dir / "no-user-themes"),
    indexCacheDir: some(dir / "cache"), onFrame: onFrame))
  doAssert code == 0, "run() exit code " & $code
  doAssert failed.len == 0, failed
  doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name

proc whileLoading(dir, blank: string; size: (int, int)) =
  ## The next record, another choice and another file while the reader is held in a read;
  ## `blank` is a file without a sample interval.
  const
    Traces = 40_000
    Strip = "plot.filters lowend strip Low end from 3 Hz"
    Marks = ["plot.previous record", "plot.zoom out", "plot.filters", "plot.filters raw",
      "plot.sort"]
  let records = dir / "records.sgy"
  let other = dir / "other.sgy"
  var steps: seq[Step]
  var watching = "" # what is checked in every frame; "" for nothing
  var keeps = false # the words are kept, else nothing is said while the reader is held
  var popup = false
  var waited = 0 # the frames drawn while the traces shown were not known
  var places: array[Marks.len, Rect]
  proc waits(f: FrameInfo): bool = not f.panel.laidOut or f.panel.shown.len == 0
  proc watch(f: FrameInfo) =
    if watching.len > 0:
      # a frame's marks are of the state it was drawn with, which its hook has not changed yet
      for i, m in Marks:
        doAssert f.has(m), watching & ": no " & m
        doAssert f.markOf(m).pos == places[i].pos, watching & ": " & m & " moved from " &
          $places[i].pos & " to " & $f.markOf(m).pos
      doAssert f.markNames("plot.filters lowend why ").len == 0, watching & ": a reason, " &
        $f.markNames("plot.filters lowend why ")
      if f.waits: inc waited
      if keeps or not f.waits:
        doAssert f.has(Strip), watching & ": no strip words"
        doAssert f.has("plot.filters lit"), watching & ": not lit"
        if popup: doAssert f.has("plot.filters lowend line 0"), watching & ": no live line"
      else:
        doAssert f.markNames("plot.filters lowend strip").len == 0,
          watching & ": words of the file before"
        doAssert not f.has("plot.filters lit"), watching & ": lit"
  proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
    steps.add Step(name: name, act: act, done: done)
  proc send(name: string; cmd: Command; done: proc (f: FrameInfo): bool) =
    step(name, proc (f: FrameInfo) = f.apply(cmd), done)
  proc settled(gather: int): proc (f: FrameInfo): bool =
    result = proc (f: FrameInfo): bool =
      not f.waits and f.panel.layers[0].source.gather == gather and f.has(Strip)
  proc startWatch(name: string; keepsWords: bool) =
    step("before " & name, proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      for i, m in Marks: places[i] = f.markOf(m)
      (watching, keeps, waited) = (name, keepsWords, 0)
      true)
  proc stopWatch(least: int) =
    step("after the watch", proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      doAssert waited >= least, watching & ": only " & $waited & " frames waited"
      watching = ""
      true)
  proc gather(name: string; g: int; done: proc (f: FrameInfo): bool) =
    send(name, Command(kind: ckGather, panel: MainPanel, gather: g), done)
  proc readDone(f: FrameInfo): bool =
    # the view and the record's level are read: the reader has nothing left to do
    let k = f.core.findPanel(MainPanel)
    let p = f.core.panels[k]
    not f.waits and not p.relevel and not p.pending.isEmpty and
      p.pending.gen == p.requestGen and f.core.tiles(k).len > 0 and
      f.core.tiles(k).lastTile.request == p.pending
  proc holdIn(g: int) =
    # the record's layout and order come, then its read hangs: what is asked next waits
    step("the reader is idle", proc (f: FrameInfo) = discard, readDone)
    step("the reader is held", proc (f: FrameInfo) =
      fault(records, fkHang, {foMapped})
      f.apply(Command(kind: ckGather, panel: MainPanel, gather: g)),
      proc (f: FrameInfo): bool = hung() > 0 and g.settled()(f))
  proc letGo(name: string; done: proc (f: FrameInfo): bool) =
    step(name, proc (f: FrameInfo) = release(records), done)
  proc waitedFor(frames: int): proc (f: FrameInfo): bool =
    result = proc (f: FrameInfo): bool = waited >= frames
  proc restore(lowestHz: float64): Command =
    Command(kind: ckProcessing, panel: MainPanel, processing: Processing(
      geophone: GeophoneFix(on: true, lowestHz: lowestHz)))
  proc click(name, mark: string; done: proc (f: FrameInfo): bool) =
    var looks = 0
    step(name, proc (f: FrameInfo) = discard, proc (f: FrameInfo): bool =
      inc looks
      result = done(f)
      if not result and looks mod 8 == 1 and f.has(mark):
        let at = f.markOf(mark).centre
        f.moveMouse(at)
        f.pressMouse(at, true)
        f.pressMouse(at, false))
  proc shown(path: string): proc (f: FrameInfo): bool =
    result = proc (f: FrameInfo): bool =
      let i = f.core.shownFile(f.core.findPanel(MainPanel))
      i >= 0 and f.core.sessions[i].path == path and not f.waits

  step("the first record", proc (f: FrameInfo) = discard,
    proc (f: FrameInfo): bool = f.panel.shown.len == Traces)
  send("the constants", Command(kind: ckSensor, sensorComponent: 12, sensorNaturalHz: 15,
    sensorDamping: 0.7), proc (f: FrameInfo): bool = f.core.sensors.len == 1)
  # every file is open before the reader is held
  send("the other file", Command(kind: ckShowFile, panel: MainPanel, path: other), shown(other))
  send("the records again", Command(kind: ckShowFile, panel: MainPanel, path: records),
    shown(records))
  send("restore", restore(3), 0.settled)
  proc sameFile(open: bool) =
    ## The words of one file kept, with the drop-down closed or open.
    if open:
      click("the drop-down opens", "plot.filters",
        proc (f: FrameInfo): bool = f.has("plot.filters lowend line 0"))
    step("open: " & $open, proc (f: FrameInfo) = popup = open,
      proc (f: FrameInfo): bool = true)
    startWatch("stepping records", keepsWords = true)
    for g in [1, 2, 1, 0]: gather("record " & $g, g, g.settled)
    stopWatch(0)
    holdIn(1)
    startWatch("the next record, held", keepsWords = true)
    gather("the next record waits", 2, waitedFor(15))
    letGo("the next record comes", 2.settled)
    stopWatch(15)
    holdIn(1)
    startWatch("a new order, held", keepsWords = true)
    send("the order waits", Command(kind: ckSort, panel: MainPanel,
      order: @[SortKey(field: hfChannel)]), waitedFor(15))
    letGo("the order comes", 1.settled)
    stopWatch(15)
    send("the file's order", Command(kind: ckSort, panel: MainPanel), 1.settled)
    gather("back", 0, 0.settled)
  sameFile(open = false)
  sameFile(open = true)
  step("the drop-down closes", proc (f: FrameInfo) =
    popup = false
    f.pressKey(skEscape, true)
    f.pressKey(skEscape, false),
    proc (f: FrameInfo): bool = not f.has("plot.filters popup"))
  holdIn(1)
  gather("the next record waits again", 2, proc (f: FrameInfo): bool = f.waits)
  send("another choice", restore(5), proc (f: FrameInfo): bool =
    doAssert f.waits, "the reader was not held"
    doAssert f.markNames("plot.filters lowend strip").len == 0,
      "another choice, held: words of the choice before"
    true)
  letGo("it is said once known", proc (f: FrameInfo): bool =
    f.has("plot.filters lowend strip Low end from 5 Hz"))
  send("3 Hz again", restore(3), 2.settled)
  holdIn(1)
  startWatch("another file, held", keepsWords = false)
  send("the other file waits", Command(kind: ckShowFile, panel: MainPanel, path: other),
    waitedFor(15))
  letGo("the other file comes", shown(other))
  stopWatch(15)
  send("no sample interval", Command(kind: ckShowFile, panel: MainPanel, path: blank),
    proc (f: FrameInfo): bool = shown(blank)(f) and not f.has("plot.filters lit") and
      f.markNames("plot.filters lowend strip").len == 0)
  click("the drop-down says it", "plot.filters", proc (f: FrameInfo): bool =
    f.has("plot.filters lowend why The headers of this file give no sample interval."))
  install()
  defer:
    releaseAll()
    setFsHook(nil)
    setIoHook(nil)
  runSteps(records, steps, dir, size, watch)

proc main*() =
  withFixtures fx:
    let path = fx.dir / "geophones.sgy"
    writeRecord(path, [12'i16, 13, 11, 5, 2], 2000)
    let two = fx.dir / "two.sgy"
    writeRecord(two, [12'i16, 12, 11, 11], 200, perRecord = 2)
    let big = fx.dir / "big.sgy"
    var codes = newSeq[int16](100_000)
    for c in codes.mitems: c = 12
    writeRecord(big, codes, 20)
    let shots = getEnv("VIEWSEG_SCREENSHOTS")
    var steps: seq[Step]
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc until(name: string; done: proc (f: FrameInfo): bool) = step(name, noop, done)
    proc send(name: string; cmd: Command; done: proc (f: FrameInfo): bool) =
      step(name, proc (f: FrameInfo) = f.apply(cmd), done)
    proc click(f: FrameInfo; mark: string) =
      let at = f.markOf(mark).centre
      f.moveMouse(at)
      f.pressMouse(at, true)
      f.pressMouse(at, false)
    proc clickMark(name, mark: string; done: proc (f: FrameInfo): bool) =
      var looks = 0
      step(name, noop, proc (f: FrameInfo): bool =
        # a click can be lost on a slow frame: made again until it has its effect
        inc looks
        result = done(f)
        if not result and looks mod 8 == 1 and f.has(mark): f.click(mark))
    proc typeIn(name, mark, text: string; done: proc (f: FrameInfo): bool) =
      var frames = 0
      var typedAt = 0
      clickMark(name & ": the box", mark, proc (f: FrameInfo): bool = f.typing)
      step(name, noop, proc (f: FrameInfo): bool =
        inc frames
        if frames == 2:
          f.pressKey(skBackspace, true)
          f.pressKey(skBackspace, false)
        if frames == 4 and text.len > 0: f.typeText(text)
        if frames == 7: f.pressKey(skEnter, true)
        if frames == 8: f.pressKey(skEnter, false)
        frames > 10 and not f.typing and done(f))
    proc shoot(name: string) =
      if shots.len > 0:
        step("picture " & name, noop, proc (f: FrameInfo): bool = f.savePng(shots / name))
    proc popupOpen(f: FrameInfo): bool = f.has("plot.filters popup")
    proc whyIs(text: string): proc (f: FrameInfo): bool =
      result = proc (f: FrameInfo): bool = f.has("plot.filters lowend why " & text)
    const noConstants = "Type the geophone's natural frequency and damping first: " &
      "Project > Project settings... > Sensors."

    until("the record is shown", proc (f: FrameInfo): bool = f.panel.laidOut)
    send("show every trace", Command(kind: ckFilter, panel: MainPanel,
      filter: TraceFilter(seismic: true, auxiliary: true)),
      proc (f: FrameInfo): bool = f.panel.shown.len == 5)
    clickMark("the drop-down opens", "plot.filters", popupOpen)
    until("no constants is the reason", whyIs(noConstants))
    var waited = 0
    step("click the dim tick", proc (f: FrameInfo) = f.click("plot.filters lowend on"),
      proc (f: FrameInfo): bool =
      inc waited
      waited > 10)
    until("the dim tick did nothing", proc (f: FrameInfo): bool =
      doAssert not f.fix.on, "a tick that cannot run was taken"
      true)
    shoot("refusal.png")
    send("half typed", Command(kind: ckSensor, sensorComponent: 12, sensorNaturalHz: 15,
      sensorDamping: NaN), whyIs("Type the damping of Z too: " &
      "Project > Project settings... > Sensors."))
    clickMark("click the reason", "plot.filters lowend why",
      proc (f: FrameInfo): bool =
      f.projectWindows.shown and f.markNames("project.sensor.value.").len > 0)
    step("close the Project window", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSensor, sensorComponent: 12, sensorNaturalHz: 15,
        sensorDamping: 0.7))
      f.apply(Command(kind: ckSensor, sensorComponent: 13, sensorNaturalHz: 10,
        sensorDamping: NaN)),
      proc (f: FrameInfo): bool = f.core.sensors.len == 2)
    proc projectClosed(f: FrameInfo): bool =
      if f.projectWindows.shown and f.has("menu.Project settings..."):
        f.click("menu.Project settings...")
      not f.projectWindows.shown
    clickMark("Project > Project settings... closes it", "menu.Project",
      projectClosed)
    step("the menu is left", proc (f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false), proc (f: FrameInfo): bool = true)
    clickMark("the drop-down opens again", "plot.filters", popupOpen)
    until("no reference is the reason",
      whyIs("Type the lowest frequency of the sweep: no reference is chosen."))
    typeIn("type 3 Hz", "plot.filters lowend from", "3",
      proc (f: FrameInfo): bool = f.fix.lowestHz == 3)
    until("the live line", proc (f: FrameInfo): bool =
      f.has("plot.filters lowend line 0") and not f.has("plot.filters lowend why") and
      not f.has("plot.filters lowend strip"))
    until("the traces left", proc (f: FrameInfo): bool =
      f.has("plot.filters lowend left 4 traces are left as recorded: 1 hydrophone, " &
        "1 auxiliary, 1 dead, 1 with only one of natural frequency and damping typed."))
    clickMark("tick", "plot.filters lowend on", proc (f: FrameInfo): bool = f.fix.on)
    until("the strip says it", proc (f: FrameInfo): bool =
      f.has("plot.filters lowend strip Low end from 3 Hz") and
      f.has("plot.filters lowend note") and f.has("plot.filters lit"))
    typeIn("type 30 dB", "plot.filters lowend limit", "30",
      proc (f: FrameInfo): bool = f.fix.limitDb == 30)
    step("the pointer leaves", proc (f: FrameInfo) = f.moveMouse(vec2(4, 4)),
      proc (f: FrameInfo): bool = true)
    shoot("on.png")
    typeIn("70 dB is refused", "plot.filters lowend limit", "70",
      proc (f: FrameInfo): bool = f.fix.limitDb == 30 and f.has("plot.filters refused"))
    typeIn("from 0.05 is refused", "plot.filters lowend from", "0.05",
      proc (f: FrameInfo): bool = f.fix.lowestHz == 3 and f.has("plot.filters refused"))
    typeIn("2,5 is 2.5", "plot.filters lowend from", "2,5",
      proc (f: FrameInfo): bool = f.fix.lowestHz == 2.5)
    typeIn("emptied", "plot.filters lowend from", "",
      proc (f: FrameInfo): bool = f.fix.lowestHz == 0)
    until("on and unable to run", proc (f: FrameInfo): bool =
      f.has("plot.filters lowend why " &
        "Type the lowest frequency of the sweep: no reference is chosen.") and
      not f.has("plot.filters lowend strip") and not f.has("plot.filters lit"))
    typeIn("type 3 Hz again", "plot.filters lowend from", "3",
      proc (f: FrameInfo): bool = f.fix.lowestHz == 3)
    proc shownRaw(f: FrameInfo): bool = f.panel.layers[0].processing.raw
    clickMark("Raw", "plot.filters raw", shownRaw)
    clickMark("the drop-down again", "plot.filters", popupOpen)
    until("the strip is dim", proc (f: FrameInfo): bool =
      f.has("plot.filters lowend strip Low end from 3 Hz (dim)") and f.fix.on)
    clickMark("No filters", "plot.filters none",
      proc (f: FrameInfo): bool = not f.fix.on and not f.has("plot.filters lowend strip"))
    step("leave the drop-down", proc (f: FrameInfo) =
      f.pressKey(skEscape, true)
      f.pressKey(skEscape, false), proc (f: FrameInfo): bool = not f.popupOpen)

    let restoring = Processing(geophone: GeophoneFix(on: true, lowestHz: 3))
    step("restore, with the first-break key and Compare", proc (f: FrameInfo) =
      var d = f.panel.layers[0].display
      d.firstBreaks = true
      f.apply(Command(kind: ckDisplay, panel: MainPanel, display: d))
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: restoring))
      f.apply(Command(kind: ckCompareWindow, compareOpen: true))
      f.apply(Command(kind: ckSetCompare, compareSlot: cwA,
        compareTrace: f.core.sessions[0].base)),
      proc (f: FrameInfo): bool = f.fix.on and f.core.compareA.filled)
    until("the overlay says it", proc (f: FrameInfo): bool =
      f.has("plot.first break key " & PickedAsRecorded))
    until("Compare says it", proc (f: FrameInfo): bool = f.has("compare.lowend"))
    proc unsaid(f: FrameInfo): bool =
      not f.fix.on and not f.has("compare.lowend") and
        not f.has("plot.first break key " & PickedAsRecorded)
    send("off again", Command(kind: ckProcessing, panel: MainPanel, processing: Processing()),
      unsaid)
    send("close Compare", Command(kind: ckCompareWindow, compareOpen: false),
      proc (f: FrameInfo): bool = not f.has("compare"))

    # two records of two traces: geophones, then hydrophones
    send("two records", Command(kind: ckShowFile, panel: MainPanel, path: two),
      proc (f: FrameInfo): bool = f.panel.laidOut and f.panel.shown.len == 2)
    send("restore the geophones", Command(kind: ckProcessing, panel: MainPanel,
      processing: restoring),
      proc (f: FrameInfo): bool = f.has("plot.filters lowend strip Low end from 3 Hz"))
    send("the hydrophones' record", Command(kind: ckGather, panel: MainPanel, gather: 1),
      proc (f: FrameInfo): bool =
      f.panel.shown == @[2, 3] and not f.has("plot.filters lowend strip"))

    send("100000 traces", Command(kind: ckShowFile, panel: MainPanel, path: big),
      proc (f: FrameInfo): bool = f.panel.laidOut and f.panel.shown.len == 100_000)
    send("restore them", Command(kind: ckProcessing, panel: MainPanel, processing: restoring),
      proc (f: FrameInfo): bool = f.fix.on)
    clickMark("open over 100000", "plot.filters", popupOpen)
    var walks = ""
    var quiet = 0
    until("the traces were counted", proc (f: FrameInfo): bool =
      let names = f.markNames("plot.filters lowend walks ")
      if names.len == 1:
        if walks.len == 0: walks = names[0]
        doAssert names[0] == walks, "the traces were tallied again: " & walks & ", " & names[0]
        inc quiet
      quiet > 40 and f.has("plot.filters lowend strip Low end from 3 Hz"))
    proc countedAgain(f: FrameInfo): bool =
      let names = f.markNames("plot.filters lowend walks ")
      names.len == 1 and names[0] != walks
    typeIn("another limit counts again", "plot.filters lowend limit", "20",
      countedAgain)

    runSteps(path, steps, fx.dir)

    var many = newSeq[int16](120_000)
    for c in many.mitems: c = 12
    writeRecord(fx.dir / "records.sgy", many, 20, perRecord = 40_000)
    writeRecord(fx.dir / "other.sgy", [12'i16, 12], 200)
    for width in [1920, 1280, 1180]: whileLoading(fx.dir, fx.noIntervalSegy(), (width, 1000))

when isMainModule:
  main()
