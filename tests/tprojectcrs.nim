## The coordinate reference systems in the project document
## (`core/crsdef`, `core/projectnif`), without a window:
##
## - the project's system, with a code (name, unit, dataset version, WKT) and
##   with none (a WKT and `custom`), read back as written;
## - a survey file's system with each of the three origins, and what its
##   header said;
## - strings holding quotes, backslashes, newlines and non-ASCII, and a 4 KiB
##   WKT, read back whole;
## - a document with no system written as it always was;
## - the files' systems as one node, each entry with its copy's name and identity: an
##   entry whose copy is gone, or whose copy is another file under the same name, said
##   and left out; the node kept as it was by a program that does not know it;
## - a node that cannot be used (no code and no wkt, an unknown origin, a
##   number where a string is needed) said and left out, the rest of the
##   document read;
## - a child this version does not know, in either node, written back; a
##   project's `crs` kept by a reader that does not know it.
##
## The commands that set the system (`ckProjectCrs`, `ckChooseCrs`), where the library is
## built in: by code and by a row of the catalog, with the name, unit, dataset version and
## WKT snapshot the library gives; kept in the project's file (its unknown children too);
## for this run only with no project open, dropped when one opens; a read-only project not
## changed (set and clear alike, in words); a code the library does not know, a code that is
## not one system's, one too long or with a control character, and a system that is not
## projected or latitude/longitude on the Earth (vertical, geocentric, compound, three
## dimensions, engineering, another authority) refused in words and nothing set; an answer
## that is not the latest ask for its target dropped (after a clear, after the project
## closes or another opens, a survey file's choice taken back); the same system twice no
## change; a survey file's system chosen by hand and taken back, the 33rd choice naming the
## one dropped; the unit of the system first among the map's unit sources; what an agent may
## ask (`ckProjectCrs` is offered, at keep, `ckChooseCrs` is offered), a 2 MB code included.
##
## A project with a survey imported keeps its system, set or taken away, by a window and by
## an agent alike, in the sentence that says to remove the survey files; with the survey gone
## the change works. An answer that comes after the survey is in is not applied (said once).
## A read-only project that keeps a datum-less file refuses a change or a clearing of that
## file's system, for the window and for an agent at every level, and a late answer, with
## the reason clear would give; nothing is written.
##
## Seen to fail: with the lock not checked, "the locked system changed"; with the answer not
## checked, "a late answer changed the locked system"; with a file's answer taken
## after that file was loaded, "the late answer was stored"; with the project's document not marked changed, "the project's file has
## no system"; with a read-only project written, "a clear in a read-only project" and "a
## read-only project was changed"; with a bad code set anyway, "a bad code set a system";
## with the clear leaving the document's system, `doc.crs.isNone` after "set again"; with
## the choice not kept, "not chosen"; with the clear not making a look-up stale, "a late
## answer came after the clear" (and "an ask lived on after a clear" when nothing was set);
## with a file's ask not dropped when its choice is taken back, "the choice came back"; with
## the kind not checked, "vertical system accepted"; with the code not checked first, "a huge
## code was looked up"; with the same system set again marking the document, "the same
## system changed the document"; with `crsLater` cleared on set, "the unknown child was
## lost"; with the dropped choice not said, "the dropped choice was not said"; with the
## look-ups made stale neither on a project's opening nor on its closing, "the run's system
## came back after the project closed" (either alone is covered by the other); with a
## read-only project that keeps a file still naming the clear steps, or telling an agent
## below keep to raise its level, "a read-only project was told to clear"; with a read-only
## project that keeps no survey still naming the read-only sentence for a session-only file,
## "clear succeeded but the sentence was"; with that answer taken from the last log line, the
## same check failed when a later "No vendor header maps found" note replaced the lock sentence;
## with the copied ignore line using a comma, the whole line was
## "Ignored \"choose crs\", it names no survey file.",
## "Ignored \"choose crs\", it names no system." and
## "Ignored \"read survey units\", a file name was empty.";
## and, from
## before: with the writer leaving out the files' systems, "a file's system came back"; with
## the reader taking a node that has neither code nor wkt, "(crs (name "nothing"))" was not
## said; with the identity not compared, "another size" kept the system.

import std/[importutils, options, os, strutils, times, unicode]
import parseSEG
import viewSEG/core/[coords, crsdef, crsrows, join, nif, project, projectnif]
import viewSEG/core/state {.all.}
import viewSEG/remote/schema
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc setNow(st: var AppState; code, words: string) =
  ## Gives `ckProjectCrs` and waits for the answer: a line of the log with `words`.
  st.apply Command(kind: ckProjectCrs, crsCode: code)
  doAssert st.settle(st.said(words)), "no answer for " & code & ": " & words

const Before = """
(.nif27)
(.vendor "viewSEG")
(project
 (version 1)
 (name "Land 2026")
 (created "2025-11-15T10:02:41Z")
 (data
  (folder (path "../field/day1") (absolute "/mnt/field/day1")))
 (survey
  (file (kind sps) (copy "survey/files/a.sps") (path "../survey/a.sps") (size 10) (modified 0 0) (quick "0000000000000001"))
  (file (kind csv) (role receivers) (copy "survey/files/b.csv") (size 20) (modified 0 0) (quick "0000000000000002"))
  (join (trailingDigits false) (multiComponent false) (coordinates fill) (traceMatch auto) (lineNames))
  (units (survey usFeet) (file feet) (surveyFromHeaders false) (fileFromHeaders false))
  (notes "H20 grid units: US survey feet"))
 (referenceId ""))
"""

proc sample(): ProjectDoc =
  result = ProjectDoc()
  result.name = "Land 2026"
  result.created = initTime(1_763_200_961, 0)
  result.data = @[ProjectPath(path: "../field/day1", absolute: "/mnt/field/day1")]
  result.survey = @[SurveyCopy(kind: jkSps, copy: "survey/files/a.sps",
    original: ProjectPath(path: "../survey/a.sps"), size: 10, quick: 1),
    SurveyCopy(kind: jkCsv, role: crReceivers, copy: "survey/files/b.csv", size: 20, quick: 2)]
  result.units = JoinUnits(survey: suUsFeet, file: suFeet)
  result.notes = @["H20 grid units: US survey feet"]

proc load(text: string; problems: var seq[string]): ProjectDoc =
  problems.setLen 0
  readProject(text, "project.nif", problems)

