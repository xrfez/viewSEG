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
## WKT snapshot the library gives; kept in the project's file when it is writable, for
## this run only (and said so) with no project or a read-only one; a code the library
## does not know refused in its words and nothing set; taken away; a survey file's system
## chosen by hand and taken back; the unit of the system first among the map's unit
## sources; what an agent may ask (`ckProjectCrs` is refused, `ckChooseCrs` is not).
##
## Seen to fail: with the project's document not marked changed, "the project's file has
## no system"; with the read-only case writing into the project, "a read-only project was
## changed"; with a bad code set anyway, "a bad code set a system"; with the clear leaving the
## document's system, the line after "set again" failed (`doc.crs.isNone`); with the choice not
## kept, "not chosen"; and, from before: with the writer leaving out the files' systems, "a file's system
## came back"; with the reader taking a node that has neither code nor wkt,
## "(crs (name "nothing"))" was not said; with the identity not compared, "another
## size" kept the system.

import std/[options, os, strutils, times]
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
    c.choose("/d/a.s", CrsDef(code: "EPSG:4267"))
    c.choose("/d/b.s", CrsDef(code: "EPSG:4326"))
    c.choose("/d/a.s", CrsDef(code: "EPSG:4269"))
    doAssert c.files.len == 2 and c.chosenFor("/d/a.s", d) and d.code == "EPSG:4269"
    c.forget("/d/a.s")
    doAssert not c.chosenFor("/d/a.s", d) and c.chosenFor("/d/b.s", d)
    for i in 0 .. MaxCrsChoices:
      c.choose("/d/" & $i, CrsDef(code: "EPSG:4326"))
    doAssert c.files.len == MaxCrsChoices and not c.chosenFor("/d/b.s", d), "bounded"

  block agent_may_ask:
    doAssert ckProjectCrs in Preferences and ckProjectCrs notin Offered,
      "an agent cannot change what the project keeps"
    doAssert ckChooseCrs in Offered and ckChooseCrs notin Preferences

  when HaveCoords:
    withFixtures fx:
      let config = fx.dir / "config"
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
        doAssert st.said("was not set"), "the refusal has no words"
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.mapCrs.isNone and st.unitSources.len == 0
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.said("Ignored \"project crs\""), "nothing to take away is said"
        discard st.shutdown()

      block in_a_project:
        let job = fx.dir / "Job"
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: job)
        doAssert st.settle(st.inProject)
        st.flushFiles()
        doAssert "(crs" notin readFile(documentOf(job))
        st.setNow("banana", "was not set")
        doAssert st.mapCrs.isNone and st.project.doc.crs.isNone, "a bad code set a system"
        doAssert st.said("was not set")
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
        st.setNow("EPSG:2278", "NAD83 / Texas South Central (ftUS) (EPSG:2278)")
        doAssert st.project.doc.crs.get.code == "EPSG:2278", "set again"
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.project.doc.crs.isNone and st.mapCrs.isNone
        st.flushFiles()
        doAssert "(crs" notin readFile(documentOf(job)), "the file still has the system"
        discard st.shutdown()

      block read_only_project:
        let job = fx.dir / "Kept"
        var owner = start(config)
        owner.apply Command(kind: ckNewProject, projectPath: job)
        doAssert owner.settle(owner.inProject and not owner.project.readOnly)
        var st = start(config)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.project.readOnly), "not read-only"
        st.setNow("EPSG:2278", "is now NAD83")
        doAssert st.project.doc.crs.isNone, "a read-only project was changed"
        doAssert st.mapCrs.get.code == "EPSG:2278" and st.said("the project is read-only")
        owner.flushFiles()
        doAssert "(crs" notin readFile(documentOf(job))
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        doAssert st.mapCrs.isNone, "the run's system outlived its project"
        discard st.shutdown()
        discard owner.shutdown()

      block chosen_by_hand:
        var st = start(config)
        let file = fx.dir / "land.p1"
        var d = CrsDef()
        let lines = st.log.nextSerial
        st.apply Command(kind: ckChooseCrs, origin: coAgent, crsChoice: CrsChoice(path: file,
          code: "epsg:4267", byHand: true))
        doAssert st.settle(st.crsChoices.chosenFor(file, d)), "not chosen"
        doAssert d.code == "EPSG:4267" and d.name == "NAD27", d.name
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, code: "nonsense",
          byHand: true))
        doAssert st.settle(st.log.nextSerial > lines + 0 and st.said("was not chosen for land.p1"))
        doAssert st.crsChoices.chosenFor(file, d) and d.code == "EPSG:4267", "a bad code replaced it"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: file, byHand: false))
        doAssert not st.crsChoices.chosenFor(file, d), "not taken back"
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(byHand: true, code: "EPSG:4267"))
        doAssert st.said("names no survey file")
        discard st.shutdown()

  echo "tprojectcrs: done"

when isMainModule:
  main()
