## Without selection before filtering, unselected X and O records blocked a receiver read.
## Omitting either map from validation loses a column problem. Dropping a range
## in either conversion breaks the round trip.
## Survey text read with the options of each file. Dropping the picked ranges, repeating
## the header on later chunks, accepting unknown data, a stage that drops a door's
## choices or ignoring a cancel breaks a check. Seen with readSurveyFile reading
## `initSurveyFileSpec(path)`, and afterFirstChunk keeping `headerLines`.
## Without checking the declared kinds, request validation counts the wrong X files.
## Preferring the kept layout replaces an explicit choice of standard columns.
## Clearing the producer's point codes loses G1 and G2. Removing its header-only
## handling refuses header.r despite its SPS headers.
## Counting receiver-domain names as X files refuses an .o01 beside an .x.

import std/[assertions, options, os, tables]
import parseSEG
import viewSEG/core/[crsdef, filekinds, inbox, jobs, survey, surveyjobs, surveyread]
import viewSEG/core/app/surveyrequest
from viewSEG/core/records/surveyparts import SurveyPart, spX
from viewSEG/core/records/surveypoints import spReceiver
import utils/[fixtures, waiting]

func point(kind: SpsPointKind): SpsPoint =
  result = initSpsPoint(kind)
  (result.line, result.point) = (23.0, 41.0)
  (result.easting, result.northing) = (400000.5, 6200000.5)

func relation(): SpsRelation =
  result = initSpsRelation()
  result.fieldRecord = 123
  (result.srcLine, result.srcPoint) = (23.0, 41.0)
  (result.fromChannel, result.toChannel) = (1'i64, 4'i64)
  (result.rcvLine, result.fromReceiver, result.toReceiver) = (14.0, 1.0, 4.0)

proc cancelRead(ctx: JobContext) {.gcsafe.} =
  {.cast(gcsafe).}:
    let spec = initSurveyFileSpec("shots.s", fkUnknown).forMap(fkSps)
    let text = encodeSps(point(pkSource), sps21) & "\n"
    let first = spec.readSurvey(text)
    doAssert first.sps.points.len == 1
    ctx.surveyProgress(text.len, text.len * 3)
    doAssert waitUntil(ctx.cancelled)
    ctx.surveyProgress(text.len * 2, text.len * 3)

proc writeChunked(path: string; rows: int) =
  ## Three header rows, then `rows` receivers whose column 1 holds an H: told from its
  ## first bytes as receivers by the name, as a file of header records only is.
  var text = "H00 SPS format version num.     SPS V2.1;\n" &
    "H01 Description of survey area  North field;\nH26 one more header row\n"
  for i in 1 .. rows:
    var p = point(pkReceiver)
    p.point = float64(i)
    var row = encodeSps(p, sps21)
    row[0] = 'H'
    text.add row & "\n"
  writeFile(path, text)

