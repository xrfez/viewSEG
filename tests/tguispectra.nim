## The spectrum windows, headless, with real keys and clicks, on
## `spectrumSegy` (channels 1 to 8 a sine on bin 100, 24.41 Hz, in noise):
##
## - `F` over trace 1 opens an FFT window titled by what it shows, which
##   draws its curve; the pointer over the plot at the sine's frequency
##   reads the nearest bin (within a pixel of it) and its level;
## - the plot's menu, over a selected trace, opens another FFT window of
##   the selection ("FFT 2: 3 traces"), averaged;
## - a click on Linear redraws it in sample units, asking nothing again;
##   its window closed (its close button), it is gone;
## - the live Spectrum panel shown (as an agent shows it) comes on screen,
##   says so to `core`, and shows the visible traces; hidden from the
##   View menu, it leaves the screen and `core` stops asking;
## - "Hide killed traces" (the gear popover) leaves a trace killed with `K`
##   out of the plot, and back in when unticked;
## - the toolbar's FFT button is enabled with no trace selected: a click opens an FFT
##   window that says what to click, and three selected traces then fill it.
##
## - the Freeze pins toggle: the live panel and an FFT window turn frozen on and
##   off by a click, and a frozen one keeps its traces (the panel) or its
##   filters (the FFT) while the plot changes, following them again unfrozen.
##
## Seen to fail: with plot keys only on the focused window, after the Window
## menu the focusing click missed the plot (the Analysis menu had moved it)
## and "killed did not happen"; with the pin's click not flipping `frozen` (the caller's
## `frozen = not frozen` left out), "fft 1 frozen did not happen"; with Freeze
## still a checkbox at the end of the line, "freeze
## not on the first row"; with Phase still after Visible time, "phase is not
## with the curves". With the `F` key left out of `editKeys`, "F over trace 1
## did not happen"; with the readout taken at the pointer's other axis,
## "the readout at 24.41 Hz: 0 Hz   raw -60.1 dB"; with the panel's
## on-screen report left out (`drawLive` sending nothing), "the panel
## hidden did not happen"; with the toolbar's FFT dispatch left out of the
## app, "a click on FFT with no selection opens an empty window did not happen".
##
## Seen to fail with the original amplitude-only window: "the FFT trace strip is missing".
## With both lower plots drawn, "Phase left the image showing". Without the visibility check,
## "a collapsed FFT requested an image". Without FFT reply routing, the Spectrogram never drew.
## Without the plot's clip check, "a clipped strip requested an image".
## Without the minimum size, the window shrank to 32 by 32. Without finite-row selection,
## "a trace excluded for a NaN hid the usable trace". Without the axis links, "the FFT time axes
## zoom independently". With waveform preparation enabled for the live panel, "the live
## Spectrum computed an FFT waveform".
## With the analysis span shaded over the whole trace too, "the whole trace is marked". Without
## the lines at its ends, or with them under the trace, "no line at the span's start in
## Everforest Dark". With a closed file's finished image dropped, "the closed file's image went".
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import support/viewmenu
import imguin/cimgui
import std/[assertions, math, monotimes, options, os, strutils]
import viewSEG/core/[geometry, state]
import viewSEG/view/[curveplot, spectrumview, theme]
import viewSEG/ui/imgui/[app, icons]
import utils/[fixtures, waiting]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

func centre(r: Rect): Vec2 = vec2(round(r.pos.x + r.size.x / 2), round(r.pos.y + r.size.y / 2))

template panel(f: FrameInfo): untyped = f.core.panels[f.core.findPanel(MainPanel)]

proc answered(f: FrameInfo): bool =
  let tiles = f.core.tiles(f.core.findPanel(MainPanel))
  f.panel.laidOut and tiles.len > 0 and tiles[^1].request == f.panel.pending and
    f.panel.pending.gen == f.panel.requestGen

proc traceX(f: FrameInfo; position: int): Vec2 =
  ## The middle of the plot's column of `position`, near its top (an FFT
  ## window opens over the middle of the main window).
  let plot = f.markOf("plot.data")
  let v = f.panel.view
  let x = plot.pos.x + float32((float64(position) - v.traces.lo) / v.traces.width) * plot.size.x
  vec2(round(x), round(plot.pos.y + 8))