const TexasCode = CrsDef(code: "EPSG:2278", name: "NAD83 / Texas South Central (ftUS)",
  unit: "usFeet", epsgVersion: "v13.102") ## as a survey file's: no definition repeated

const Texas = CrsDef(code: "EPSG:2278", name: "NAD83 / Texas South Central (ftUS)",
  unit: "usFeet", epsgVersion: "v13.102", wkt: "PROJCRS[\"NAD83\",ID[\"EPSG\",2278]]")

proc main*() =
  var problems: seq[string]

  block nothing_written_without_crs:
    let text = projectDocument(sample())
    doAssert text == Before, "a document with no system is written as it was: " & text
    let back = load(text, problems)
    doAssert problems.len == 0, $problems
    doAssert back.crs.isNone and back.survey[0].crs.isNone

  block project_forms:
    var d = sample()
    d.crs = some(Texas)
    var text = projectDocument(d)
    doAssert "(code \"EPSG:2278\")" in text and "(crs" in text, text
    var back = load(text, problems)
    doAssert problems.len == 0, $problems
    doAssert back.crs == some(Texas), "a project's system came back"
    doAssert projectDocument(back) == text, "written again as it was"
    let custom = CrsDef(wkt: "PROJCRS[\"Local\"]", name: "Site grid", custom: true)
    d.crs = some(custom)
    text = projectDocument(d)
    doAssert "(code" notin text and "(custom true)" in text, text
    back = load(text, problems)
    doAssert problems.len == 0 and back.crs == some(custom), "a system with no code came back"

  block origins:
    var d = sample()
    d.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coHeader,
      said: "H1500 GEODETIC DATUM AS PLOTTED NAD27"))
    d.survey[1].crs = some(SourceCrs(def: CrsDef(code: "EPSG:2278"), origin: coUser))
    for origin in [coHeader, coUser, coAssumed]:
      d.survey[1].crs = some(SourceCrs(def: TexasCode, origin: origin))
      let text = projectDocument(d)
      let back = load(text, problems)
      doAssert problems.len == 0, $problems
      doAssert back.survey[0].crs == d.survey[0].crs, "a file's system came back"
      doAssert back.survey[1].crs == d.survey[1].crs, "the three origins " & $origin
      doAssert back.survey == d.survey
    doAssert "(from header)" in projectDocument(d)

  block odd_strings:
    var d = sample()
    let odd = "a \"quoted\" \\ back\nslash\r\n\ttab é 北京 \x01x"
    d.crs = some(CrsDef(code: "USER:1", name: odd, wkt: odd & "\nline two", unit: "my unit",
      epsgVersion: odd))
    d.survey[0].crs = some(SourceCrs(def: CrsDef(wkt: odd, custom: true), origin: coUser,
      said: odd))
    let back = load(projectDocument(d), problems)
    doAssert problems.len == 0, $problems
    doAssert back.crs == d.crs, "odd strings in the project's system"
    doAssert back.survey[0].crs == d.survey[0].crs, "odd strings in a file's system"

  block long_wkt:
    var d = sample()
    var wkt = "PROJCRS[\"Long\","
    while wkt.len < 4096: wkt.add "AXIS[\"x\",east,ORDER[1]],"
    wkt.add "]"
    d.crs = some(CrsDef(wkt: wkt, custom: true))
    let back = load(projectDocument(d), problems)
    doAssert problems.len == 0 and back.crs.get.wkt == wkt and wkt.len >= 4096

  block bad_nodes:
    # The project's own: nothing usable, a number for a string, a custom that is not a flag.
    let plain = projectDocument(sample())
    for badCrs in ["(crs (name \"nothing\"))", "(crs (code 2278))",
        "(crs (wkt \"x\") (custom maybe))", "(crs (code \"A:1\") (name 7))", "(crs \"loose\")"]:
      problems.setLen 0
      let back = load(plain.replace("(survey", badCrs & "\n (survey"), problems)
      doAssert problems.len >= 1 and "left out" in problems.join("\n"), badCrs
      doAssert back.crs.isNone, "a node with nothing usable is left out: " & badCrs
      doAssert back.survey.len == 2 and back.name == "Land 2026" and back.notes.len == 1,
        "the rest is read: " & badCrs
    # A survey file's entry: an unknown origin, none, no code or wkt, a number for what it
    # said, no identity, a copy that is not there, a copy of another identity.
    var good = sample()
    good.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coUser))
    let goodText = projectDocument(good)
    doAssert "(of \"survey/files/a.sps\"" in goodText, goodText
    let entry = "(crs (code \"EPSG:4267\") (from user))"
    for badCrs in ["(crs (code \"EPSG:4267\") (from nowhere))", "(crs (code \"EPSG:4267\"))",
        "(crs (from user))", "(crs (code \"EPSG:4267\") (from user) (said 5))"]:
      let back = load(goodText.replace(entry, badCrs), problems)
      doAssert problems.len >= 1 and "left out" in problems.join("\n"), badCrs
      doAssert back.survey.len == 2 and back.survey[0].crs.isNone and
        back.survey[0].size == 10, "the file is read without it: " & badCrs
    for (what, text) in [("another name", goodText.replace("(of \"survey/files/a.sps\"",
          "(of \"survey/files/c.sps\"")),
        ("another size", goodText.replace("(of \"survey/files/a.sps\" (size 10)",
          "(of \"survey/files/a.sps\" (size 11)")),
        ("another hash", goodText.replace("(quick \"0000000000000001\") (crs",
          "(quick \"0000000000000009\") (crs")),
        ("no identity", goodText.replace("(of \"survey/files/a.sps\" (size 10)", "(of \"survey/files/a.sps\"")
          )]:
      let back = load(text, problems)
      doAssert back.survey.len == 2 and back.survey[0].crs.isNone and back.survey[1].crs.isNone,
        what
      doAssert problems.len >= 1 and "left out" in problems.join("\n"), what

  block unknown_children:
    var d = sample()
    d.crs = some(Texas)
    d.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coHeader))
    var text = projectDocument(d)
    text = text.replace("(unit usFeet)", "(unit usFeet) (axisOrder \"enu\")")
    text = text.replace("(from header)", "(from header) (confidence 3 (why \"x\"))")
    text = text.replace("(of \"survey/files/a.sps\"", "(of \"survey/files/a.sps\" (extra 1)")
    text = text.replace("(surveycrs", "(surveycrs (other \"y\")")
    let back = load(text, problems)
    doAssert problems.len == 0, $problems
    doAssert back.crs == some(Texas) and back.crsLater.len == 1 and
      back.crsLater[0].tag == "axisOrder"
    doAssert back.survey[0].crsLater.len == 1 and back.survey[0].crsLater[0].tag == "confidence"
    doAssert back.survey[0].crsOfLater.len == 1 and back.surveyCrsLater.len == 1
    let again = projectDocument(back)
    doAssert "(axisOrder \"enu\")" in again, "an unknown child of a crs is kept"
    doAssert "(confidence 3 (why \"x\"))" in again, "an unknown child of a file's crs is kept"
    doAssert "(extra 1)" in again and "(other \"y\")" in again, "unknown children of of and surveycrs"
    let twice = load(again, problems)
    doAssert twice.crsLater == back.crsLater and
      twice.survey[0].crsLater == back.survey[0].crsLater and
      twice.survey[0].crsOfLater == back.survey[0].crsOfLater and
      twice.surveyCrsLater == back.surveyCrsLater

  block older_program:
    # A simulation: the promise itself was checked outside the suite with the released
    # reader and the one before this branch, which both kept the nodes byte for byte.
    # A program that does not know `crs` and `surveycrs` keeps each as a child it does not
    # know and writes it back with `add`: that text is the node's text in the new document,
    # byte for byte, and a document written so reads the same.
    var d = sample()
    d.crs = some(Texas)
    d.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coHeader,
      said: "H1500 NAD27"))
    d.survey[1].crs = some(SourceCrs(def: TexasCode, origin: coAssumed))
    let text = projectDocument(d)
    var older = ""
    var moved: seq[string] = @[]
    for n in parseNif(text, "project.nif"):
      if n.isTree("project"):
        for k in n.kids:
          if k.isTree("crs") or k.isTree("surveycrs"):
            var w = initNifWriter(breakDepth = 2)
            w.open "project"
            w.add k
            w.close
            let one = w.finish
            let body = one[one.find("(project") + len("(project") .. ^1].strip
            let node = body[0 ..< body.len - 1].strip
            doAssert node in text, "kept as it was written: " & node
            moved.add node
    doAssert moved.len == 2
    older = text
    for node in moved: older = older.replace(node, "")
    older = older[0 ..< older.rfind(')')] & "\n " & moved.join("\n ") & ")\n"
    let back = load(older, problems)
    doAssert problems.len == 0, $problems
    doAssert back.crs == d.crs and back.survey[0].crs == d.survey[0].crs and
      back.survey[1].crs == d.survey[1].crs, "a document an older program wrote"

  block size_and_duplicates:
    var d = sample()
    d.crs = some(Texas)
    d.survey[0].crs = some(SourceCrs(def: Texas, origin: coUser))
    let text = projectDocument(d)
    doAssert text.count("PROJCRS") == 1, "a file's code identifies its system: no wkt again"
    doAssert load(text, problems).survey[0].crs.get.def.code == "EPSG:2278"
    # A WKT over the limit is said and its node left out; the check is exported.
    doAssert wktProblem("x".repeat(MaxWktBytes)).len == 0
    doAssert wktProblem("x".repeat(MaxWktBytes + 1)).len > 0
    d.crs = some(CrsDef(wkt: "x".repeat(MaxWktBytes + 1), custom: true))
    let big = load(projectDocument(d), problems)
    doAssert big.crs.isNone and problems.len >= 1 and "(wkt)" in problems.join("\n"), $problems
    # A document that could not be opened again is not to be saved.
    doAssert projectDocumentProblem(text).len == 0
    doAssert "could not be opened again" in projectDocumentProblem("x".repeat(MaxNifBytes + 1))
    # Given twice: the first counts, once said.
    var plain = projectDocument(sample())
    let one = "(crs (code \"A:1\"))"
    let two = "(crs (code \"B:2\"))"
    var back = load(plain.replace("(survey", one & "\n " & two & "\n (survey"), problems)
    doAssert back.crs.get.code == "A:1" and problems.len == 1 and
      "given twice" in problems[0], $problems
    d = sample()
    d.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coUser))
    let doc = projectDocument(d)
    let ofNode = "(of \"survey/files/a.sps\" (size 10) (quick \"0000000000000001\") " &
      "(crs (code \"EPSG:4267\") (from user)))"
    doAssert ofNode in doc
    back = load(doc.replace(ofNode, ofNode & "\n  " &
      ofNode.replace("EPSG:4267", "EPSG:9999")), problems)
    doAssert back.survey[0].crs.get.def.code == "EPSG:4267" and problems.len == 1 and
      "given twice" in problems[0], $problems
    back = load(doc.replace("(surveycrs", "(surveycrs)\n (surveycrs"), problems)
    doAssert back.survey[0].crs.isNone and problems.len == 1 and "given twice" in problems[0],
      $problems

  block damaged_identity:
    var d = sample()
    d.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coUser))
    let doc = projectDocument(d)
    let back = load(doc.replace("(quick \"0000000000000001\") (crs", "(quick \"zz\") (crs"),
      problems)
    doAssert back.survey[0].crs.isNone and problems.len == 1 and
      "no longer" notin problems[0], $problems
    # `custom` is still refused after more problems than the worded list holds.
    var text = projectDocument(sample())
    var junk = ""
    for i in 0 ..< 120: junk.add "(vibRole 5) "
    text = text.replace("(survey", junk & "\n (crs (wkt \"x\") (custom 3))\n (survey")
    let late = load(text, problems)
    doAssert problems.len >= 121 and late.crs.isNone, "a bad custom is refused late"

  block recopied:
    var c = SurveyCopy(copy: "survey/files/a.sps", crs: some(SourceCrs(
      def: CrsDef(code: "EPSG:4267"), origin: coUser)), crsLater: @[NifNode(kind: nkTree,
      tag: "x")])
    c.forgetStatedCrs
    doAssert c.crs.isSome and c.crsLater.len == 1, "the user's choice stays"
    for origin in [coHeader, coAssumed]:
      c.crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: origin))
      c.crsOfLater = @[NifNode(kind: nkTree, tag: "y")]
      c.forgetStatedCrs
      doAssert c.crs.isNone and c.crsLater.len == 0 and c.crsOfLater.len == 0, $origin

  block choices_kept:
    var c = ImportCrs()
    var d = CrsDef()
    doAssert c.choose("/d/a.s", CrsDef(code: "EPSG:4267")) == ""
    discard c.choose("/d/b.s", CrsDef(code: "EPSG:4326"))
    discard c.choose("/d/a.s", CrsDef(code: "EPSG:4269"))
    doAssert c.files.len == 2 and c.chosenFor("/d/a.s", d) and d.code == "EPSG:4269"
    c.forget("/d/a.s")
    doAssert not c.chosenFor("/d/a.s", d) and c.chosenFor("/d/b.s", d)
    var dropped = ""
    for i in 0 .. MaxCrsChoices:
      dropped = c.choose("/d/" & $i, CrsDef(code: "EPSG:4326"))
    doAssert c.files.len == MaxCrsChoices and not c.chosenFor("/d/b.s", d), "bounded"
    doAssert dropped == "/d/0", dropped

  block codes_and_kinds:
    for code in ["EPSG:2278", "epsg:32140", " ESRI:102100 ", "OGC:CRS84", "IAU_2015:30100"]:
      doAssert crsCodeProblem(code) == "", code
    for code in ["banana", "EPSG:4267+5702", "urn:ogc:def:crs:EPSG::2278", "EPSG:", ":2278",
        "+proj=utm +zone=14", "EPSG:22 78"]:
      doAssert crsCodeProblem(code).len > 0, code
    doAssert "single system" in crsCodeProblem("EPSG:4267+5702")
    doAssert "not a coordinate system code" in crsCodeProblem("EPSG:22\n\"x")
    doAssert "not a coordinate system code" in crsCodeProblem("EPSG:" & repeat('9', 100))
    doAssert crsCodeProblem("EPSG:" & repeat('9', MaxCrsCodeBytes - 5)) == ""
    doAssert shownCode("EPSG:" & repeat('9', 2_000_000)).len == MaxCrsCodeBytes + 3
    doAssert shownCode("A\x01B") == "A?B"
    # three-byte characters across the cut: no half character is left
    let wide = shownCode("EPSG:" & repeat("\xE2\x82\xAC", 30))
    doAssert wide == "EPSG:" & repeat('?', MaxCrsCodeBytes - 5) & "..." and
      validateUtf8(wide) == -1, wide
    const Axes = "AXIS[\"a\"],AXIS[\"b\"]"
    doAssert crsKindProblem("EPSG:2278", "PROJCRS[\"x\"," & Axes & "]") == ""
    doAssert crsKindProblem("EPSG:4326", "GEOGCRS[\"x\"," & Axes & "]") == ""
    doAssert "three-dimensional projected" in
      crsKindProblem("EPSG:9895", "PROJCRS[\"x\"," & Axes & ",AXIS[\"c\"]]")
    for (wkt, words) in [("VERTCRS[\"x\"]", "vertical"), ("GEODCRS[\"x\"]", "geocentric"),
        ("COMPOUNDCRS[\"x\"]", "compound"), ("ENGCRS[\"x\"]", "engineering"),
        ("GEOGCRS[\"x\",AXIS[\"a\"],AXIS[\"b\"],AXIS[\"c\"]]", "three-dimensional")]:
      let why = crsKindProblem("EPSG:1", wkt)
      doAssert words in why and "the project needs a projected or a latitude/longitude system" in
        why, why
    doAssert "another body" in crsKindProblem("IAU_2015:30100", "PROJCRS[\"x\"," & Axes & "]")
    doAssert wktProblem(repeat('x', MaxWktBytes + 1)).len > 0 and wktProblem("PROJCRS[]") == "",
      "the WKT's length cap"

  block agent_may_ask:
    doAssert ckProjectCrs in Offered and ckProjectCrs notin Preferences,
      "an agent at keep can set the project's coordinate system"
    doAssert ckChooseCrs in Offered and ckChooseCrs notin Preferences

  block ignore_lines_whole:
    # The copied ignore lines must equal the line `ignore` logs, the whole line.
    var st = initAppState()
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice())
    doAssert st.log[st.log.len - 1].text ==
      "Ignored \"choose crs\": it names no survey file.", st.log[st.log.len - 1].text
    st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: "a.s", byHand: true))
    doAssert st.log[st.log.len - 1].text ==
      "Ignored \"choose crs\": it names no system.", st.log[st.log.len - 1].text
    st.apply Command(kind: ckSurveyUnits, unitsOf: @[JoinFile()])
    doAssert st.log[st.log.len - 1].text ==
      "Ignored \"read survey units\": a file name was empty.", st.log[st.log.len - 1].text
    discard st.shutdown()

  when HaveCoords:
    privateAccess(ProjectState)
    privateAccess(AppState)
    withFixtures fx:
      let config = fx.dir / "config"
      let readOnlyWords = "The project is read-only: its coordinate system is not changed."

      proc idle(st: AppState): bool =
        ## Every look-up has ended; their answers are not taken in yet.
        waitUntil(st.jobs.active.len == 0)

      proc lastText(st: AppState): string =
        if st.log.len == 0: "" else: st.log[st.log.len - 1].text

      proc refusalSince(st: AppState; at: int; source, part: string): string =
        ## The warning `source` added at or after log index `at` whose text holds
        ## `part`: the answer of the command issued then, not a later line of another job.
        for i in at ..< st.log.len:
          let e = st.log[i]
          if e.severity == sevWarning and e.source == source and part in e.text:
            return e.text

      proc newProject(st: var AppState; dir: string) =
        st.apply Command(kind: ckNewProject, projectPath: dir)
        doAssert st.settle(st.inProject and st.project.dir == canonical(dir))

      block no_project_runs_only:
        var st = start(config)
        st.setNow("epsg:2278", "is now NAD83")
        let crs = st.mapCrs
        doAssert crs.isSome and crs.get.code == "EPSG:2278", "the code is as the library has it"
        doAssert crs.get.name == "NAD83 / Texas South Central (ftUS)" and crs.get.unit == "usFeet"
        doAssert crs.get.epsgVersion.len > 0 and crs.get.wkt.startsWith("PROJCRS"), $crs
        doAssert st.said("for this run only") and st.said("NAD83 / Texas South Central")
        doAssert st.unitSources[0] == ("the coordinate system chosen for this run", suUsFeet)
        st.setNow("EPSG:99999999", "was not set")
        doAssert st.mapCrs.get.code == "EPSG:2278", "a bad code set a system"
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.mapCrs.isNone and st.unitSources.len == 0
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.said("Ignored \"project crs\""), "nothing to take away is said"
        discard st.shutdown()

      block kinds_refused:
        var st = start(config)
        for (code, words) in [("EPSG:5703", "vertical system"), ("EPSG:4978", "geocentric system"),
            ("EPSG:7406", "compound system"), ("EPSG:4979", "three-dimensional"),
            ("EPSG:9895", "three-dimensional projected"), ("IAU_2015:30100", "another body"),
            ("EPSG:4267+5702", "single system")]:
          st.setNow(code, words)
          doAssert st.mapCrs.isNone, "vertical system accepted: " & code
          doAssert st.said("the project needs a projected or a latitude/longitude system") or
            "single" in words
        st.setNow("EPSG:2278", "is now NAD83")
        st.setNow("EPSG:32140", "(EPSG:32140), in metres")
        st.setNow("EPSG:2169", "(EPSG:2169), in metres") # 2D, as EPSG:9895 is not
        st.setNow("EPSG:4326", "(EPSG:4326), in degrees")
        doAssert st.mapCrs.get.code == "EPSG:4326" and st.mapCrs.get.unit == "degrees"
        doAssert st.unitSources[0] == ("the coordinate system chosen for this run", suDegrees)
        doAssert st.unitsDisagree == "", "a geographic system disagrees with nothing"
        discard st.shutdown()

      block many_file_asks:
        var st = start(config)
        for i in 0 .. 8 * MaxCrsChoices + 1:
          st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(
            path: fx.dir / ("w" & $i & ".p1"), code: "EPSG:4267", byHand: true))
        doAssert st.said("257 coordinate system look-ups for survey files were still waiting"),
          "the dropped file asks were not said"
        discard st.shutdown()

      block huge_code:
        var st = start(config)
        let jobs = st.jobs.list.len
        let huge = "EPSG:" & repeat('9', 2_000_000)
        st.apply Command(kind: ckProjectCrs, origin: coAgent, crsCode: huge)
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(
          path: fx.dir / "a.s", code: huge, byHand: true))
        st.apply Command(kind: ckProjectCrs, crsCode: "A\x01B:1")
        doAssert st.jobs.list.len == jobs, "a huge code was looked up"
        var bytes = 0
        for e in st.log: bytes = max(bytes, e.text.len)
        doAssert st.said("not a coordinate system code") and bytes < 400, $bytes
        doAssert not st.said("\x01"), "a control character in the words"
        discard st.shutdown()

      block late_answers:
        # A clear after an ask: the answer, taken in later, changes nothing.
        var st = start(config)
        st.setNow("EPSG:2278", "is now NAD83")
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32140")
        doAssert st.idle
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.settle(true) and st.mapCrs.isNone, "a late answer came after the clear"
        # A clear refused (nothing is set) still ends the ask before it.
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
        doAssert st.idle
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.said("no coordinate system is set")
        doAssert st.settle(true) and st.mapCrs.isNone, "an ask lived on after a clear"
        # Two asks: the later one is the system.
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32140")
        doAssert st.settle(st.mapCrs.isSome)
        doAssert st.idle and st.settle(true)
        doAssert st.mapCrs.get.code == "EPSG:32140", "an older answer replaced the later ask"
        discard st.shutdown()

        # The same in a project: the file has none.
        let job = fx.dir / "Late"
        var pr = start(config)
        pr.newProject(job)
        pr.setNow("EPSG:2278", "is now NAD83")
        pr.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32140")
        doAssert pr.idle
        pr.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert pr.settle(true)
        pr.flushFiles()
        doAssert pr.project.doc.crs.isNone and "(crs" notin readFile(documentOf(job)),
          "a late answer came after the clear"
        discard pr.shutdown()
        # An answer to an ask made with no project, taken in after one opened (it can only
        # come so late by being handed in after the open is taken in: it is built here).
        var run = start(config)
        run.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
        let asked = run.crsSerial
        doAssert run.idle and run.settle(run.mapCrs.isSome)
        run.newProject(fx.dir / "Opened")
        run.takeCrs(Msg(kind: mkCrsChecked, crsFor: cfProject, crsAsk: asked,
          crsDef: CrsDef(code: "EPSG:2278", name: "NAD83 / Texas South Central (ftUS)",
          unit: "usFeet")))
        doAssert run.project.doc.crs.isNone and run.mapCrs.isNone and run.runCrs.isNone,
          "an answer reached the project opened later"
        discard run.shutdown()
        pr = start(config)
        pr.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert pr.settle(pr.inProject)
        # An answer after the project closed and another opened.
        pr.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
        doAssert pr.idle
        pr.apply Command(kind: ckCloseProject)
        doAssert pr.settle(not pr.inProject)
        pr.newProject(fx.dir / "Other")
        doAssert pr.settle(true) and pr.mapCrs.isNone and pr.project.doc.crs.isNone,
          "an answer reached the project opened later"
        discard pr.shutdown()

      block file_taken_back:
        var st = start(config)
        let file = fx.dir / "land.p1"
        var d = CrsDef()
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, code: "EPSG:4267",
          byHand: true))
        doAssert st.idle
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, byHand: false))
        doAssert st.settle(true) and not st.crsChoices.chosenFor(file, d), "the choice came back"
        discard st.shutdown()

      block run_dropped_when_a_project_opens:
        var st = start(config)
        st.setNow("EPSG:2278", "is now NAD83")
        st.newProject(fx.dir / "Opens")
        doAssert st.mapCrs.isNone, "the run's system showed in a project that names none"
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        doAssert st.mapCrs.isNone, "the run's system came back after the project closed"
        discard st.shutdown()

      block in_a_project:
        let job = fx.dir / "Job"
        var st = start(config)
        st.newProject(job)
        st.flushFiles()
        doAssert "(crs" notin readFile(documentOf(job))
        st.setNow("banana", "was not set")
        doAssert st.mapCrs.isNone and st.project.doc.crs.isNone, "a bad code set a system"
        # by a row of the list the chooser shows
        st.needCrsCatalog()
        doAssert st.settle(st.crsCatalog.status != catLoading)
        doAssert st.crsCatalog.status == catReady, st.crsCatalog.reason
        var code = ""
        for r in st.crsCatalog.rows:
          if r.number == 32140: code = r.code
        doAssert code == "EPSG:32140"
        st.setNow(code, "is now NAD83")
        doAssert st.project.doc.crs.get.code == "EPSG:32140"
        doAssert st.said("The project's coordinate system is now NAD83 / Texas South Central")
        doAssert st.unitSources[0] == ("the project's coordinate system", suMetres),
          "the system's unit is not the map's first"
        st.flushFiles()
        var problems: seq[string]
        let back = load(readFile(documentOf(job)), problems)
        doAssert problems.len == 0 and back.crs.isSome, "the project's file has no system"
        doAssert back.crs.get.code == "EPSG:32140" and back.crs.get.unit == "metres" and
          back.crs.get.wkt == st.project.doc.crs.get.wkt
        # the same system again: said, and the document is not changed
        let rev = st.project.docRev
        st.setNow("epsg:32140", "coordinate system already")
        doAssert st.project.docRev == rev, "the same system changed the document"
        st.setNow("EPSG:2278", "NAD83 / Texas South Central (ftUS) (EPSG:2278)")
        doAssert st.project.doc.crs.get.code == "EPSG:2278", "set again"
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.project.doc.crs.isNone and st.mapCrs.isNone
        st.flushFiles()
        doAssert "(crs" notin readFile(documentOf(job)), "the file still has the system"
        discard st.shutdown()

      block unknown_children_kept:
        let job = fx.dir / "Later"
        var made = start(config)
        made.newProject(job)
        discard made.shutdown()
        var problems: seq[string]
        var doc = load(readFile(documentOf(job)), problems)
        doc.crs = some(CrsDef(code: "EPSG:4326"))
        doc.crsLater = @[NifNode(kind: nkTree, tag: "later")]
        writeFile(documentOf(job), projectDocument(doc))
        var st = start(config)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.mapCrs.isSome)
        st.setNow("EPSG:2278", "is now NAD83")
        st.flushFiles()
        doAssert "(later" in readFile(documentOf(job)), "the unknown child was lost"
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        st.flushFiles()
        doAssert "(later" notin readFile(documentOf(job)) and st.project.doc.crsLater.len == 0,
          "taking the system away leaves its unknown children"
        discard st.shutdown()

      block read_only_project:
        let job = fx.dir / "Kept"
        var owner = start(config)
        owner.newProject(job)
        owner.setNow("EPSG:32140", "is now NAD83")
        owner.flushFiles()
        var st = start(config)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.project.readOnly and st.mapCrs.isSome)
        let rev = st.project.docRev
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.said(readOnlyWords) and st.mapCrs.get.code == "EPSG:32140",
          "a clear in a read-only project"
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
        doAssert st.settle(true) and st.mapCrs.get.code == "EPSG:32140",
          "a read-only project was changed"
        doAssert st.project.docRev == rev and not st.said("taken away for this run only")
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        discard owner.shutdown()
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and not st.project.readOnly)
        doAssert st.project.doc.crs.get.code == "EPSG:32140" and
          st.unitSources[0] == ("the project's coordinate system", suMetres),
          "the file's system after the project opened writable"
        discard st.shutdown()

      block locked_with_survey:
        let job = fx.dir / "Locked"
        var st = start(config)
        st.newProject(job)
        st.setNow("EPSG:32140", "is now NAD83")
        # A survey in the project (its document holds the copies), as an import leaves it.
        st.project.doc.survey = sample().survey
        let rev = st.project.docRev
        for code in ["EPSG:2278", ""]:
          st.apply Command(kind: ckProjectCrs, crsCode: code)
          doAssert st.said(CrsLockedWords) and st.said("remove the survey files to change it")
          doAssert st.settle(st.idle) and st.mapCrs.get.code == "EPSG:32140",
            "the locked system changed: " & code
        doAssert st.project.docRev == rev and not st.said("is now NAD83 (EPSG:2278")
        st.apply Command(kind: ckProjectCrs, origin: coAgent, crsCode: "EPSG:2278")
        doAssert st.settle(st.idle) and st.mapCrs.get.code == "EPSG:32140",
          "an agent changed the locked system"
        st.flushFiles()
        doAssert "EPSG:32140" in readFile(documentOf(job)), "the file lost its system"
        # The survey files removed: the change works again.
        st.apply Command(kind: ckClearSurvey)
        doAssert st.settle(not st.project.doc.hasSurvey), "the survey was not cleared"
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
        doAssert st.settle(st.mapCrs.get.code == "EPSG:2278"), "no change after the survey went"
        discard st.shutdown()

      block locked_answer_late:
        let job = fx.dir / "LockedLate"
        var st = start(config)
        st.newProject(job)
        st.setNow("EPSG:32140", "is now NAD83")
        st.flushFiles()
        let rev = st.project.docRev
        let before = readFile(documentOf(job))
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278") # the look-up is in flight
        st.project.doc.survey = sample().survey # the survey is in before its answer is taken
        doAssert st.settle(st.said(CrsLockedWords)), "the late answer was not refused"
        doAssert st.settle(st.idle) and st.mapCrs.get.code == "EPSG:32140",
          "a late answer changed the locked system"
        var told = 0
        for e in st.log:
          if CrsLockedWords in e.text: inc told
        doAssert told == 1, "the sentence was logged " & $told & " times"
        st.project.doc.survey = @[]
        st.flushFiles()
        doAssert st.project.docRev == rev and readFile(documentOf(job)) == before,
          "the late answer changed the project"
        discard st.shutdown()

      block file_answer_late:
        let job = fx.dir / "FileLate"
        var st = start(config)
        st.newProject(job)
        let file = fx.dir / "late.p1"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, code: "EPSG:4326",
          byHand: true))
        # The look-up is in flight. The file is loaded before its answer is taken.
        st.project.doc.survey = @[SurveyCopy(kind: jkP1, copy: "survey/files/late.p1",
          original: ProjectPath(absolute: file))]
        doAssert st.settle(st.said("clear the survey (Project > Clear survey)")),
          "the late answer was not refused"
        doAssert st.settle(st.idle)
        var picked = CrsDef()
        doAssert not st.crsChoices.chosenFor(file, picked), "the late answer was stored"
        doAssert st.project.doc.survey[0].crs.isNone, "the late answer was kept on the copy"
        var told = 0
        for e in st.log:
          if "cannot be changed while the survey is loaded" in e.text: inc told
        doAssert told == 1, "the sentence was logged " & $told & " times"
        discard st.shutdown()

      block file_answer_late_agent:
        # A late answer uses the asker's origin and the level now, so an agent below
        # keep is not told to clear a survey the project keeps.
        let job = fx.dir / "FileLateAgent"
        var st = start(config)
        st.newProject(job)
        let file = fx.dir / "lateagent.p1"
        st.agentLevel = alChange
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(path: file,
          code: "EPSG:4326", byHand: true))
        st.project.doc.survey = @[SurveyCopy(kind: jkP1, copy: "survey/files/lateagent.p1",
          original: ProjectPath(absolute: file))]
        doAssert st.settle(st.said("\"clear survey\" needs keep; this run is at change.")),
          "an agent below keep was not told it needs keep"
        doAssert not st.said("clear the survey"), "an agent below keep was told to clear"
        var picked = CrsDef()
        doAssert not st.crsChoices.chosenFor(file, picked), "the late answer was stored"
        discard st.shutdown()

        st = start(config)
        st.newProject(fx.dir / "FileLateRaised")
        st.agentLevel = alChange
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(path: file,
          code: "EPSG:4326", byHand: true))
        st.agentLevel = alKeep
        st.project.doc.survey = @[SurveyCopy(kind: jkP1, copy: "survey/files/lateagent.p1",
          original: ProjectPath(absolute: file))]
        doAssert st.settle(st.said("clear the survey (Project > Clear survey)")),
          "a raised level was still told it needs keep"
        doAssert not st.said("needs keep"), "a raised level was told it needs keep"
        discard st.shutdown()

      block read_only_kept_file:
        # A read-only project keeps a datum-less file. choose crs names the reason clear
        # would give, at keep and below keep, for the window and for an agent, and for
        # a late answer. Clear is refused. Nothing is written.
        let file = fx.dir / "rokept.p1"
        var lf = PLogicalFile(format: pfP1, header: @["H0100 angles and no datum"])
        var rec = initP1Record()
        (rec.lineName, rec.pointName, rec.point) = ("1", "1", 1.0)
        (rec.longitude, rec.latitude) = (-97.5, 28.0)
        lf.records.add rec
        doAssert writeP1(P1File(files: @[lf]), file).len == 0
        let job = fx.dir / "ReadOnlyKept"
        var owner = start(config)
        owner.newProject(job)
        owner.setNow("EPSG:32140", "is now NAD83")
        owner.project.doc.survey = @[SurveyCopy(kind: jkP1, copy: "survey/files/rokept.p1",
          original: ProjectPath(absolute: file),
          crs: some(SourceCrs(def: CrsDef(code: "EPSG:4267", name: "NAD27"), origin: coUser)))]
        owner.projectChanged()
        owner.flushFiles()
        let before = readFile(documentOf(job))
        doAssert "EPSG:4267" in before and "rokept.p1" in before, "the kept choice was not written"
        var st = start(config)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.project.readOnly and st.project.doc.hasSurvey and
          st.project.doc.survey[0].crs.get.def.code == "EPSG:4267" and st.jobs.active.len == 0),
          st.lastText
        let kept = st.project.doc.survey[0].original.absolute
        doAssert kept.extractFilename == "rokept.p1", kept
        proc refused(name: string): string =
          "The coordinate system of " & name &
            " cannot be changed while the survey is loaded. the project is open read-only (" &
            st.project.whyReadOnly & ")"
        proc ask(st: var AppState; origin: CommandOrigin; level: AgentLevel; byHand: bool) =
          st.agentLevel = level
          let at = st.log.len
          st.apply Command(kind: ckChooseCrs, origin: origin, crsChoice: CrsChoice(path: kept,
            code: "EPSG:4326", byHand: byHand))
          doAssert st.settle(st.jobs.active.len == 0)
          let sentence = st.refusalSince(at, "project", "rokept.p1")
          doAssert sentence == refused("rokept.p1"),
            "a read-only project was told to clear: " & sentence
          var picked = CrsDef()
          doAssert not st.crsChoices.chosenFor(kept, picked), "a refused choice was stored"
        ask(st, coWindow, alKeep, true)
        ask(st, coAgent, alKeep, true)
        ask(st, coAgent, alWrite, true)
        ask(st, coAgent, alChange, true)
        ask(st, coAgent, alLook, true)
        ask(st, coWindow, alKeep, false)
        ask(st, coAgent, alChange, false)
        let copyPath = st.project.dir.partOf(st.project.doc.survey[0].copy)
        let copyFrom = st.log.len
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: copyPath,
          code: "EPSG:4326", byHand: true))
        doAssert st.settle(st.jobs.active.len == 0)
        let copySaid = st.refusalSince(copyFrom, "project", "rokept.p1")
        doAssert copySaid == refused("rokept.p1"), copySaid
        let clearFrom = st.log.len
        st.apply Command(kind: ckClearSurvey)
        let clearSaid = st.refusalSince(clearFrom, "commands", "clear survey")
        doAssert "open read-only" in clearSaid, clearSaid
        doAssert st.project.doc.survey[0].crs.get.def.code == "EPSG:4267"
        st.flushFiles()
        doAssert readFile(documentOf(job)) == before, "a read-only project was written"
        # A look-up that answers after the file is loaded says the same, at keep and below.
        let late = fx.dir / "rolate.p1"
        writeFile(late, readFile(file))
        st.agentLevel = alChange
        let lateFrom = st.log.len
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(path: late,
          code: "EPSG:4326", byHand: true))
        st.project.doc.survey.add SurveyCopy(kind: jkP1, copy: "survey/files/rolate.p1",
          original: ProjectPath(absolute: late))
        doAssert st.settle(st.jobs.active.len == 0)
        let lateSaid = st.refusalSince(lateFrom, "project", "rolate.p1")
        doAssert lateSaid == refused("rolate.p1"), lateSaid
        var picked = CrsDef()
        doAssert not st.crsChoices.chosenFor(late, picked), "the late answer was stored"
        let lateW = fx.dir / "rolatew.p1"
        writeFile(lateW, readFile(file))
        let lateWFrom = st.log.len
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: lateW, code: "EPSG:4326",
          byHand: true))
        st.project.doc.survey.add SurveyCopy(kind: jkP1, copy: "survey/files/rolatew.p1",
          original: ProjectPath(absolute: lateW))
        doAssert st.settle(st.jobs.active.len == 0)
        let lateWSaid = st.refusalSince(lateWFrom, "project", "rolatew.p1")
        doAssert lateWSaid == refused("rolatew.p1"), lateWSaid
        st.flushFiles()
        doAssert readFile(documentOf(job)) == before, "the late answer wrote the project"
        discard st.shutdown()
        discard owner.shutdown()

      block sentence_follows_clear:
        # The lock sentence equals the clear steps exactly when clear then succeeds, and
        # otherwise names the reason clear gave. The sentence is the warning this command
        # added (source project, the file's name), not the last log line: a later note can
        # land after settle. Seen to fail first: a read-only project that keeps no survey,
        # with a session-only file, was told the read-only sentence although clear then
        # succeeded; with the last log line, a later "No vendor header maps found" note
        # replaced the lock sentence.
        let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "land.s"
        let file = fx.dir / "session.s"
        copyFile(sample, file)
        proc stepsFor(name: string): string =
          "The coordinate system of " & name &
            " cannot be changed while the survey is loaded: clear the survey " &
            "(Project > Clear survey), choose the system, then load the survey files again."
        proc one(readOnly, kept: bool; origin: CommandOrigin; level: AgentLevel;
            tag: string): string =
          let job = fx.dir / ("sf" & tag)
          var st = start(config)
          var holder: AppState
          var haveHolder = false
          if readOnly:
            holder = start(config)
            haveHolder = true
            holder.newProject(job)
            if kept:
              holder.project.doc.survey = @[SurveyCopy(kind: jkSps,
                copy: "survey/files/session.s", original: ProjectPath(absolute: file))]
              holder.projectChanged()
              holder.flushFiles()
            st.apply Command(kind: ckOpenProject, projectPath: job)
            if not st.settle(st.inProject and st.project.readOnly and
                st.jobs.active.len == 0):
              result = tag & ": not opened read-only: " & st.lastText
          else:
            st.newProject(job)
            if kept:
              st.project.doc.survey = @[SurveyCopy(kind: jkSps,
                copy: "survey/files/session.s", original: ProjectPath(absolute: file))]
          if result.len == 0 and not kept:
            st.apply Command(kind: ckLoadSurvey, paths: @[file])
            if not st.settle(st.survey.findFile(file) >= 0 and st.jobs.active.len == 0):
              result = tag & ": the file did not load: " & st.lastText
          if result.len == 0:
            let path = if kept: st.project.doc.survey[0].original.absolute else: file
            let name = path.extractFilename
            st.agentLevel = level
            let at = st.log.len
            st.apply Command(kind: ckChooseCrs, origin: origin, crsChoice: CrsChoice(
              path: path, code: "EPSG:4326", byHand: true))
            if not st.settle(st.jobs.active.len == 0):
              result = tag & ": the choice did not finish: " & st.lastText
            else:
              let sentence = st.refusalSince(at, "project", name)
              let had = st.surveyInEffect
              let clearFrom = st.log.len
              st.apply Command(kind: ckClearSurvey, origin: origin)
              let cleared = had and not st.surveyInEffect
              let steps = stepsFor(name)
              if sentence.len == 0:
                result = tag & ": the choice logged no refusal"
              elif cleared:
                if sentence != steps:
                  result = tag & ": clear succeeded but the sentence was: " & sentence
              else:
                let told = st.refusalSince(clearFrom, "commands", $ckClearSurvey)
                let prefix = "Ignored \"" & $ckClearSurvey & "\": "
                if not told.startsWith(prefix) or told.len < prefix.len + 1 or
                    told[^1] != '.':
                  result = tag & ": clear neither succeeded nor refused: " & told
                else:
                  let why = told[prefix.len .. ^2]
                  if why notin sentence:
                    result = tag & ": the sentence did not name the reason\n  " &
                      sentence & "\n  " & why
                  elif sentence == steps:
                    result = tag & ": clear failed but the sentence was the steps"
          discard st.shutdown()
          if haveHolder: discard holder.shutdown()
        var missed: seq[string] = @[]
        # read-only session-only first, so that cell is the failure seen first
        for readOnly in [true, false]:
          for kept in [false, true]:
            for who in [(origin: coWindow, level: alKeep, name: "window"),
                (origin: coAgent, level: alChange, name: "below"),
                (origin: coAgent, level: alKeep, name: "keep")]:
              let tag = (if readOnly: "ro" else: "wr") & (if kept: "K" else: "S") & who.name
              let got = one(readOnly, kept, who.origin, who.level, tag)
              if got.len > 0: missed.add got
        doAssert missed.len == 0, missed.join("\n")

      block chosen_by_hand:
        var st = start(config)
        let file = fx.dir / "land.p1"
        var d = CrsDef()
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(path: file,
          code: "epsg:4267", byHand: true))
        doAssert st.settle(st.crsChoices.chosenFor(file, d)), "not chosen"
        doAssert d.code == "EPSG:4267" and d.name == "NAD27", d.name
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, code: "nonsense",
          byHand: true))
        doAssert st.said("was not chosen for land.p1")
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, code: "EPSG:5703",
          byHand: true))
        doAssert st.settle(st.said("vertical system"))
        doAssert st.crsChoices.chosenFor(file, d) and d.code == "EPSG:4267",
          "a bad code replaced it"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, byHand: false))
        doAssert not st.crsChoices.chosenFor(file, d), "not taken back"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(byHand: true, code: "EPSG:4267"))
        doAssert st.said("names no survey file")
        for i in 0 .. MaxCrsChoices:
          let path = fx.dir / ("f" & $i & ".p1")
          st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path,
            code: "EPSG:4267", byHand: true))
          doAssert st.settle(st.crsChoices.chosenFor(path, d))
        doAssert st.said("The coordinate system chosen for f0.p1 is forgotten"),
          "the dropped choice was not said"
        doAssert st.crsChoices.files.len == MaxCrsChoices
        discard st.shutdown()

  echo "tprojectcrs: done"

when isMainModule:
  main()
