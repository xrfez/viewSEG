## Survey text read with the options of each file. Dropping the picked ranges, repeating
## the header on later chunks, accepting unknown data, a stage that drops a door's
## choices or ignoring a cancel breaks a check.

import std/[assertions, options]
import parseSEG
import viewSEG/core/[crsdef, filekinds, jobs, survey, surveyread]
import viewSEG/core/app/surveyrequest
import utils/waiting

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

proc main*() =
  block policies:
    let door = initSurveyFileSpec("map.r", fkUnknown,
      SpsOptions(headerLines: 3, readAs: sraReceivers), {scReceivers})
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
      let spec = initSurveyFileSpec("spread", options = SpsOptions(revision: rev))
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
    let opts = SpsOptions(revision: sps21, pointColumns: some(cols), headerLines: 1,
      readAs: sraReceivers)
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
    let spec = initSurveyFileSpec(options = SpsOptions(revision: sps21,
      relationColumns: some(cols), readAs: sraRelation))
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
    doAssertRaises(IOError):
      discard spec.readSurvey(text)

  block cancelled:
    let jobs = initJobs()
    let id = jobs.submit(JobSpec(title: "Read survey"), cancelRead)
    doAssert waitUntil(jobs.info(id).get.progress.done > 0)
    doAssert jobs.cancel(id)
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
    doAssert jobs.info(id).get.state == jsCancelled, "cancel ignored"

when isMainModule:
  main()
