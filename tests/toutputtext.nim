## SEG-Y text header templates (`core/outputtext`): a template's problems in
## one sentence each, every token filled in, `first-last` for a value a file
## does not hold once, a line too long once filled in, a token with no value
## named, `{{` and `}}` as braces, and a character the character set cannot
## hold refused with the library's reason.
##
## Seen to fail: with the 38-line cap at 40, "a 39-line template was kept";
## with the length checks skipped, a line of 81 characters was kept; with an
## unknown token let through, `{nope}` was kept; with the library's character
## check skipped, the ASCII template with an accented letter was kept; with
## a token's mixed value always refused, `{record}` of a file with records 5
## and 9 did not say `5-9`.
## Without the provenance tokens, {edits} was rejected as an unknown token.
## Without either empty-value fallback, the template's line ended at its label.
## Without the card limit, survey provenance changed bytes outside card 38.
## Without the open failure, a missing part did not raise IOError.

import std/[assertions, os, strutils, tempfiles]
import parseSEG
import viewSEG/core/[outputnames, outputtext]
from viewSEG/core/versions import ViewSEGVersion

proc tx(lines: varargs[string]): OutputText =
  OutputText(name: "Survey", encoding: teEbcdic, lines: @lines)

proc named(name: string): OutputText = OutputText(name: name, lines: @["x"])

proc ascii(line: string): OutputText =
  OutputText(name: "Survey", encoding: teAscii, lines: @[line])

proc num(x: float64): NameValue = NameValue(state: nvNumber, number: x)
proc iv(n: int64): NameValue = NameValue(state: nvInt, intValue: n)

const Written = 1_795_478_400_000_000'i64 + 3_723_000_000'i64
  ## 2026-11-24 00:00:00 UTC is 1795478400; plus 1 h 2 min 3 s

proc values(): TextValues =
  result.source = "/data/field/L101.sgy"
  result.values[npStem] = NameValue(state: nvText, text: "L101")
  result.values[npRecord] = num(12)
  result.values[npSrcLine] = num(101.5)
  result.values[npVibrator] = iv(7)
  result.values[npTime] = NameValue(state: nvTimeUs, timeUs: 0, wholeSeconds: true)
  result.writtenUs = Written

