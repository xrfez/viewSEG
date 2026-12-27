## What an FFT window and the live Spectrum panel draw is made when it changes, not in
## every frame, headless, on `spectrumSegy`:
##
## - `plotKey` tells apart what an empty plot's note reads;
## - frames with nothing changed, a held cursor among them, make nothing again;
## - a zoom of the recorded trace thins it again, and between two samples it still has
##   the line that crosses the view;
## - the recorded trace is handed to ImPlot as at most two points a pixel column;
## - dB to linear, another trace (a new answer), another theme (its colours on the
##   screen) and the live panel's phase picture are each drawn anew.
##
## Seen to fail: see the messages below, each with the line of the code it checks taken
## out: `gen`, `display`, `waiting`, `traced`, `problem` or `colours` out of `plotKey`;
## the key comparison out of `keep`, of `drawTrace` or of the thinned copy; the thinned
## copy kept for a new plot; the colour out of `stampOf`; no sample beyond the view.
##
## Needs a display: run under `xvfb-run -a -s "-screen 0 1920x1080x24" nim test`.

import std/[math, options, os]
import viewSEG/core/[geometry, plotcursor, spectra, state]
import viewSEG/view/[spectrumview, theme]
import viewSEG/ui/imgui/[app, spectrumwindow]
import utils/[curvepixels, fixtures]

type
  Step = object
    name: string
    act: proc (f: FrameInfo)
    done: proc (f: FrameInfo): bool

  Made = tuple[amplitude, phase, trace, thinned, points: int]

proc keys() =
  let t = EverforestDark
  let none = SpectrumWindow()
  var waiting, traced, failed = none
  waiting.waiting = true
  traced.traces = @[0]
  failed.spectrum.problem = "its file was closed"
  doAssert plotKey(waiting, t) != plotKey(none, t), "waiting is not in the key"
  doAssert plotKey(traced, t) != plotKey(none, t), "the traces are not in the key"
  doAssert plotKey(failed, t) != plotKey(none, t), "the problem is not in the key"

