## The spread planned for a shot (the map's template box) in `core`, without
## a window, on `mapSps`'s spread:
##
## - with its X file loaded, the record shown (found by its source station,
##   as processSEG's `recordCompleteness` finds it) plans its 30 receivers,
##   and the box is their bounds; a source of the other line plans the other
##   ten points of each line; a station no X record names plans nothing;
## - with its O file loaded, a receiver gather plans the 8 sources whose X
##   records list it; with the X file alone, a receiver gather shown has the
##   O records made from the X records on a job, and the same spread;
## - with no relation file, and the template box on, the X records are
##   generated from the template on a job (said to be generated): the box of
##   the record shown is the bounds of the receivers processSEG's
##   `generateRelations` gives that shot with the same template; a new
##   template makes them again; the box off, or a relation file loaded,
##   drops what was made;
## - the box of a patch turned off north lies along its lines;
## - the record's X record is the one the map's filters' check finds
##   (`recordCompleteness`, with the record match the user chose: by
##   default, by source station, by FFID), the source found at its place:
##   the box and the filter "missing from the template" name one record.
##
## The shots are SEG-Y files with coordinates and no stations (SEG-Y keeps
## none without a header layout), so their source is the S file's station
## at its place; their FFIDs are not their X records' numbers.
##
## Seen to fail: with the X record found by the FFID alone (the source
## station passed by), "the record shown" found X record -1; with the
## template's lines and channels swapped in the job, "generated from the
## template" found 6 stations planned, not 8; with the check given the
## record's keys as they are (no station at its place), "the record shown:
## -1" (the box follows the check, which then finds no X record). With the
## box's runs taken by the X number alone, a number two sources share
## (`sharedXNumber`) gave the shot both sources' receivers, 4 not 2 (D446). With the
## always-on marks taken by the X number alone, a gather placed at source 22 marked
## 101 and 102 too (`placedSourceMarks`). With the first record of a source listed twice
## taken alone, `sharedXNumber` planned 2 stations, not 4, and `placedSourceMarks` marked
## 111 and 112 only.
## With the spreads reread's bare format check, `readingChoices` refused forced.stations
## after the map had loaded it as receivers. Dropping the chosen columns lost the
## source's spread. Dropping the header count added a source. Dropping the held layer's
## choices made spread planning fail after project import. Clearing the restored layers'
## choices only on reopen lost the planned spread. Comparing spread inputs without choices
## kept the old spread on project reimport. Skipping the second reading lost the new columns
## on reimport. With processSEG's NaN for no agreements let through, `noAgreements`
## failed; with 2 deviations for processSEG's 3, `unlikeRecords` said "under 0.25".

import std/[algorithm, assertions, math, options, os, strutils, times]
import parseSEG
import processSEG/survey/patch
from processSEG/qc/record import rmFieldRecord, rmSourceStation
import viewSEG/core/[spread, state]
from viewSEG/core/spread {.all.} import unlikeLimit
from viewSEG/core/app/surveyrequest import SpsChoices, initSpsChoices
import utils/[fixtures, waiting]

func near(a, b: float64): bool = abs(a - b) <= 1e-6 * max(1.0, abs(b))

proc boundsOf(b: SpreadBox): Bounds =
  result = Bounds()
  for c in b.corners: result.incl(c.x, c.y)

proc planned(lines: openArray[int]; first, count: int): Bounds =
  ## The bounds of `mapSps`'s receivers `first` .. `first + count - 1` of
  ## receiver lines `lines` (0-based).
  result = Bounds()
  for l in lines:
    for k in first ..< first + count:
      let (x, y) = mapRcv(l, k)
      result.incl(x, y)

proc same(a, b: Bounds): bool =
  near(a.minX, b.minX) and near(a.maxX, b.maxX) and near(a.minY, b.minY) and
    near(a.maxY, b.maxY)

proc loaded(st: var AppState; paths: varargs[string]): bool =
  st.apply Command(kind: ckLoadSurvey, paths: @paths)
  st.settle(st.jobs.active.len == 0 and st.survey.layers.len >= paths.len)

