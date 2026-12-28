## The first breaks of a receiver gather (`core/receivergather`): one receiver's traces, each
## from another shot, picked and judged as one record by offset (`breaksOfRecord`, `gather`).
## Synthetic data: 48 shots over a half space (`utils/breakfiles`) at known offsets, the
## receiver's trace of each with its own known first break, in memory as the gather job makes
## them (`utils/gatherfiles`), in an order that is not the offsets'.
##
## - The gather's picks equal the known first breaks within the picker's tolerance, the model
##   follows the half space, and the picks equal those of the same traces written as a shot
##   record (the picker is the same; the rule's neighbours are the one place they may differ:
##   a shot's are along its receiver line, a gather's the traces nearest in offset).
## - The shown order changes nothing: a gather in offset order and in another order give the
##   same picks, model and flags for each shot.
## - A trace of another sample interval than most is left out with its reason, whichever trace
##   comes first; a killed trace is left out.
## - A cancel between chunks stops the work.
## - The overlay on the state: a result made on a job for the shown gather, with the words of
##   a gather; a gather made again is another key and the old result is dropped; the map's
##   first-break filters give a reason that is a gather's.
## - The agent's tables name each trace's source file, trace number, source station and shot
##   time; the gather's note replaces the derived one.
## - A derived file without gather or correlated samples finds no first breaks.
##
## Seen to fail: with the neighbours taken along the receiver's stations (the shot's rule), the
## shown order changed the flags ("the order changed the neighbours"); with the interval taken
## from the first trace, "the odd first trace set the interval"; with the job not allowed for a
## gather, "the overlay's job was not made"; with the gather flag not passed on, "not marked as
## a receiver gather"; with the source file left out of the rows, "sourceFile"; with the
## session's key reused, "the old result stayed".

## With CMP rows described as a receiver gather, the model and shot note named a receiver.
## Without the open message for unknown starts, the gather did not say how many used zero.
## Omitting the fitted pass's result lost the earlier onset in the quiet line's late trace.

import std/[algorithm, assertions, json, math, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[breakmodel, breakrule, firstbreakjobs, firstbreaks, inbox, jobs, join,
  mapkinds, receivergather, session, tracerules]
import viewSEG/core/state {.all.}
import viewSEG/remote/agenttables
import processSEG/synth
import utils/[breakfiles, fixtures, gatherfiles, waiting]

func offsetOrder(): seq[int] = toSeq(0 ..< Traces)
func shownOrder(): seq[int] =
  ## Not the offsets' order, and every shot once: 17 and 48 share no factor.
  for j in 0 ..< Traces: result.add (17 * j + 3) mod Traces

proc breaksOfGather(s: Session; killed: openArray[int] = []): FirstBreaks =
  breaksOfRecord(s.filePtr, s.path, 0 ..< s.len, killed, gather = true)

proc pickOfShot(b: FirstBreaks; order: openArray[int]; shot: int): float64 =
  b.pickOf(order.find(shot))

proc showGather(st: var AppState; s: sink Session) =
  ## What the gather job's answer does on the state (`takeGathered`).
  st.takeGathered(Msg(kind: mkGathered, gathered: s, gatherSaid: "gathered"))

proc overlayOn(st: var AppState) =
  var d = st.panel(MainPanel).layers[0].display
  d.firstBreaks = true
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)