proc main*() =
  keys()
  withFixtures fx:
    var steps: seq[Step]
    var at = 0
    var started = false
    var wait = 0
    var failed = ""
    var was: Made
    var gen: uint64
    proc step(name: string; act: proc (f: FrameInfo); done: proc (f: FrameInfo): bool) =
      steps.add Step(name: name, act: act, done: done)
    proc noop(f: FrameInfo) = discard
    proc after(n: int): proc (f: FrameInfo): bool =
      var frames = 0
      result = proc (f: FrameInfo): bool =
        inc frames
        frames >= n
    template fft(f: FrameInfo): untyped = f.core.spectra[^1]
    proc made(f: FrameInfo; id = 1): Made = f.spectraWindows.workOf(id)
    proc drawn(f: FrameInfo): bool =
      not f.fft.waiting and f.fft.spectrum.raw.len > 0 and f.markOf("fft 1.data").size.x > 0
    proc coloursDrawn(f: FrameInfo) =
      let lost = f.missingCurves(f.markOf("fft 1.data"), f.fft.spectrumPlot(f.theme))
      doAssert lost.len == 0, "curves not in the theme's colours: " & $lost
      let trace = f.missingCurves(f.markOf("fft 1.trace.data"),
        fftTracePlot(f.fft.spectrum, f.theme))
      doAssert trace.len == 0, "the trace is not in the theme's colour"

    step("the record", noop, proc (f: FrameInfo): bool =
      f.core.panels[f.core.findPanel(MainPanel)].laidOut)
    step("an FFT window of trace 3", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSpectrum, spectrumOf: MainPanel,
        spectrumTraces: @[f.core.sessions[0].base + 2], spectrumShow: SpectrumDisplay())),
      proc (f: FrameInfo): bool = f.core.spectra.len == 2 and f.drawn)
    step("settled", noop, after(10))
    step("counted", proc (f: FrameInfo) = was = f.made, after(20))
    step("nothing made again", noop, proc (f: FrameInfo): bool =
      doAssert f.made == was, "made again with nothing changed: " & $was & " to " & $f.made
      let columns = int(f.markOf("fft 1.trace.data").size.x)
      doAssert was.points > 0 and was.points <= 2 * columns + 4,
        "the trace has " & $was.points & " points for " & $columns & " columns"
      doAssert columns * 2 < SpectrumSamples, "the strip is too wide to show the thinning"
      f.coloursDrawn()
      true)
    step("the cursor held", proc (f: FrameInfo) =
      f.apply(Command(kind: ckSpectrumCursor, spectrum: 1,
        cursor: PlotCursor(held: true, x: 100, y: 0))), after(5))
    step("held, nothing made", noop, proc (f: FrameInfo): bool =
      doAssert f.fft.cursor.held and f.made == was, $f.made
      true)
    var pointAt: Vec2
    step("the pointer on the trace", proc (f: FrameInfo) =
      let r = f.markOf("fft 1.trace.data")
      pointAt = vec2(round(r.pos.x + r.size.x * 0.503), round(r.pos.y + r.size.y / 2))
      f.moveMouse(pointAt), after(3))
    for i in 1 .. 100:
      step("the wheel " & $i, proc (f: FrameInfo) = f.scrollWheel(pointAt, 1), after(2))
    step("thinned for the view", noop, proc (f: FrameInfo): bool =
      let now = f.made
      doAssert now.thinned > was.thinned, "not thinned for the zoom"
      doAssert now.points in 2 .. 6, "between two samples: " & $now.points & " points"
      doAssert now.trace == was.trace and now.amplitude == was.amplitude, $now
      was = now
      true)
    step("linear", proc (f: FrameInfo) =
      var d = f.fft.display
      d.scale = ssLinear
      f.apply(Command(kind: ckSpectrumDisplay, spectrum: 1, spectrumShow: d)), after(3))
    step("made for linear", noop, proc (f: FrameInfo): bool =
      doAssert f.made.amplitude == was.amplitude + 1, "not made for linear: " & $f.made
      was = f.made
      true)
    step("the next trace", proc (f: FrameInfo) =
      gen = f.fft.spectrum.gen
      f.apply(Command(kind: ckStepTrace, spectrum: 1, stepBy: 1)),
      proc (f: FrameInfo): bool = f.drawn and f.fft.spectrum.gen > gen)
    step("shown", noop, after(3))
    step("made for the answer", noop, proc (f: FrameInfo): bool =
      let now = f.made
      doAssert now.amplitude > was.amplitude, "the curves are an old answer's: " & $now
      doAssert now.trace > was.trace, "the trace is an old answer's: " & $now
      doAssert now.thinned > was.thinned, "the thinned trace is an old answer's: " & $now
      was = now
      true)
    # the view stays as it is here: only the data tells the thinned copy it is old
    step("the trace before", proc (f: FrameInfo) =
      gen = f.fft.spectrum.gen
      f.apply(Command(kind: ckStepTrace, spectrum: 1, stepBy: -1)),
      proc (f: FrameInfo): bool = f.drawn and f.fft.spectrum.gen > gen)
    step("it shown", noop, after(3))
    step("thinned for the answer", noop, proc (f: FrameInfo): bool =
      let now = f.made
      doAssert now.thinned > was.thinned, "the thinned trace is an old answer's: " & $now
      was = now
      true)
    var old: Rgba
    step("the light theme", proc (f: FrameInfo) =
      old = curveColours(f.theme)[0]
      f.apply(Command(kind: ckTheme, theme: "catppuccin-latte")), after(10))
    step("its colours", noop, proc (f: FrameInfo): bool =
      doAssert f.made.amplitude == was.amplitude + 1, "not made for the theme: " & $f.made
      f.coloursDrawn()
      let area = f.markOf("fft 1.data")
      var left = 0
      for y in int(area.pos.y) ..< int(area.pos.y + area.size.y):
        for x in int(area.pos.x) ..< int(area.pos.x + area.size.x):
          if distance(f.readPixel(x, y), old) <= 10: inc left
      doAssert left < 100, "the raw curve keeps the old theme's colour: " & $left & " pixels"
      true)
    step("the live panel of one trace, with phase", proc (f: FrameInfo) =
      f.apply(Command(kind: ckCloseSpectrum, spectrum: 1))
      f.apply(Command(kind: ckSelect, traces: @[f.core.sessions[0].base + 1], mode: smReplace))
      f.apply(Command(kind: ckSpectrumPanel, onScreen: true, origin: coAgent))
      f.apply(Command(kind: ckSpectrumDisplay, spectrum: LiveSpectrum,
        spectrumShow: SpectrumDisplay(phase: true))),
      proc (f: FrameInfo): bool = f.markOf("spectrum.phase.data").size.x > 0 and
        not f.core.spectra[0].waiting)
    step("live settled", noop, after(10))
    step("live counted", proc (f: FrameInfo) = was = f.made(LiveSpectrum), after(20))
    step("the phase made once", noop, proc (f: FrameInfo): bool =
      doAssert was.phase > 0 and f.made(LiveSpectrum) == was,
        "live made again: " & $was & " to " & $f.made(LiveSpectrum)
      true)
    step("another phase picture", proc (f: FrameInfo) =
      var d = f.core.spectra[0].display
      d.phasePicture = ppSigned
      f.apply(Command(kind: ckSpectrumDisplay, spectrum: LiveSpectrum, spectrumShow: d)),
      after(3))
    step("made for the picture", noop, proc (f: FrameInfo): bool =
      doAssert f.made(LiveSpectrum).phase > was.phase, "the phase is the old picture's"
      true)

    proc onFrame(f: FrameInfo) =
      if f.index == 0: f.moveMouse(vec2(4, 4))
      if at >= steps.len or failed.len > 0:
        f.stop()
        return
      if not started:
        steps[at].act(f)
        started = true
        wait = 0
      else:
        inc wait
        if wait >= 2 and steps[at].done(f):
          inc at
          started = false
        elif wait > 600:
          failed = steps[at].name & " did not happen"
          f.stop()
    let code = run(RunOptions(maxFrames: 6000, openPaths: @[fx.spectrumSegy()],
      windowSize: (1400, 900), theme: forceDark, userThemeDir: some(fx.dir / "no-user-themes"),
      indexCacheDir: some(fx.dir / "cache"), onFrame: onFrame))
    doAssert code == 0, "run() exit code " & $code
    doAssert failed.len == 0, failed
    doAssert at == steps.len, "stopped at " & steps[min(at, steps.high)].name
    echo "tguispectkept: ", steps.len, " steps"

when isMainModule:
  main()
