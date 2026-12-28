## The Spectrum panel and the Headers window's Summary at 100, 125 and 200 %
## (Window > Size), in the first layout and in a dock of 300 pixels, headless
## with real pointer events: the Spectrum plot keeps a data area of at least
## eight text lines (the panel scrolls when there is no room), and the Summary's
## label column takes at most half of the table, so that a value keeps room for
## about ten characters; a cut label says itself whole when pointed at.
##
## Seen to fail: with the live panel's least height put back to 80 pixels, "the
## data area is 149.5 at 125 %"; with the FFT window's curve and trace at 110 and
## 118 pixels, "the FFT's data area is 100.75" and "the FFT's trace area is
## 55.25"; with the label column as wide as its longest label, "the label column
## takes 0.598"; with no ten characters kept for the value, "the value is 110
## wide at 200 % narrow"; with no least label column, "the labels are gone"; with
## the label not shortened, or no tooltip for a cut one, "a tooltip is missing".
##
## Needs a display. `VIEWSEG_SCREENSHOTS=<dir>` saves panels200-*.png there.
import std/[assertions, math, monotimes, options, os, strutils]
import imguin/cimgui
import viewSEG/core/[geometry, settings, state]
import viewSEG/view/theme
import viewSEG/ui/imgui/[app]
import utils/[fixtures, waiting]

type Step = proc (f: FrameInfo; wait: int): bool {.closure.}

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
        f.apply(Command(kind: ckSpectrumPanel, onScreen: true, origin: coAgent)))
      step("spectrum measured " & $percent & dock, proc (f: FrameInfo; wait: int): bool =
        let data = f.markOf("spectrum.data")
        let summary = f.markOf("spectrum.summary")
        let line = igGetFontSize() * float32(percent) / 100             # (15 at 100 %)
        let window = f.markOf("spectrum")
        let readout = f.markOf("spectrum.readout")
        # a panel too low for its words and plot scrolls: down to the readout
        let below = readout.pos.y + readout.size.y > window.pos.y + window.size.y
        if below: f.scrollDown(window, wait)
        result = f.core.spectra[0].spectrum.averaged > 0 and summary.size.x > 0 and
          readout.size.y > 0 and not below and wait >= 8
        if result:
          echo "spectrum ", percent, " ", dock, ": window ", f.markOf("spectrum").size,
            " text ", summary.size, " data ", data.size, " line ", line
          f.shoot("spectrum-" & $percent & dock)
          doAssert data.size.y >= 8 * line, "the data area is " & $data.size & " at " &
            $percent & " %" & dock)
    proc fft(percent: int; size: UiSize) =
      settle("fft at " & $percent, 30, proc (f: FrameInfo) =
        f.apply(Command(kind: ckUiSize, uiSize: size)))
      step("fft measured " & $percent, proc (f: FrameInfo; wait: int): bool =
        let curve = f.markOf("fft 1.data")
        let trace = f.markOf("fft 1.trace.data")
        result = curve.size.x > 0 and trace.size.x > 0
        if result:
          let line = igGetFontSize() * float32(percent) / 100
          echo "fft ", percent, ": window ", f.markOf("fft 1").size, " trace ", trace.size,
            " curve ", curve.size
          f.shoot("fft-" & $percent)
          doAssert curve.size.y >= 8 * line, "the FFT's data area is " & $curve.size &
            " at " & $percent & " %"
          doAssert trace.size.y >= 6 * line, "the FFT's trace area is " & $trace.size &
            " at " & $percent & " %")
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
    settle("an FFT window", 3, proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelect, traces: @[0], mode: smReplace))
      f.apply(Command(kind: ckSpectrum, spectrumOf: MainPanel)))
    for (percent, size) in [(100, ui100), (125, ui125), (200, ui200)]:
      fft(percent, size)
    settle("the FFT closed", 5, proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseSpectrum, spectrum: 1))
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
      let window = f.markOf("fft 1")
      let readout = f.markOf("fft 1.readout")
      let below = readout.pos.y + readout.size.y > window.pos.y + window.size.y
      if below: f.scrollDown(window, wait)
      let curve = f.markOf("fft 1.data")
      result = curve.size.x > 0 and not below and wait >= 8
      if result:
        echo "fft 200 narrow: window ", window.size, " curve ", curve.size
        f.shoot("fft-200 narrow")
        doAssert curve.size.y >= 8 * 30, "the FFT's data area is " & $curve.size)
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
