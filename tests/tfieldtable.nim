## Without record selection the file kind hid contrary letters. Without the reader's
## required sets or revision defaults the marks or ranges differed from the specification.
## Without the endpoint checks idle boxes edited, blank retained the opposite
## endpoint or an omitted field could not restart. An unread record hid later data.
## Starting each edit over lost omitted fields and the other record type's ranges.

import std/[assertions, options]
import parseSEG/survey/sps
import viewSEG/core/filekinds
from viewSEG/core/app/surveyrequest import initSpsChoices, withColumns, revision,
  headerLines, readAs, pointColumns, relationColumns
import viewSEG/view/fieldtable

proc main*() =
  block committedEndpoints:
    let span = Columns(first: 47, last: 55)
    let unchanged = none(int)
    doAssert span.editedColumns(unchanged, unchanged).isNone, "idle boxes changed the range"
    doAssert span.editedColumns(some(0), unchanged) == some(Columns()), "blank From kept To"
    doAssert span.editedColumns(unchanged, some(0)) == some(Columns()), "blank To kept From"
    doAssert Columns().editedColumns(unchanged, some(7)) ==
      some(Columns(first: 7, last: 7)), "omitted field did not restart"
    doAssert span.editedColumns(unchanged, some(42)) == some(Columns(first: 47, last: 42)),
      "inverted range withheld"

  block firstDataRecord:
    let mixed = SpsPreview(lines: @[SpsPreviewLine(recordType: 'S', verdict: lvUnread),
      SpsPreviewLine(recordType: 'O', verdict: lvWarned),
      SpsPreviewLine(recordType: 'R', verdict: lvData)])
    doAssert fieldRows(mixed, fkSpsSource, SpsOptions())[0].relation, "missed first data line"

  block fieldsByRecordAndRevision:
    for rev in [sps10, sps21]:
      for letter in "RSXO ":
        for kind in [fkSpsSource, fkSpsReceiver, fkSpsRelation, fkSpsReceiverRelation]:
          let p = SpsPreview(revision: rev, lines: @[SpsPreviewLine(recordType: 'H'),
            SpsPreviewLine(recordType: letter, verdict: (if letter == ' ': lvNone else: lvData))])
          let rows = fieldRows(p, kind, SpsOptions())
          doAssert rows.len == 14
          let relation = letter in {'X', 'O'} or (letter == ' ' and kind in SpsRelationKinds)
          for i, row in rows:
            doAssert row.relation == relation, "wrong record type"
            doAssert row.label.len > 0
            doAssert row.columns == row.specification
            if relation:
              let field = SpsRelationField(i)
              doAssert row.link == field and row.columns == specRelationColumns(rev)[field]
              doAssert row.required == (field in {rfRecord, rfSrcLine, rfSrcPoint, rfFromChannel,
                rfToChannel, rfRcvLine, rfFromReceiver, rfToReceiver}), "relation required marks"
            else:
              let field = SpsPointField(i)
              doAssert row.point == field and row.columns == specPointColumns(rev)[field]
              doAssert row.required == (field in {pfLine, pfPoint, pfEasting, pfNorthing}),
                "point required marks"
              if field == pfEasting: doAssert row.label == "Easting"

  block choicesPreserveOtherEdits:
    let start = initSpsChoices(headerLines = 3, readAs = sraSources)
    let east = Columns(first: 48, last: 55)
    let edit = start.withColumns(pfTime, Columns(), sps10).withColumns(rfTape, Columns(), sps10).
      withColumns(pfEasting, east, sps10)
    doAssert edit.revision == spsAuto and edit.headerLines == 3 and edit.readAs == sraSources
    var points = specPointColumns(sps10)
    points[pfTime] = Columns()
    points[pfEasting] = east
    var links = specRelationColumns(sps10)
    links[rfTape] = Columns()
    doAssert edit.pointColumns == some(points) and edit.relationColumns == some(links)
    let opts = SpsOptions(pointColumns: edit.pointColumns, relationColumns: edit.relationColumns)
    let p = SpsPreview(revision: sps10)
    doAssert fieldRows(p, fkSps, opts)[ord(pfEasting)].columns == east
    doAssert fieldRows(p, fkSpsRelation, opts)[ord(rfTape)].columns == Columns()

when isMainModule:
  main()
