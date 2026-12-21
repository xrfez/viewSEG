## Without record selection the file kind hid contrary letters. Without the reader's
## required sets or revision defaults the marks or ranges differed from the specification.
## Without the endpoint checks idle boxes edited, blank retained the opposite
## endpoint or an omitted field could not restart. An unread record hid later data.
## Starting each edit over lost omitted fields and the other record type's ranges.
## Leaving the revision at auto re-read a typed 1.0 range as 2.1.
## Ignoring the picked line showed the first data line even before a header edit.
## The old counts missed the all-read sentence and the first unknown record number.
## Ignoring verdicts or scanning past the first line or field changed the diagnosis.
## Checking diagnostics alone missed a required blank source name.
## Using point labels or plural wording on a single unread relation changed its count.
## The old count named a warned index before the easting that kept the line unread,
## counted unknown record lines as data lines, said "the first" of a whole file and
## "All 0 of the first 0" for a preview without a data line. Without the Rev 1.0 name
## rule it named a source line held as text; without the empty-preview check it raised.
## Treating all revisions like 1.0 skipped the unread Rev 2.1 source line. Treating one
## readable record as a plural produced "All 1". Forcing the plural in the no-data branch
## gave "1 record lines".

import std/[assertions, options, os, strutils]
import parseSEG/survey/sps
import viewSEG/core/[filekinds, inbox, jobs, join, survey, surveyjobs, surveyread]
import viewSEG/core/app/[surveydraft, surveypreview, surveyrequest]
import viewSEG/view/[columnbands, fieldtable, surveyrows]
import utils/[fixtures, waiting]

proc putAt(line: var string; col: int; text: string) =
  for i, c in text:
    line[col - 1 + i] = c

proc sourceLine(): string =
  ## SPS 1.0 S, no H00: line WEST, implied-decimal easting 451234.5.
  result = repeat(' ', 80)
  result[0] = 'S'
  result.putAt(2, "WEST")
  result.putAt(23, "101")
  result.putAt(26, "1")
  result.putAt(27, "G1")
  result.putAt(47, " 4512345")
  result.putAt(56, "  10000005")