proc show(st: var AppState; path: string): bool =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  st.settle(st.sessions.len > 0 and st.sessions[^1].path == path.expandFilename and
    st.survey.findTraces(st.sessions[^1].id) >= 0 and st.jobs.active.len == 0)

proc boxOn(st: var AppState; filters: set[MapFilter] = {}) =
  var set = st.settings
  set.map.templateBox = true
  set.map.filters = filters
  st.apply Command(kind: ckSettings, settings: set)

proc checked(st: var AppState): bool =
  ## The record shown checked (the box's record found).
  st.settle(st.recordQc.job == NoJob and st.jobs.active.len == 0)

proc sourcePoint(st: AppState; line, k: int): PointRef =
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i]
    if l.origin == loSurveyFile:
      let p = l.stationPoint(prSource, Station(line: MapSrcLines[line], point: 1001 +
        float64(k), index: 1))
      if p >= 0: return PointRef(layer: l.id, role: prSource, point: p)
  doAssert false, "no source " & $line & "/" & $k

proc receiverPoint(st: AppState; line, k: int): PointRef =
  for i in 0 ..< st.survey.layers.len:
    template l: untyped = st.survey.layers[i]
    if l.origin == loSurveyFile:
      let p = l.stationPoint(prReceiver, Station(line: MapRcvLines[line], point: 101 +
        float64(k), index: 1))
      if p >= 0: return PointRef(layer: l.id, role: prReceiver, point: p)
  doAssert false, "no receiver " & $line & "/" & $k

proc compared(shifts: openArray[int]):
    tuple[sentence: string; differing: seq[int64]] =
  ## The check of an X file with one record a source of `mapSps`, record `n`
  ## (from 0) listing its planned receivers `shifts[n]` points further on: what
  ## it says, and the records reported.
  withFixtures fx:
    let sps = fx.mapSps()
    var x = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
      data: "SPS 2.1;")])
    for n, shift in shifts:
      let (i, k) = (n div MapSrcPoints, n mod MapSrcPoints)
      let first = 101 + float64(mapPlannedFirst(i) + shift)
      for j, rl in MapRcvLines:
        x.relations.add SpsRelation(fieldRecord: mapRecord(i, k), recordIncrement: 1,
          instrumentCode: '1', srcLine: MapSrcLines[i], srcPoint: 1001 + float64(k),
          srcIndex: 1, fromChannel: int64(1 + j * MapPlanned),
          toChannel: int64((j + 1) * MapPlanned), channelIncrement: 1, rcvLine: rl,
          fromReceiver: first, toReceiver: first + float64(MapPlanned - 1), rcvIndex: 1)
    let path = fx.dir / "shifted.x"
    let log = writeSps(x, path)
    doAssert log.len == 0, $log
    var st = initAppState()
    doAssert st.loaded(sps.s, sps.r, path)
    st.boxOn({mfSpreadDiffers})
    doAssert st.settle(st.spreads.job == NoJob and st.spreads.words.len > 0)
    doAssert st.spreads.words.len == 1, $st.spreads.words
    result.sentence = st.spreads.words[0]
    for d in st.spreads.differing: result.differing.add d.record

