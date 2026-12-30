## A pick behind an earlier onset takes the one of its two times that the record's line
## supports (`firstbreakjobs`): in the first pass and in the guided ones, on both pick bases,
## for a given model of two segments, on a gather, and only on the traces of the fitted sensor.
## Where two lines compete, both times stay and the pick is not judged.
##
## Seen to fail: without the choice after the first pass, "first pass: trace 0 at 476.0 ms";
## without it after a guided pass, "As recorded, own fit: trace 0"; with every trace in the mask
## of either choice, "a horizontal trace was settled by the vertical line"; with a line preferred
## where two compete, "competing lines settled trace 0"; with the times not taken left in a
## result cut short, "a cut file kept".

import std/[assertions, math, os, sequtils, strutils, tables]
import parseSEG
import processSEG/synth
import viewSEG/core/[breakmodel, firstbreakjobs, firstbreaks]
import utils/fixtures

const Rows = 60

func offsetAt(i: int): float64 = 100.0 + 12.0 * float64(i)

func onsetAt(i, spread: int): float64 =
  ## The planted first break: 370 ms plus 0.5 ms a metre, moved by up to twice `spread` ms.
  370.0 + 0.5 * offsetAt(i) + float64((i mod 5 - 2) * spread)

proc shot(path: string; burstMs: proc (i: int): float64; spread = 0; component = false;
    early = -1) =
  ## `Rows` traces with a small arrival at `onsetAt` (on trace `early`, 62 ms before it) and one
  ## twenty times larger `burstMs` after `onsetAt` (NaN: none). With `component`, the traces are
  ## in turn vertical and inline ones.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
  for i in 0 ..< Rows:
    var buf = newSeq[float32](1100)
    buf.addNoise(0.05, int64(i + 1))
    # (a 30 Hz Ricker is picked some 19 ms before its centre)
    let centre = onsetAt(i, spread) + 19
    buf.addRicker(2, centre - (if i == early: 62.0 else: 0.0), 30, 1.0)
    if not burstMs(i).isNaN: buf.addRicker(2, centre + burstMs(i), 30, 20.0)
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs, k.status) =
      (1.0, float64(i + 1), 0.0, 2000.0, tsLive)
    k.offset = offsetAt(i)
    if component: k.traceCode = int16(if i mod 2 == 0: 12 else: 14)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0

proc someBursts(i: int): float64 =
  ## A third of the traces, with delays that make no line of their own.
  if i mod 3 == 0: float64(62 + (i mod 4) * 8) else: NaN

proc allBursts(i: int): float64 = 68.0

proc breaks(path: string; pick = pbSmoothed; guide = BreakModel(); gather = false;
    progress: BreakProgress = nil): FirstBreaks =
  var f = openSeismic(path, keys = true)
  defer: f.close()
  result = breaksOfRecord(addr f, path, 0 ..< f.len, [], progress = progress, guide = guide,
    pick = pick, workers = 1, gather = gather)
  if guide.given: result = result.withModel(guide)

proc checkSettled(b: FirstBreaks; what: string; spread: int): seq[int] =
  ## Every trace is picked at its planted onset and judged. Returns the traces the line moved
  ## there from their burst, after checking that the readout names the burst's time.
  result = @[]
  for i in 0 ..< Rows:
    let words = b.readoutText(i)
    let seen = what & ": trace " & $i & " at " & $b.pickOf(i) & " ms: " & words
    doAssert abs(b.pickOf(i) - onsetAt(i, spread)) <= 8, seen
    doAssert b.confidenceOf(i) >= ConfidentPick and i notin b.earlierMs and
      not b.differenceMs(i).isNaN and ", ," notin words, seen
    let other = b.otherOf(i)
    if other > b.pickOf(i):
      doAssert abs(other - onsetAt(i, spread) - someBursts(i)) <= 12, seen
      doAssert "moved from " & formatFloat(other, ffDecimal, 1) & " ms by the record's line" in
        words, seen
      result.add i
    else:
      doAssert "moved from" notin words, seen

