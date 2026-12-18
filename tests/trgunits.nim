## The offsets' unit of a receiver gather made by the real gather job, with a project whose
## survey (receivers and X records, no source file: the source positions are not known, so the
## offsets are the shot files' headers') is in metres: 24 shot files at one receiver, 21 of them
## with their header offsets in feet (measurement system 2), 2 in metres, one whose file names
## no unit.
##
## - The feet offsets are converted exactly (the fitted velocity is the metres one, 2500 m/s,
##   not 2500 of anything else), the gather's header names metres, and both tables name the same
##   unit.
## - The file that names no unit, beside files that name another, gets no pick, with its reason
##   (`srUnit`), and Messages says so; the others are all picked.
##
## Seen to fail: with no conversion, the velocity is 3.3 times too high ("the velocity is not
## the metres one"); with the unnamed file taken as it is, "the unnamed file got a pick".

## Without a records home the project import never completed.

import std/[json, math, os, strutils]
import parseSEG
import processSEG/synth
import viewSEG/core/[firstbreaks, join, receivergather, session]
import viewSEG/core/state {.all.}
from viewSEG/core/reads/panels import surveyLengthUnit
import viewSEG/remote/agenttables
import utils/[breakfiles, fixtures, waiting]

const
  Shots = 24
  NoUnit = 7       ## the shot whose file names no unit
  Metres = [3, 11] ## shots whose files say metres

func metresOf(shot: int): float64 = 100.0 + 90.0 * float64(shot)

proc shotFile(path: string; shot: int; system: int16) =
  ## One trace, the receiver's (channel 1): its first break is the half space's at the true
  ## distance in metres; the header offset is that distance in the file's unit.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: system))
  var k = initTraceKeys()
  k.record = float64(shot + 1)
  k.channel = 1.0
  k.time = 1_700_000_000.0 + 60.0 * float64(shot)
  (k.intervalUs, k.status) = (2000.0, tsLive)
  k.offset = if system == 2: round(metresOf(shot) / 0.3048) else: round(metresOf(shot) * 3.2808)
  if system == 1: k.offset = metresOf(shot)
  var buf = newSeq[float32](breakfiles.Samples)
  buf.addRicker(2.0, arrivalMs(metresOf(shot)) + 25, 30, 1.0)
  buf.addNoise(0.03, int64(shot + 1))
  w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

proc xFile(path: string) =
  ## An X file: field record `shot + 1` has its one channel at receiver 100/105.
  var x = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
    data: "SPS 2.1;")])
  for shot in 0 ..< Shots:
    x.relations.add SpsRelation(fieldRecord: int64(shot + 1), recordIncrement: 1,
      instrumentCode: '1', srcLine: 1.0, srcPoint: 1001.0 + float64(shot), srcIndex: 1,
      fromChannel: 1, toChannel: 1, channelIncrement: 1, rcvLine: 100.0, fromReceiver: 105.0,
      toReceiver: 105.0, rcvIndex: 1)
  doAssert writeSps(x, path).len == 0

proc main*() =
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    for shot in 0 ..< Shots:
      let system = if shot == NoUnit: 0'i16 elif shot in Metres: 1'i16 else: 2'i16
      shotFile(dir / ("shot" & align($shot, 2, '0') & ".sgy"), shot, system)
    let xps = fx.dir / "one.x"
    xFile(xps)
    let sps = fx.mapSps
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: dir / "shot00.sgy")
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Units", dataFolders: @[dir])
    doAssert st.settle(st.inProject and st.projectOpening.len == 0)
    let before = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
      JoinFile(path: sps.r, kind: jkSps), JoinFile(path: xps, kind: jkSps)],
      joinUnits: JoinUnits(survey: suMetres, file: suMetres))
    doAssert st.settle(st.joinReport.serial > before and not st.importing)
    # The database also holds the O file generated from the X records.
    doAssert st.settle(st.project.survey == srLoaded and st.project.surveyHeld and
      st.project.doc.survey.len == 3 and st.jobs.active.len == 0)
    st.apply Command(kind: ckBrowse, paths: @[dir])
    doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
    doAssert st.surveyLengthUnit == suMetres, "the project has no unit"
    st.apply Command(kind: ckReceiverGather, gatherLine: 100.0, gatherPoint: 105.0,
      gatherComponent: 0, gatherFamily: sfSegy)
    doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1 and
      st.sessions[0].gathered), "no gather came"
    let s = st.sessions[0]
    var said = ""
    for e in st.log:
      if e.text.startsWith("Gathered"): said = e.text
    doAssert s.len == Shots, $s.len
    doAssert offsetUnitOf(s.crs) == suMetres, "the gather's header names " & $offsetUnitOf(s.crs)
    doAssert "converted to metres" in said and "gets no pick" in said, said
    var d = st.panel(MainPanel).layers[0].display
    d.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
      st.jobs.active.len == 0)
    let b = st.shownBreaks(0)
    doAssert b.receiverGather and b.hasModel and b.source == bsFile, "no model: " & b.modelNote
    doAssert abs(b.fit.v1 - 2500.0) <= 250.0, "the velocity is not the metres one: " & $b.fit.v1
    var unnamed = -1
    for t in 0 ..< Shots:
      if b.skipped[t] == srUnit: unnamed = t
    doAssert unnamed >= 0 and s.gatherSource(unnamed).endsWith("shot07.sgy") and
      b.pickOf(unnamed).isNaN, "the unnamed file got a pick"
    doAssert b.picked == Shots - 1, "picked " & $b.picked
    let t = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: 30)))
    doAssert t["summary"]["skipped"]["otherUnit"].getInt == 1
    doAssert t["unit"]["offset"].getStr == $suMetres and
      st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 3)))["unit"][
          "offset"].getStr ==
      $suMetres, $t["unit"]
    st.shutdown()

when isMainModule:
  main()
  echo "trgunits: ok"
