## Leaving all rows ticked missed late X headers, Read as edits and re-ticks.
## Choosing by display order let a slower header override the last offer.
## Counting a forced O file as X unticked the X beside it.
## Treating an unread X name as X unticked a row before its kind was known.
## Using bare filenames hid the difference between revisions with the same name.
## Using only the immediate folder hid revisions in identically named folders.
## Keeping the line after a row was removed, ticked or reread named old exclusions.
## Raw bytes hid the scaled size. A bare H00 label differed from the preview.
## Omitting the row words hid the revision, changed fields and unread lines.
## Ignoring the extension lost the warning or invented one for a mixed file.
## Showing an unknown size printed -1. Dropping a column problem hid the missing field.
## Ignoring saved or declared revisions called them detected. Counting zero records
## as a different letter warned on matching names.
## The former details string had no independently addressable file cells.
import std/[assertions, options, os, strutils]
import parseSEG/survey/sps
import viewSEG/core/[filekinds, join]
import viewSEG/core/app/surveypreview
import viewSEG/view/surveyrows

proc main*() =
  block relations:
    var ticks = SurveyTicks()
    var rows = @[RowReading(path: "old.x", kind: fkSpsRelation),
      RowReading(path: "other.o", kind: fkSpsReceiverRelation),
      RowReading(path: "point.r", kind: fkSpsReceiver),
      RowReading(path: "new.sps")]
    ticks.resolve(rows)
    doAssert ticks.included("old.x") and ticks.notice == "", "unknown displaced X"
    rows[3].kind = fkSpsRelation
    ticks.resolve(rows)
    doAssert not ticks.included("old.x") and ticks.included("new.sps"), "late X ignored"
    doAssert ticks.included("other.o") and ticks.included("point.r"), "non-X unticked"
    ticks.resolve(rows)
    doAssert ticks.notice == "Kept new.sps ticked. Unticked old.x.", "notice lost"
    ticks.setIncluded("old.x", true)
    ticks.resolve(rows)
    doAssert ticks.notice == "Kept old.x ticked. Unticked new.sps.", "tick did not swap"
    ticks.setIncluded("old.x", false)
    ticks.resolve(rows)
    doAssert ticks.notice == "" and not ticks.included("new.sps"), "tick resurrected"
    ticks.setIncluded("new.sps", true)
    rows[2].readAs = sraRelation
    ticks.resolve(rows)
    doAssert ticks.notice == "Kept point.r ticked. Unticked new.sps.", "Read as ignored"
    rows[2].readAs = sraReceivers
    ticks.setIncluded("old.x", true)
    ticks.resolve(rows)
    doAssert ticks.included("point.r") and ticks.notice == "", "forced point treated as X"
    rows.setLen(1)
    ticks.resolve(rows)
    doAssert ticks.included("new.sps"), "removed row kept its old tick"
  block forcedReceiverDomain:
    var ticks = SurveyTicks()
    ticks.resolve(@[RowReading(path: "a.x", kind: fkSpsRelation),
      RowReading(path: "o.sps", kind: fkSpsReceiverRelation, readAs: sraRelation)])
    doAssert ticks.included("a.x") and ticks.included("o.sps"), "an O file displaced X"
  block unreadXNames:
    for order in [["survey.x", "offset.x"], ["offset.x", "survey.x"]]:
      for readAs in [sraLetter, sraRelation]:
        var ticks = SurveyTicks()
        var rows = @[RowReading(path: "survey.x"),
          RowReading(path: "offset.x", readAs: readAs)]
        for path in order:
          ticks.setIncluded(path, true)
        ticks.resolve(rows)
        doAssert ticks.included("survey.x") and ticks.included("offset.x") and
          ticks.notice == "", "an unread X name changed the selection"
        rows[0].kind = fkSpsRelation
        ticks.resolve(rows)
        doAssert ticks.included("survey.x") and ticks.included("offset.x") and
          ticks.notice == "", "a known X unticked an unread file"
        rows[1].kind = fkSpsReceiverRelation
        ticks.resolve(rows)
        ticks.setIncluded("survey.r", true)
        rows.add RowReading(path: "survey.r", kind: fkSpsReceiver)
        ticks.resolve(rows)
        for path in ["survey.x", "offset.x", "survey.r"]:
          doAssert ticks.included(path), path & " was unticked"
        doAssert ticks.notice == "", "O and R files must keep their ticks beside X"
  block offers:
    var ticks = SurveyTicks()
    var rows = @[RowReading(path: "a.x"), RowReading(path: "late.sps"),
      RowReading(path: "b.x01"), RowReading(path: "c.xps")]
    for path in ["late.sps", "b.x01", "c.xps", "a.x"]:
      ticks.setIncluded(path, true)
    ticks.resolve(rows)
    doAssert ticks.notice == "", "unread headers produced a replacement line"
    for i in [0, 2, 3]:
      rows[i].kind = fkSpsRelation
    ticks.resolve(rows)
    doAssert ticks.notice == "Kept a.x ticked. Unticked b.x01, c.xps.", "offer order lost"
    rows[1].kind = fkSpsRelation
    ticks.resolve(rows)
    doAssert ticks.included("a.x") and not ticks.included("late.sps"), "slow header won"
    doAssert ticks.notice == "Kept a.x ticked. Unticked b.x01, c.xps, late.sps.", "batch lost"
    ticks.setIncluded("b.x01", true)
    ticks.resolve(rows)
    doAssert ticks.notice == "Kept b.x01 ticked. Unticked a.x.", "unticked X listed twice"
    rows.setLen(3)
    ticks.resolve(rows)
    doAssert ticks.notice == "", "the line outlived a removed row"
  block sameName:
    let original = "original" / "survey.x"
    let revision = "revision" / "survey.x"
    let other = "survey-2.x"
    var ticks = SurveyTicks()
    ticks.resolve(@[RowReading(path: original, kind: fkSpsRelation),
      RowReading(path: other, kind: fkSpsRelation),
      RowReading(path: revision, kind: fkSpsRelation)])
    doAssert ticks.notice == "Kept " & revision & " ticked. Unticked " & original & ", " &
      other & ".", "same name without folders"
  block sameNameAndFolder:
    let original = "original" / "data" / "survey.x"
    let revision = "revision" / "data" / "survey.x"
    var ticks = SurveyTicks()
    ticks.resolve(@[RowReading(path: original, kind: fkSpsRelation),
      RowReading(path: revision, kind: fkSpsRelation)])
    doAssert ticks.notice == "Kept " & revision & " ticked. Unticked " & original & ".",
      "same name and folder without distinct paths"
  let row = SurveyHead(file: JoinFile(path: "job.r"), kind: fkSpsReceiver, done: true, size: 81)
  let p = SpsPreview(revision: sps21, unreadLines: 1, dataLines: 2, lines: @[
    SpsPreviewLine(recordType: 'S'), SpsPreviewLine(recordType: 'R'),
    SpsPreviewLine(recordType: 'R'), SpsPreviewLine(recordType: 'H')])
  block largeFile:
    let large = SurveyHead(size: 167_772_160)
    doAssert large.details("", PreviewSummary()) == "167.8 MB", "large file size"
  block added:
    let summary = summarize(p, SpsOptions())
    let cells = row.fileCells("", summary)
    doAssert cells.name == "job.r" and cells.kind == "SPS R", "file identity cells"
    doAssert cells.count == "81 B" and cells.revision == "SPS 2.1 (detected)"
    doAssert cells.columns == "specification" and cells.unread == "1"
    doAssert cells.notice == "The filename and preview records differ (R 2, S 1)."
    let words = row.details("", summary)
    doAssert "81 B" in words and "SPS 2.1 (detected)" in words, "revision source"
    doAssert "columns: specification" in words and "unread in preview: 1" in words
    doAssert "R 2" in words and "S 1" in words and "differ" in words, "mixed letters"
  block loaded:
    var points = specPointColumns(sps21)
    points[pfEasting] = points[pfElevation]
    points[pfElevation] = Columns()
    var relations = specRelationColumns(sps21)
    relations[rfRcvIndex] = Columns()
    let opts = SpsOptions(revision: sps21, pointColumns: some(points),
      relationColumns: some(relations))
    let summary = summarize(p, opts)
    let cells = row.fileCells("12 receiver points", summary)
    doAssert cells.count == "12 receiver points loaded", "loaded count cell"
    doAssert cells.revision == "SPS 2.1 (saved)" and cells.columns == "CHANGED (3)"
    let words = row.details("12 receiver points", summary)
    doAssert "12 receiver points loaded" in words and "81 B" notin words
    doAssert "SPS 2.1 (saved)" in words and "columns: CHANGED (3)" in words
  block names:
    for (name, letter) in [("job.xps", 'X'), ("job.ops", 'O'), ("job.s01", 'S'),
        ("job.rps", 'R')]:
      let head = SurveyHead(file: JoinFile(path: name), kind: name.namedKind, done: true)
      let declared = SpsPreview(revision: sps10, revisionDeclared: true,
        lines: @[SpsPreviewLine(recordType: letter)])
      let summary = summarize(declared, SpsOptions())
      let cells = head.fileCells("", summary)
      doAssert cells.revision == "SPS 1.0 (says H00)" and cells.notice == "", name
      let words = head.details("", summary)
      doAssert "SPS 1.0 (says H00)" in words and "differ" notin words, name
    let unknown = SurveyHead(file: JoinFile(path: "job.dat"), kind: fkUnknown, done: true)
    doAssert "differ" notin unknown.details("", summarize(p, SpsOptions())), "unnamed kind"
  block unavailable:
    let cells = SurveyHead().fileCells("", PreviewSummary())
    doAssert cells.kind == "reading..." and cells.count == "", "still reading"
    let problem = row.fileCells("", summarize(p, SpsOptions()), "Easting has no columns")
    doAssert problem.columns == "Easting has no columns" and problem.revision == "" and
      problem.unread == "", "held column problem"
    doAssert SurveyHead().details("", PreviewSummary()) == "", "unknown size"
  block rawFile:
    let raw = SurveyHead(kind: fkP1, size: 15, done: true)
    let cells = raw.fileCells("", PreviewSummary())
    doAssert cells.kind == "SEG P1" and cells.count == "15 B" and cells.revision == "" and
      cells.columns == "" and cells.unread == "" and cells.notice == "", "P1 cells"
    doAssert raw.details("", PreviewSummary()) == "15 B", "P1 has no SPS verdicts"

when isMainModule: main()
