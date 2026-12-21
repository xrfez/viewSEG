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
    for span in [Columns(), Columns(first: 50, last: 47), Columns(first: 48, last: 59)]:
      var columns = specPointColumns(sps21)
      columns[pfEasting] = span
      let bad = initSpsChoices(pointColumns = some(columns))
      var first = gate(fkSpsReceiver, empty, bad)
      doAssert not first.allowed and first.sentences == @["line: " & $bad.problems[0] & "."],
        "invalid draft"
      first.checkRow(row(fkUnknown), SpsChoices(), empty)
      doAssert first.sentences.len == 1, "multiple refusals"
      doAssert gate(fkP1, pending, bad).allowed, "P1 checked as SPS"
    var columns = specRelationColumns(sps21)
    columns[rfSrcLine] = Columns()
    let bad = initSpsChoices(relationColumns = some(columns))
    doAssert not gate(fkSpsRelation, pending, bad).allowed, "invalid relation draft"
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