proc main*() =
  block relationFiles:
    let a = initSurveyFileSpec("a.XPS")
    let b = initSurveyFileSpec("b.x01")
    let forcedX = initSurveyFileSpec("forced.txt", choices = initSpsChoices(readAs = sraRelation))
    let forcedR = initSurveyFileSpec("receiver.x", choices = initSpsChoices(readAs = sraReceivers))
    for second in [b, forcedX]:
      let request = initSurveyRequest(@[initSurveyFileSpec("stations.r"), a, second])
      doAssert request.relationProblem ==
        "Name one relation file: a.XPS and " & second.path & " both hold relations",
        "request accepted two X files"
    let forcedO = initSurveyFileSpec("gathers.O", choices = initSpsChoices(readAs = sraRelation))
    let forcedO01 = initSurveyFileSpec("gathers.o01",
      choices = initSpsChoices(readAs = sraRelation))
    for other in [forcedO01, initSurveyFileSpec("gathers.ops"), initSurveyFileSpec("gathers.o01"),
        forcedO,
        initSurveyFileSpec("p1.x", fkP1), initSurveyFileSpec("table.x", fkUnknown),
        forcedR, initSurveyFileSpec("unknown.txt")]:
      doAssert initSurveyRequest(@[a, other]).relationProblem == "",
        "request counted " & other.path & " as a second X file"

  block choices:
    var points = specPointColumns(sps21)
    var relations = specRelationColumns(sps21)
    points[pfLine] = Columns(first: 1, last: 10)
    relations[rfRecord] = Columns()
    let c = initSpsChoices(revision = sps21, pointColumns = some(points),
      relationColumns = some(relations), headerLines = 3)
    doAssert initSurveyFileSpec(choices = c).forCopy(fkSps).choices == c, "lost choices"
    doAssert importChoices(some(SpsChoices()), c) == SpsChoices(),
      "explicit standard choices were replaced"
    doAssert c.problems == points.check() & relations.check(), "missing column problem"
    let forced = initSpsChoices(c.revision, c.pointColumns, c.relationColumns,
      c.headerLines, sraReceivers)
    doAssert forced.readAs == sraReceivers and forced.problems == relations.check(sraReceivers),
      "forced kind permits column one"
    doAssert initSpsChoices().problems.len == 0

  block policies:
    let door = initSurveyFileSpec("map.r", fkUnknown,
      initSpsChoices(headerLines = 3, readAs = sraReceivers), {scReceivers})
    let request = initSurveyRequest(@[door.forMap(fkSpsReceiver),
      door.withPath("copy.r").forCopy(fkSps), door.forHead, initSurveyFileSpec()])
    let files = request.files
    doAssert files[0].path == "map.r" and files[0].kind == fkSpsReceiver
    doAssert not files[0].options.keepNames and not files[0].options.skipBinary
    doAssert files[1].path == "copy.r" and files[1].kind == fkSps
    doAssert files[1].options.skipBinary and files[1].options.keepNames
    doAssert not files[2].options.keepRaw and files[2].options.keepNames
    doAssert files[3].options.keepRaw and files[3].options.readAs == sraLetter
    doAssert files[3].options.headerLines == 0 and files[3].contents == {}
    for spec in files:
      doAssert spec.options.revision == spsAuto and not spec.options.forceLayout
      doAssert spec.options.pointColumns.isNone and spec.options.relationColumns.isNone
    for spec in files[0 .. 2]:
      doAssert not spec.options.keepRaw
      doAssert spec.options.headerLines == 3 and spec.options.readAs == sraReceivers and
        spec.contents == {scReceivers}, "a stage dropped the door's choices"

  block standardColumns:
    for rev in [sps10, sps21]:
      let spec = initSurveyFileSpec("spread", choices = initSpsChoices(revision = rev))
      for kind in [pkReceiver, pkSource]:
        let f = spec.readSurvey(encodeSps(point(kind), rev) & "\n").sps
        doAssert f.revision == rev and f.name == "spread"
        doAssert f.points.len == 1 and f.points[0].kind == kind
        doAssert f.points[0].point == 41 and f.points[0].easting == 400000.5
      for letter in ['X', 'O']:
        var r = relation()
        r.recordType = letter
        let f = spec.readSurvey(encodeSps(r, rev) & "\n").sps
        doAssert f.relations.len == 1 and f.relations[0].recordType == letter
        doAssert f.relations[0].fieldRecord == 123 and f.relations[0].toChannel == 4

  block pickedPoints:
    var cols = specPointColumns(sps21)
    cols[pfEasting] = Columns(first: 48, last: 56)
    cols[pfNorthing] = Columns(first: 57, last: 66)
    cols[pfElevation] = Columns(first: 67, last: 71)
    var row = encodeSps(point(pkSource), sps21)
    row[0] = 'H'
    row.insert(" ", 46)
    row.setLen(80)
    row.add '\n'
    let opts = initSpsChoices(revision = sps21, pointColumns = some(cols), headerLines = 1,
      readAs = sraReceivers)
    let source = some(SourceCrs(def: CrsDef(code: "EPSG:32612")))
    var spec = initSurveyFileSpec("shifted.r", fkSpsReceiver, opts, {scReceivers}, source)
    doAssert spec.source == source and spec.contents == {scReceivers}
    let first = spec.readSurvey("Title\n" & row).sps
    doAssert first.others == @["Title"] and first.points.len == 1
    doAssert first.points[0].kind == pkReceiver and first.points[0].northing == 6200000.5,
      "picked point columns"
    spec.afterFirstChunk(first)
    doAssert spec.options.forceLayout and spec.options.layout == first.layout
    let later = spec.readSurvey(row).sps
    doAssert later.points.len == 1, "header repeated"
    doAssert later.points[0].easting == 400000.5 and later.points[0].kind == pkReceiver

  block pickedRelations:
    var cols = specRelationColumns(sps21)
    swap(cols[rfSrcLine], cols[rfRcvLine])
    var row = encodeSps(relation(), sps21)
    row[0] = ' '
    let spec = initSurveyFileSpec(choices = initSpsChoices(revision = sps21,
      relationColumns = some(cols), readAs = sraRelation))
    let f = spec.readSurvey(row & "\n").sps
    doAssert f.relations.len == 1 and f.relations[0].srcLine == 14

  block positions:
    var r = initP1Record()
    (r.lineName, r.point, r.easting, r.northing) = ("12", 34.0, 450000.0, 5500000.0)
    (r.latitude, r.longitude) = (43.0, -110.0)
    let f = initSurveyFileSpec("line.p1", fkUnknown).forMap(fkP1).readSurvey("H0100 P1/90\n" &
        encodeP1(r) & "\n").p1
    doAssert f.files.len == 1 and f.files[0].records.len == 1
    doAssert f.name == "line.p1" and f.files[0].records[0].point == 34

  block otherData:
    let text = "ordinary text\n"
    let spec = initSurveyFileSpec("notes", surveyKind(text, "notes", true))
    doAssertRaises(AssertionDefect):
      discard spec.readSurvey(text)

  block chunkReaders:
    withFixtures fx:
      const Rows = 120_000
      let path = fx.dir / "north.r"
      writeChunked(path, Rows)
      doAssert getFileSize(path) > 2 * SurveyChunk
      let door = initSurveyFileSpec(path, fkUnknown,
        initSpsChoices(headerLines = 3, readAs = sraReceivers))
      var layer: SurveyLayer
      let pl = addr layer
      let box = initInbox()
      let poster = box.poster
      let jobs = initJobs()
      let id = jobs.submit(JobSpec(title: "Read in chunks"), proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}:
          pl[] = readSurveyFile(door, ctx, poster))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
      doAssert layer.points[prReceiver].len == Rows, "parse threads: " &
        $layer.points[prReceiver].len & " stations"
      doAssert layer.points[prSource].len == 0

  block heldImportReader:
    withFixtures fx:
      let points = fx.dir / "codes.r"
      let mixed = fx.dir / "mixed.r"
      let headers = fx.dir / "header.r"
      let relations = fx.dir / "template.x"
      let head = @[SpsHeader(code: "00", data: "SPS 2.1;")]
      var first = point(pkReceiver)
      first.code = "G1"
      var second = first
      second.code = "G2"
      second.easting += 25
      doAssert writeSps(SpsFile(headers: head, points: @[first, second]), points).len == 0
      writeFile(mixed, readFile(points) & encodeSps(point(pkSource), sps21) & "\nR\nX\nO\n")
      doAssert writeSps(SpsFile(headers: head), headers).len == 0
      doAssert writeSps(SpsFile(headers: head, relations: @[relation()]), relations).len == 0
      let box = initInbox()
      let poster = box.poster
      let jobs = initJobs()
      let id = jobs.submit(JobSpec(title: "Read the survey originals"),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}:
          var runs = 0
          proc stage(part: sink SurveyPart; rows: openArray[SpsRelation]) =
            doAssert part.kind == spX and part.records == rows.len
            runs += rows.len
          let rx = readImportFile(initSurveyFileSpec(points, fkUnknown), ctx, poster, stage)
          let held = rx.points[spReceiver]
          doAssert held.len == 2 and held[0].code == "G1" and held[1].code == "G2"
          doAssert held[0].easting == some(400000.5) and held[1].easting == some(400025.5)
          let selected = initSurveyFileSpec(mixed, fkUnknown, contents = {scReceivers})
          let kept = readImportFile(selected, ctx, poster, stage, overwrite = true)
          doAssert kept.draft.contents == "R" and kept.unread == 1 and runs == 0,
            "unselected records affected the read"
          let g = readGeometry(initSurveyRequest(@[selected]), [], ctx, poster)
          doAssert g.table.receivers.len == 1 and g.table.sources.len == 0,
            "geometry reread included unselected points"
          let h = readImportFile(initSurveyFileSpec(headers, fkUnknown), ctx, poster, stage)
          doAssert h.draft.contents == "R" and h.draft.headers.len == 1
          let x = readImportFile(initSurveyFileSpec(relations, fkUnknown), ctx, poster, stage)
          doAssert x.draft.contents == "X" and runs == 1)
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error

  block cancelled:
    let jobs = initJobs()
    let id = jobs.submit(JobSpec(title: "Read survey"), cancelRead)
    doAssert waitUntil(jobs.info(id).get.progress.done > 0)
    doAssert jobs.cancel(id)
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsCancelled, "cancel ignored"

when isMainModule:
  main()
