## The edit state of a text header template (`view/outputtextedit`), without a
## window: a template loaded and read back, a token inserted at the cursor, at
## the end, and into a multi-byte line, the lines and columns counted, the
## problems of the template and of its preview, and the preview filled in
## from a file's values or from sample values.
##
## Seen to fail: with the cursor ignored, `{stem}` landed at the end of the
## text, not inside the line; with the trailing blank lines kept, "a blank
## line at the end counted as a line"; with the preview problem left out, a
## token the file lacks showed no problem. Filling session positions in the preview without
## the keep-own note hid where the write gets the positions; with the note set for
## a template that names no position token (`{stem}`), "keep-own preview warned of
## positions a template without one cannot show".
## With a raw prefix search for position tokens, the preview warned about escaped positions.

import std/[assertions, os, strutils]
import parseSEG
import viewSEG/core/[outputnames, outputtext]
import viewSEG/view/outputtextedit

proc main*() =
  block roundTrip:
    let t = OutputText(name: "Survey", encoding: teAscii, lines: @["C 1 {stem}", "", "C 3"])
    let e = initTextEdit(t)
    doAssert e.text == "C 1 {stem}\n\nC 3" and e.original == "Survey"
    doAssert e.toTemplate == t, "a template changed in the editor's text"
    doAssert e.problem == ""
    doAssert initTextEdit().problem == "An output text needs a name."

  block trailingBlankLines:
    var e = initTextEdit()
    e.name = "a"
    e.text = "C 1\n\n\n"
    doAssert e.lineCount == 1, "a blank line at the end counted as a line"
    doAssert e.toTemplate.lines == @["C 1"]
    e.text = "C 1\r\nC 2\r\n"
    doAssert e.toTemplate.lines == @["C 1", "C 2"], $e.toTemplate.lines

  block insertAtCursor:
    var e = initTextEdit()
    e.text = "C 1 FROM \nC 2"
    let after = e.insertToken("stem", 9)
    doAssert e.text == "C 1 FROM {stem}\nC 2", e.text
    doAssert after == 15, $after
    doAssert e.insertToken("date", -1) == e.text.len
    doAssert e.text.endsWith("C 2{date}"), "no cursor: the end"
    doAssert e.insertToken("file", 999) == e.text.len, "a cursor past the text: the end"
    var m = initTextEdit()
    m.text = "caf\xc3\xa9"
    doAssert m.insertToken("stem", 4) == 3 + 6, "a cursor inside a character"
    doAssert m.text == "caf{stem}\xc3\xa9", m.text

  block limits:
    var e = initTextEdit()
    e.name = "a"
    var many: seq[string] = @[]
    for i in 1 .. MaxTextLines: many.add "C" & $i
    e.text = many.join("\n")
    doAssert e.problem == "" and e.lineCount == MaxTextLines
    doAssert e.lengthNote == "38 of 38 lines, the longest 3 of 80 characters.", e.lengthNote
    e.text.add "\nC39"
    doAssert e.problem == "An output text has at most 38 lines.", e.problem
    e.text = repeat('x', MaxTextLine + 1)
    doAssert e.problem == "Line 1 is longer than 80 characters.", e.problem
    doAssert e.longestLine == 81
    e.text = "{nope}"
    doAssert e.problem == "Line 1 has the token {nope}, which is not one.", e.problem
    doAssert columnRuler().len == MaxTextLine
    doAssert columnRuler()[9] == '1' and columnRuler()[4] == '+' and columnRuler()[0] == '.'

  block tokensListed:
    for info in TextTokens:
      doAssert info.word.len > 0
    doAssert tokenLabel(TextTokens[0]) == "{stem}"
    var width = false
    for info in TextTokens:
      if info.width: width = tokenLabel(info).endsWith(":n}")
    doAssert width

  block previews:
    var e = initTextEdit()
    e.name = "a"
    e.text = "C 1 {stem} R{record:3}\n{vibrator}\n\n"
    let sample = sampleValues(1_795_478_400_000_000'i64)
    let p = previewOf(e, sample, true)
    doAssert p.sample and p.problem == "", p.problem
    doAssert p.lines == @["C 1 file R007", "1"], $p.lines
    var lacking = sample
    lacking.values[npVibrator] = NameValue(state: nvMissing)
    let q = previewOf(e, lacking, false)
    doAssert q.problem == "Line 2: {vibrator} is not in this file.", q.problem
    doAssert not q.sample
    var late = initTextEdit()
    late.name = "a"
    late.text = "{date}"
    doAssert previewOf(late, sample, true).lines == @["2026-11-24"]
    doAssert previewOf(late, sample, true).lines[0].len == 10
    doAssert wantedParts(late) == {}
    late.text = "{sensorSerial}"
    doAssert npSensorSerial in wantedParts(late)
    late.text = "{{sensorSerial}}"
    doAssert wantedParts(late) == {}, "an escaped token asked for the serial read"

  block keepOwnPreview:
    let e = initTextEdit(OutputText(name: "Point", lines: @["POINT {srcPoint}"]))
    var values = sampleValues(1_795_478_400_000_000'i64)
    values.values[npSrcPoint] = NameValue(state: nvNumber, number: 999.0)
    let preview = previewOf(e, values, false, keepOwn = true)
    doAssert preview.lines == @["POINT 999"], $preview.lines
    doAssert preview.positionsNote ==
      "The preview shows session positions. The write uses the file's original header positions.",
      "keep-own preview gave no position warning"
    doAssert previewOf(e, values, false).positionsNote.len == 0
    doAssert previewOf(e, values, true, keepOwn = true).positionsNote.len == 0
    # a template that names no position token has no position to warn about
    let stem = initTextEdit(OutputText(name: "Stem", lines: @["STEM {stem}"]))
    doAssert previewOf(stem, values, false, keepOwn = true).positionsNote.len == 0,
      "keep-own preview warned of positions a template without one cannot show"

  block parsedPositions:
    let values = sampleValues(0)
    let escaped = TextEdit(name: "Literal", text: "{{srcPoint}} {{rcvIndex:5}}")
    let literal = previewOf(escaped, values, false, keepOwn = true)
    doAssert literal.lines == @["{srcPoint} {rcvIndex:5}"], $literal.lines
    doAssert literal.positionsNote.len == 0, "keep-own preview warned about escaped positions"
    let live = TextEdit(name: "Position", text: "{{{rcvIndex:5}}}")
    let position = previewOf(live, values, false, keepOwn = true)
    doAssert position.lines == @["{00001}"], $position.lines
    doAssert position.positionsNote.len > 0, "keep-own preview missed a live padded position"
    let bad = TextEdit(name: "Invalid", text: "{srcPoint} }")
    let invalid = previewOf(bad, values, false, keepOwn = true)
    doAssert invalid.problem.len > 0
    doAssert invalid.positionsNote.len == 0, "keep-own preview warned about an unrendered line"

  block vendorToken:
    ## Seen to fail: with the sample preview not filling a vendor field, the sample showed
    ## `{vendor:batch}` and the problem `{vendor:batch} is not in this file.`.
    var e = initTextEdit()
    e.name = "a"
    e.text = "B {vendor:batch}\nC {vendor:x y}"
    doAssert e.toTemplate.vendorFieldsOf == @["batch", "x y"]
    let sample = sampleValues(1_795_478_400_000_000'i64)
    let p = previewOf(e, sample, true)
    doAssert p.problem == "" and p.lines == @["B 42", "C 42"], $p.lines & p.problem
    var filled = sample
    filled.vendor = @[VendorFieldValue(name: "batch", value: NameValue(state: nvInt,
      intValue: 7))]
    let q = previewOf(e, filled, false)
    doAssert q.problem == "Line 2: {vendor:x y} is not in this file.", q.problem
    doAssert q.lines[0] == "B 7"
    e.text = "{vendor:}"
    doAssert e.problem.startsWith("Line 1: {vendor:} needs a vendor field name"), e.problem
    e.text = "{stem}"
    doAssert e.toTemplate.vendorFieldsOf.len == 0

  block tokensDocumented:
    let page = readFile(currentSourcePath().parentDir.parentDir / "docs" / "user" /
      "text-header.md")
    for info in TextTokens:
      doAssert ("| `{" & info.word & "}`") in page, info.word & " is not in text-header.md"
      doAssert info.about in page, info.word & "'s words are not in text-header.md"

  block names:
    doAssert matchingName(["Survey", "Other"], " survey ")
    doAssert not matchingName(["Survey"], "")
    doAssert not matchingName([], "x")

  echo "toutputtextedit: ok"

when isMainModule:
  main()
