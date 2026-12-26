## First-break picks and model times when some traces cannot be read. Traces that
## fail in the first pass behave like killed traces. Traces lost during the guided
## pass keep the first pass's pick and remain eligible for a model time.
##
## Seen to fail: with the fit given the list the later passes add to, "40 of 200,
## smoothed, given false, on a view false, run 1: trace 5, not live, has the model time
## 73.97724285205786 and the pick nan", and under the address sanitizer a heap-use-after-free
## in `fitShot`.

import std/[algorithm, assertions, math]
import parseSEG
from parseSEG/model/traceindex import mindex
import viewSEG/core/[breakmodel, correlateread, firstbreakjobs, firstbreaks, threads]
import utils/[breakfiles, fixtures]

proc bentMs(offset: float64): float64 = min(offset / 1.5, 500 + offset / 3)
  ## A direct arrival at 1500 m/s and, beyond 1500 m, a refracted one at 3000 m/s.

proc bentShot(fx: Fixtures; name: string; traces: int; oneInterval = false): string =
  ## A shot of `traces` traces that break at `bentMs`, no two at one offset; trace 30 has
  ## another interval unless `oneInterval`.
  fx.customShot(name, traces, proc (i: int; k: var TraceKeys): float64 =
    k.offset = 50 + 2400 * float64(i) / float64(traces)
    if i == 30 and not oneInterval: k.intervalUs = 4000
    bentMs(k.offset))

proc spoil(f: var SeismicFile; rows: openArray[int]) =
  ## Makes the traces `rows` undecodable: every read of them fails from now on.
  if rows.len > 0:
    f.mindex.codecs.add TraceCodec(kind: skSegy)
    for t in rows: f.mindex.entries[t].record = uint32(f.index.codecs.high)

proc breaksWith(path: string; killed, spoiled: openArray[int]; guide: BreakModel;
    pick: PickBasis; onView: bool): FirstBreaks =
  ## The breaks of the whole file with the traces `spoiled` undecodable and trace 12's offset in
  ## another unit; `onView`: of the file correlated on demand.
  var f = openSeismic(path, keys = true)
  defer: f.close()
  var view = CorrelateView()
  if onView:
    let built = initCorrelateView(addr f, [1.0'f32, -1, 1, -1], Dt, [])
    doAssert built.refusal == "", built.refusal
    view = built.view
  f.spoil(spoiled)
  result = breaksOfRecord(addr f, path, 0 ..< f.len, killed, guide = guide, pick = pick,
    view = view, unitOff = [12])

proc main*() =
  block unreadableTracesAreLeftOutAsKilledOnes:
    # every pass meets the unreadable traces again: the picks, the line and the words are those
    # of the record with the same traces killed, whichever passes are made, in every run
    markWorkerThread() # the reads of a view are a worker's
    withFixtures fx:
      const Guide = BreakModel(source: bmGiven, v1: 2500, interceptMs: 20)
      for (traces, count) in [(200, 0), (200, 1), (200, 40), (200, 100), (BreakChunk + 188, 300)]:
        var bad: seq[int] = @[]
        for i in 0 ..< count: bad.add 40 + i * (traces - 40) div count
        # a view of one of the records is enough; a file of two intervals is not correlated
        for onView in false .. (count == 40):
          let path = fx.bentShot("unreadable" & $traces & "_" & $count & "_" & $onView & ".sgy",
            traces, oneInterval = onView)
          for (guide, pick) in [(BreakModel(), pbSmoothed), (Guide, pbSmoothed),
              (Guide, pbAsRecorded)]:
            let what = $count & " of " & $traces & ", " & $pick & ", given " & $guide.given &
              ", on a view " & $onView
            var asKilled = breaksWith(path, sorted(@[5, 6, 31] & bad), [], guide, pick, onView)
            doAssert asKilled.twoPass and asKilled.hasFit, what & ": " & asKilled.passNote
            for t in bad: asKilled.skipped[t] = srUnreadable # the reason alone differs
            for run in 1 .. (if traces == 200: 10 else: 2):
              let b = breaksWith(path, [5, 6, 31], bad, guide, pick, onView)
              let which = what & ", run " & $run
              for t in @[5, 6, 12, 31] & bad:
                doAssert b.modelOf(t).isNaN and b.pickOf(t).isNaN, which & ": trace " & $t &
                  ", not live, has the model time " & $b.modelOf(t) & " and the pick " & $b.pickOf(t)
              doAssert $b.fit == $asKilled.fit, which & ": another line"
              doAssert $b == $asKilled, which & ": another result"
    markUiThread()

  block tracesUnreadableOnlyInTheSecondPass:
    # they have no guided pick, so the first pass's stands, and they keep the model's time:
    # only the first pass settles the rows the fit leaves out
    withFixtures fx:
      let path = fx.bentShot("late.sgy", 200)
      var f = openSeismic(path, keys = true)
      defer: f.close()
      let file = addr f
      var late: seq[int] = @[]
      for i in 0 ..< 40: late.add 40 + 3 * i
      proc spoilLate(done, total: int): bool =
        if done == file[].len: file[].spoil(late) # the first pass has ended
        true
      let b = breaksOfRecord(file, path, 0 ..< f.len, [5], spoilLate)
      doAssert b.twoPass and b.pickOf(5).isNaN and b.modelOf(5).isNaN, b.passNote
      for t in late:
        let words = "trace " & $t & ": guided " & $b.pickMs[t] & ", pick " & $b.pickOf(t) &
          ", model " & $b.modelOf(t) & ", " & $b.skipped[t]
        doAssert b.pickMs[t].isNaN and b.pickOf(t) == b.geometry.firstMs[t], words
        doAssert not b.modelOf(t).isNaN and abs(b.modelOf(t) - bentMs(b.offsetAbs[t])) <= 12, words

  echo "tbreakunreadable: ok"

when isMainModule: main()
