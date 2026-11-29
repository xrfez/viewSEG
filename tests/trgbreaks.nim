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
## - A correlated view (derived, not a gather) still finds no first breaks.
##
## Seen to fail: with the neighbours taken along the receiver's stations (the shot's rule), the
## shown order changed the flags ("the order changed the neighbours"); with the interval taken
## from the first trace, "the odd first trace set the interval"; with the job not allowed for a
## gather, "the overlay's job was not made"; with the gather flag not passed on, "not marked as
## a receiver gather"; with the source file left out of the rows, "sourceFile"; with the
## session's key reused, "the old result stayed".

import std/[json, math, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[breakmodel, firstbreakjobs, firstbreaks, inbox, jobs, session, mapkinds]
import viewSEG/core/state {.all.}
import viewSEG/remote/agenttables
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
      doAssert g.geometry.azimuth.allIt(it.isNaN), "a gather's traces have no one source"
    doAssert b.flagged[shuffled.find(20)] and b.flagged[shuffled.find(33)]

  block aTraceOfAnotherIntervalIsLeftOutWhicheverComesFirst:
    for first in [0, 7]: # the odd trace is the first of the gather, then a later one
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
      doAssert rows[i][col("sourceFile")].getStr == shotName(shot), "sourceFile"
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
    doAssert shotName(20) in names, $names
    let g = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 100)))
    doAssert g["available"].getBool, $g
    let gc = toSeq(g["columns"]).mapIt(it.getStr)
    doAssert g["rows"][0][gc.find("sourceFile")].getStr == shotName(order[0])
    doAssert g["rows"][0][gc.find("rcvPoint")].getFloat == Receiver.point and
      g["rows"][5][gc.find("rcvPoint")].getFloat == Receiver.point
    doAssert g["file"]["receiverGather"].getBool and "receiver gather" in $g["notes"]
    doAssert not g["positionCheck"]["done"].getBool and
      "receiver gather" in g["positionCheck"]["why"].getStr, $g["positionCheck"]
    st.shutdown()

  block aCorrelatedViewStillFindsNoFirstBreaks:
    # a session derived from a file on disk (the correlated view's kind) that is not a gather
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
