## Fixed-width ruler positions and SPS field bands.
## Seen to fail with empty bands and an empty ruler, and with either the
## assigned-field or the hit-test range check removed.
import std/assertions
import parseSEG/survey/sps
import viewSEG/view/columnbands

proc main*() =
  block geometry:
    let line = SpsPreviewLine(fields: @[
      SpsPreviewField(name: "easting", columns: Columns(first: 47, last: 55)),
      SpsPreviewField(name: "omitted"),
      SpsPreviewField(name: "northing", columns: Columns(first: 56, last: 65))
    ])
    let bands = columnBands(line, 8)
    doAssert bands.len == 2, "only assigned fields have bands"
    doAssert bands[0] == ColumnBand(field: 0, columns: line.fields[0].columns, x0: 368, x1: 440),
      "easting occupies every cell from 47 through 55"
    doAssert bands[1].field == 2 and bands[1].x0 == bands[0].x1, "adjacent bands share an edge"
    doAssert findField(bands, 47) == 0, "column 47 selects easting"
    doAssert findField(bands, 55) == 0, "the final easting column selects easting"
    doAssert findField(bands, 56) == 2, "column 56 selects northing"
    doAssert findField(bands, 46) == -1, "a gap has no field"
    doAssert columnBands(SpsPreviewLine(kind: slHeader), 8).len == 0

  block ruler:
    let marks = rulerMarks(81, 8)
    doAssert marks.len == 81, "the ruler extends past column 80"
    doAssert marks[0] == RulerMark(x: 0, tens: ' ', ones: '1')
    doAssert marks[9] == RulerMark(x: 72, tens: '1', ones: '0')
    doAssert marks[46] == RulerMark(x: 368, tens: ' ', ones: '7')
    doAssert marks[79] == RulerMark(x: 632, tens: '8', ones: '0')
    doAssert marks[80] == RulerMark(x: 640, tens: ' ', ones: '1')
    doAssert rulerMarks(0, 8).len == 0

when isMainModule: main()
