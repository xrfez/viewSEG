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
## - a node that cannot be used (no code and no wkt, an unknown origin, a
##   number where a string is needed) said and left out, the rest of the
##   document read;
## - a child this version does not know, in either node, written back; a
##   project's `crs` kept by a reader that does not know it.
##
## Seen to fail: with the writer leaving out a survey file's system, "a file's
## system came back"; with the reader taking a node that has neither code nor wkt,
## "(crs (name "nothing"))" was not said; with `said` not written, "a file's
## system came back".

import std/[options, strutils, times]
import parseSEG
import viewSEG/core/[crsdef, join, nif, project, projectnif]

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
      d.survey[1].crs = some(SourceCrs(def: Texas, origin: origin))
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
    # A survey file's: an unknown origin, none, no code or wkt, a number for what it said.
    for badCrs in ["(crs (code \"EPSG:4267\") (from nowhere))", "(crs (code \"EPSG:4267\"))",
        "(crs (from user))", "(crs (code \"EPSG:4267\") (from user) (said 5))"]:
      problems.setLen 0
      let back = load(plain.replace("(size 10)", badCrs & " (size 10)"), problems)
      doAssert problems.len >= 1 and "left out" in problems.join("\n"), badCrs
      doAssert back.survey.len == 2 and back.survey[0].crs.isNone and
        back.survey[0].size == 10, "the file is read without it: " & badCrs

  block unknown_children:
    var d = sample()
    d.crs = some(Texas)
    d.survey[0].crs = some(SourceCrs(def: CrsDef(code: "EPSG:4267"), origin: coHeader))
    var text = projectDocument(d)
    text = text.replace("(unit usFeet)", "(unit usFeet) (axisOrder \"enu\")")
    text = text.replace("(from header)", "(from header) (confidence 3 (why \"x\"))")
    let back = load(text, problems)
    doAssert problems.len == 0, $problems
    doAssert back.crs == some(Texas) and back.crsLater.len == 1 and
      back.crsLater[0].tag == "axisOrder"
    doAssert back.survey[0].crsLater.len == 1 and back.survey[0].crsLater[0].tag == "confidence"
    let again = projectDocument(back)
    doAssert "(axisOrder \"enu\")" in again, "an unknown child of a crs is kept"
    doAssert "(confidence 3 (why \"x\"))" in again, "an unknown child of a file's crs is kept"
    let twice = load(again, problems)
    doAssert twice.crsLater == back.crsLater and
      twice.survey[0].crsLater == back.survey[0].crsLater

  echo "tprojectcrs: done"

when isMainModule:
  main()
