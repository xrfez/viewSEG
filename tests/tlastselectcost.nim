## Separate binary: built with --profiler:on (tlastselectcost.nims), so that the work of a
## command can be counted: the compiler then calls a hook in every loop and proc.
##
## A select of a whole record costs work in proportion to its traces, with a Spectrogram, an
## FFT window and the live Spectrum panel following: 20,000 traces no more than twice what
## 10,000 take. What the thread that draws does is counted, not timed.
##
## Seen to fail: with `selectedHere` taking each trace out of an `IntSet` by `missingOrExcl`,
## which counts the whole set every time, "a select of 20000 traces".

import std/[assertions, os]
import viewSEG/core/[panels, selection, state]
import utils/[fixtures, lastrecords, waiting]

var
  counting {.threadvar.}: bool ## the reader and the jobs work on threads of their own
  work {.threadvar.}: int

{.push profiler: off.}
proc countWork(): bool {.nimcall, gcsafe.} =
  if counting: inc work
  false # no stack trace wanted
{.pop.}

proc selectWork(fx: Fixtures; traces: int): int =
  ## The loop rounds and calls of one select of every trace of a record of `traces`.
  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(fx.dir / "config")
  let path = fx.manyTracesSegy(traces)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.mainView.layers.len > 0 and st.mainView.shown.len == traces and
    not st.editsChecking(path))
  # the windows follow a trace first, so that the select finds them open and answered
  st.apply Command(kind: ckSelect, traces: @[st.at(0, 0)], mode: smReplace)
  st.apply Command(kind: ckOpenPlot, plotOf: MainPanel, plotView: avSpectrogram)
  st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel)
  st.apply Command(kind: ckSpectrumPanel, onScreen: true)
  doAssert st.settle(not st.plots[0].waiting and not st.spectra[0].waiting and
    not st.spectra[1].waiting)
  let all = Command(kind: ckSelect, traces: st.wholeRecord(0), mode: smReplace)
  work = 0
  counting = true
  st.apply all
  counting = false
  result = work
  doAssert st.selection.selectedCount == traces and st.spectra[1].chosenCount == traces,
    "the windows did not follow the select"

proc main*() =
  ## Check how selection work grows when the record doubles in size.
  profilingRequestedHook = countWork
  withFixtures fx:
    let (half, whole) = (fx.selectWork(10_000), fx.selectWork(20_000))
    doAssert half > 10_000, "nothing was counted: " & $half
    doAssert whole <= 2 * half,
      "a select of 20000 traces took " & $whole & " steps, one of 10000 " & $half
    when isMainModule: echo half, " ", whole

when isMainModule: main()