proc main*() =
  block unknownRecord:
    let p = previewSps(sourceLine() & "\nZ unknown\nZ another\n")
    doAssert p.previewCount == "1 of all 3 record lines read with these columns; " &
      "2 do not (first: line 2).", "wrong first unread record: " & p.previewCount

  block firstField:
    let good = sourceLine() & "\n"
    var bad = good
    bad.putAt(47, "X4512345")
    let p = previewSps(repeat(good, 16) & bad & repeat(good, 181) & "Z\nZ\n" & good)
    doAssert p.previewCount == "197 of the first 200 record lines read with these columns; " &
      "3 do not (first: line 17, Easting).", "wrong first unread field: " & p.previewCount

  block warnedFieldBeforeUnread:
    var bad = sourceLine()
    bad.putAt(26, "X")
    bad.putAt(47, "X4512345")
    let p = previewSps(sourceLine() & "\n" & bad & "\n")
    doAssert p.lines[1][pfIndex].problem.len > 0, "the index does not warn"
    doAssert p.previewCount == "1 of all 2 record lines read with these columns; " &
      "1 does not (first: line 2, Easting).", "named a warned field: " & p.previewCount

  block relationField:
    let p = previewSps("H00 SPS format version num.     SPS 1.0;\nX\n" & sourceLine())
    doAssert p.previewCount == "1 of all 2 record lines read with these columns; " &
      "1 does not (first: line 2, Field record).", "wrong relation count: " & p.previewCount

  block blankSourceName:
    var link = "X" & repeat(' ', 79)
    link.putAt(specRelationColumns(sps10)[rfRecord].first, "1")
    let p = previewSps(sourceLine() & "\n" & link, SpsOptions(revision: sps10))
    doAssert p.previewCount == "1 of all 2 record lines read with these columns; " &
      "1 does not (first: line 2, Source line).", "missing blank source line: " & p.previewCount

  block namedRelationField:
    let spec = specRelationColumns(sps10)
    var link = "X" & repeat(' ', 79)
    link.putAt(spec[rfRecord].first, "1")
    link.putAt(spec[rfSrcLine].first, "WEST")
    let p = previewSps(sourceLine() & "\n" & link, SpsOptions(revision: sps10))
    doAssert p.previewCount == "1 of all 2 record lines read with these columns; " &
      "1 does not (first: line 2, Source point).", "named a 1.0 line name: " & p.previewCount

  block namedRelationField21:
    let spec = specRelationColumns(sps21)
    var link = "X" & repeat(' ', 79)
    link.putAt(spec[rfRecord].first, "1")
    link.putAt(spec[rfSrcLine].first, "WEST")
    let p = previewSps(sourceLine() & "\n" & link, SpsOptions(revision: sps21))
    let expected = "1 of all 2 record lines read with these columns; " &
      "1 does not (first: line 2, Source line)."
    doAssert p.previewCount == expected, "skipped the Rev 2.1 source line: " & p.previewCount

  block onlyRecord:
    let p = previewSps("H26 comment\n" & sourceLine())
    doAssert p.previewCount == "The only record line reads with these columns.",
      "wrong whole-file single record count: " & p.previewCount

  block firstRecord:
    let p = previewSps(repeat("H26 comment\n", 199) & sourceLine() & "\n" & sourceLine())
    doAssert p.previewCount == "The first record line reads with these columns.",
      "wrong truncated single record count: " & p.previewCount

  block allRead:
    let whole = previewSps(repeat(sourceLine() & "\n", 200))
    doAssert whole.previewCount == "All 200 record lines read with these columns.",
      "missing whole-file all-read count: " & whole.previewCount
    let head = previewSps(repeat(sourceLine() & "\n", 201))
    doAssert head.previewCount ==
      "All 200 of the first 200 record lines read with these columns.",
      "missing all-read count: " & head.previewCount

  block noDataLine:
    let headers = previewSps(repeat("H26 comment\n", 250))
    doAssert headers.previewCount == "The file has no data line in its first 200 lines.",
      "wrong count without record lines: " & headers.previewCount
    doAssert previewSps("").previewCount == "The file has no data line.",
      "wrong count for an empty file: " & previewSps("").previewCount
    doAssert SpsPreview(truncated: true).previewCount == "The file has no data line.",
      "wrong count without lines"
    let unread = previewSps("Z\nZ\n")
    doAssert unread.previewCount == "The file has no data line; " &
      "2 record lines do not read with these columns (first: line 1).",
      "wrong count without data lines: " & unread.previewCount
    let one = previewSps(repeat("H26 comment\n", 199) & "Z\nZ\n")
    doAssert one.previewCount == "The file has no data line in its first 200 lines; " &
      "1 record line does not read with these columns (first: line 200).",
      "wrong single unread count: " & one.previewCount

  block typedRangeKeepsPreviewRevision:
    let text = sourceLine() & "\n"
    let preview = previewSps(text)
    doAssert preview.revision == sps10, "preview did not detect 1.0"
    doAssert not preview.revisionDeclared, "H00 was not in the file"
    let east = Columns(first: 48, last: 55)
    let edit = initSpsChoices().withColumns(pfEasting, east, preview.revision)
    let opts = SpsOptions(revision: edit.revision, pointColumns: edit.pointColumns,
      relationColumns: edit.relationColumns, headerLines: edit.headerLines,
      readAs: edit.readAs)
    let again = previewSps(text, opts)
    doAssert again.revision == sps10 and again.lines[0][pfEasting].value == 451234.5,
      "read after the edit was " & $again.revision & " easting " &
      $again.lines[0][pfEasting].value
    doAssert again.lines[0][pfLine].problem.len == 0, again.lines[0][pfLine].problem
    doAssert edit.revision == sps10, "typed range left the revision at auto"
    let later = edit.withColumns(pfNorthing, Columns(first: 56, last: 64), sps21)
    doAssert later.revision == sps10, "later edit replaced the preview revision"
    let summary = summarize(again, opts)
    doAssert summary.fixed and summary.changed == 1, "changed " & $summary.changed
    let words = SurveyHead(file: JoinFile(path: "west.s")).details("", summary)
    doAssert "SPS 1.0 (saved)" in words and "CHANGED (1)" in words, words
    let linked = initSpsChoices().withColumns(rfRecord, Columns(first: 8, last: 10), sps10)
    doAssert linked.revision == sps10, "relation range left the revision at auto"
    let still = linked.withColumns(rfTape, Columns(), sps21)
    doAssert still.revision == sps10, "relation edit replaced the preview revision"
    withFixtures fx:
      let path = fx.dir / "west.s"
      writeFile(path, text)
      var draft: SurveyDraft
      draft.edit(path, some(edit))
      doAssert draft.choices(path).get.revision == sps10, "draft left the revision at auto"
      let kept = importChoices(none(SpsChoices), draft.choices(path).get)
      doAssert kept.revision == sps10 and kept.pointColumns == edit.pointColumns,
        "kept choices dropped the preview revision"
      let spec = initSurveyFileSpec(path, fkSps, draft.choices(path).get)
      let read = spec.readSurvey(text).sps
      doAssert read.revision == sps10 and read.points[0].easting == 451234.5,
        "Import parser read " & $read.revision & " easting " & $read.points[0].easting
      doAssert read.points[0].lineName == "WEST", "line name " & read.points[0].lineName
      var named = false
      for d in read.log:
        if "not a number" in d.msg: named = true
      doAssert not named, "WEST was not a number"
      let asSources = initSpsChoices(edit.revision, edit.pointColumns, edit.relationColumns,
        edit.headerLines, sraSources)
      doAssert asSources.revision == edit.revision and
        asSources.pointColumns == edit.pointColumns, "Read as rebuilt the ranges"
      let forced = initSurveyFileSpec(path, fkSps, asSources).readSurvey(text).sps
      doAssert forced.revision == sps10 and forced.points[0].easting == 451234.5,
        "Read as changed the revision or easting"
      var layer: SurveyLayer
      let pl = addr layer
      let box = initInbox()
      let poster = box.poster
      let jobs = initJobs()
      let door = spec
      let id = jobs.submit(JobSpec(title: "Import the typed range"),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}:
          pl[] = readSurveyFile(door, ctx, poster))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
      doAssert layer.spsChoices.revision == sps10, "Import stored " &
        $layer.spsChoices.revision
      doAssert layer.points[prSource].len == 1, "Import kept no source"
      doAssert layer.points[prSource].index.x(0) == 451234.5, "Import easting " &
        $layer.points[prSource].index.x(0)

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
    doAssert fieldRows(mixed, fkSpsSource, SpsOptions(), mixed.shownLine(0))[0].relation,
      "missed first data line"

  block pickedLineBecomesHeader:
    let text = repeat(sourceLine() & "\n", 3)
    let before = previewSps(text)
    doAssert before.shownLine(0) == 0, "the first data line is the default"
    doAssert before.shownLine(2) == 1, "the picked line must be shown before the header edit"
    let after = previewSps(text, SpsOptions(headerLines: 2))
    doAssert after.shownLine(2) == 2, "the picked header did not fall back to the first data line"
    let missing = SpsPreview(lines: @[before.lines[0]])
    doAssert missing.shownLine(2) == 0, "a missing pick did not fall back to the first data line"

  block shownFieldValues:
    let p = previewSps(sourceLine() & "\n")
    let rows = fieldRows(p, fkSps, SpsOptions(), p.shownLine(0))
    doAssert rows[ord(pfEasting)].valueText == "4512345", "the shown easting lost its field text"
    doAssert rows[ord(pfStatic)].valueText == "Blank", "a blank field lost its explanation"
    var opts = SpsOptions(revision: sps10, pointColumns: some(specPointColumns(sps10)))
    opts.pointColumns.get[pfStatic] = Columns()
    let omitted = previewSps(sourceLine() & "\n", opts)
    let edited = fieldRows(omitted, fkSps, opts, omitted.shownLine(0))
    doAssert edited[ord(pfStatic)].valueText == "Omitted", "an omitted field looked blank"
    let relation = fieldRows(p, fkSps, SpsOptions(), 0, some(true))
    doAssert relation[ord(rfRecord)].valueText.len == 0, "point values appeared on relation fields"

  block visibleRows:
    doAssert findRow(29.9, 30, 10, 2) == -1, "the ruler selected a record"
    doAssert findRow(30, 30, 10, 2) == 0
    doAssert findRow(40, 30, 10, 2) == 1
    doAssert findRow(50, 30, 10, 2) == -1, "the space below the lines selected a record"

  block fieldsByRecordAndRevision:
    for rev in [sps10, sps21]:
      for letter in "RSXO ":
        for kind in [fkSpsSource, fkSpsReceiver, fkSpsRelation, fkSpsReceiverRelation]:
          let p = SpsPreview(revision: rev, lines: @[SpsPreviewLine(recordType: 'H'),
            SpsPreviewLine(recordType: letter, verdict: (if letter == ' ': lvNone else: lvData))])
          let rows = fieldRows(p, kind, SpsOptions(), p.shownLine(0))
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
    doAssert edit.revision == sps10 and edit.headerLines == 3 and edit.readAs == sraSources
    var points = specPointColumns(sps10)
    points[pfTime] = Columns()
    points[pfEasting] = east
    var links = specRelationColumns(sps10)
    links[rfTape] = Columns()
    doAssert edit.pointColumns == some(points) and edit.relationColumns == some(links)
    let opts = SpsOptions(pointColumns: edit.pointColumns, relationColumns: edit.relationColumns)
    let p = SpsPreview(revision: sps10)
    doAssert fieldRows(p, fkSps, opts, -1)[ord(pfEasting)].columns == east
    doAssert fieldRows(p, fkSpsRelation, opts, -1)[ord(rfTape)].columns == Columns()

when isMainModule:
  main()