proc main*() =
  block picksAreTheKnownFirstBreaksAndTheShotRecordsOwn:
    let order = shownOrder()
    let s = gatherSession(order)
    let b = s.breaksOfGather
    doAssert b.state == bkDone and b.receiverGather, "not marked as a receiver gather"
    doAssert b.hasModel and b.source == bsFile, "no model: " & b.modelNote
    var worstPick, worstModel = 0.0
    for shot in 0 ..< Traces:
      let truth = arrivalMs(offsetOf(shot))
      worstPick = max(worstPick, abs(b.pickOfShot(order, shot) - truth))
      worstModel = max(worstModel, abs(b.modelOf(order.find(shot)) - truth))
    doAssert worstPick <= 12, "a pick is off by " & $worstPick & " ms"
    doAssert worstModel <= 8, "the model is off by " & $worstModel & " ms"
    doAssert "this receiver's gather" in b.modelWords(suMetres), b.modelWords(suMetres)
    doAssert "shot statics" in b.modelWords(suMetres) and "not removed" in b.modelWords(suMetres)
    # the same traces as a shot record, in offset order, on one receiver line: the picker and
    # the model are the same
    withFixtures fx:
      let path = fx.dir / "asshot.sgy"
      var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
      for shot in 0 ..< Traces:
        var k = shotKeys(shot)
        k.rcvPoint = 100.0 + float64(shot)
        w.writeTrace(k, shotSamples(shot))
      doAssert w.close().len == 0
      var f = openSeismic(path, keys = true)
      let shotBreaks = breaksOfRecord(addr f, path, 0 ..< f.len, [])
      f.close()
      for shot in 0 ..< Traces:
        let (g, r) = (b.pickOfShot(order, shot), shotBreaks.pickOf(shot))
        doAssert (g.isNaN and r.isNaN) or abs(g - r) <= 0.5, "shot " & $shot & ": the gather's " &
          $g & ", the shot's " & $r
        doAssert abs(b.modelOf(order.find(shot)) - shotBreaks.modelOf(shot)) <= 0.5
      doAssert not shotBreaks.receiverGather

  block theShownOrderChangesNothing:
    let sorted = offsetOrder()
    let shuffled = shownOrder()
    let late = [(20, 40.0), (33, -35.0)] # two shots off, away from each other
    let (a, b) = (gatherSession(sorted, late).breaksOfGather,
      gatherSession(shuffled, late).breaksOfGather)
    var flagged = 0
    for shot in 0 ..< Traces:
      let (i, j) = (sorted.find(shot), shuffled.find(shot))
      doAssert abs(a.pickMs[i] - b.pickMs[j]) <= 1e-9 or (a.pickMs[i].isNaN and b.pickMs[j].isNaN)
      doAssert a.rule.offNeighbours[i] == b.rule.offNeighbours[j] and
        a.rule.offModel[i] == b.rule.offModel[j] and a.flagged[i] == b.flagged[j],
        "the order changed the neighbours: shot " & $shot
      if b.flagged[j]: inc flagged
    doAssert flagged >= 2, "the planted shots are not flagged: " & $flagged
    # the traces beside a trace are those nearest in offset, in one line, in either order
    for (g, order) in [(a, sorted), (b, shuffled)]:
      doAssert g.geometry.lines.len == 1 and g.geometry.lines[0].len == Traces
      let along = g.geometry.lines[0].mapIt(order[it])
      doAssert along == sorted, "the neighbours are not taken in offset: " & $along[0 .. 5]
    doAssert b.flagged[shuffled.find(20)] and b.flagged[shuffled.find(33)]

  block aTraceOfAnotherIntervalIsLeftOutWhicheverComesFirst:
    for first in [7]: # (the gather job leaves other intervals out: this is the picker's own rule)
      var order = shownOrder()
      let odd = order[first]
      let s = gatherSession(order, odd = [(odd, 4000.0)])
      let b = s.breaksOfGather
      doAssert abs(b.dtMs - Dt) < 1e-9, "the odd first trace set the interval: " & $b.dtMs
      doAssert b.pickOf(first).isNaN and b.modelOf(first).isNaN, "the odd trace was picked"
      doAssert b.skipped[first] == srInterval and $srInterval == "other sample interval"
      doAssert b.picked >= Traces - 4, "picks " & $b.picked

  block aKilledTraceIsLeftOutAndTheOthersStay:
    let order = shownOrder()
    let s = gatherSession(order)
    let all = s.breaksOfGather
    let some = s.breaksOfGather([4, 5])
    for t in [4, 5]:
      doAssert some.pickOf(t).isNaN and some.skipped[t] == srKilled
    doAssert some.picked == all.picked - 2

  block aCancelBetweenChunksStopsTheWork:
    # three chunks of the picker's read: the first is let through, the second stops
    let n = 3 * BreakChunk - 100
    var order: seq[int] = @[]
    for i in 0 ..< n: order.add i mod Traces
    let s = gatherSession(order)
    var calls = 0
    var stopped = false
    try:
      discard breaksOfRecord(s.filePtr, s.path, 0 ..< s.len, [], proc (done, total: int): bool =
        inc calls
        calls < 2, gather = true)
    except JobCancelledError: stopped = true
    doAssert stopped and calls == 2, "the stop after one chunk: " & $calls

  block cmpWords:
    var st = initAppState()
    defer: st.shutdown()
    let s = gatherSession(shownOrder())
    s.markCmpGather()
    s.carryUnknownStarts(@[1])
    let name = s.name
    st.showGather(s)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let words = name & ": the start time of 1 of " & $Traces &
      " traces is not known; they are drawn from 0."
    doAssert st.log.toSeq.countIt(it.source == name and it.text == words) == 1,
      "the gather did not say how many starts used zero"
    st.overlayOn()
    doAssert st.settle(st.shownBreaks(0).state == bkDone)
    let b = st.shownBreaks(0)
    doAssert "this CMP gather" in b.modelWords(suMetres), "the fit named a receiver"
    let note = b.ruleWords(suMetres)
    doAssert "CMP gather" in note and "shot statics" in note and
      "receiver gather" notin note, "the CMP shot note named a receiver"

  block theOverlayOnTheStateAndTheOldResultGoesWithTheOldGather:
    var st = initAppState()
    st.showGather(gatherSession(shownOrder()))
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    doAssert st.sessions[0].gathered and st.sessions[0].findsFirstBreaks
    doAssert st.firstBreaks.len == 0, "work was done with the overlay off"
    st.overlayOn
    doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkComputing,
      "the overlay's job was not made"
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    let first = st.firstBreaks[0]
    doAssert first.receiverGather and first.hasModel and first.key.file == st.sessions[0].id
    let bi = st.breaksIndex(0)
    doAssert bi >= 0 and st.shownBreaks(0).receiverGather
    doAssert "shot statics" in st.shownBreaks(0).modelWords(suMetres)
    # the gather made again, one shot fewer (killed in its file): a new session, a new key,
    # a new result; the old one is not shown
    let oldId = st.sessions[0].id
    st.showGather(gatherSession(shownOrder().filterIt(it != 20)))
    doAssert st.settle(st.sessions.len == 1 and st.sessions[0].id != oldId)
    st.overlayOn
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    doAssert st.firstBreaks[0].key.file == st.sessions[0].id and
      st.firstBreaks[0].key.file != oldId, "the old result stayed"
    doAssert st.firstBreaks[0].pickMs.len == Traces - 1, "picks of the previous gather"
    # the map's filters: a gather's reason, no job of theirs
    var settings = st.settings
    settings.map.filters = {mfBreakOffModel}
    st.apply Command(kind: ckSettings, settings: settings)
    doAssert st.settle(st.jobs.active.len == 0)
    let hits = st.filterHits
    doAssert hits[mfBreakOffModel].state == fsNotChecked and
      "receiver gather" in hits[mfBreakOffModel].note, hits[mfBreakOffModel].note
    doAssert st.firstBreaks.len == 1, "the filters asked for a result of their own"
    st.shutdown()

  block neighboursAreTheAdjacentShotsAlongTheSourceLine:
    # shots on both sides of the receiver, the west side's breaks 18 ms later (another source,
    # a dipping refractor), one east shot 40 ms late: as in a shot record, whose receivers
    # lie along a line, the bad shot is off its neighbours, the step between the sides is not
    var shots: seq[PlacedShot] = @[]
    for j in 0 ..< Traces:
      let x = -1175.0 + 50.0 * float64(j)
      var k = shotKeys(j)
      (k.srcPoint, k.offset) = (1000.0 + float64(j), abs(x))
      (k.srcX, k.srcY, k.rcvX, k.rcvY) = (x, 0.0, 0.0, 0.0)
      shots.add (k, arrivalMs(abs(x)) + (if x < 0: 18.0 else: 0.0) + (if j == 40: 40.0 else: 0.0))
    let order = shownOrder()
    let shownShots = order.mapIt(shots[it])
    let g = gatherSessionOf(shownShots).breaksOfGather
    withFixtures fx:
      proc pickLine(noise: bool): FirstBreaks =
        let path = fx.dir / ("line-" & $noise & ".sgy")
        var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1))
        for j in 0 ..< Traces:
          var k = shots[j].keys
          k.rcvLine = 1.0
          k.rcvPoint = float64(j)
          var samples = newSeq[float32](breakfiles.Samples)
          samples.addRicker(Dt, shots[j].atMs + 25, 30, 1.0)
          # Match the gather's noise when comparing the same shots in a different order.
          if noise: samples.addNoise(0.03, int64(order.find(j) + 1))
          w.writeTrace(k, samples)
        doAssert w.close().len == 0
        var f = openSeismic(path, keys = true)
        result = breaksOfRecord(addr f, path, 0 ..< f.len, [])
        f.close()
      # In quiet traces, the high cut makes the wavelet's earlier energy detectable.
      let quiet = pickLine(false)
      doAssert quiet.twoPass and "earlier onset at 312.0 ms" in quiet.readoutText(40),
        "the fitted pass lost its earlier onset: " & quiet.readoutText(40)
      doAssert quiet.pickOf(40) == 380 and quiet.faintOf(40) and not quiet.mismatched(40)
      let line = pickLine(true)
      let at = order.find(40)
      doAssert g.rule.offNeighbours[at] or g.rule.offModel[at] or g.rule.farOff[at],
        "the late shot is not flagged"
      doAssert "earlier onset" notin g.readoutText(at) and
        "earlier onset" notin line.readoutText(40), "the noisy late shot has an earlier onset"
      doAssert line.rule.offNeighbours[40] or line.rule.offModel[40] or line.rule.farOff[40],
        "the late shot is not flagged on the line: " & line.readoutText(40)
      doAssert g.rule.offNeighbours[at] == line.rule.offNeighbours[40],
        "off its neighbours: the gather " & $g.rule.offNeighbours[at] & ", the line " &
        $line.rule.offNeighbours[40]
      doAssert g.rule.nOffNeighbours == line.rule.nOffNeighbours,
        "the step between the sides: " & $g.rule.nOffNeighbours & " against " &
        $line.rule.nOffNeighbours & " (sigma " & $g.rule.stationSigmaMs & " against " &
        $line.rule.stationSigmaMs & ")"
    # no source station on the traces: one line for each side of the receiver, by offset
    var loose = shots
    for s in loose.mitems: (s.keys.srcLine, s.keys.srcPoint) = (NaN, NaN)
    let sides = gatherSessionOf(shownOrder().mapIt(loose[it])).breaksOfGather
    doAssert sides.geometry.lines.len == 2, $sides.geometry.lines.len
    for line in sides.geometry.lines:
      let offs = line.mapIt(sides.geometry.offsetAbs[it])
      doAssert offs == offs.sorted, "a side is not in order of offset"
    doAssert sides.geometry.lines[0].len + sides.geometry.lines[1].len == Traces

  block aReceiverDisplacedLeansTheGathersPicks:
    # the sources are right, the receiver is 60 m east of where the headers put it: the picks
    # lean with the azimuth, and the words say the receiver, not a source
    var shots: seq[PlacedShot] = @[]
    for j in 0 ..< 48:
      let (r, a) = (150.0 + 40.0 * float64(j), float64(j) * 2.399963) # 137.5 degrees apart
      let (sx, sy) = (r * cos(a), r * sin(a))
      var k = shotKeys(j)
      (k.srcPoint, k.srcX, k.srcY, k.rcvX, k.rcvY, k.offset) = (1000.0 + float64(j), sx, sy,
        0.0, 0.0, r)
      shots.add (k, arrivalMs(hypot(sx - 60.0, sy)))
    let b = gatherSessionOf(shots).breaksOfGather
    doAssert b.hasModel and lkSide in b.rule.statement, "no lean: " & $b.rule.leanMs
    let words = b.ruleWords(suMetres)
    doAssert "the receiver appears displaced toward bearing" in words, words
    doAssert "the source may be" notin words, words
    # east is bearing 90: the displacement is toward the east
    let bearing = parseInt(words.split("toward bearing ")[1].split(' ')[0])
    doAssert abs(bearing - 90) <= 25, "bearing " & $bearing

  block theAgentsTablesNameTheShotsOfAGather:
    var st = initAppState()
    let order = shownOrder()
    st.showGather(gatherSession(order, late = [(20, 60.0)]))
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    st.overlayOn
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    let t = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: 100)))
    doAssert t["available"].getBool, $t
    doAssert t["file"]["receiverGather"].getBool and t["file"]["derived"].getBool
    func col(name: string): int = toSeq(t["columns"]).mapIt(it.getStr).find(name)
    let rows = t["rows"].elems
    doAssert rows.len == Traces and col("sourceFile") >= 0 and col("sourceTrace") >= 0 and
      col("shotTime") >= 0 and col("srcPoint") >= 0, $t["columns"]
    for i, shot in order:
      doAssert rows[i][col("sourceFile")].getStr == "/shots" / shotName(shot), "sourceFile"
      doAssert rows[i][col("sourceTrace")].getInt == shotTrace(shot)
      doAssert rows[i][col("shotTime")].getFloat == shotTime(shot)
      doAssert rows[i][col("srcPoint")].getFloat == 1000.0 + float64(shot)
    doAssert "receiver gather" in $t["notes"] and "derived file" notin $t["notes"], $t["notes"]
    # "receiver R is bad on shots A, B, C": the flagged rows name the shots
    let bad = st.picksPart(TableAsk(panel: int(MainPanel), only: "flagged",
      page: Page(limit: 100)))
    var names: seq[string] = @[]
    for r in bad["rows"].elems: names.add r[bad["columns"].elems.mapIt(it.getStr).find(
      "sourceFile")].getStr
    doAssert "/shots" / shotName(20) in names, $names
    let g = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 100)))
    doAssert g["available"].getBool, $g
    let gc = toSeq(g["columns"]).mapIt(it.getStr)
    doAssert g["rows"][0][gc.find("sourceFile")].getStr == "/shots" / shotName(order[0])
    doAssert g["rows"][0][gc.find("rcvPoint")].getFloat == Receiver.point and
      g["rows"][5][gc.find("rcvPoint")].getFloat == Receiver.point
    doAssert g["file"]["receiverGather"].getBool and "receiver gather" in $g["notes"]
    doAssert not g["positionCheck"]["done"].getBool and
      "receiver gather" in g["positionCheck"]["why"].getStr, $g["positionCheck"]
    st.shutdown()

  block offsetsInOneUnit:
    let (m, f, u, none) = (suMetres, suFeet, suUsFeet, suNotGiven)
    func fill(n: int; x: SurveyUnit): seq[SurveyUnit] = newSeqWith(n, x)
    func no(n: int): seq[bool] = newSeq[bool](n)
    # a metres project and 40 feet files: all 40 converted, exactly
    var p = unitPlan(fill(40, f), no(40), m)
    doAssert p.unit == m and p.factor.allIt(abs(it - 0.3048) < 1e-12), $p.factor[0]
    # the same and one file that names no unit: the 40 converted, the one left out
    p = unitPlan(fill(40, f) & @[none], no(41), m)
    doAssert p.factor[0 ..< 40].allIt(abs(it - 0.3048) < 1e-12) and p.factor[40] == 0.0
    # a file that names no unit beside files that all name the gather's: kept as it is
    p = unitPlan(fill(5, m) & @[none], no(6), m)
    doAssert p.factor == @[1.0, 1.0, 1.0, 1.0, 1.0, 1.0], $p.factor
    # no project unit: 40 feet and 10 metres, all named: the gather is in feet, the metres
    # converted, none left out
    p = unitPlan(fill(40, f) & fill(10, m), no(50), none)
    doAssert p.unit == f and p.factor[0 ..< 40].allIt(it == 1.0) and
      p.factor[40 ..< 50].allIt(abs(it - 1 / 0.3048) < 1e-12) and p.factor.allIt(it > 0)
    # no unit anywhere: taken as they are, the unit not known
    p = unitPlan(fill(3, none), no(3), none)
    doAssert p.unit == none and p.factor == @[1.0, 1.0, 1.0]
    # no project unit: a file that names none beside files that all name the gather's is taken
    # as it is; beside files that name two units it gets no pick
    p = unitPlan(@[f, none], no(2), none)
    doAssert p.unit == f and p.factor == @[1.0, 1.0], $p.factor
    p = unitPlan(@[f, f, m, none], no(4), none)
    doAssert p.unit == f and p.factor[0 .. 1] == @[1.0, 1.0] and
      abs(p.factor[2] - 1 / 0.3048) < 1e-12 and p.factor[3] == 0.0, $p.factor
    # the survey's distances are the project's and never changed
    p = unitPlan(@[f, f], @[true, false], m)
    doAssert p.factor[0] == 1.0 and abs(p.factor[1] - 0.3048) < 1e-12, $p.factor
    # US survey feet are not international feet: metres and feet convert by their own factors
    p = unitPlan(@[m, f, u], no(3), u)
    doAssert p.unit == u and abs(p.factor[0] - 3937.0 / 1200.0) < 1e-12 and
      abs(p.factor[1] - 0.3048 * 3937.0 / 1200.0) < 1e-12 and p.factor[2] == 1.0, $p.factor
    doAssert abs(p.factor[1] - 1.0) > 1e-7 and abs(p.factor[1] - 1.0) < 1e-5,
      "feet are not US survey feet: " & $p.factor[1]
    # offsets that are a distance of angles are no length: left out, whatever the unit
    p = unitPlan(@[m, none, m], no(3), m, @[false, true, false])
    doAssert p.factor == @[1.0, 0.0, 1.0], $p.factor
    p = unitPlan(@[none, none], no(2), none, @[true, false])
    doAssert p.factor == @[0.0, 1.0], $p.factor

  block theUnitOfAnOffsetParseSegDerivedIsTheCoordinates:
    var k = shotKeys(0)
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (0.0, 0.0, 300.0, 400.0)
    k.offset = 123.0 # a header's own offset: the measurement system's unit
    let feet = FileCrs(units: cuMeters, measurement: 2)
    doAssert offsetUnitOfTrace(feet, k) == (suFeet, false)
    k.offset = 500.0 # the distance between the coordinates: theirs, whatever the headers say
    doAssert offsetUnitOfTrace(feet, k) == (suMetres, false)
    doAssert offsetUnitOfTrace(FileCrs(units: cuFeet, measurement: 1), k) == (suFeet, false)
    # coordinates that are angles: the distance is no length
    for angles in [cuArcSeconds, cuDegrees, cuDms]:
      doAssert offsetUnitOfTrace(FileCrs(units: angles, measurement: 1), k).angular
    k.offset = 123.0
    doAssert offsetUnitOfTrace(FileCrs(units: cuDegrees, measurement: 1), k) == (suMetres, false)

  block tracesLeftOutForTheirUnitHaveNoPickAndSayWhy:
    var st = initAppState()
    var shots: seq[PlacedShot] = @[]
    for j in shownOrder(): shots.add (shotKeys(j), arrivalMs(offsetOf(j)))
    st.showGather(gatherSessionOf(shots, unitOff = @[3, 9]))
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    st.overlayOn
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    let b = st.firstBreaks[0]
    doAssert b.skipped[3] == srUnit and b.skipped[9] == srUnit and b.pickOf(3).isNaN and
      b.modelOf(9).isNaN and b.picked == Traces - 2, "picked " & $b.picked
    let t = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: 100)))
    doAssert t["summary"]["skipped"]["otherUnit"].getInt == 2, $t["summary"]["skipped"]
    doAssert "another unit" in t["rows"][3][toSeq(t["columns"]).mapIt(it.getStr).find(
      "why")].getStr
    st.shutdown()

  block twoPanelsOnOneGatherShareOneJobAndARuleAfterTheGatherKillsTraces:
    var st = initAppState()
    st.showGather(gatherSession(shownOrder()))
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let second = st.addPanel()
    st.showReplacing(st.findPanel(second), st.sessions[0].id, 0)
    doAssert st.settle(st.panel(second).laidOut and st.jobs.active.len == 0)
    st.overlayOn
    var d = st.panel(second).layers[0].display
    d.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: second, display: d)
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    doAssert st.shownBreaks(0).receiverGather and
      st.shownBreaks(st.findPanel(second)).receiverGather and st.firstBreaks.len == 1,
      "the second panel made its own result"
    # a trace rule made after the gather: it kills the shots from the 25th's time on, in this
    # receiver's traces, and the picks follow it
    let from24 = shotTime(24)
    st.apply Command(kind: ckTraceRule, ruleLine: Receiver.line, rulePoint: Receiver.point,
      ruleIndex: int(shotKeys(0).rcvIndex), ruleComponent: int(shotKeys(0).component),
      ruleKind: rkKilled, ruleOn: true, ruleFrom: from24)
    doAssert st.settle(st.jobs.active.len == 0 and st.firstBreaks.len >= 1 and
      st.firstBreaks[^1].state == bkDone and st.firstBreaks[^1].key.killed.len > 0 and
      st.breaksIndex(0) >= 0 and st.shownBreaks(0).state == bkDone and
      st.shownBreaks(0).key.killed.len > 0)
    let order = shownOrder()
    let b = st.shownBreaks(0)
    for i, shot in order:
      doAssert b.pickOf(i).isNaN == (shot >= 24), "shot " & $shot & " killed by the rule: " &
        $b.pickOf(i)
    st.shutdown()

  block theRecordsChecksRunOnAGather:
    # the noisy-trace filters read the picks the overlay makes: their job takes the gather
    # through the same reading, finds them itself when none are there, and ends
    var st = initAppState()
    st.showGather(gatherSession(shownOrder()))
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    var settings = st.settings
    settings.map.filters = {mfNoisy, mfWeak}
    st.apply Command(kind: ckSettings, settings: settings)
    doAssert st.settle(st.jobs.active.len == 0 and st.recordQc.noise.ready),
      "the record's check did not end"
    doAssert st.firstBreaks.len == 1 and st.firstBreaks[0].receiverGather and
      st.firstBreaks[0].state == bkDone, "the check's picks are not the gather's"
    st.shutdown()

  block aDerivedFileWithoutListenSamples:
    # a derived session with neither a gather nor a correlated view
    var w = openSeismicWriterBytes(SegyOutputOptions(traceSorting: 1), "raw.sgy")
    w.writeTrace(shotKeys(0), shotSamples(0))
    var bytes = w.finishBytes()
    let size = int64(bytes.len)
    var plain = newSession("raw.sgy", openSeismicBytes(move bytes, "raw.sgy", keys = true), size)
    plain.asDerived()
    doAssert plain.derived and not plain.gathered and not plain.findsFirstBreaks
    doAssert gatherSession(offsetOrder()).findsFirstBreaks
    doAssert plain.origin.len > 0

  echo "trgbreaks: ok"

when isMainModule:
  main()