proc main*() =

  withFixtures fx:
    let shots = getEnv("VIEWSEG_FFT_SCREENSHOTS")
    let evidenceSize = if shots.len > 0: (1920, 1080) else: (1400, 900)
    var steps: seq[Step]
    var pointAt: Vec2
    var asks = 0
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc after(n: int): proc (f: FrameInfo): bool =
      var frames = 0
      result = proc (f: FrameInfo): bool =
        inc frames
        frames >= n
    proc click(mark: string; button = 1) =
      step("to " & mark, proc (f: FrameInfo) =
        let r = f.markOf(mark)
        doAssert r.size.x > 0, mark & " is not shown"
        pointAt = r.centre
        f.moveMouse(pointAt), after(2))
      step("click " & mark, proc (f: FrameInfo) =
        f.pressMouse(pointAt, true, button)
        f.pressMouse(pointAt, false, button), after(3))
    proc key(name: string; k: SimKey) =
      step(name, proc (f: FrameInfo) =
        f.pressKey(k, true)
        f.pressKey(k, false), after(3))

    step("the record", noop, proc (f: FrameInfo): bool = f.answered)
    step("over trace 1", proc (f: FrameInfo) = f.moveMouse(f.traceX(0)),
      proc (f: FrameInfo): bool = f.pick.found and f.pick.position == 0)
    step("the plot's focus", proc (f: FrameInfo) =
      # the click that brings the window forward does only that: it selects nothing
      pointAt = f.traceX(0)
      f.pressMouse(pointAt, true)
      f.pressMouse(pointAt, false), after(3))
    key("F", skF)
    step("F over trace 1", noop, proc (f: FrameInfo): bool =
      f.core.spectra.len == 2 and f.markOf("fft 1.data").size.x > 0 and
        not f.core.spectra[1].waiting and f.core.spectra[1].spectrum.raw.len > 0)
    step("freeze at the right, phase with the curves", noop, proc (f: FrameInfo): bool =
      let win = f.markOf("fft 1")
      let pin = f.markOf("fft 1.freeze")
      let db = f.markOf("fft 1.db")
      let phase = f.markOf("fft 1.phase")
      let raw = f.markOf("fft 1.raw")
      let time = f.markOf("fft 1.time")
      result = pin.size.x > 0 and db.size.x > 0 and phase.size.x > 0 and time.size.x > 0
      if result:
        doAssert abs(pin.pos.y - db.pos.y) <= 8, "freeze not on the first row"
        doAssert pin.pos.x + pin.size.x > win.pos.x + win.size.x - 28, "freeze not at the right"
        doAssert db.pos.x + db.size.x < pin.pos.x, "a scale control reaches the freeze place"
        doAssert pin.size.x > 2 * pin.size.y, "the freeze pin has no word: " & $pin.size
        doAssert abs(phase.pos.y - raw.pos.y) <= 2 and phase.pos.x > raw.pos.x,
          "phase is not with the curves"
        doAssert time.pos.y > phase.pos.y + 2 or phase.pos.x < time.pos.x,
          "visible time is not after the curves")
    step("its title", noop, proc (f: FrameInfo): bool =
      doAssert f.windowName("fft-1").startsWith(IconPulse & "  FFT: trace 1 · FFID 5 · " &
        "spectrum.sgy"), f.windowName("fft-1")
      true)
    step("the pointer at the sine", proc (f: FrameInfo) =
      let r = f.markOf("fft 1.data")
      let x = r.pos.x + float32(SpectrumSineHz / 250) * r.size.x           # 0 to Nyquist across
      f.moveMouse(vec2(round(x), round(r.pos.y + r.size.y / 2))),
      proc (f: FrameInfo): bool =
        let (text, k) = f.spectraWindows.readoutOf(1)
        result = text.len > 0
        if result:
          # the nearest bin to the pointer: within a pixel of the sine, and its level
          let w = f.core.spectra[1]
          let hz = float64(k) * w.spectrum.binHz
          let pixel = 250 / float64(f.markOf("fft 1.data").size.x)
          doAssert abs(hz - SpectrumSineHz) <= pixel + w.spectrum.binHz,
            "the readout at 24.41 Hz: " & text
          let plot = w.spectrumPlot(builtinTheme(tmDark))
          let db = plot.curves[0].ys[k]
          doAssert text == plot.xText(hz) & " Hz   raw " & yText(db, "dB") & " dB", text)
    var imageGen: uint64
    var image: AnalysisImage
    var imageTime: string
    let notch = Processing(notches: @[NotchFilter(hz: 60, widthHz: 2, harmonics: 3)])
    step("the FFT draws its trace strip", noop, proc (f: FrameInfo): bool =
      doAssert f.markOf("fft 1.trace.data").size.x > 0, "the FFT trace strip is missing"
      doAssert f.markOf("fft 1.trace.span").size.x == 0, "the whole trace is marked"
      true)
    step("the FFT draws its spectrogram", noop,
      proc (f: FrameInfo): bool =
      result = f.markOf("fft 1.image.data").size.x > 0
      if result:
        let trace = f.markOf("fft 1.trace.data")
        let spectrum = f.markOf("fft 1.data")
        let spectrogram = f.markOf("fft 1.image.data")
        doAssert trace.pos.y < spectrum.pos.y and spectrum.pos.y < spectrogram.pos.y,
          "the FFT strips are out of order"
        image = f.core.fftImage(f.core.spectra[1]).image
        imageGen = f.core.fftImage(f.core.spectra[1]).gen
        if shots.len > 0:
          doAssert f.savePng(shots / "fft-1920x1080.png"), "could not save the FFT window")
    proc moveToImage(f: FrameInfo) =
      let r = f.markOf("fft 1.image.data")
      f.moveMouse(vec2(round(r.pos.x + r.size.x * 0.75), r.centre.y))
    step("read time in the FFT spectrogram", moveToImage, proc (f: FrameInfo): bool =
      imageTime = f.spectraWindows.readoutOf(1)[0]
      " ms " in imageTime)
    step("zoom in time on the waveform", proc (f: FrameInfo) =
      let r = f.markOf("fft 1.trace.data")
      pointAt = vec2(round(r.pos.x + r.size.x * 0.25), r.centre.y)
      f.moveMouse(pointAt), after(3))
    step("zoom one notch", proc (f: FrameInfo) = f.scrollWheel(pointAt, 1), after(3))
    step("the image follows the waveform's time zoom", moveToImage, proc (f: FrameInfo): bool =
      let current = f.spectraWindows.readoutOf(1)[0]
      result = " ms " in current
      if result:
        doAssert current.split(' ', maxsplit = 1)[0] != imageTime.split(' ', maxsplit = 1)[0],
          "the FFT time axes zoom independently")
    click("fft 1.phase")
    step("Phase replaces the spectrogram", noop, proc (f: FrameInfo): bool =
      result = f.markOf("fft 1.phase.data").size.x > 0
      if result:
        doAssert f.markOf("fft 1.image.data").size.x == 0, "Phase left the image showing"
        doAssert f.markOf("fft 1.trace.data").size.x > 0, "Phase hid the trace")
    step("change a filter while Phase is shown", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: notch)),
      proc (f: FrameInfo): bool = not f.core.spectra[1].waiting and
        f.core.spectra[1].processing.notches.len == 1)
    step("Phase leaves the new spectrogram unrequested", noop, after(20))
    step("no image was made for the new spectrum while Phase was on", noop,
      proc (f: FrameInfo): bool =
      doAssert f.core.fftImage(f.core.spectra[1]).gen == 0, "Phase requested a hidden image"
      true)
    click("fft 1.phase")
    step("the FFT draws the new image", noop, proc (f: FrameInfo): bool =
      result = f.markOf("fft 1.image.data").size.x > 0
      if result:
        let answer = f.core.fftImage(f.core.spectra[1])
        doAssert answer.gen > imageGen and answer.image != image, "the image ignored the filter")
    step("collapse the FFT window", proc (f: FrameInfo) =
      igSetWindowCollapsed_Str("###fft-1", true, ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool = f.markOf("fft 1.trace.data").size.x == 0)
    step("change a filter while the FFT is collapsed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: Processing())),
      proc (f: FrameInfo): bool = not f.core.spectra[1].waiting and
        f.core.spectra[1].processing.notches.len == 0)
    step("the collapsed FFT leaves the new image unrequested", noop, after(20))
    step("reopen the FFT window", proc (f: FrameInfo) =
      doAssert f.core.fftImage(f.core.spectra[1]).gen == 0, "a collapsed FFT requested an image"
      f.keepInMainWindow()
      igSetWindowCollapsed_Str("###fft-1", false, ImGui_Cond_Always.cint), after(3))
    var fftPosition: ImVec2_c
    step("move the lower strip outside the display", proc (f: FrameInfo) =
      let pos = f.markOf("fft 1").pos
      fftPosition = ImVec2_c(x: pos.x, y: pos.y)
      igSetWindowPos_Str("###fft-1", ImVec2_c(x: pos.x, y: float32(f.height - 100)),
        ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool =
      f.markOf("fft 1").pos.y >= float32(f.height - 120) and
        f.markOf("fft 1.image.data").size.x == 0)
    step("change the filter with the lower strip clipped", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: notch)),
      proc (f: FrameInfo): bool = not f.core.spectra[1].waiting and
        f.core.spectra[1].processing.notches.len == 1)
    step("the clipped strip leaves the image unrequested", noop, after(20))
    step("move the lower strip back into the display", proc (f: FrameInfo) =
      doAssert f.core.fftImage(f.core.spectra[1]).gen == 0, "a clipped strip requested an image"
      igSetWindowPos_Str("###fft-1", fftPosition, ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool = f.markOf("fft 1.image.data").size.x > 0)
    step("open Spectrogram for the same trace", proc (f: FrameInfo) =
      f.apply(Command(kind: ckOpenPlot, plotView: avSpectrogram, plotTraces: @[0])),
      proc (f: FrameInfo): bool = f.core.plots.len > 0 and not f.core.plots[0].waiting)
    step("remember non-default Spectrogram options", proc (f: FrameInfo) =
      f.apply(Command(kind: ckPlotDisplay, plot: f.core.plots[0].id,
        plotParams: AnalysisParams(windowMs: 96, overlap: 50, floorDb: -42))),
      proc (f: FrameInfo): bool =
        result = not f.core.plots[0].waiting and f.core.plots[0].result.image.lo == -42 and
          f.core.fftImage(f.core.spectra[1]).image.lo == -42
        if result:
          doAssert f.core.fftImage(f.core.spectra[1]).image == f.core.plots[0].result.image,
            "the FFT image differs from the Spectrogram for the same trace and options")
    step("close Spectrogram", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClosePlot, plot: f.core.plots[0].id))
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: Processing())),
      proc (f: FrameInfo): bool =
        result = f.core.plots.len == 0 and f.core.fftImage(f.core.spectra[1]).gen > imageGen and
          not f.core.spectra[1].waiting and f.core.spectra[1].processing.notches.len == 0
        if result:
          imageGen = f.core.fftImage(f.core.spectra[1]).gen
          image = f.core.fftImage(f.core.spectra[1]).image)
    # the FFT window's Freeze pin: a click turns it on and off. Frozen, it keeps
    # the filters it went through when the plot's change; unfrozen, it follows them
    click("fft 1.freeze")
    step("fft 1 frozen", noop, proc (f: FrameInfo): bool = f.core.spectra[1].frozen)
    step("the plot's filters notched", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: notch)), after(30))
    step("frozen, fft 1 keeps its filters", noop, proc (f: FrameInfo): bool =
      doAssert f.core.spectra[1].processing.notches.len == 0,
        "a frozen FFT window followed the filters"
      doAssert f.core.fftImage(f.core.spectra[1]).gen == imageGen,
        "a frozen image followed the filters"
      true)
    click("fft 1.freeze")
    step("fft 1 follows the filters again", noop, proc (f: FrameInfo): bool =
      result = not f.core.spectra[1].frozen and f.core.spectra[1].processing.notches.len == 1 and
        not f.core.spectra[1].waiting and f.core.fftImage(f.core.spectra[1]).gen > imageGen)
    step("the plot's filters back", proc (f: FrameInfo) =
      f.apply(Command(kind: ckProcessing, panel: MainPanel, processing: Processing())),
      proc (f: FrameInfo): bool = f.answered and not f.core.spectra[1].waiting and
        f.core.spectra[1].processing.notches.len == 0)
    # the plot's menu over a selected trace: the selection's FFT
    step("clear the Seismic plot for its menu", proc (f: FrameInfo) =
      igSetWindowCollapsed_Str("###fft-1", true, ImGui_Cond_Always.cint),
      proc (f: FrameInfo): bool = f.markOf("fft 1.trace.data").size.x == 0)
    step("focus the Seismic plot for its menu", proc (f: FrameInfo) =
      pointAt = f.traceX(3)
      f.pressMouse(pointAt, true)
      f.pressMouse(pointAt, false), after(3))
    step("select three", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelect, traces: @[2, 3, 4], mode: smReplace)),
      proc (f: FrameInfo): bool = f.core.selection.selectedCount == 3)
    step("over trace 4", proc (f: FrameInfo) = f.moveMouse(f.traceX(3)),
      proc (f: FrameInfo): bool = f.pick.found and f.pick.position == 3)
    step("the menu", proc (f: FrameInfo) =
      pointAt = f.traceX(3)
      f.pressMouse(pointAt, true, 3)
      f.pressMouse(pointAt, false, 3),
      proc (f: FrameInfo): bool = f.markOf("plot.menu.newplot").size.x > 0)
    click("plot.menu.newplot")
    step("New plot lists the FFT", noop, proc (f: FrameInfo): bool =
      result = f.markOf("plot.menu.newplot.fft").size.x > 0
      if result:
        doAssert f.markOf("plot.menu.fft").size.x == 0
        doAssert f.markOf("plot.menu.newplot.phase spectrum").size.x == 0,
          "the trace menu still offers Phase spectrum")
    click("plot.menu.newplot.fft")
    step("the selection's FFT", noop, proc (f: FrameInfo): bool =
      result = f.core.spectra.len == 3 and not f.core.spectra[2].waiting and
        f.core.spectra[2].spectrum.averaged == 3 and
        f.markOf("fft 2.image.data").size.x > 0
      if result:
        doAssert f.core.spectra[2].title.startsWith("FFT 2: 3 traces"), f.core.spectra[2].title
        doAssert f.core.spectra[2].spectrum.trace.index == 2,
          "the averaged FFT's image is not of the first trace it used"
        asks = f.core.spectra[2].asks)
    step("its window", noop, proc (f: FrameInfo): bool = f.markOf("fft 2.linear").size.x > 0)
    click("fft 2.linear")
    step("linear", noop, proc (f: FrameInfo): bool =
      result = f.core.spectra[2].display.scale == ssLinear
      if result: doAssert f.core.spectra[2].asks == asks, "a new scale asked again")
    step("closed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseSpectrum, spectrum: 2)),
      proc (f: FrameInfo): bool =
        f.core.spectra.len == 2 and f.markOf("fft 2").size.x == 0)
    step("clear the selection", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClearSelection)), after(2))
    # the toolbar's FFT button, as the menu's FFT: enabled with no trace selected,
    # where it opens a window that fills in when traces are selected
    var spectra = 0
    step("no trace selected", proc (f: FrameInfo) =
      doAssert f.core.selection.selectedCount == 0
      spectra = f.core.spectra.len, after(1))
    click("tool.FFT")
    step("a click on FFT with no selection opens an empty window", noop,
      proc (f: FrameInfo): bool =
      result = f.core.spectra.len == spectra + 1
      if result:
        let w = f.core.spectra[^1]
        doAssert w.traces.len == 0, "the empty FFT window has traces"
        doAssert f.markOf("fft " & $w.id).size.x > 0, "its window is not shown")
    step("three selected for the toolbar", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelect, traces: @[2, 3, 4], mode: smReplace)),
      proc (f: FrameInfo): bool = f.core.selection.selectedCount == 3)
    step("the toolbar's FFT window is filled by the selection", noop,
      proc (f: FrameInfo): bool =
      result = f.core.spectra.len == spectra + 1 and f.core.spectra[^1].traces.len == 3
      if result:
        let w = f.core.spectra[^1]
        doAssert f.markOf("fft " & $w.id).size.x > 0, "its window is not shown")
    step("the toolbar's window closed", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseSpectrum, spectrum: f.core.spectra[^1].id)),
      proc (f: FrameInfo): bool = f.core.spectra.len == spectra)
    step("clear the selection again", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClearSelection)), after(2))
    # the live panel, as an agent shows it: brought forward, on screen
    step("the panel shown", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSpectrumPanel, onScreen: true, origin: coAgent)), after(4))
    step("the panel on screen", noop, proc (f: FrameInfo): bool =
      f.core.spectra[0].shown and f.markOf("spectrum.data").size.x > 0 and
        f.core.spectra[0].spectrum.averaged > 0)
    step("of the visible traces", noop, proc (f: FrameInfo): bool =
      doAssert f.core.spectra[0].chosen == soVisible
      doAssert f.core.spectra[0].traces.len == f.panel.layout.traces
      doAssert f.core.spectra[0].spectrum.trace.samples.len == 0,
        "the live Spectrum computed an FFT waveform"
      true)
    # the Freeze pin: a click turns it on and off. Frozen, the panel keeps its
    # traces when the selection changes; unfrozen, it follows the selection
    var liveWas: seq[int] = @[]
    click("spectrum.freeze")
    step("the live panel frozen", noop, proc (f: FrameInfo): bool =
      result = f.core.spectra[0].frozen
      if result: liveWas = f.core.spectra[0].traces)
    step("select three while frozen", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSelect, traces: @[2, 3, 4], mode: smReplace)), after(30))
    step("frozen, the panel keeps its traces", noop, proc (f: FrameInfo): bool =
      doAssert f.core.selection.selectedCount == 3
      doAssert f.core.spectra[0].traces == liveWas, "a frozen panel followed the selection"
      true)
    click("spectrum.freeze")
    step("unfrozen, the panel follows the selection", noop, proc (f: FrameInfo): bool =
      result = not f.core.spectra[0].frozen and not f.core.spectra[0].waiting and
        f.core.spectra[0].traces.len == 3)
    step("clear the selection for the panel", proc (f: FrameInfo) =
      f.apply(Command(kind: ckClearSelection)),
      proc (f: FrameInfo): bool = not f.core.spectra[0].waiting and
        f.core.spectra[0].traces == liveWas)
    step("View > Windows", noop, viewReady("Windows", "menu.window.spectrum"))
    click("menu.window.spectrum")
    step("the panel hidden", noop, proc (f: FrameInfo): bool =
      result = not f.core.spectra[0].shown
      if result: doAssert f.markOf("spectrum").size.x == 0)
    # killed traces hidden
    # the toolbar's clicks took the keyboard focus: a focusing click gives it back
    # to the plot (it selects nothing)
    step("the plot's focus again", proc (f: FrameInfo) =
      pointAt = f.traceX(1)
      f.pressMouse(pointAt, true)
      f.pressMouse(pointAt, false), after(3))
    step("over trace 2", proc (f: FrameInfo) = f.moveMouse(f.traceX(1)),
      proc (f: FrameInfo): bool = f.pick.found and f.pick.position == 1)
    key("K", skK)
    step("killed", noop, proc (f: FrameInfo): bool = teKilled in f.core.traceEdits(1))
    click("plot.more")
    click("plot.more tab traces")
    click("plot.more.hide killed")
    step("hidden", noop, proc (f: FrameInfo): bool =
      f.core.settings.hideKilled and f.answered and f.panel.layout.traces == SpectrumTraces - 1)
    click("plot.more.hide killed")
    step("back", noop, proc (f: FrameInfo): bool =
      not f.core.settings.hideKilled and f.answered and f.panel.layout.traces == SpectrumTraces)

    var wholeSamples: int
    var wholeGen: uint64
    step("set the visible time on Seismic", proc (f: FrameInfo) =
      var part = f.panel.view
      part.timeMs = Span(lo: 1000, hi: 2000)
      f.showView(part), after(5))
    step("remember the whole trace's analysis", proc (f: FrameInfo) =
      doAssert f.panel.view.timeMs.width < 1100, $f.panel.view.timeMs
      igSetWindowCollapsed_Str("###fft-1", false, ImGui_Cond_Always.cint)
      igSetWindowFocus_Str("###fft-1"),
      proc (f: FrameInfo): bool =
      result = f.markOf("fft 1.trace.data").size.x > 0 and not f.core.spectra[1].waiting
      if result:
        doAssert f.markOf("fft 1.trace.span").size.x == 0, "the whole trace is marked"
        wholeSamples = f.core.spectra[1].spectrum.windowLen
        wholeGen = f.core.spectra[1].spectrum.gen)
    click("fft 1.time")
    step("Visible time limits the FFT to part of the trace", noop,
      proc (f: FrameInfo): bool =
      let w = f.core.spectra[1]
      let sp = w.spectrum
      result = w.display.time == stVisible and not w.waiting and sp.gen > wholeGen and
        sp.windowLen < wholeSamples and f.markOf("fft 1.image.data").size.x > 0
      if result:
        doAssert abs(sp.fromMs - f.panel.view.timeMs.lo) <= sp.dtMs and
          abs(sp.toMs - f.panel.view.timeMs.hi) <= sp.dtMs, w.summaryText
        let width = f.markOf("fft 1.trace.span").size.x
        doAssert width > 0 and width < f.markOf("fft 1.trace.data").size.x * 0.5,
          "the marked span is not the visible time: " & $width
        doAssert f.core.fftImage(w).image.cols == image.cols,
          "Visible time shortened the Spectrogram")
    step("resize the FFT to its minimum", proc (f: FrameInfo) =
      igSetWindowSize_Str("###fft-1", ImVec2_c(x: 1, y: 1), ImGui_Cond_Always.cint), after(5))
    step("the small FFT shows all three strips", noop, proc (f: FrameInfo): bool =
      let win = f.markOf("fft 1")
      let top = f.markOf("fft 1.trace.data")
      let middle = f.markOf("fft 1.data")
      let bottom = f.markOf("fft 1.image.data")
      let readout = f.markOf("fft 1.readout")
      doAssert win.size.x in 500'f32..525'f32 and win.size.y in 580'f32..600'f32,
        "the FFT did not reach its minimum size: " & $win.size
      doAssert min(top.size.y, min(middle.size.y, bottom.size.y)) >= 28,
        "the small FFT has no room for a plot: " & $(top.size.y, middle.size.y, bottom.size.y)
      doAssert not igFindWindowByName("###fft-1").ScrollbarY and readout.size.y > 0 and
        readout.pos.y + readout.size.y <= win.pos.y + win.size.y,
        "the small FFT clips its readout: " & $(igFindWindowByName("###fft-1").ScrollMax.y,
          readout, win)
      true)
    proc spanLinesDrawn(f: FrameInfo; t: Theme): bool =
      ## False until the strip is drawn in theme `t`. Then checks the line at each end of the
      ## span from the bottom to the top of the strip, over a trace dense enough to fill it.
      let span = f.markOf("fft 1.trace.span")
      let (top, bottom) = (int(span.pos.y), int(span.pos.y + span.size.y))
      let ground = t.roles[rlPlotBackground]
      result = span.size.x > 0
      for (at, x) in {"start": int(span.pos.x), "end": int(span.pos.x + span.size.x) - 1}:
        var lit = 0
        for y in top + 1 ..< bottom - 1:
          let px = f.readPixel(x, y)
          if distance(px, t.spanInk) <= 8:
            doAssert contrast(px, ground) >= InkContrast - 0.1, "a faint line in " & t.name
            inc lit
        # (the axis tick at 1000 or 2000 ms is drawn over its lowest pixels)
        doAssert lit >= bottom - top - 10, "no line at the span's " & at & " in " & t.name &
          ": " & $lit & " of " & $(bottom - top) & " rows"
    step("the span's ends are marked in the dark theme", noop, proc (f: FrameInfo): bool =
      result = f.spanLinesDrawn(EverforestDark)
      if result and shots.len > 0:
        doAssert f.savePng(shots / "fft-minimum-dark.png"), "could not save the small FFT window")
    step("the light theme", proc (f: FrameInfo) =
      f.apply(Command(kind: ckTheme, theme: "everforest-light")), after(10))
    step("the span's ends are marked in the light theme", noop, proc (f: FrameInfo): bool =
      result = f.spanLinesDrawn(EverforestLight)
      if result and shots.len > 0:
        doAssert f.savePng(shots / "fft-minimum-light.png"), "could not save the small FFT window")
    step("the theme back", proc (f: FrameInfo) =
      f.apply(Command(kind: ckTheme, theme: "")), after(10))
    click("fft 1.time")
    let survey = fx.surveySegy()
    step("open a survey with several records", proc (f: FrameInfo) =
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: survey)),
      proc (f: FrameInfo): bool =
        result = f.core.spectra[1].file == survey.extractFilename and not f.core.spectra[
            1].waiting and
          not f.core.fftImage(f.core.spectra[1]).image.isEmpty
        if result: imageGen = f.core.fftImage(f.core.spectra[1]).gen)
    step("the FFT follows the next record", proc (f: FrameInfo) =
      f.apply(Command(kind: ckGather, panel: MainPanel, gather: 1)),
      proc (f: FrameInfo): bool =
        let w = f.core.spectra[1]
        result = not w.waiting and ("FFID " & $(FirstRecord + 1)) in w.title and f.core.fftImage(
            w).gen > imageGen)
    step("show a file with a non-finite trace", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseSpectrum, spectrum: 1))
      f.apply(Command(kind: ckShowFile, panel: MainPanel, path: fx.deadAndNotANumberSegy())),
      proc (f: FrameInfo): bool = f.core.sessions[^1].name == "dead-and-nan.sgy" and f.answered)
    step("a NaN trace has no FFT strips to draw", proc (f: FrameInfo) =
      let base = f.core.sessions[^1].base
      f.apply(Command(kind: ckSpectrum, spectrumTraces: @[base + 6])),
      proc (f: FrameInfo): bool =
        let w = f.core.spectra[1]
        result = not w.waiting and w.spectrum.failed == 1
        if result:
          doAssert w.spectrum.trace.samples.len == 0 and f.core.fftImage(w).gen == 0,
            "a trace excluded for a NaN was used for the FFT strips")
    step("a NaN first trace leaves the next trace for the strips", proc (f: FrameInfo) =
      let base = f.core.sessions[^1].base
      f.apply(Command(kind: ckCloseSpectrum, spectrum: 1))
      f.apply(Command(kind: ckSpectrum, spectrumTraces: @[base + 6, base + 7])),
      proc (f: FrameInfo): bool =
        let w = f.core.spectra[1]
        if not w.waiting:
          doAssert w.spectrum.trace.index == 7, "a trace excluded for a NaN hid the usable trace"
          result = not f.core.fftImage(w).image.isEmpty)
    step("its image is drawn", noop, proc (f: FrameInfo): bool =
      f.markOf("fft 1.image.data").size.x > 0)
    step("the closed file's finished image stays on the strip", proc (f: FrameInfo) =
      doAssert not f.core.spectra[1].frozen
      imageGen = f.core.fftImage(f.core.spectra[1]).gen
      f.apply(Command(kind: ckClose, file: f.core.sessions[^1].id)), proc (f: FrameInfo): bool =
      result = f.core.findSession(SessionId(f.core.spectra[1].spectrum.trace.session)) < 0
      if result:
        doAssert f.markOf("fft 1.trace.data").size.x > 0, "the closed file's trace went"
        doAssert f.markOf("fft 1.image.data").size.x > 0 and
          f.core.fftImage(f.core.spectra[1]).gen == imageGen, "the closed file's image went")

    var at = 0
    var started = false
    var wait = 0 # frames since the step began, at `since`
    var since = getMonoTime()
    var failed = ""
    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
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
          if f.core.spectra.len > 1:
            let w = f.core.spectra[1]
            failed.add " (" & w.title & ", " & w.summaryText & ", " &
              $w.display.time & ", plot time " & $f.panel.view.timeMs & ", " &
              f.core.fftImage(w).problem & ", FFT position " & $f.markOf("fft 1").pos & ")"
          f.stop()
    let code = run(RunOptions(openPaths: @[fx.spectrumSegy()],
      windowSize: evidenceSize, theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguispectra: ok"

when isMainModule:
  main()
