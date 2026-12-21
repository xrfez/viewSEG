## Raw bytes hid the scaled size. A bare H00 label differed from the preview.
## Omitting the row words hid the revision, changed fields and unread lines.
## Ignoring the extension lost the warning or invented one for a mixed file.
## Showing an unknown size printed -1. Dropping a column problem hid the missing field.
## Ignoring saved or declared revisions called them detected. Counting zero records
## as a different letter warned on matching names.
import std/[assertions, options, strutils]
import parseSEG/survey/sps
import viewSEG/core/[filekinds, join]
import viewSEG/core/app/surveypreview
import viewSEG/view/surveyrows

proc main*() =
  let row = SurveyHead(file: JoinFile(path: "job.r"), kind: fkSpsReceiver, done: true, size: 81)
  let p = SpsPreview(revision: sps21, unreadLines: 1, dataLines: 2, lines: @[
    SpsPreviewLine(recordType: 'S'), SpsPreviewLine(recordType: 'R'),
    SpsPreviewLine(recordType: 'R'), SpsPreviewLine(recordType: 'H')])
  block largeFile:
    let large = SurveyHead(size: 167_772_160)
    doAssert large.details("", PreviewSummary()) == "167.8 MB", "large file size"
  block added:
    let words = row.details("", summarize(p, SpsOptions()))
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
    let words = row.details("12 receiver points", summarize(p, opts))
    doAssert "12 receiver points loaded" in words and "81 B" notin words
    doAssert "SPS 2.1 (saved)" in words and "columns: CHANGED (3)" in words
  block names:
    for (name, letter) in [("job.xps", 'X'), ("job.ops", 'O'), ("job.s01", 'S'),
        ("job.rps", 'R')]:
      let head = SurveyHead(file: JoinFile(path: name), kind: name.namedKind, done: true)
      let declared = SpsPreview(revision: sps10, revisionDeclared: true,
        lines: @[SpsPreviewLine(recordType: letter)])
      let words = head.details("", summarize(declared, SpsOptions()))
      doAssert "SPS 1.0 (says H00)" in words and "differ" notin words, name
    let unknown = SurveyHead(file: JoinFile(path: "job.dat"), kind: fkUnknown, done: true)
    doAssert "differ" notin unknown.details("", summarize(p, SpsOptions())), "unnamed kind"
  block unavailable:
    doAssert SurveyHead().details("", PreviewSummary()) == "", "unknown size"
  block rawFile:
    let raw = SurveyHead(kind: fkP1, size: 15, done: true)
    doAssert raw.details("", PreviewSummary()) == "15 B", "P1 has no SPS verdicts"

when isMainModule: main()
