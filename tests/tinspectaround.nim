## The Headers window's samples "as displayed" under the scope "each trace, around the first
## break": a trace with a window is scaled on its window as the plot's reader scales it (the
## onset of the synthetic shot at 1), a trace with none keeps the whole-trace scale, and
## without the windows in the request the whole trace's level is what shows.
##
## Seen to fail: with the request's windows not applied (`readSamples` leaving them out), "the
## onset as displayed is 0.05, the plot draws 1".

import parseSEG
import processSEG/pipeline
import processSEG/gain/gain
import processSEG/core/workspace
import viewSEG/core/[breaknorm, edits, headers, panels]
import viewSEG/core/inspector {.all.}
import utils/[aroundfiles, fixtures]

proc peak(d: TraceDetail; fromMs, toMs: float64): float64 =
  for i, x in d.samples:
    let ms = float64(i) * d.dtMs
    if ms >= fromMs and ms < toMs: result = max(result, abs(float64(x)))

proc main*() =
  withFixtures fx:
    var f = openSeismic(fx.aroundShot("inspect.sgy"), keys = true)
    let dtMs = f.traceKeys(0).intervalUs / 1000
    let flow = initPipeline([normalizeOp(normMax, perTrace)])
    var ws = initWorkspace()
    let spec = AroundSpec(entries: @[WindowEntry(trace: 7, centreMs: arrivalMs(7))], t0Ms: 0,
      beforeMs: DefaultAroundBeforeMs, afterMs: DefaultAroundAfterMs, stat: normMax,
      percentile: 99)
    proc read(trace: int; req: InspectRequest): TraceDetail =
      result = TraceDetail(keys: f.traceKeys(trace), dtMs: dtMs)
      readSamples(result, addr f, InspectTrace(id: trace, at: 0, trace: trace, displayed: true),
        req, 1000, ws)
    let plain = read(7, InspectRequest(samples: true, flow: flow))
    let windowed = read(7, InspectRequest(samples: true, flow: flow, around: spec))
    let at = arrivalMs(7)
    doAssert plain.peak(at - 5, at + 50) < 0.1, "the whole trace's scale: " &
      $plain.peak(at - 5, at + 50)
    let o = windowed.peak(at - 5, at + 50)
    doAssert o > 0.85 and o < 1.15, "the onset as displayed is " & $o & ", the plot draws 1"
    # a trace the windows do not name keeps the whole-trace scale
    let other = read(8, InspectRequest(samples: true, flow: flow, around: spec))
    doAssert other.peak(arrivalMs(8) - 5, arrivalMs(8) + 50) < 0.1
    f.close()
  echo "tinspectaround: ok"

when isMainModule:
  main()
