## The Spectrum panel and the Headers window's Summary at 100, 125 and 200 %
## (Window > Size), in the first layout and in a dock of 300 pixels, headless
## with real pointer events: the Spectrum plot keeps a data area of at least
## eight text lines (the panel scrolls when there is no room), and the Summary's
## label column takes at most half of the table, so that a value keeps room for
## about ten characters; a cut label says itself whole when pointed at.
## Floating FFT windows fit on first open and when scaled in place. A low dock scrolls
## and the plots keep their scaled frame heights.
##
## Seen to fail: with the live panel's least height put back to 80 pixels, "the
## data area is 149.5 at 125 %"; with the label column as wide as its longest
## label, "the label column takes 0.598"; with no ten characters kept for the
## value, "the value is 110 wide at 200 % narrow"; with no least label column,
## "the labels are gone"; with the label not shortened, or no tooltip for a cut
## one, "a tooltip is missing".
## With no waveform frame minimum, "fft 1 squeezes a plot at 200 %"; with no curve
## frame minimum, "the docked FFT's curve frame is 1.0 px"; with no refit when the
## floating FFT grows, "fft 1 leaves the work area at 200 % (scale change)".
## With the legend outside the narrow dock's plot, "the docked FFT's readout is
## out of reach" (the curve area is -32 pixels wide).
##
## Needs a display. `VIEWSEG_SCREENSHOTS=<dir>` saves the measurements as PNGs there.
import std/[assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, settings, state]
import viewSEG/view/theme
import viewSEG/ui/imgui/[app]
import utils/[fixtures, waiting]

type Step = proc (f: FrameInfo; wait: int): bool {.closure.}

proc plotFrameHeight(win: ptr ImGuiWindow; title: string): float32 =
  let pool = addr ImPlot_GetCurrentContext().Plots
  let id = igImHashStr(title.cstring, 0, win.ID)
  let index = ImGuiStorage_GetInt(addr pool.Map, id, -1)
  doAssert index in 0..<pool.Buf.Size, "missing plot " & title
  let plots = cast[ptr UncheckedArray[ImPlotPlot]](pool.Buf.Data)
  let frame = plots[index].FrameRect
  frame.Max.y - frame.Min.y

