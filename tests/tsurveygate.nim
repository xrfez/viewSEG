## Using the reader's raw message lost the names and wording from the Columns pane.
## Omitting the range check admitted missing, reversed and overlapping columns.
## Dropping the kind check admitted unknown files. Applying it before the head arrived
## or despite an explicit SPS reading blocked usable files. Without the summary check
## an empty preview went unreported. Dropping the first-refusal limit gave two reasons.
## Applying the SPS check to SEG P1 made irrelevant column ranges block Import.
import std/[assertions, options]
import parseSEG/survey/sps
import viewSEG/core/[filekinds, join]
import viewSEG/core/app/[surveygate, surveypreview, surveyrequest]

func row(kind: FileKind): SurveyHead =
  SurveyHead(file: JoinFile(path: "line"), done: true, kind: kind)

func gate(kind: FileKind; reading: PreviewSummary; choices = SpsChoices()): ImportGate =
  result = ImportGate()
  result.checkRow(row(kind), choices, reading)

proc main*() =
  let opts = SpsOptions(revision: sps21)
  let empty = summarize(previewSps("H title\nR short", opts), opts)
  let pending = PreviewSummary()
  block identification:
    let unknown = gate(fkUnknown, pending)
    doAssert not unknown.allowed and unknown.sentences == @["line is not an SPS or SEG P1 file."],
      "unknown kind"
    var waiting = ImportGate()
    waiting.checkRow(SurveyHead(), SpsChoices(), pending)
    waiting.checkRow(SurveyHead(done: true, problem: "unreadable"), SpsChoices(), pending)
    doAssert waiting.allowed and waiting.sentences.len == 0, "unknown before identification"
    for choices in [initSpsChoices(readAs = sraReceivers),
        initSpsChoices(pointColumns = some(specPointColumns(sps21))),
        initSpsChoices(relationColumns = some(specRelationColumns(sps21)))]:
      doAssert gate(fkUnknown, pending, choices).allowed, "explicit SPS reading refused"
  block invalidRanges:
    for (field, span, expected) in [
        (pfEasting, Columns(first: 46, last: 54), "Easting (46-54) and Northing (54-65) overlap"),
        (pfPoint, Columns(), "Point has no columns"),
        (pfEasting, Columns(first: 55, last: 47), "Easting: from 55 is after to 47"),
        (pfTime, Columns(first: 75, last: 79), "Time (75-79) must be 6 columns (hhmmss)"),
        (pfTime, Columns(first: 75, last: 81), "Time (75-81) must be within columns 2-80")]:
      var columns = specPointColumns(sps21)
      columns[pfWater] = Columns()
      columns[pfNorthing] = Columns(first: 54, last: 65)
      if field != pfEasting:
        columns[pfEasting] = Columns(first: 46, last: 53)
      columns[field] = span
      let bad = initSpsChoices(pointColumns = some(columns))
      var first = gate(fkSpsReceiver, empty, bad)
      doAssert not first.allowed and first.sentences == @["line: " & expected & "."],
        "Import must refuse with " & expected & ", got " & $first.sentences
      first.checkRow(row(fkUnknown), SpsChoices(), empty)
      doAssert first.sentences.len == 1, "multiple refusals"
      doAssert gate(fkP1, pending, bad).allowed, "P1 checked as SPS"
    var columns = specRelationColumns(sps21)
    columns[rfSrcLine] = Columns()
    let bad = initSpsChoices(relationColumns = some(columns))
    doAssert not gate(fkSpsRelation, pending, bad).allowed, "invalid relation draft"
    columns[rfSrcLine] = specRelationColumns(sps21)[rfSrcLine]
    columns[rfInstrument] = Columns(first: 16, last: 17)
    let wide = gate(fkSpsRelation, pending, initSpsChoices(relationColumns = some(columns)))
    doAssert not wide.allowed and
      wide.sentences == @["line: Instrument code (16-17) must be 1 column."]
    columns = specRelationColumns(sps21)
    columns[rfTape] = Columns(first: 1, last: 7)
    let letter = initSpsChoices(relationColumns = some(columns))
    doAssert gate(fkSpsRelation, pending, letter).sentences ==
      @["line: Field tape (1-7) must be within columns 2-80."]
    let forced = initSpsChoices(relationColumns = some(columns), readAs = sraRelation)
    doAssert gate(fkSpsRelation, pending, forced).allowed, "Read as permits column 1"
  block preview:
    doAssert gate(fkSps, pending).sentences.len == 0, "pending summary warned"
    let warned = gate(fkSpsSource, empty)
    doAssert warned.allowed and
      warned.sentences == @["line has no data line in its first 200 lines."], "empty preview"
    var station = initSpsPoint(pkReceiver)
    station.line = 10
    station.point = 1
    station.index = 1
    station.easting = 400000
    station.northing = 6200000
    let valid = summarize(previewSps("R short\n" & encodeSps(station, sps21), opts), opts)
    doAssert valid.data == 1 and valid.unread == 1
    let ready = gate(fkSpsReceiver, valid)
    doAssert ready.allowed and ready.sentences.len == 0, "unread line blocked Import"

when isMainModule:
  main()
