## The first breaks of a receiver gather made by the real gather job (`core/receivergather`),
## with the map fixture's survey joined to the shot files: eight shots, each file with a wavelet
## at its own time on channel 5, which the survey's X file places at receiver 100/105; one file
## has shorter traces (padded with zeros), one starts 20 ms later (shifted onto the gather's
## axis).
##
## - The picks are at the wavelets' times (within the picker's tolerance), the later start's
##   one 20 ms later on the gather's axis; the offsets are the survey's positions (`bsSurvey`,
##   every trace's from them), as the join marked them on the gather's traces.
## - The gather's offsets are the survey's: its header names the survey's unit when the project
##   has one (metres here), so the overlay and the geometry table name the same unit.
##   After the joined file closed, reading only the current survey lost all eight offsets'
##   attribution to the survey.
##
## Seen to fail: with the join's marks not carried to the gather, "the offsets are not the
## survey's"; with the gather's measurement system left at 0, "the units differ".

import std/[json, os, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[firstbreaks, join, receivergather, session]
import viewSEG/core/state {.all.}
from viewSEG/core/reads/panels import surveyLengthUnit
import viewSEG/remote/agenttables
import utils/[fixtures, waiting]

const Shots = 8

func onsetMs(record: int): float64 = 60.0 + 40.0 * float64(record - 1)

proc shotFile(path: string; record: int64; samples = 600; t0Ms = 0.0) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. 30:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    k.srcPoint = 1000.0 + float64(record)
    k.time = 1_700_000_000.0 + float64(record * 60)
    (k.intervalUs, k.status, k.t0Ms) = (2000.0, tsLive, t0Ms)
    var buf = newSeq[float32](samples)
    if ch == 5: buf.addRicker(2.0, onsetMs(int(record)) + 25, 30, 1.0)
    buf.addNoise(0.03, record * 100 + ch)
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

proc main*() =
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    for record in 1 .. Shots:
      shotFile(dir / ("shot" & $record & ".sgy"), record,
        samples = (if record == 7: 400 else: 600), t0Ms = (if record == 8: 20.0 else: 0.0))
    let sps = fx.mapSps
    let xps = fx.mapXps
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: dir / "shot1.sgy")
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
      JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
      JoinFile(path: xps, kind: jkSps)], joinUnits: JoinUnits(surveyFromHeaders: true))
    doAssert st.settle(st.joinReport.serial > before and not st.importing)
    st.apply Command(kind: ckBrowse, paths: @[dir])
    doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
    doAssert st.surveyLengthUnit == suMetres, "join unit " & $st.surveyLengthUnit
    st.apply Command(kind: ckReceiverGather, gatherLine: 100.0, gatherPoint: 105.0,
      gatherComponent: 0, gatherFamily: sfSegy)
    doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
      st.sessions[0].gathered), "no gather came"
    let s = st.sessions[0]
    doAssert s.len == Shots, $s.len
    doAssert offsetUnitOf(s.crs) == suMetres, "gather unit " & $offsetUnitOf(s.crs)
    doAssert st.surveyLengthUnit == suNotGiven
    var d = st.panel(MainPanel).layers[0].display
    d.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    let b = st.shownBreaks(0)
    doAssert b.receiverGather and b.source == bsSurvey and b.fromPositions == Shots and
      b.withOffset == Shots, "the offsets are not the survey's: " & $b.source & " " &
      $b.fromPositions & " of " & $b.withOffset
    doAssert b.picked == Shots, "picked " & $b.picked
    for t in 0 ..< Shots:
      let record = parseInt(s.gatherSource(t).extractFilename[4 ..< 5])
      let want = onsetMs(record) + (if record == 8: 20.0 else: 0.0)
      doAssert abs(b.pickOf(t) - want) <= 12, "record " & $record & ": pick " & $b.pickOf(t) &
        ", the wavelet begins at " & $want
    let table = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: 20)))
    doAssert table["unit"]["offset"].getStr == $st.breakOffsetUnit(0, b) and
      table["unit"]["offset"].getStr == $st.offsetUnitInForce(0), "the units differ: " & $table["unit"]
    let g = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 20)))
    doAssert g["unit"]["offset"].getStr == table["unit"]["offset"].getStr, $g["unit"]
    st.shutdown()

when isMainModule:
  main()
  echo "trgjob: ok"