proc main*() =

  block noAgreements:
    # No X file gives an empty list past the template's check, so asked directly.
    doAssert formatFloat(unlikeLimit([]), ffDecimal, 2) == "0.00"

  block unlikeRecords:
    const Sentence = " X records list receivers that agree with their template " &
      "(3 lines × 10 stations, as the records give it) far less than the survey's " &
      "typically do (a Jaccard index under "
    # Agreements spread wide (the template is clipped at the survey's edges), so
    # the median absolute deviation is not 0; two records fall under the limit.
    let few = compared([9, 9, 6, 2, 2, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0])
    doAssert few.sentence == "2 of 16" & Sentence & "0.10; the median 0.56).", few.sentence
    doAssert few.differing == @[mapRecord(0, 0), mapRecord(0, 1)], $few.differing
    let alike = compared([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    doAssert alike.sentence == "0 of 16" & Sentence & "0.67; the median 0.67).", alike.sentence
    let one = compared([0])
    doAssert one.sentence == "0 of 1" & Sentence & "0.67; the median 0.67).", one.sentence

  block readingChoices:
    type Door {.pure.} = enum
      Project = "project"
      MapOnly = "map only"
      DirectJoin = "direct join"
    for door in Door:
      withFixtures fx:
        let sps = fx.mapSps()
        let receivers = fx.dir / "forced.stations"
        var cards = "Survey title\n"
        for line in lines(sps.r):
          if line.startsWith('R'):
            var card = line
            card[0] = 'A'
            cards.add card & "\n"
        writeFile(receivers, cards)
        var columns = specPointColumns(sps21)
        columns[pfLine] = specPointColumns(sps21)[pfPoint]
        columns[pfPoint] = specPointColumns(sps21)[pfLine]
        let sources = fx.dir / "chosen.s"
        cards.setLen 0
        for line in lines(sps.s):
          if line.startsWith('S'): cards.add line & "\n"
        writeFile(sources, cards)
        let s = initSpsChoices(revision = sps21, pointColumns = some(columns), headerLines = 1)
        let r = initSpsChoices(revision = sps21, headerLines = 1, readAs = sraReceivers)
        var st = initAppState()
        defer: st.shutdown()
        st.rememberFilesIn(fx.dir / "config")
        var session = NoSession
        if door == DirectJoin:
          doAssert st.show(fx.mapShotSegy(0, 2))
          session = st.sessions[0].id
        if door == Project:
          st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
          doAssert st.settle(st.inProject and st.jobs.active.len == 0)
        st.apply Command(kind: ckJoin, joinFile: session, joinUnits: JoinUnits(survey: suMetres),
          joinFiles: @[JoinFile(path: sources, kind: jkSps, choices: some(s)),
            JoinFile(path: receivers, kind: jkSps, choices: some(r))])
        doAssert st.settle(st.joinReport.serial > 0 and not st.importing and st.jobs.active.len == 0)
        let layer = st.survey.findFile(sources)
        doAssert layer >= 0 and st.survey.findFile(receivers) >= 0, $st.joinReport.words
        let source = Station(line: 1003, point: MapSrcLines[0], index: 1)
        let i = st.survey.layers[layer].stationPoint(prSource, source)
        doAssert i >= 0, "the map did not use the chosen columns"
        let point = PointRef(layer: st.survey.layers[layer].id, role: prSource, point: i)
        var settings = st.settings
        settings.map.templateBox = true
        settings.map.spreadTemplate = TemplateSpec(shape: tsPatch, lines: 2, channels: 4)
        st.apply Command(kind: ckSettings, settings: settings)
        doAssert st.settle(st.spreads.job == NoJob)
        doAssert not st.spreads.relations.isNil, $door & ": " & st.spreads.words.join(" ")
        doAssert st.spreadAt(point).stations == 8, $door & ": spread did not use the chosen columns"
        var records = 0
        for _ in st.spreads.relations[].records: inc records
        doAssert records == MapSrcLines.len * MapSrcPoints - 1,
          $door & ": the fixed header row was read as a source"
        if door == Project:
          doAssert st.shutdown()
          st = initAppState()
          st.rememberFilesIn(fx.dir / "config")
          st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "Project")
          doAssert st.settle(st.inProject and st.project.survey == srLoaded and
            st.jobs.active.len == 0)
          let restored = st.survey.findFile(sources)
          doAssert restored >= 0, "reopen lost the source file"
          let station = st.survey.layers[restored].stationPoint(prSource, source)
          doAssert station >= 0, "reopen lost the source"
          st.apply Command(kind: ckSettings, settings: settings)
          doAssert st.settle(st.spreads.job == NoJob)
          let restoredPoint = PointRef(layer: st.survey.layers[restored].id, role: prSource,
            point: station)
          doAssert st.spreadAt(restoredPoint).stations == 8,
            "reopen lost the planned spread: " & st.spreads.words.join(" ")
          doAssert st.survey.layers[restored].spsChoices == s, "reopen lost the source columns"
        if door in {MapOnly, Project}:
          # The project needs explicit choices to replace the saved columns.
          let standard = initSpsChoices(sps21, pointColumns = some(specPointColumns(sps21)),
            headerLines = 1)
          let shown = st.joinReport.serial
          if door == Project:
            # Overwrite both files so only the source columns change. Merge would keep
            # the old stations in another layer and force a rerun even without choices.
            st.apply Command(kind: ckJoin, overwrite: true,
              joinFiles: @[JoinFile(path: sources, kind: jkSps, choices: some(standard)),
                JoinFile(path: receivers, kind: jkSps, choices: some(r))])
          else:
            st.apply Command(kind: ckJoin, joinFiles: @[JoinFile(path: sources, kind: jkSps)])
          doAssert st.settle(st.joinReport.serial > shown and not st.importing and
            st.jobs.active.len == 0)
          doAssert st.joinReport.outcome == joMapOnly, $st.joinReport.words
          let pointAfter = st.sourcePoint(0, 2)
          if door == Project:
            let changed = st.survey.find(pointAfter.layer)
            doAssert st.survey.layers[changed].spsChoices == standard,
              "project reimport lost the new source columns"
          doAssert st.spreadAt(pointAfter).stations == 8,
            $door & ": changing the choices without changing the file left an old spread"

  block sharedXNumber:
    # X7 at source 11 calls 101-102, X7 at source 22 calls 111-112, and X8 lists source
    # 22 again with 121-122. The plan of 22 is both its spreads and nothing of 11; the
    # shot checked as record 7 has that record's.
    var made = new SurveyGeometry
    made[] = initSurveyGeometry()
    var xs: seq[SpsRelation] = @[]
    for (rec, src, first) in [(7, 11.0, 101.0), (7, 22.0, 111.0), (8, 22.0, 121.0)]:
      xs.add SpsRelation(recordType: 'X', fieldRecord: rec, srcLine: 1, srcPoint: src,
        srcIndex: 1, fromChannel: 1, toChannel: 2, channelIncrement: 1, rcvLine: 10,
        fromReceiver: first, toReceiver: first + 1, rcvIndex: 1)
    made[].addSps(SpsFile(relations: xs), rdSource)
    let source = stationKey(1, 22, 1)
    let hover = Survey().plannedSpread(made, rdSource, source)
    doAssert hover.record == 7 and hover.stations == 4, $hover.stations
    let shown = Survey().checkedSpread(made, rdSource, [7'i64], source)
    doAssert shown.stations == 2, $shown.stations

  block placedSourceMarks:
    # Headers name no station. X7 at source 11 calls 101-102, X7 at source 22
    # calls 111-112, and X8 lists source 22 again with 121-122. A gather placed at 22
    # marks every receiver listed for 22 and none of 11's (D446).
    var xs: seq[SpsRelation] = @[]
    for (rec, src, first) in [(7, 11.0, 101.0), (7, 22.0, 111.0), (8, 22.0, 121.0)]:
      xs.add SpsRelation(recordType: 'X', fieldRecord: rec, srcLine: 1, srcPoint: src,
        srcIndex: 1, fromChannel: 1, toChannel: 2, channelIncrement: 1, rcvLine: 10,
        fromReceiver: first, toReceiver: first + 1, rcvIndex: 1)
    var file = initSurveyFileBuilder("shared.x", fkSpsRelation, 1, fromUnix(0))
    var sps = SpsFile(relations: xs)
    file.addRelations(sps)
    for (point, y) in [(101.0, 1.0), (102.0, 2.0), (111.0, 3.0), (112.0, 4.0), (121.0, 5.0),
        (122.0, 6.0)]:
      file.addPoint(prReceiver, 10, point, 1, 10, y, 0)
    var k = initTraceKeys()
    k.status = tsLive
    var traces = initTraceLayerBuilder("shot.sgy", fkSegy, SessionId(1), 0, 1, 1)
    traces.add([k])
    var survey = Survey()
    discard survey.add(traces.finish())
    discard survey.add(file.finish())
    let marked = survey.recordPoints(0, 0 .. 0, rdSource, stationKey(1, 22, 1), true)
    var got: seq[float64] = @[]
    for p in marked:
      if p.role == prReceiver:
        let i = survey.find(p.layer)
        got.add survey.layers[i].points[p.role].station[p.point].point
    got.sort()
    doAssert got == @[111.0, 112.0, 121.0, 122.0], "a gather placed at 22 marks " & $got

  block listed:
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      doAssert st.loaded(sps.s, sps.r, fx.mapXps)
      st.boxOn()
      # A shot whose FFID is not its X record's number: found by its source
      # station (the S file's at its place: its headers name none).
      doAssert st.show(fx.mapShotSegy(0, 2)) and st.checked
      var s = st.shownSpread
      doAssert s.domain == rdSource and s.record == mapRecord(0, 2), "the record shown: " &
        $s.record
      doAssert s.byPlace
      doAssert s.stations == 3 * MapPlanned and s.places.len == 30 and s.unplaced == 0
      doAssert not s.generated and s.source == "map.x"
      doAssert s.box.shown and same(boundsOf(s.box), planned([0, 1, 2], 0, MapPlanned)),
        $boundsOf(s.box)
      # a source of the other line, under the pointer
      s = st.spreadAt(st.sourcePoint(1, 3))
      doAssert s.record == mapRecord(1, 3) and same(boundsOf(s.box), planned([0, 1, 2],
        mapPlannedFirst(1), MapPlanned)), $boundsOf(s.box)
      # a receiver plans nothing in a shot record's domain
      doAssert st.spreadAt(st.receiverPoint(0, 3)).record == -1
      doAssert st.spreads.job == NoJob and st.spreads.relations.isNil, "nothing to make"
      doAssert st.spreads.job == NoJob, "no job with X records loaded"

  block oneRecordForBoxAndFilters:
    # A SEG-Y record without stations: the box and the filters' check name
    # the same X record, found by the source at the record's place.
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      doAssert st.loaded(sps.s, sps.r, fx.mapXps)
      st.boxOn({mfMissing})
      doAssert st.show(fx.mapShotSegy(1, 3)) and st.checked
      let want = mapRecord(1, 3)
      let hits = st.filterHits[mfMissing]
      doAssert hits.state == fsDone, "the filters name no X record: " & hits.note
      doAssert ("X record " & $want & " plans") in hits.note, hits.note
      doAssert st.shownSpread.record == want, $st.shownSpread.record
      # (the FFIDs are not the X records': a record number finds none)

  block receiverGathers:
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      st.boxOn()
      doAssert st.loaded(sps.s, sps.r, fx.mapXps)
      doAssert st.show(fx.mapReceiverSegy(1, 4))
      doAssert st.shownDomain == rdReceiver, "a receiver gather"
      # The O records made from the X records, on a job: the one derivation the Records
      # window reads too (not a second one of the spreads' own).
      doAssert st.settle(st.jobs.active.len == 0 and not st.derivedReceivers.isNil)
      doAssert st.spreads.relations.isNil and st.madeRelations(rdReceiver) == st.derivedReceivers
      doAssert st.checked
      var s = st.shownSpread
      doAssert s.domain == rdReceiver and s.generated and s.stations == MapSrcPoints,
        "made from the X records: " & $s.stations
      var want = Bounds()
      for k in 0 ..< MapSrcPoints:
        let (x, y) = mapSrc(0, k)
        want.incl(x, y)
      doAssert same(boundsOf(s.box), want), $boundsOf(s.box) & " " & $want
      doAssert st.spreads.words.len == 1, $st.spreads.words
      # A receiver under the pointer of line 1's half: the other source line.
      s = st.spreadAt(st.receiverPoint(2, 15))
      doAssert s.stations == MapSrcPoints and s.places[0].x == mapSrc(1, 0)[0]
      # The O file loaded: read, not made (and the records made go).
      doAssert st.loaded(sps.s, sps.r, fx.mapXps, fx.mapOps)
      doAssert st.settle(st.spreads.relations.isNil) and st.checked
      s = st.shownSpread
      doAssert not s.generated and s.source == "map.o" and s.stations == MapSrcPoints
      doAssert same(boundsOf(s.box), want)

  block generated:
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      doAssert st.loaded(sps.s, sps.r)
      doAssert st.show(fx.mapShotSegy(0, 2))
      doAssert st.shownSpread.record == -1, "no relation file: nothing planned"
      var set = st.settings
      set.map.templateBox = true
      set.map.spreadTemplate = TemplateSpec(shape: tsPatch, lines: 2, channels: 4)
      st.apply Command(kind: ckSettings, settings: set)
      doAssert st.spreads.job != NoJob, "generated on a job"
      doAssert st.settle(st.spreads.job == NoJob and not st.spreads.relations.isNil)
      doAssert st.checked
      var s = st.shownSpread
      doAssert s.generated and s.source == "" and s.stations == 8, $s.stations
      # What processSEG generates for that shot with the same template.
      var g = initSurveyGeometry()
      g.addSps(sps.s)
      g.addSps(sps.r)
      let src = stationKey(MapSrcLines[0], 1003, 1)
      let xs = g.generateRelations([PatchShot(record: 1, source: src)], initPatchTemplate(2, 4))
      var want = Bounds()
      for x in xs:
        for p in int(x.fromReceiver) .. int(x.toReceiver):
          var line = 0
          for i, l in MapRcvLines:
            if l == x.rcvLine: line = i
          let (px, py) = mapRcv(line, p - 101)
          want.incl(px, py)
      doAssert same(boundsOf(s.box), want), "generated from the template: " & $boundsOf(s.box) &
        ", processSEG's " & $want
      doAssert st.spreads.words.len == 1 and "Generated from the template" in st.spreads.words[0],
        $st.spreads.words
      # Another template: made again; meanwhile the records before stay.
      set.map.spreadTemplate = TemplateSpec(shape: tsBox, inlineHalf: 60, crosslineHalf: 250)
      st.apply Command(kind: ckSettings, settings: set)
      doAssert not st.spreads.relations.isNil and st.spreads.job != NoJob
      doAssert st.settle(st.spreads.job == NoJob) and st.checked
      s = st.shownSpread
      for p in s.places:
        doAssert abs(p.x - mapSrc(0, 2)[0]) <= 60 and abs(p.y - mapSrc(0, 2)[1]) <= 250, $p
      doAssert s.stations > 0 and s.generated
      # The box off: what was made goes.
      set.map.templateBox = false
      st.apply Command(kind: ckSettings, settings: set)
      doAssert st.spreads.relations.isNil and st.spreads.job == NoJob
      # On again, then a relation file loaded: read, and what was made goes.
      set.map.templateBox = true
      st.apply Command(kind: ckSettings, settings: set)
      doAssert st.settle(st.spreads.job == NoJob and not st.spreads.relations.isNil)
      doAssert st.loaded(fx.mapXps)
      doAssert st.settle(st.spreads.relations.isNil) and st.checked
      s = st.shownSpread
      doAssert s.record == mapRecord(0, 2) and not s.generated

  block turned:
    # A patch of receivers on lines running north-east: the box lies along
    # them, as small as they allow.
    var places: seq[MapPoint]
    let (ux, uy) = (cos(PI / 6), sin(PI / 6))
    for line in 0 .. 2:
      for k in 0 .. 9:
        let (a, c) = (25.0 * float64(k), 200.0 * float64(line))
        places.add mapPoint(1000 + a * ux - c * uy, 2000 + a * uy + c * ux)
    let b = boxOf(places, mapPoint(ux, uy))
    let side = hypot(b.corners[1].x - b.corners[0].x, b.corners[1].y - b.corners[0].y)
    let across = hypot(b.corners[3].x - b.corners[0].x, b.corners[3].y - b.corners[0].y)
    doAssert near(side, 225) and near(across, 400), $side & " x " & $across

  echo "tspread: ok"

when isMainModule:
  main()