proc main*() =

  block valid:
    doAssert textProblem(OutputText(name: "a", lines: @["C 1 SURVEY {stem}", "", "{{literal}}"])) == ""
    doAssert textProblem(tx()) == "", "an empty template is a template"

  block nameRules:
    doAssert textProblem(named("  ")) == "An output text needs a name."
    doAssert textProblem(named("\xff")) == "An output text's name is not text (not UTF-8)."
    doAssert textProblem(named(repeat('a', 65))) ==
      "An output text's name is at most 64 characters long."
    doAssert textProblem(named("a\tb")) == "An output text's name holds no control characters."

  block lineRules:
    var many: seq[string] = @[]
    for i in 1 .. 38: many.add "C" & $i
    doAssert textProblem(OutputText(name: "a", lines: many)) == ""
    many.add "C39"
    doAssert textProblem(OutputText(name: "a", lines: many)) ==
      "An output text has at most 38 lines.", "a 39-line template was kept"
    doAssert textProblem(tx(repeat('x', 80))) == ""
    doAssert textProblem(tx("ok", repeat('x', 81))) == "Line 2 is longer than 80 characters."

  block tokenRules:
    doAssert textProblem(tx("{nope}")) == "Line 1 has the token {nope}, which is not one."
    doAssert textProblem(tx("a {stem")) == "Line 1 has a { with no } after it."
    doAssert textProblem(tx("ok", "a } b")) == "Line 2 has a } with no { before it."
    doAssert textProblem(tx("{}")) == "Line 1 has an empty token."
    doAssert textProblem(tx("{record:13}")) == "Line 1: the width in {record:13} is from 0 to 12."
    doAssert textProblem(tx("{record:x}")) == "Line 1: the width in {record:x} is from 0 to 12."
    doAssert textProblem(tx("{stem:3}")) == "Line 1: {stem} takes no width."
    doAssert textProblem(tx("{record:5} {srcLine:0}")) == ""
    doAssert textProblem(tx("{{x}}")) == "", "{{ was read as a token"
    for t in TextTokens:
      doAssert t.about.len > 0 and t.word.len > 0
      doAssert textProblem(tx("{" & t.word & "}")) == "", t.word

  block provenanceTokens:
    let templateText = tx("Edits: {edits}", "Reference: {reference}", "viewSEG {version}")
    doAssert textProblem(templateText) == "", textProblem(templateText)
    let empty = render(templateText, values())
    doAssert empty[0] == "Edits: none", "missing edits must read none"
    doAssert empty[1] == "Reference: none", "missing reference must read none"
    doAssert empty[2] == "viewSEG " & ViewSEGVersion
    var v = values()
    v.edits = "polarity reversals, killed traces omitted"
    v.reference = "Near sweep"
    doAssert render(templateText, v) == @["Edits: polarity reversals, killed traces omitted",
      "Reference: Near sweep", "viewSEG " & ViewSEGVersion]
    for token in ["edits", "reference", "version"]:
      doAssert textProblem(tx("{" & token & ":3}")) == "Line 1: {" & token & "} takes no width."

  block characters:
    # Latin-1 as UTF-8 is one character a column; EBCDIC holds all of Latin-1.
    doAssert textProblem(tx("caf\xc3\xa9 {stem}")) == ""
    let greek = textProblem(tx("C 1 \xce\xb1"))
    doAssert greek == "Line 1 column 5 holds a character the header cannot hold.",
      greek
    doAssert textProblem(tx("\xff")) == "Line 1 is not text (not UTF-8)."
    # ASCII: the library's reason, with its column.
    let acc = textProblem(ascii("caf\xc3\xa9"))
    doAssert acc == "Line 1 column 4 holds a character ASCII cannot hold.", acc
    let tab = textProblem(ascii("a\tb"))
    doAssert tab == "Line 1 column 2 holds a character the header cannot hold.", tab
    # A control character is refused in either character set.
    for bad in ["a\tb", "a\0b", "a\x7fb", "a\xc2\x85b", "a\xc2\x9fb"]:
      let col = textProblem(tx(bad))
      doAssert col == "Line 1 column 2 holds a character the header cannot hold.", col
      doAssert textProblem(ascii(bad)) == col, "ASCII: " & textProblem(ascii(bad))
    doAssert textProblem(tx("a\xc2\xa0b")) == "", "U+00A0 is not a control character"
    doAssert textProblem(ascii("a {{ b ~")) == ""
    doAssert textProblem(tx("{{ and }}", "a~b")) == ""
    # 80 characters of two bytes each fit.
    doAssert textProblem(tx(repeat("\xc3\xa9", 80))) == ""

  block rendering:
    let v = values()
    doAssert render(tx("{stem}|{file}|{date}|{clock}"), v) ==
      @["L101|L101.sgy|2026-11-24|01:02:03"]
    doAssert render(tx("{record}|{record:5}|{srcLine}|{srcLine:4}"), v) ==
      @["12|00012|101p5|0101p5"]
    doAssert render(tx("{vibrator}|{time}"), v) == @["7|19700101T000000Z"]
    doAssert render(tx("{{{stem}}}"), v) == @["{L101}"]
    doAssert render(tx("a", "", "b"), v) == @["a", "", "b"]
    doAssert renderProblem(tx("{stem} {record}"), v) == ""

  block firstLast:
    var v = values()
    v.values[npRecord] = NameValue(state: nvMixed)
    doAssert renderProblem(tx("{record}"), v) == "Line 1: {record} is not one value in this file."
    v.firstLast[npRecord] = (first: num(5), last: num(9))
    doAssert render(tx("{record}"), v) == @["5-9"], "a mixed value was written as one"
    doAssert render(tx("{record:3}"), v) == @["005-009"]
    doAssert renderProblem(tx("{record}"), v) == ""

  block missing:
    var v = values()
    doAssert renderProblem(tx("ok", "{rcvLine}"), v) == "Line 2: {rcvLine} is not in this file."
    doAssert render(tx("{rcvLine}"), v) == @["{rcvLine}"], "a missing value was replaced"

  block vendorToken:
    ## Seen to fail (broken, then restored): with `{vendor:NAME}` read as a width, `{vendor}`
    ## and `{vendor:batch}` were refused as "takes no width"; with the value looked up by
    ## position instead of name, the second field read the first's value.
    func fv(name: string; v: NameValue; a = NameValue(state: nvMissing);
        b = NameValue(state: nvMissing)): VendorFieldValue =
      VendorFieldValue(name: name, value: v, first: a, last: b)
    var v = values()
    v.vendor = @[fv("batch", iv(41)), fv("gain", num(12.5)), fv("label", NameValue(
      state: nvText, text: "AB10")), fv("unit.serial", iv(-7))]
    doAssert textProblem(tx("{vendor:batch}")) == ""
    doAssert textProblem(tx("{vendor:a b.c[2]}")) == "", "a name with a dot, a space and []"
    for bad in ["{vendor}", "{vendor:}"]:
      doAssert textProblem(tx(bad)) == "Line 1: " & bad & " needs a vendor field name " &
        "after the colon (1 to 200 characters, no control character).", textProblem(tx(bad))
    doAssert textProblem(tx("x", "{vendor:" & repeat('a', 201) & "}")) ==
      "Line 2 is longer than 80 characters.", "the line length is checked first"
    doAssert textProblem(tx("{vendor:a\tb}")) ==
      "Line 1: {vendor:a\tb} needs a vendor field name after the colon " &
      "(1 to 200 characters, no control character)."
    doAssert render(tx("B {vendor:batch} G {vendor:gain} L {vendor:label}"), v) ==
      @["B 41 G 12p5 L AB10"]
    doAssert render(tx("{vendor:unit.serial}|{vendor:gain}"), v) == @["-7|12p5"]
    var f = v
    f.vendor = @[fv("tenth", num(41 * 0.1)), fv("big", num(1e15)), fv("nan", num(NaN))]
    doAssert render(tx("{vendor:tenth}"), f) == @["4p1"], "a scaled field was not rounded"
    doAssert renderProblem(tx("{vendor:big}"), f) == "Line 1: {vendor:big} is not in this file."
    doAssert renderProblem(tx("{vendor:nan}"), f) == "Line 1: {vendor:nan} is not in this file."
    f.vendor = @[VendorFieldValue(name: "t", value: NameValue(state: nvText, text: "x"),
      unreadable: true)]
    doAssert renderProblem(tx("{vendor:t}"), f) ==
      "Line 1: {vendor:t} holds characters the text header cannot hold."
    doAssert renderProblem(tx("{vendor:batch}"), v) == ""
    # absent, unknown and not-one-value are each a problem naming the field
    doAssert renderProblem(tx("{vendor:nope}"), v) == "Line 1: {vendor:nope} is not in this file."
    doAssert render(tx("{vendor:nope}"), v) == @["{vendor:nope}"], "a missing value was replaced"
    var m = v
    m.vendor = @[fv("batch", NameValue(state: nvMixed))]
    doAssert renderProblem(tx("a", "{vendor:batch}"), m) ==
      "Line 2: {vendor:batch} is not one value in this file."
    m.vendor = @[fv("batch", NameValue(state: nvMixed), iv(40), iv(42))]
    doAssert render(tx("{vendor:batch}"), m) == @["40-42"], "the range of a number that differs"
    m.vendor = @[fv("gain", NameValue(state: nvMixed), num(1.5), num(2.25))]
    doAssert render(tx("{vendor:gain}"), m) == @["1p5-2p25"]
    m.vendor = @[fv("gain", NameValue(state: nvMixed), num(-1.5), num(2.25))]
    doAssert render(tx("{vendor:gain}"), m) == @["-1p5 to 2p25"]
    m.vendor = @[fv("label", NameValue(state: nvMixed))]
    doAssert renderProblem(tx("{vendor:label}"), m) ==
      "Line 1: {vendor:label} is not one value in this file.", "a text range was made"
    doAssert vendorFieldsOf(tx("{vendor:b} {vendor:a}", "{stem} {vendor:b}")) == @["b", "a"]
    doAssert vendorFieldsOf(tx("{vendor:b", "{vendor:a}")) == @["a"], "a bad line has none"
    doAssert vendorFieldsOf(tx("{stem}")).len == 0

  block negativeRange:
    ## Seen to fail: with the hyphen kept, `{record}` of -5 to 3 read `-5-3`.
    var v = values()
    v.values[npRecord] = NameValue(state: nvMixed)
    v.firstLast[npRecord] = (first: num(5), last: num(9))
    doAssert render(tx("{record}"), v) == @["5-9"]
    v.firstLast[npRecord] = (first: iv(-5), last: iv(3))
    doAssert render(tx("{record}"), v) == @["-5 to 3"]
    v.firstLast[npRecord] = (first: iv(-9), last: iv(-5))
    doAssert render(tx("{record}"), v) == @["-9 to -5"]
    v.firstLast[npRecord] = (first: num(-0.5), last: num(2))
    doAssert render(tx("{record}"), v) == @["-0p5 to 2"]
    v.firstLast[npRecord] = (first: iv(0), last: iv(3))
    doAssert render(tx("{record:3}"), v) == @["000-003"]

  block tooLong:
    var v = values()
    v.values[npStem] = NameValue(state: nvText, text: repeat('s', 70))
    doAssert renderProblem(tx("C 1 {stem}"), v) == ""
    doAssert renderProblem(tx("C 1 {stem} ok"), v) == ""
    doAssert renderProblem(tx("C 1 FILE {stem}E"), v) == "", "80 characters fit"
    let long = renderProblem(tx("C 1 FILE {stem}EN"), v)
    doAssert long == "Line 1 is 81 characters long once its tokens are filled in; at most 80 fit.",
      long
    doAssert render(tx("C 1 FILE {stem}EN"), v)[0].len == 81, "a long line was cut"

  block renderedCharacters:
    var v = values()
    v.values[npStem] = NameValue(state: nvText, text: "caf\xc3\xa9")
    let why = renderProblem(tx("{stem}"), v)
    doAssert why == "", why
    var w = values()
    w.values[npStem] = NameValue(state: nvText, text: "\xce\xb1")
    doAssert renderProblem(tx("ab {stem}"), w) ==
      "Line 1 column 4 holds a character the header cannot hold."
    doAssert renderProblem(OutputText(name: "a", encoding: teAscii, lines: @["{stem}"]), v) ==
      "Line 1 column 4 holds a character ASCII cannot hold."

  # Written to fail first: with the card put after the carried cards (card `cardsUsed + 1`) the
  # card number and the order checks below fail.
  block surveyPositionCard:
    let dir = createTempDir("viewseg-position-card-", "")
    defer: removeDir(dir)
    let part = dir / "survey.part"
    proc cardAt(n: int; text: string): string = alignLeft(cardPrefix(n) & text, MaxTextLine)
    doAssertRaises IOError:
      writeSurveyPositionsCard(part, teAscii, 0, 0, 0, true)
    let prefix = "tape label"
    let original = prefix & repeat('A', TextHeaderSize) & "binary header"
    writeFile(part, original)
    writeSurveyPositionsCard(part, teAscii, prefix.len, 4, MaxTextLines, false)
    doAssert readFile(part) == original, "a write with no stored positions changed the text"

    # Four provenance cards, then carried cards: the card is number 5 and the carried
    # cards move down one, keeping their text.
    var head = ""
    for n in 1..4: head.add cardAt(n, "provenance " & $n)
    for n in 1..3: head.add cardAt(n, "carried " & $n)
    let tail = repeat(' ', TextHeaderSize - head.len) & "binary header"
    writeFile(part, prefix & head & tail)
    writeSurveyPositionsCard(part, teAscii, prefix.len, 4, 7, true)
    var expected = ""
    for n in 1..4: expected.add cardAt(n, "provenance " & $n)
    expected.add cardAt(5, SurveyPositionsText)
    for n in 1..3: expected.add cardAt(n, "carried " & $n)
    let expectedFile = prefix & expected & tail[MaxTextLine .. ^1]
    doAssert readFile(part) == expectedFile, "the position card is not after the provenance"
    doAssert readFile(part)[prefix.len + 4 * MaxTextLine ..< prefix.len + 5 * MaxTextLine] ==
      "C 5 POSITIONS: from the project's survey".alignLeft(MaxTextLine), "card 5's style"

    # All 38 cards used: the last carried card gives up its place.
    var full = ""
    for n in 1..4: full.add cardAt(n, "provenance " & $n)
    for n in 1..34: full.add cardAt(n, "carried " & $n)
    writeFile(part, prefix & full & "binary header")
    writeSurveyPositionsCard(part, teAscii, prefix.len, 4, MaxTextLines, true)
    var wanted = ""
    for n in 1..4: wanted.add cardAt(n, "provenance " & $n)
    wanted.add cardAt(5, SurveyPositionsText)
    for n in 1..33: wanted.add cardAt(n, "carried " & $n)
    doAssert readFile(part) == prefix & wanted & "binary header",
      "a full header did not drop its last carried card"

    # No carried cards: the card follows the provenance and nothing else moves.
    writeFile(part, original)
    writeSurveyPositionsCard(part, teAscii, prefix.len, 2, 2, true)
    let start = prefix.len + 2 * MaxTextLine
    doAssert readFile(part) == original[0 ..< start] &
      alignLeft("C 3 POSITIONS: from the project's survey", MaxTextLine) &
      original[start + MaxTextLine .. ^1], "the card changed bytes outside card 3"

    # A carried card cut short: nothing is written rather than a header with a torn card.
    # Written to fail first: with the short-read check removed this wrote the card over it.
    let torn = prefix & head[0 ..< 5 * MaxTextLine + 30]
    writeFile(part, torn)
    doAssertRaises IOError:
      writeSurveyPositionsCard(part, teAscii, prefix.len, 4, 7, true)
    doAssert readFile(part) == torn, "a short read of the carried cards changed the file"

  block surveyPositionsRule:
    var keys = TraceKeys()
    keys.rcvX = 1.0
    keys.rcvY = 2.0
    doAssert not surveyPositionsStored(pwKeys, keys, {})
    doAssert surveyPositionsStored(pwKeys, keys, {jgReceiverXy})
    doAssert surveyPositionsStored(pwSlice, keys, {jgReceiverXy})
    doAssert not surveyPositionsStored(pwSlice, keys, {jgSourceStation}, sourcePointMoved = true)
    doAssert surveyPositionsStored(pwKeys, keys, {jgSourceStation}, sourcePointMoved = true)
    doAssert not surveyPositionsStored(pwLike, sentence = "")
    doAssert not surveyPositionsStored(pwLike, sentence = PositionsUnstored)
    doAssert surveyPositionsStored(pwLike, sentence = "Positions were written.")

  echo "toutputtext: ok"

when isMainModule:
  main()