proc main*() =
  block theFirstPassTakesTheOnset:
    withFixtures fx:
      let path = fx.dir / "first.sgy"
      path.shot(someBursts)
      let b = breaks(path)
      doAssert b.hasFit and b.twoPass and abs(b.fit.v1 - 2000) < 20, $b.fit.v1
      for i in countup(0, Rows - 1, 3):
        doAssert abs(b.geometry.firstMs[i] - onsetAt(i, 0)) <= 8,
          "first pass: trace " & $i & " at " & $b.geometry.firstMs[i] & " ms"
        doAssert abs(b.firstOtherMs[i] - onsetAt(i, 0) - someBursts(i)) <= 12,
          "first pass: trace " & $i & " was at " & $b.firstOtherMs[i]
      discard b.checkSettled("first pass", 0)

  block theGuidedPassesTakeTheOnset:
    withFixtures fx:
      let path = fx.dir / "guided.sgy"
      # the spread of the onsets makes the guided window wide enough to hold both arrivals
      path.shot(someBursts, spread = 12)
      let given = BreakModel(source: bmGiven, v1: 2000, interceptMs: 370, v2: 2010,
        crossover: 400)
      for basis in [pbAsRecorded, pbSmoothed]:
        for gather in [false, true]:
          let name = (if basis == pbSmoothed: "Smoothed" else: "As recorded") &
            (if gather: ", gather" else: "")
          let own = breaks(path, basis, gather = gather)
          doAssert own.checkSettled(name & ", own fit", 12).len > 0,
            name & ", own fit: no guided pick was moved"
          let moved = breaks(path, basis, given, gather).checkSettled(name & ", given model", 12)
          doAssert moved.anyIt(offsetAt(it) <= given.crossover) and
            moved.anyIt(offsetAt(it) > given.crossover), name & ": moved " & $moved

  block theLineCanKeepThePick:
    withFixtures fx:
      let path = fx.dir / "later.sgy"
      path.shot(proc (i: int): float64 = 0.0, early = 30)
      let b = breaks(path)
      doAssert abs(b.geometry.firstMs[30] - onsetAt(30, 0)) <= 8 and
        b.geometry.firstConf[30] > 0, "kept: " & $b.geometry.firstMs[30]
      doAssert abs(b.firstOtherMs[30] - onsetAt(30, 0) + 62) <= 8, $b.firstOtherMs

  block competingLinesChangeNothing:
    withFixtures fx:
      let path = fx.dir / "competing.sgy"
      path.shot(allBursts)
      let guide = BreakModel(source: bmGiven, v1: 2000, interceptMs: 409)
      for b in [breaks(path), breaks(path, pbAsRecorded, guide)]:
        doAssert b.otherMs.len == 0 and b.firstOtherMs.len == 0,
          "competing lines settled trace 0: " & b.readoutText(0)
        for i in [0, 40]:
          let words = b.readoutText(i)
          doAssert abs(b.pickOf(i) - onsetAt(i, 0) - 68) <= 12 and b.confidenceOf(i) == 0 and
            b.faintOf(i) and b.differenceMs(i).isNaN, words
          doAssert "cannot judge: earlier onset at " in words and "record's line" notin words,
            words

  block onlyTheFittedSensorIsSettled:
    withFixtures fx:
      let path = fx.dir / "components.sgy"
      # bursts on some vertical (even) and some inline (odd) traces, all on one planted line
      path.shot(someBursts, component = true)
      let b = breaks(path)
      doAssert b.fittedFrom.len > 0 and b.hasFit
      var vertical, inline = 0
      for i in countup(0, Rows - 1, 3):
        if i mod 2 == 0:
          inc vertical
          doAssert abs(b.pickOf(i) - onsetAt(i, 0)) <= 8 and i notin b.earlierMs,
            "a vertical trace was not settled: " & b.readoutText(i)
        else:
          inc inline
          doAssert i in b.earlierMs and i notin b.otherMs and i notin b.firstOtherMs and
            b.confidenceOf(i) == 0 and "cannot judge" in b.readoutText(i),
            "a horizontal trace was settled by the vertical line: " & b.readoutText(i)
      doAssert vertical == 10 and inline == 10

  when not defined(windows):
    block aCutFileKeepsNoTime:
      withFixtures fx:
        let path = fx.dir / "cut.sgy"
        path.shot(someBursts, spread = 12)
        let whole = readFile(path)
        proc cutAfter(done: int): FirstBreaks =
          writeFile(path, whole)
          path.breaks(progress = proc (read, total: int): bool =
            if read == done: writeFile(path, whole[0 ..< whole.len - 1000])
            true)
        # cut after the first pass, and after the guided one
        for after in [Rows, 2 * Rows]:
          let b = cutAfter(after)
          doAssert b.state == bkFailed, "not cut after " & $after & " traces"
          doAssert b.otherMs.len == 0 and b.firstOtherMs.len == 0, "a cut file kept " &
            $b.otherMs & " and " & $b.firstOtherMs

when isMainModule:
  main()
