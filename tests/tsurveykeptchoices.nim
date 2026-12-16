## Kept SPS choices for a copy and an interrupted import. Omitting the choices
## changes the file lines. Accepting a broken field or skipping the range check
## leaves a partial description or loses the warning. Writing absent ranges as
## numbers changes the entry, and ignoring kind leaves SPS choices on SEG P1.
import std/[assertions, options, strutils]
import parseSEG
import viewSEG/core/[join, project, projectnif]
import viewSEG/core/app/surveyrequest

const
  DefaultLine =
    """(file (kind sps) (copy "survey/files/r.sps") (path "../survey/r.sps")""" &
    """ (size 10) (modified 0 0) (quick "0000000000000001"))"""
  ForcedLine =
    """(file (kind sps) (readAs receivers) (headerLines 14)""" &
    """ (copy "survey/files/r.txt") (path "../r.txt") (size 9) (modified 0 0)""" &
    """ (quick "00000000000000a2"))"""
  PickedLine =
    """(file (kind sps) (revision "1.0") (headerLines 3) (points (line 2 17)""" &
    """ (point 18 25) (index 26 26) (code 27 28) (staticCorrection 29 32)""" &
    """ (pointDepth 33 36) (seismicDatum 37 40) (upholeTime 41 42) (waterDepth 43 45)""" &
    """ (easting 46 54) (northing 55 65) (elevation 66 71) (dayOfYear 72 74) (time))""" &
    """ (copy "survey/files/s.sps")"""

func picked(): SpsChoices =
  var cols = specPointColumns(sps10)
  cols[pfWater] = Columns(first: 43, last: 45)
  cols[pfEasting] = Columns(first: 46, last: 54)
  cols[pfNorthing] = Columns(first: 55, last: 65)
  cols[pfTime] = Columns()
  result = initSpsChoices(revision = sps10, headerLines = 3, pointColumns = some(cols))

proc checkDocument() =
  var doc = ProjectDoc(name: "Land")
  let r = ProjectPath(path: "../r.txt")
  let s = ProjectPath(path: "../s.sps")
  doc.survey = @[SurveyCopy(copy: "survey/files/r.sps",
    original: ProjectPath(path: "../survey/r.sps"), size: 10, quick: 1),
    SurveyCopy(copy: "survey/files/r.txt", original: r, size: 9, quick: 0xa2,
      choices: initSpsChoices(readAs = sraReceivers, headerLines = 14)),
    SurveyCopy(copy: "survey/files/s.sps", original: s, choices: picked())]
  let both = initSpsChoices(sps10, picked().pointColumns, some(specRelationColumns(sps21)), 3)
  doc.importing = @[ImportFile(original: s, choices: both)]
  let text = doc.projectDocument
  doAssert DefaultLine in text, "default entry changed"
  doAssert ForcedLine in text and PickedLine in text, "wrong SPS choices"
  doAssert "(relations (fieldTape 2 7) (fieldRecord 8 15)" in text, "lost relation map"
  var warnings: seq[string] = @[]
  let back = readProject(text, "project.nif", warnings)
  doAssert warnings.len == 0, $warnings
  doAssert back.survey == doc.survey and back.importing == doc.importing, "changed choices"
  let p1 = readProject(text.replace("(kind sps)", "(kind p1)"), "project.nif", warnings)
  doAssert p1.survey[1].choices == SpsChoices() and p1.importing[0].choices == SpsChoices(),
    "P1 kept SPS choices"
  for (old, bad) in [("(time)", "(unknown)"), ("(time)", ""), ("(time)", "(time) (time)"),
      ("(time)", "(line 2 17)"), ("(time)", "1"), ("(time)", "(time 0 0)"), ("(time)", "(time 75)"),
      ("(time)", "(time 75 80 81)"), ("(time)", "(time 75 x)"),
      ("(point 18 25)", "(point 17 25)"), ("(line 2 17)", "(line 2 9223372036854775807)"),
      ("(headerLines 3)", "(headerLines -1)"), ("(headerLines 3)", "(headerLines 3 4)"),
      ("(headerLines 3)", "(headerLines 1) (headerLines 2)"),
      ("(headerLines 3)", "(headerLines none)"), ("(headerLines 3)", "(readAs other)"),
      ("(headerLines 3)", "(readAs \"sources\")"), ("(revision \"1.0\")", "(revision \"7\")")]:
    warnings.setLen 0
    let broken = readProject(text.replace(old, bad), "project.nif", warnings)
    doAssert warnings.len == 2, "expected one warning per entry for " & bad
    for warning in warnings:
      doAssert "columns kept for s.sps" in warning and "read by the specification" in warning
    doAssert broken.survey.len == 3 and broken.survey[1] == doc.survey[1]
    doAssert broken.survey[2].copy == doc.survey[2].copy and broken.importing.len == 1
    doAssert broken.survey[2].choices == SpsChoices() and
      broken.importing[0].choices == SpsChoices(), "partial choices for " & bad

proc main*() =
  ## Checks SPS descriptions in the project document.
  checkDocument()

when isMainModule: main()