proc main*() =
  let shots = getEnv("VIEWSEG_SCREENSHOTS")
  withFixtures fx:
    # a folder of some 500 characters, for a Summary value of that length
    var dir = fx.dir
    for i in 0 ..< 5: dir = dir / ("folder_" & $i & "_" & "long name ".repeat(9) & "end")
    createDir dir
    let path = dir / "spectrum.sgy"
    copyFile fx.spectrumSegy(), path
    var steps: seq[(string, Step)]
    proc step(name: string; act: Step) = steps.add (name, act)
    proc settle(name: string; n: int; act: proc (f: FrameInfo)) =
      step(name, proc (f: FrameInfo; wait: int): bool =
        if wait == 1: act(f)
        wait >= n)
    var hovering = 0
    var began = getMonoTime()
    var start: Vec2
    var by: float32
    proc narrow(window: string; width = 300'f32) =
      # the splitter left of the window dragged until the dock is `width` pixels
      step(window & " narrowed", proc (f: FrameInfo; wait: int): bool =
        let r = f.markOf(window)
        if wait == 1:
          start = vec2(r.pos.x - 3, round(r.pos.y + r.size.y / 2))
          by = r.size.x - width
          f.moveMouse(start)
        if wait == 2: f.pressMouse(start, true)
        if wait in 3 .. 9:
          f.moveMouse(vec2(start.x + by * float32(wait - 2) / 7, start.y))
        if wait == 11: f.pressMouse(vec2(start.x + by, start.y), false)
        wait >= 20)
    proc shoot(f: FrameInfo; name: string) =
      if shots.len > 0: doAssert f.savePng(shots / "panels200-" & name & ".png")
    proc scrollDown(f: FrameInfo; window: Rect; wait: int) =
      # the wheel over the window's scrollbar: over a plot it would zoom, and
      # its left edge is the dock's splitter
      let margin = vec2(window.pos.x + window.size.x - 6, round(window.pos.y + window.size.y / 2))
      if wait mod 4 == 1: f.moveMouse(margin)
      if wait mod 4 == 3: f.scrollWheel(margin, -2)
    proc spectrum(percent: int; size: UiSize; dock: string) =
      settle("spectrum at " & $percent, 30, proc (f: FrameInfo) =
        f.apply(Command(kind: ckUiSize, uiSize: size))
        f.apply(Command(kind: ckSpectrumPanel, onScreen: true, origin: coAgent))
        if percent == 200 and dock.len == 0:
          igSetScrollY_WindowPtr(igFindWindowByName("###spectrum"), 0))
      step("spectrum measured " & $percent & dock, proc (f: FrameInfo; wait: int): bool =
        let data = f.markOf("spectrum.data")
        let summary = f.markOf("spectrum.summary")
        let line = igGetFontSize() * float32(percent) / 100             # (15 at 100 %)
        let window = f.markOf("spectrum")
        let readout = f.markOf("spectrum.readout")
        # a panel too low for its words and plot scrolls: down to the readout
        let below = readout.pos.y + readout.size.y > window.pos.y + window.size.y
        if percent == 200 and dock.len == 0 and shots.len > 0 and wait == 1:
          doAssert f.savePng(shots / "spectrum-200-top.png")
        if below: f.scrollDown(window, wait)
        result = f.core.spectra[0].spectrum.averaged > 0 and summary.size.x > 0 and
          readout.size.y > 0 and not below and wait >= 8
        if result:
          echo "spectrum ", percent, " ", dock, ": window ", f.markOf("spectrum").size,
            " text ", summary.size, " data ", data.size, " line ", line
          f.shoot("spectrum-" & $percent & dock)
          if percent == 200 and dock.len == 0 and shots.len > 0:
            doAssert f.savePng(shots / "spectrum-200-plot.png")
          doAssert data.size.y >= 8 * line, "the data area is " & $data.size & " at " &
            $percent & " %" & dock)
    proc fft(id, percent: int; size: UiSize; first: bool) =
      let name = "fft " & $id
      let scale = float32(percent) / 100
      let stage = if first: "first" else: "scale change"
      settle("FFT scale " & $percent, 30, proc (f: FrameInfo) =
        f.apply(Command(kind: ckUiSize, uiSize: size)))
      if first:
        settle("open " & name, 8, proc (f: FrameInfo) =
          f.apply(Command(kind: ckSpectrum, spectrumOf: MainPanel)))
      step(name & " " & stage & " at " & $percent, proc (f: FrameInfo; wait: int): bool =
        let win = f.markOf(name)
        let curve = f.markOf(name & ".data")
        let trace = f.markOf(name & ".trace.data")
        let readout = f.markOf(name & ".readout")
        if wait == 1 and first and shots.len > 0:
          f.moveMouse(vec2(curve.pos.x + curve.size.x / 2, curve.pos.y + curve.size.y / 2))
        result = wait >= 8 and curve.size.x > 0 and trace.size.x > 0
        if result:
          let fft = igFindWindowByName(("###fft-" & $id).cstring)
          let work = igGetMainViewport()
          doAssert not fft.ScrollbarY and readout.size.y > 0 and
            readout.pos.y + readout.size.y <= win.pos.y + win.size.y,
            name & " clips its readout at " & $percent & " % (" & stage & ")"
          doAssert min(trace.size.y, curve.size.y) >= 28 * scale,
            name & " squeezes a plot at " & $percent & " %: " & $(trace.size, curve.size)
          doAssert fft.Pos.x >= work.WorkPos.x and fft.Pos.y >= work.WorkPos.y and
            fft.Pos.x + fft.Size.x <= work.WorkPos.x + work.WorkSize.x and
            fft.Pos.y + fft.Size.y <= work.WorkPos.y + work.WorkSize.y,
            name & " leaves the work area at " & $percent & " % (" & stage & "): " &
              $(win, (work.WorkPos.x, work.WorkPos.y, work.WorkSize.x, work.WorkSize.y))
          if first:
            echo "FFT first ", percent, ": window ", win.size, " trace ", trace.size,
              " curve ", curve.size
            if shots.len > 0:
              doAssert f.savePng(shots / "fft-" & $percent & "-first.png"))
    proc headers(percent: int; size: UiSize; dock: string) =
      settle("headers at " & $percent, 30, proc (f: FrameInfo) =
        f.apply(Command(kind: ckUiSize, uiSize: size))
        igSetWindowFocus_Str("###headers"))
      step("headers measured " & $percent & dock, proc (f: FrameInfo; wait: int): bool =
        result = f.markOf("headers.summary value Folder").size.x > 0
        if result:
          let em = igGetFontSize() * float32(percent) / 100
          let ten = igCalcTextSize("0000000000", nil, false, -1).x * float32(percent) / 100
          let label = f.markOf("headers.summary Folder")
          let value = f.markOf("headers.summary value Folder")
          let share = (value.pos.x - label.pos.x) / label.size.x
          echo "headers ", percent, " ", dock, ": window ", f.markOf("headers").size,
            " label share ", share, " value ", value.size, " ten ", ten, " em ", em
          f.shoot("headers-" & $percent & dock)
          doAssert share <= 0.56, "the label column takes " & $share & " at " & $percent &
            " %" & dock
          doAssert value.size.x >= ten * 0.8, "the value is " & $value.size & " wide at " &
            $percent & " %" & dock)
    step("the record", proc (f: FrameInfo; wait: int): bool =
      f.markOf("plot.data").size.x > 0 and wait >= 20)
    settle("select a trace", 3, proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelect, traces: @[0], mode: smReplace)))
    fft(1, 100, ui100, first = true)
    fft(1, 125, ui125, first = false)
    fft(2, 125, ui125, first = true)
    fft(1, 200, ui200, first = false)
    fft(3, 200, ui200, first = true)
    settle("the FFT windows closed", 5, proc (f: FrameInfo) =
      for id in 1..3:
        f.apply(Command(kind: ckCloseSpectrum, spectrum: id))
      f.apply(Command(kind: ckClearSelection)))
    for (percent, size) in [(100, ui100), (125, ui125), (200, ui200)]:
      spectrum(percent, size, "")
      headers(percent, size, "")
    settle("100 % again", 30, proc (f: FrameInfo) =
      f.apply(Command(kind: ckUiSize, uiSize: ui100)))
    narrow("headers")
    for (percent, size) in [(100, ui100), (125, ui125), (200, ui200)]:
      spectrum(percent, size, " narrow")
      headers(percent, size, " narrow")

    # an FFT window in the narrow dock, beside the panel: it scrolls too
    settle("an FFT window again", 5, proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelect, traces: @[0], mode: smReplace))
      f.apply(Command(kind: ckSpectrum, spectrumOf: MainPanel)))
    settle("the FFT docked", 30, proc (f: FrameInfo) =
      igDockBuilderDockWindow("###fft-1", igFindWindowByName("###spectrum").DockId))
    settle("the docked FFT in front", 10, proc (f: FrameInfo) =
      igSetWindowFocus_Str("###fft-1"))
    step("fft measured narrow", proc (f: FrameInfo; wait: int): bool =
      let fft = igFindWindowByName("###fft-1")
      let window = f.markOf("fft 1")
      let readout = f.markOf("fft 1.readout")
      let curve = f.markOf("fft 1.data")
      if wait == 1:
        doAssert fft.DockIsActive, "the FFT is outside the low dock"
        let traceH = plotFrameHeight(fft, "###fft 1.trace")
        let curveH = plotFrameHeight(fft, "##fft 1")
        doAssert traceH >= 236, "the docked FFT's waveform frame is " & $traceH & " px"
        doAssert curveH >= 220, "the docked FFT's curve frame is " & $curveH & " px"
        doAssert fft.ScrollbarY, "the low dock cannot scroll"
        igSetScrollY_WindowPtr(fft, fft.ScrollMax.y)
      result = wait >= 8
      if result:
        doAssert fft.Scroll.y > 0 and curve.size.x > 0 and readout.size.y > 0 and
          readout.pos.y + readout.size.y <= window.pos.y + window.size.y,
          "the docked FFT's readout is out of reach: " & $(fft.Scroll.y, fft.ScrollMax.y,
            window, curve, readout)
        echo "fft 200 narrow: window ", window.size, " curve ", curve.size
        f.shoot("fft-200 narrow"))
    # at 125 % in the narrow dock: a cut label says itself whole, one that fits
    # says nothing
    settle("125 % for the tooltips", 30, proc (f: FrameInfo) =
      f.apply(Command(kind: ckUiSize, uiSize: ui125)))
    proc tooltipShown(): bool =
      let tip = igFindWindowByName("##Tooltip_00")
      tip != nil and tip.Active
    proc hover(label: string; cut: bool) =
      step("over " & label, proc (f: FrameInfo; wait: int): bool =
        let window = f.markOf("headers.summary") # the scrolled lines
        let r = f.markOf("headers.summary " & label)
        let centre = vec2(r.pos.x + 20, r.pos.y + r.size.y / 2)
        let inside = r.size.y > 0 and r.pos.y > window.pos.y and
          r.pos.y + r.size.y < window.pos.y + window.size.y
        if not inside:
          let margin = vec2(window.pos.x + window.size.x / 2,
            round(window.pos.y + window.size.y * 0.75))
          if wait mod 4 == 1: f.moveMouse(margin)
          if wait mod 4 == 3:
            f.scrollWheel(margin, if r.size.y > 0 and r.pos.y < window.pos.y: 1 else: -1)
          if wait mod 100 == 0: echo "seeking ", label, ": ", r, " in ", window
        else:
          f.moveMouse(centre)
          inc hovering
        result = hovering >= 90
        if result:
          hovering = 0
          if tooltipShown() != cut: f.shoot("tooltip")
          doAssert tooltipShown() == cut, "over " & label & ": a tooltip is " &
            (if cut: "missing" else: "shown"))
    # a table with no room for ten characters: the labels still take half at most
    narrow("headers", 160)
    settle("the Headers window in the narrowest dock", 20, proc (f: FrameInfo) =
      igSetWindowFocus_Str("###headers"))
    step("headers measured at its narrowest", proc (f: FrameInfo; wait: int): bool =
      let label = f.markOf("headers.summary Folder")
      let value = f.markOf("headers.summary value Folder")
      result = value.size.x > 0
      if result:
        let share = (value.pos.x - label.pos.x) / label.size.x
        echo "headers narrowest: window ", f.markOf("headers").size, " label share ", share
        doAssert share <= 0.56, "the label column takes " & $share & " at its narrowest"
        # one em of the label (30 at 200 %) and the cell's padding
        doAssert value.pos.x - label.pos.x >= 40, "the labels are gone: the value starts " &
          $(value.pos.x - label.pos.x) & " in")
    narrow("headers")
    settle("the Headers window again", 10, proc (f: FrameInfo) =
      igSetWindowFocus_Str("###headers"))
    hover("Name", false)
    hover("Samples decodable", true)

    var stage = 0
    var wait = 0
    var failed = ""
    proc onFrame(f: FrameInfo) =
      inc wait
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if stage < steps.len:
        if steps[stage][1](f, wait):
          inc stage
          wait = 0
          began = getMonoTime()
        elif overdue(wait, 400, began):
          failed = steps[stage][0]
          f.stop()
      else: f.stop()
    let code = run(RunOptions(openPaths: @[path], windowSize: (1920, 1080), theme: forceDark,
      userThemeDir: some(fx.dir / "no-user-themes"), indexCacheDir: some(fx.dir / "cache"),
      onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, "stopped at " & failed
    echo "tguipanelscale: ok"

when isMainModule:
  main()
