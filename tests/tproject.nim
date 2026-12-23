## A project's parts on their own (`core/project`, `core/projectnif`), without a window.
##
## - the project document read back as written (its data folders, its
##   survey's listed originals, the import's options and units,
##   the absence of obsolete binary metadata, the plot's filters, the display presets,
##   the output name patterns and which one is chosen),
##   a later version's parts kept and written back, a newer version said, a
##   document that is not one refused;
## - paths kept relative to the project folder and absolute, looked for in
##   that order and then beside the project (a project handed over with its
##   data beside it), and a folder re-pointed when its drive moved;
## - the column map used last is written and read with a stored log's map, and a
##   hostile node is left out.
##
## Seen to fail: with `lastPart` not reading both separators or `isInside` comparing as given,
## the Windows-path assertions after the `isInside` check. With `lastPart` using the folded key,
## Windows loses the case of the stored name. With exact spelling for Locate's name match,
## the name with a trailing separator misses its row. With the lookup bounds check removed,
## Locate reads past the available lookup results.
## With `localProjectPath.parentDir` taking the stored Locate parent, UNC and doubled-separator
## paths miss their siblings and locating `/data` re-points `/other`.
## Omitting the relative branch of `matchesOriginal` lost the relative original.
## Omitting unheld entries from the survey node lost the only entry on save.
## With a slash-only original, the protection check missed the normalized Windows path.
## Writing the old binary survey metadata again left a store node in the document.
## Widening the fold bin bounds accepted sizes the fold cannot use.
## Writing processing only when flagged omitted the unfiltered project choices.
## With the folder's copy of the
## database, the survey files' originals or the
## shot logs' copies left out of `ownFiles`, that file "is not among the project's files";
## with `ownFiles` adding `candidates` for a survey original, "/jobs/plan.csv is among
## the project's files" (the station table was imported from /media/usb/plan.csv, and a
## same-named file beside the project was taken for it);
## with `candidates` looking at the absolute place first, "a
## project copied with its data finds its own copy first" (it found the old
## folder);
## with `later` not written back, "a later version's part is kept"; with a
## device name accepted, a hostile `(file "CON")` was stored; with a hostile
## `(lastShotMap)` stored anyway, `lastShotMap` kept `(role "not a role")`; with
## `decimalComma` left out of the map writer, "decimalComma did not come back";
## with a bad role in `(lastShotMap)` saying the log is left out,
## "a remembered map said a log was left out";
## with a part
## kind written as `$kind`, `(part "srcLine"` was missing (the file said
## `npSrcLine`); with the patterns node always written, an old document held
## `(outputPatterns`; with an unknown part word kept, the bad pattern was
## stored beside "Good"; with a repeated label kept, both "Line" and "line"
## were stored; with no cap, 33 patterns were kept; with the part cap and
## `patternProblem` both skipped, a 17-part pattern was kept; with the chosen
## label not checked, "Nope" stayed chosen; with a pattern's unknown child
## dropped, it was not written back; with an empty choice written,
## `(outputPattern ` was in the document. With an unknown child of a part
## dropped, `(futurePart 1)` was not written back inside the part; with an
## extra child of pad, text or the chosen label taken as a missing value, the
## pattern or the choice was left out; with an extra child of a separator
## taken as a bad separator, the pattern was left out. With a refusal that
## did not name the pattern, a bad separator on "Line" said nothing of "Line";
## with the control-character sentence left as "holds no", a tab in a label
## said the opposite; with "32th", the limit sentence was wrong; with a long
## choice said missing, its first 20 characters were not quoted. With
## `patternProblem` not applied, a stored text part holding the pattern's own
## separator was kept. With the texts node always written, an old document held
## `(outputTexts`; with an unknown child of a template dropped, `(kept` was not
## written back; with an encoding other than the two taken as EBCDIC, a template
## of `utf8` was kept; with the text choice not checked, "Nope" stayed chosen.
## With the missing text choice message unchanged, it did not say Output uses
## the viewSEG default text header and a slice by shot log writes its own.
## Without folder protection an export could replace a legacy survey copy.
## With the id left out of the writer, the document held no `(id`.
## With the preset writer omitting breakShowPicks, "expected the preset to write breakShowPicks
## as true". Omitting the empty list left the project without its preset node.

## With the interrupted import still written, the next save contained (importing).
## Accepting every child reported unrelated CSV data. Skipping the name check
## reported an unnamed CSV file.
## With the retired kind read as a bad kind, a survey of CSV entries alone kept them as SPS.

import std/[assertions, options, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[displaypresets, geometry, join, nif, outputnames, outputtext, panels,
  processing, project, projectjobs, projectnif, shotlog]

func h(path: string): string =
  ## A POSIX-style absolute path as the host writes it: on Windows on drive C.
  when defined(windows): "C:" & path.replace('/', '\\') else: path

const Look = DisplaySettings(mode: dmDensity, colourMap: cmViridis, gain: dgNone,
  gainDb: 6, clipPercentile: 97.5, colours: pcTheme, overlap: 2, fills: {wfNegative})

proc main*() =

  block retiredCsv:
    const legacy = """
(project (version 1)
  (survey
    (file (kind csv) (role receivers) (path "old/receivers.csv"))
    (file (kind sps) (path "land.r"))
    (file (kind p1) (path "marine.p1")))
  (importing
    (file (kind sps) (path "land.s") (quick "obsolete"))
    (file (kind csv))
    (file (role csv) (path "other.txt"))
    (other (kind csv) (path "other.txt"))
    (file (kind csv) (role sources) (path "old/pending.txt"))
    (file (kind csv) (path "old/receivers.csv"))
    (file (kind p1) (path "pending.p1"))))
"""
    var problems: seq[string] = @[]
    let back = readProject(legacy, "project.nif", problems)
    doAssert back.unheld.mapIt(it.original.path) == @["land.r", "marine.p1"],
      "the survey list retained a CSV entry"
    doAssert problems.len == 0, "checked interrupted import metadata"
    doAssert "other.txt" notin back.retiredCsv, "reported unrelated CSV data"
    doAssert "\"\"" notin back.retiredCsv, "reported an unnamed CSV file"
    doAssert back.retiredCsv.count("old/pending.txt") == 1, "missing pending CSV warning"
    doAssert back.retiredCsv.count("old/receivers.csv") == 1, "duplicate CSV warning"
    doAssert "land.s" notin back.retiredCsv, "warned about an interrupted SPS import"
    let saved = projectDocument(back)
    doAssert "(importing" notin saved, "the interrupted import survived the save"
    doAssert "old/" notin saved and "(role " notin saved, "the save retained a retired entry"
    let again = readProject(saved, "project.nif", problems)
    doAssert again.unheld == back.unheld,
      "the remaining survey files changed across a save"

  block csvOnlySurvey:
    # An older document whose survey lists CSV entries only: they go, its settings stay.
    let path = ProjectPath(path: "legacy.csv")
    let d = ProjectDoc(survey: @[SurveyEntry(kind: jkSps, original: path)],
      options: JoinOptions(trailingDigits: true, lineNames: @[LineName(name: "CLT4960",
        line: 4960)]),
      units: JoinUnits(survey: suUsFeet, surveyFromHeaders: true),
      notes: @["Datum: local"], imported: initTime(1_763_240_400, 0))
    let legacy = projectDocument(d).replace("(kind sps)", "(kind csv)")
    doAssert legacy.count("(kind csv)") == 1, legacy
    var problems: seq[string] = @[]
    let back = readProject(legacy, "project.nif", problems)
    doAssert back.unheld.len == 0,
      "a survey of CSV entries only kept them"
    doAssert problems.len == 0, $problems
    doAssert back.retiredCsv == "Dropped CSV survey files from the project (\"legacy.csv\"). " &
      "Import the survey as SPS or SEG P1.", back.retiredCsv
    doAssert back.options == d.options and back.units == d.units and
      back.notes == d.notes and back.imported == d.imported,
      "a survey of CSV entries only lost its options, units, notes or time"
    let saved = projectDocument(back)
    doAssert "legacy.csv" notin saved, "the save retained a retired original"
    doAssert readProject(saved, "project.nif", problems).retiredCsv.len == 0,
      "a saved project still warned about CSV entries"

  block document:
    var d = ProjectDoc(name: "Land 2026", created: initTime(1_763_240_400, 0))
    d.data = @[ProjectPath(path: "../field/day1", absolute: "/mnt/field/day1")]
    d.survey = @[SurveyEntry(kind: jkSps, original: ProjectPath(path: "../survey/a.sps",
        absolute: "/mnt/survey/a.sps"),
      size: 4812733, modified: initTime(1_763_200_961, 120_000_000), quick: 0x9a0c51f3e2d4b6a7'u64),
      SurveyEntry(kind: jkP1, original: ProjectPath(
          absolute: "D:\\survey\\b.p1"), size: 10, quick: 1)]
    d.options = JoinOptions(trailingDigits: true, lineNames: @[LineName(name: "CLT4960",
      line: 4960)])
    d.units = JoinUnits(survey: suUsFeet, file: suFeet, fileFromHeaders: true)
    d.notes = @["H20 Description of grid units: US survey feet"]
    d.store = StoreInfo(format: 1, splitKnown: true, bytes: 31457280, hash: 0x51f3'u64,
      sources: 1200,
      receivers: 3954, relations: 1200)
    d.processing = Processing(band: pbBandPass, f1: 5, f2: 10, f3: 50, f4: 70)
    let text = projectDocument(d)
    doAssert "(copy " notin text and "(path \"../field/day1\")" in text, text
    var problems: seq[string]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.name == d.name and back.created == d.created and back.data == d.data
    doAssert back.survey.len == 0 and back.unheld == d.survey, $back.unheld
    doAssert back.options.trailingDigits and back.options.lineNames == d.options.lineNames
    doAssert back.units == d.units and back.notes == d.notes
    doAssert "(store " notin text and back.store == StoreInfo(), "legacy store written back"
    doAssert back.processing == d.processing
    doAssert back.displayPresets.len == 0 and "(displayPresets" in text,
      "empty preset list missing from project"
    let unfiltered = readProject("(project (version 1) (name \"Unfiltered\"))",
      "project.nif", problems)
    doAssert unfiltered.processing == Processing(), "absent plot filters changed the default"
    doAssert "(processing" in projectDocument(unfiltered),
      "project omitted its unfiltered plot choices"
    # A later version's part is kept and written back; a newer version is said.
    let later = text.replace("(version 1)", "(version 1)\n (picks (file \"x\"))")
    let l = readProject(later, "project.nif", problems)
    doAssert l.later.len == 1 and readProject(projectDocument(l), "x", problems).later[0].tag ==
      "picks", "a later version's part is kept"
    discard readProject(text.replace("(version 1)", "(version 7)"), "project.nif", problems)
    doAssert problems.len == 1 and "newer viewSEG" in problems[0], $problems
    doAssertRaises NifError: discard readProject("(settings (version 1))", "x", problems)
    problems.setLen 0
    discard readProject(text.replace("(size 4812733)", "(size big)"), "project.nif", problems)
    doAssert problems.len == 1 and "line" in problems[0], $problems

  block foldBinBounds:
    var problems: seq[string]
    let d = readProject("(project (version 1) (foldAlong -1) (foldAcross 1e13))",
      "project.nif", problems)
    doAssert d.foldAlong == 0 and d.foldAcross == 0, "invalid project bins did not use natural sizes"
    doAssert problems.len == 2, "invalid project bins were not reported"

  block tooManyInTheFile:
    var doc = ProjectDoc(name: "Land")
    for i in 0 .. MaxDisplayPresets:
      doc.displayPresets.add DisplayPreset(name: "p" & $i, display: asPreset(Look))
    var problems: seq[string] = @[]
    let back = readProject(projectDocument(doc), "project.nif", problems)
    doAssert back.displayPresets.len == MaxDisplayPresets
    doAssert problems.len == 1 and "at most 32 display presets" in problems[0], $problems

  block presetsInTheDocument:
    var doc = ProjectDoc(name: "Land")
    var fixed = Look
    fixed.gain = dgFixed
    fixed.fixedClip = 0.25
    doc.displayPresets = @[DisplayPreset(name: "Section", display: asPreset(Look)),
      DisplayPreset(name: "Fixed \"quoted\"", display: asPreset(fixed))]
    var problems: seq[string] = @[]
    let text = projectDocument(doc)
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert samePresets(back.displayPresets, doc.displayPresets),
      "the project presets did not round-trip: " & $back.displayPresets
    let damaged = text.replace("(preset \"Section\"", "(preset 12")
    problems.setLen 0
    let partly = readProject(damaged, "project.nif", problems)
    doAssert partly.displayPresets.len == 1 and partly.displayPresets[0].name == "Fixed \"quoted\""
    doAssert problems.len == 1 and "displayPresets" in problems[0], $problems

  block overlayNotWritten:
    var doc = ProjectDoc(name: "Land")
    var raw = Look
    raw.breakShowPicks = false
    raw.breakShowModel = false
    raw.breakShowWeak = true
    raw.breakSize = bzLarge
    raw.breakModel.v1 = 2500
    raw.breakPickColour = Rgba(r: 1, g: 2, b: 3, a: 255)
    raw.breakModelColour = Rgba(r: 4, g: 5, b: 6, a: 255)
    raw.breakPickOn = pbAsRecorded
    doc.displayPresets = @[DisplayPreset(name: "Raw", display: asPreset(raw))]
    let root = parseNif(projectDocument(doc), "project.nif").filterIt(it.isTree("project"))
    doAssert root.len == 1, "expected one project section"
    let presets = root[0].kids.filterIt(it.isTree("displayPresets"))
    doAssert presets.len == 1 and presets[0].kids.len == 1, "expected one preset"
    let fields = presets[0].kids[0].kids.filterIt(it.kind == nkTree)
    let written = fields.mapIt(it.tag)
    for (tag, value) in [("breakShowPicks", "true"), ("breakShowModel", "true"),
        ("breakShowWeak", "false"), ("breakSize", "medium")]:
      let nodes = fields.filterIt(it.tag == tag)
      doAssert nodes.len == 1 and nodes[0].kids.len == 1 and nodes[0].kids[0].text == value,
        "expected the preset to write " & tag & " as " & value
    for tag in ["breakModel", "breakPickColour", "breakModelColour", "breakPickOn"]:
      doAssert tag notin written, "the preset wrote " & tag & ": " & $written
    doAssert "fixedClip" in written, "a preset keeps its Fixed amplitude: " & $written

  block unheldOnly:
    let entry = SurveyEntry(kind: jkSps, original: ProjectPath(absolute: h"/field/old.r"))
    let doc = ProjectDoc(name: "Moved", unheld: @[entry])
    var problems: seq[string] = @[]
    let saved = readProject(projectDocument(doc), "project.nif", problems)
    doAssert saved.survey.len == 0 and saved.unheld == @[entry], "save lost the unheld listing"
    doAssert entry.original.absolute in ownFiles(h"/project", doc), "unheld original unprotected"

  block projectId:
    let a = newProjectId()
    doAssert a.len == 32 and a.allCharsInSet({'0' .. '9', 'a' .. 'f'}), a
    doAssert newProjectId() != a, "two new projects have different ids"
    var problems: seq[string]
    let text = projectDocument(ProjectDoc(id: a, name: "p"))
    doAssert "(id \"" & a & "\")" in text, text
    doAssert text.find("(version") < text.find("(id"), "the id follows the version"
    doAssert readProject(text, "project.nif", problems).id == a and problems.len == 0
    doAssert readProject("(project (version 1) (name \"p\"))", "project.nif", problems).id == "" and
      problems.len == 0
    # A bad id in a hand-written file is read as "" with a problem, as a bad hash is.
    for bad in [a & "0", a[0 .. 30], "ABCDEF0123456789ABCDEF0123456789", a[0 .. 30] & "g"]:
      problems = @[]
      let got = readProject("(project (version 1) (id \"" & bad & "\"))", "project.nif", problems)
      doAssert got.id == "" and problems.len == 1, bad & ": " & $problems
    # Two good ids: the first counts and the second is said. A malformed node is one problem.
    problems = @[]
    let twice = readProject("(project (version 1) (id \"" & a & "\") (id \"" & newProjectId() &
      "\"))", "project.nif", problems)
    doAssert twice.id == a and problems.len == 1, $problems
    for odd in ["(id)", "(id 5)", "(id \"a\" \"b\")"]:
      problems = @[]
      let got = readProject("(project (version 1) " & odd & ")", "project.nif", problems)
      doAssert got.id == "" and problems.len == 1, odd & ": " & $problems

  block shotLogs:
    # The column map used last is kept with the project; no shot log is: an earlier
    # version's (shotLogs) is not read, and is written back as a field this one does not
    # know.
    var d = ProjectDoc(name: "Land 2026")
    var m = initShotLogMap()
    m.delimiter = dlSemicolon
    m.skipLines = 2
    m.hasHeader = false
    m.roles = @[crFileNumber, crShotPoint, crTime]
    m.clock = tcGps
    m.dateTimePattern = "yyyy-mo-dd hh:mi:ss"
    m.sentinels = @["-999.25"]
    m.lengthUnit = luFeet
    m.decimalComma = true
    d.lastShotMap = some(LastShotMap(map: m))
    let text = projectDocument(d)
    doAssert "(decimalComma true)" in text, "decimalComma was not written: " & text
    doAssert "(shotLogs" notin text and "shotlogs/" notin text, text
    var problems: seq[string]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.lastShotMap.get.map == m, "the map did not come back"
    doAssert back.lastShotMap.get.map.decimalComma, "decimalComma did not come back"
    # a log whose time is spread over several columns says so after a reload
    var spread = m
    spread.timeSplit = tsFound
    d.lastShotMap = some(LastShotMap(map: spread))
    let spreadText = projectDocument(d)
    doAssert "(timeSplit found)" in spreadText, spreadText
    problems.setLen 0
    doAssert readProject(spreadText, "project.nif", problems).lastShotMap.get.map == spread
    doAssert problems.len == 0, $problems
    doAssert "timeSplit" notin text, "a map with no spread time writes no timeSplit"
    # An earlier version's logs, even ones it would refuse, are not read and say nothing;
    # the node is written back as it was.
    for body in ["(log (name \"morning\") (file \"morning.csv\") (map (role \"FFID\")))",
        "(log)", "(log (name \"a\") (file \"shotlogs/../a.csv\"))"]:
      problems.setLen 0
      let doc = "(project (version 1) (name \"h\") (shotLogs " & body & "))"
      let got = readProject(doc, "project.nif", problems)
      doAssert got.name == "h" and problems.len == 0, body & ": " & $problems
      doAssert got.lastShotMap.isNone, body
      doAssert "(shotLogs" in projectDocument(got), body

  block oldShotLogRoles:
    # A project saved before the system columns were named holds the older
    # role words. They are read as the same columns, and the same shots.
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crSequence, crStatus, crX, crY, crZ, crSourceDepth, crIgnored]
    var d = ProjectDoc(name: "Land 2026")
    d.lastShotMap = some(LastShotMap(map: m))
    d.lastShotMap = some(LastShotMap(map: m, headers: @["a", "b", "c", "d", "e", "f", "g",
      "h"]))
    let current = projectDocument(d)
    doAssert "(role \"FFID\")" in current and "(role \"Ignore\")" in current, current
    var old = current
    for (now, was) in [("FFID", "file number"), ("SEQ", "year"), ("Status", "day of year"),
        ("X", "hour"), ("Y", "minute"), ("Z", "second"), ("Depth", "gun array"),
        ("Ignore", "ignored")]:
      old = old.replace("(role \"" & now & "\")", "(role \"" & was & "\")")
    doAssert "FFID" notin old and "(role \"gun array\")" in old
    var problems: seq[string]
    let back = readProject(old, "project.nif", problems)
    doAssert problems.len == 0, $problems
    let got = back.lastShotMap.get.map
    # the split time columns are user defined, named by their old word, and not read
    doAssert got.roles == @[crFileNumber, crText, crText, crText, crText, crText, crText,
      crIgnored], $got.roles
    doAssert got.dateTimePattern == "" and got.timeSplit == tsOld
    doAssert got.names == @["", "year", "day of year", "hour", "minute", "second",
      "gun array", ""], $got.names
    doAssert back.lastShotMap.get.map.roles == got.roles
    let text = "7,2024,61,0,0,59.5,12.5,x\n"
    let view = shots(parseShotLog(text, got), got)
    doAssert view.rows[0].fileNumber == some(7'i64)
    doAssert view.rows[0].timeUtcUs.isNone
    doAssert view.problems.count == 1, "one problem at the top, not one per row"
    doAssert view.problems.items[0].text == SplitTimeOld and view.problems.items[0].row == -1
    doAssert view.rows[0].texts == @["2024", "61", "0", "0", "59.5", "12.5"]
    # the same map saved again keeps the problem
    problems.setLen 0
    doAssert readProject(projectDocument(back), "project.nif",
        problems).lastShotMap.get.map.timeSplit ==
      tsOld
    # an old map with GPS microseconds beside split fields reads its instants from GPSTB
    var withGps = m
    withGps.roles = @[crFileNumber, crSequence, crStatus, crX, crY, crZ, crSourceDepth, crIgnored]
    d.lastShotMap = some(LastShotMap(map: withGps))
    var gpsOld = projectDocument(d)
    for (now, was) in [("FFID", "file number"), ("SEQ", "year"), ("Status", "day of year"),
        ("X", "hour"), ("Y", "minute"), ("Z", "second"), ("Depth", "GPS microseconds"),
        ("Ignore", "ignored")]:
      gpsOld = gpsOld.replace("(role \"" & now & "\")", "(role \"" & was & "\")")
    problems.setLen 0
    let gpsMap = readProject(gpsOld, "project.nif", problems).lastShotMap.get.map
    doAssert gpsMap.roles[6] == crGpsMicros and gpsMap.roles[1] == crText
    let gpsView = shots(parseShotLog("7,2024,61,0,0,59.5,1393286418000000,x\n", gpsMap), gpsMap)
    doAssert gpsView.rows[0].timeUtcUs == some(1_709_251_200_000_000'i64)
    doAssert gpsView.problems.count == 0
    # an old map's UTC microseconds, with split fields beside it: the one source is read
    var utcOld = projectDocument(d)
    for (now, was) in [("FFID", "UTC microseconds"), ("SEQ", "year"), ("Status", "hour"),
        ("X", "file number"), ("Y", "minute"), ("Z", "second"), ("Depth", "gun array"),
        ("Ignore", "ignored")]:
      utcOld = utcOld.replace("(role \"" & now & "\")", "(role \"" & was & "\")")
    problems.setLen 0
    let utcMap = readProject(utcOld, "project.nif", problems).lastShotMap.get.map
    doAssert utcMap.roles[0] == crTime and utcMap.dateTimePattern == EpochMicros
    doAssert utcMap.roles[1] == crText and utcMap.names[1] == "year" and
      utcMap.timeSplit == tsNone
    let utcView = shots(parseShotLog("1709251200123456,2024,12,7,0,59,x,y\n", utcMap), utcMap)
    doAssert utcView.rows[0].timeUtcUs == some(1_709_251_200_123_456'i64)
    doAssert utcView.problems.count == 0
    # what is written now reads back to itself, names included
    var named = m
    named.roles = @[crText, crTime, crText]
    named.names = @["Note", "", ""]
    named.dateTimePattern = "yyyy-mo-dd hh:mi:ss"
    d.lastShotMap = some(LastShotMap(map: named))
    problems.setLen 0
    doAssert readProject(projectDocument(d), "project.nif", problems).lastShotMap.get.map == named
    doAssert problems.len == 0
    let bad = current.replace("(role \"FFID\")", "(role \"no such role\")")
    problems.setLen 0
    doAssert readProject(bad, "project.nif", problems).lastShotMap.isNone
    doAssert problems.len > 0 and "no such role" in problems[0]

  block lastShotMap:
    # The column map used last is kept, and comes back with its header names. The
    # text of a log is not a node.
    var d = ProjectDoc(name: "Land 2026")
    var m = initShotLogMap()
    m.delimiter = dlSemicolon
    m.skipLines = 1
    m.hasHeader = true
    m.roles = @[crText, crSequence, crText]
    m.clock = tcGps
    m.dateTimePattern = "yyyy-mo-dd hh:mi:ss"
    m.sentinels = @["-999.25"]
    m.lengthUnit = luFeet
    m.decimalComma = true
    d.lastShotMap = some(LastShotMap(map: m, headers: @["File", "Shot", "Note"]))
    let text = projectDocument(d)
    doAssert "(decimalComma true)" in text, "decimalComma was not written: " & text
    doAssert "(lastShotMap" in text and "(headerName \"File\")" in text, text
    var problems: seq[string]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.lastShotMap.isSome, "the remembered map did not come back"
    doAssert back.lastShotMap.get.map == m, "the remembered map did not come back"
    doAssert back.lastShotMap.get.map.decimalComma, "decimalComma did not come back"
    doAssert back.lastShotMap.get.headers == @["File", "Shot", "Note"]
    var plain = m
    plain.decimalComma = false
    let quiet = projectDocument(ProjectDoc(name: "plain",
      lastShotMap: some(LastShotMap(map: plain, headers: @["File"]))))
    doAssert "decimalComma" notin quiet, "a false decimalComma was written: " & quiet
    let old = projectDocument(ProjectDoc(name: "old"))
    doAssert "(lastShotMap" notin old, old
    problems.setLen 0
    doAssert readProject(old, "project.nif", problems).lastShotMap.isNone and problems.len == 0
    let extra = text.replace("(headerName \"Note\")",
      "(headerName \"Note\") (kept (n 1))")
    let kept = readProject(extra, "project.nif", problems)
    doAssert kept.lastShotMap.isSome and kept.lastShotMap.get.later.len == 1
    doAssert "(kept" in projectDocument(kept), "a later field beside the map is kept"
    let extraMap = text.replace("(pattern \"yyyy-mo-dd hh:mi:ss\")",
      "(pattern \"yyyy-mo-dd hh:mi:ss\") (keptInMap (n 1))")
    let keptMap = readProject(extraMap, "project.nif", problems)
    doAssert keptMap.lastShotMap.isSome and keptMap.lastShotMap.get.mapLater.len == 1
    doAssert "(keptInMap" in projectDocument(keptMap), "a later field of the map is kept"
    proc hostileMap(body, words: string) =
      problems.setLen 0
      let doc = "(project (version 1) (name \"h\") (lastShotMap " & body & "))"
      let got = readProject(doc, "project.nif", problems)
      doAssert got.lastShotMap.isNone, "a hostile map was stored: " & body
      doAssert got.name == "h"
      var said = false
      for p in problems:
        if words in p: said = true
      doAssert said, "not said (" & words & "): " & $problems
    hostileMap("(map (role \"not a role\"))", "the remembered column map is left out")
    hostileMap("(map (role))", "the remembered column map is left out")
    problems.setLen 0
    discard readProject("(project (version 1) (name \"h\") (lastShotMap " &
      "(map (role \"not a role\"))))", "project.nif", problems)
    for p in problems:
      doAssert "the log is left out" notin p, "a remembered map said a log was left out: " & p
    hostileMap("(headerName \"file\")", "left out")
    hostileMap("(map (role \"text\")) (headerName 1)", "left out")
    hostileMap("(map (role \"text\")) (headerName \"" & "x".repeat(200) & "\")", "left out")
    var roles = ""
    for i in 1 .. 300: roles.add " (role \"text\")"
    hostileMap("(map" & roles & ")", "left out")
    var names = ""
    for i in 1 .. 300: names.add " (headerName \"c\")"
    hostileMap("(map (role \"text\"))" & names, "left out")

  block places:
    let dir = h"/jobs/Land 2026"
    let p = placeOf(dir, h"/jobs/field/day1")
    doAssert p.path == "../field/day1" and p.absolute == h"/jobs/field/day1", $p
    # copied with its data to another drive: its own copy first, then the old
    # place, then a folder of that name beside the project
    doAssert p.candidates(h"/media/usb/Land 2026") == @[h"/media/usb/field/day1",
      h"/jobs/field/day1", h"/media/usb/day1"], "a project copied with its data finds its " &
      "own copy first: " & $p.candidates(h"/media/usb/Land 2026")
    let m = p.moved(h"/jobs/field", h"/mnt/field")
    doAssert m.absolute == h"/mnt/field/day1", m.absolute
    doAssert h"/jobs/Land 2026/x".isInside(h"/jobs/Land 2026") and
      not h"/jobs/Land 20267".isInside(h"/jobs/Land 2026")
    # a row written on Windows, read on either system: one identity, nothing rewritten
    doAssert folderKey("C:\\Survey\\Day1\\") == folderKey("C:/Survey/Day1")
    doAssert sameFolder("C:\\Survey\\Day1", "C:/Survey/Day1") and
      not sameFolder("C:\\Survey\\Day1", "D:\\Survey\\Day1") and not sameFolder("", "")
    doAssert lastPart("C:\\Survey\\Day1") == "Day1" and lastPart("Day1\\raw\\") == "raw" and
      lastPart("/a/b/") == "b" and lastPart("C:") == "C:" and lastPart("") == ""
    doAssert ProjectPath(absolute: "C:\\Survey\\Day1").displayName == "Day1"
    doAssert untitled("C:\\Survey\\Day1") == "Day1"
    let foreign = ProjectPath(absolute: r"C:\Survey\Day1")
    var doc = ProjectDoc(data: @[foreign, ProjectPath(absolute: r"C:\Survey\Day2")])
    doAssert doc.locateFolder("Day1\\") == 0, "Locate missed the folder's name"
    when defined(windows):
      doAssert doc.locateFolder("day1") == 0, "Locate is case-sensitive on Windows"
    doAssert relocateDataFolder(doc, @[], 0, dir, h"/new/Day1") == 1 and
      doc.data[1].absolute == h"/new/Day2", "Locate missed a sibling without a lookup result"
    doAssert isInside("C:\\Survey\\Day1\\raw", "C:/Survey") and
      not isInside("C:\\Survey2", "C:/Survey")
    doAssert ProjectPath(path: "Day1\\raw").candidates(h"/media/usb/P")[^1] == h"/media/usb/raw",
      "the place beside the project is named by the last part of a Windows path"
    doAssert projectDirOf(h"/a/b/project.nif") == h"/a/b" and projectDirOf(h"/a/b") == h"/a/b"
    doAssert projectNameProblem("").len > 0 and projectNameProblem("a/b").len > 0 and
        projectNameProblem("Job 1") == ""

  block locateStoredParent:
    let dir = h"/jobs/Land 2026"
    let target = h"/new/Day1"
    var failures: seq[string]
    for (stored, other, destination) in [
      (r"\\server\share\Day1", r"\\server\share\Day2", h"/new/Day2"),
      ("//server/share/Day1", "//server/share/Day2", h"/new/Day2"),
      (r"\\server\share\Survey\Day1", r"\\server\share\Survey\Day2", h"/new/Day2"),
      (r"\\server/share\Day1/", r"//server\share/Day2", h"/new/Day2"),
      (r"\\server\share\Day1", r"\\server\share2\Day2", ""),
      ("//server/share/Day1", "//other/share/Day2", ""),
      ("/a//b/Day1", "/a//b/Day2", h"/new/Day2"),
      ("/a/b//Day1", "/a/b//Day2", h"/new/Day2"),
      ("/a/b/Day1", "/a/b/Day2", h"/new/Day2"),
      ("/a/b/Day1", "/a/b/2025/Day2", h"/new/2025/Day2"),
      ("/data", "/other", ""),
      (r"C:\Survey\Day1", r"C:\Survey\Day2", h"/new/Day2"),
      (r"C:\Day1", r"C:\Day2", h"/new/Day2"),
      (r"C:/Survey\Day1/", r"C:\Survey/Day2", h"/new/Day2")]:
      let original = ProjectPath(path: "../Day2", absolute: other)
      var doc = ProjectDoc(data: @[ProjectPath(absolute: stored), original])
      let moved = doc.relocateDataFolder(@[], 0, dir, target)
      doAssert doc.data[0] == placeOf(dir, target), "Locate missed the selected row: " & stored
      let expected = if destination.len > 0: placeOf(dir, destination) else: original
      if moved != ord(destination.len > 0) or doc.data[1] != expected:
        failures.add stored & " with " & other & " moved " & $moved & " to " & doc.data[1].absolute
    doAssert failures.len == 0, "Locate used the wrong stored parent:\n" & failures.join("\n")

  block originalIdentity:
    let dir = h"/jobs/Land 2026"
    let entry = SurveyEntry(original: ProjectPath(path: "../field/land.r",
      absolute: h"/old/field/land.r"))
    doAssert entry.matchesOriginal(dir, h"/old/field/land.r"), "lost the absolute original"
    doAssert entry.matchesOriginal(dir, h"/jobs/field/land.r"), "lost the relative original"
    doAssert not entry.matchesOriginal(dir, h"/jobs/Land 2026/survey/files/land.r"),
      "a copy spelling matched the original"

  block ownFiles:
    # the files an export never writes over: each is asked for by its own name
    let dir = h"/jobs/Land 2026"
    var d = ProjectDoc()
    d.survey.add SurveyEntry(original: placeOf(dir, h"/jobs/field/plan.s"))
    d.survey.add SurveyEntry(original: placeOf(dir, h"/media/usb/plan.csv"))
    d.survey.add SurveyEntry(original: ProjectPath(path: "../field/old.s",
        absolute: h"/old/drive/old.s"))
    let own = ownFiles(dir, d)
    for (what, path) in {"the project document": "/jobs/Land 2026/project.nif",
        "the windows' arrangement": "/jobs/Land 2026/layout.nif",
        "the records database's folder copy": "/jobs/Land 2026/records.vsdb",
        "the survey as imported": "/jobs/Land 2026/survey/survey.bin",
        "a survey file's original": "/jobs/field/plan.s",
        "a survey original resolved in the project": "/jobs/field/old.s",
        "a survey original where it was found": "/old/drive/old.s",
        "the imported station table": "/media/usb/plan.csv"}:
      doAssert h(path) in own, what & " is not among the project's files: " & $own
    doAssert h"/jobs/Land 2026/survey/files/plan.s" in own, "legacy copy unprotected"
    doAssert h"/jobs/Land 2026/survey/files/old/line.r" in own, "nested legacy copy unprotected"
    doAssert h"/jobs/Land 2026/survey/files2/plan.s" notin own, "unrelated folder protected"
    doAssert h"/jobs/plan.csv" notin own, "/jobs/plan.csv is among the project's files"
    doAssert h"/jobs/Land 2026/missing-traces.csv" notin own, "a new file in the folder"
    doAssert h"/survey/files/plan.s" notin ownFiles("", d), "no project holds no file"
  block outputNames:
    # Two patterns, each separator, a width, a quoted label and non-ASCII text.
    # A quote cannot sit in a text part: patternProblem refuses it as a file name.
    var d = ProjectDoc(name: "Land 2026", hasOutputPatterns: true, outputPattern: "a\"b")
    d.outputPatterns = @[
      OutputPattern(name: "a\"b", separator: nsUnderscore, parts: @[
        NamePart(kind: npSrcLine, pad: 5),
        NamePart(kind: npText, text: "café")]),
      OutputPattern(name: "Point", separator: nsHyphen, parts: @[
        NamePart(kind: npSrcPoint), NamePart(kind: npRecord)])]
    let text = projectDocument(d)
    doAssert "(separator \"_\")" in text and "(separator \"-\")" in text, text
    doAssert text.count("(pad ") == 1 and "(pad 5)" in text, text
    doAssert "(part \"srcLine\"" in text and "npSrcLine" notin text, text
    doAssert "(outputPattern \"a\\22b\")" in text and "café" in text, text
    var problems: seq[string] = @[]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.hasOutputPatterns and back.outputPattern == "a\"b"
    doAssert back.outputPatterns == d.outputPatterns, $back.outputPatterns
    # The sensor serial part is stored as its own word; an old file still reads.
    var sensor = ProjectDoc(name: "s", hasOutputPatterns: true)
    sensor.outputPatterns = @[OutputPattern(name: "Unit", separator: nsDot, parts: @[
      NamePart(kind: npStem), NamePart(kind: npSensorSerial)])]
    let sensorText = projectDocument(sensor)
    doAssert "(part \"sensorSerial\"" in sensorText, sensorText
    problems.setLen 0
    let sensorBack = readProject(sensorText, "project.nif", problems)
    doAssert problems.len == 0 and sensorBack.outputPatterns == sensor.outputPatterns,
      $problems
    # A vendor field part is stored with its name as `(text ...)`.
    var vendor = ProjectDoc(name: "v", hasOutputPatterns: true)
    vendor.outputPatterns = @[OutputPattern(name: "Batch", separator: nsUnderscore, parts: @[
      NamePart(kind: npStem), NamePart(kind: npVendor, text: "unitInfo.serial")])]
    let vendorText = projectDocument(vendor)
    doAssert "(part \"vendor\" (text \"unitInfo.serial\")" in vendorText, vendorText
    problems.setLen 0
    let vendorBack = readProject(vendorText, "project.nif", problems)
    doAssert problems.len == 0 and vendorBack.outputPatterns == vendor.outputPatterns, $problems
    # A dot is not written, and a width of 0 is not written.
    var dot = ProjectDoc(name: "d", hasOutputPatterns: true)
    dot.outputPatterns = @[OutputPattern(name: "Dot", separator: nsDot, parts: @[
      NamePart(kind: npStem)])]
    let dotText = projectDocument(dot)
    doAssert "(separator" notin dotText and "(pad " notin dotText, dotText
    problems.setLen 0
    let dotBack = readProject(dotText, "project.nif", problems)
    doAssert problems.len == 0 and dotBack.outputPatterns.len == 1
    doAssert dotBack.outputPatterns[0].separator == nsDot
    doAssert dotBack.outputPatterns[0].parts[0].pad == 0
    # An older document has neither node: none, and no problem.
    let old = projectDocument(ProjectDoc(name: "old"))
    doAssert "(outputPatterns" notin old and "(outputPattern" notin old, old
    problems.setLen 0
    let oldBack = readProject(old, "project.nif", problems)
    doAssert not oldBack.hasOutputPatterns and oldBack.outputPatterns.len == 0
    doAssert oldBack.outputPattern.len == 0 and problems.len == 0, $problems
    # A bad part word is left out; a good pattern beside it is kept.
    proc readDoc(body: string): ProjectDoc =
      problems.setLen 0
      readProject("(project (version 1) (name \"h\") " & body & ")", "project.nif", problems)
    let bad = readDoc("(outputPatterns (pattern \"Bad\" (part \"notAPart\")) " &
      "(pattern \"Good\" (part \"srcLine\")))")
    doAssert bad.name == "h" and bad.outputPatterns.len == 1
    doAssert bad.outputPatterns[0].name == "Good"
    doAssert problems.len == 1 and "notAPart" in problems[0], $problems
    # A label given twice, without regard to case: the first counts.
    let dup = readDoc("(outputPatterns (pattern \"Line\" (part \"srcLine\")) " &
      "(pattern \"line\" (part \"srcPoint\")))")
    doAssert dup.outputPatterns.len == 1 and dup.outputPatterns[0].name == "Line"
    doAssert problems.len == 1 and "twice" in problems[0], $problems
    # 33 patterns: the first 32 are kept, the rest said.
    var many = "(outputPatterns"
    for i in 1 .. MaxOutputPatterns + 1:
      many.add " (pattern \"p" & $i & "\" (part \"record\"))"
    many.add ")"
    let got33 = readDoc(many)
    doAssert got33.outputPatterns.len == MaxOutputPatterns, $got33.outputPatterns.len
    doAssert got33.outputPatterns[0].name == "p1"
    doAssert got33.outputPatterns[^1].name == "p" & $MaxOutputPatterns
    doAssert problems.len == 1 and "left out" in problems[0], $problems
    # 17 parts: that pattern is left out; a sibling is kept.
    var parts = ""
    for i in 1 .. MaxPatternParts + 1: parts.add " (part \"record\")"
    let got17 = readDoc("(outputPatterns (pattern \"TooMany\"" & parts &
      ") (pattern \"Good\" (part \"srcLine\")))")
    doAssert got17.outputPatterns.len == 1 and got17.outputPatterns[0].name == "Good"
    doAssert got17.name == "h" and problems.len == 1 and "left out" in problems[0], $problems
    # A chosen label that names no pattern reads as none, with a sentence.
    # The choice is written before the patterns, so order does not matter.
    let miss = readDoc("(outputPattern \"Nope\") " &
      "(outputPatterns (pattern \"Line\" (part \"srcLine\")))")
    doAssert miss.outputPattern.len == 0 and miss.outputPatterns.len == 1 and miss.name == "h"
    doAssert problems.len == 1 and "Nope" in problems[0], $problems
    # A text part longer than 120 bytes is left out.
    let long = readDoc("(outputPatterns (pattern \"T\" (part \"text\" (text \"" &
      repeat('a', 121) & "\"))))")
    doAssert long.outputPatterns.len == 0 and long.name == "h" and problems.len == 1, $problems
    # A child this version does not know is kept and written back inside the pattern.
    problems.setLen 0
    let extra = "(project (version 1) (name \"h\") (outputPatterns " &
      "(pattern \"Line\" (part \"srcLine\") (kept (n 1)))))"
    let kept = readProject(extra, "project.nif", problems)
    doAssert problems.len == 0 and kept.outputPatterns.len == 1, $problems
    doAssert kept.outputPatternLater.len == 1 and kept.outputPatternLater[0].len == 1
    doAssert kept.outputPatternLater[0][0].tag == "kept"
    let again = projectDocument(kept)
    doAssert "(kept" in again and "(n 1)" in again, again
    doAssert again.find("(pattern ") < again.find("(kept"), again
    # An empty choice is not written.
    var emptyChoice = ProjectDoc(name: "e", hasOutputPatterns: true)
    emptyChoice.outputPatterns = @[
      OutputPattern(name: "Line", parts: @[NamePart(kind: npSrcLine)])]
    let emptyText = projectDocument(emptyChoice)
    doAssert "(outputPatterns" in emptyText and "(outputPattern " notin emptyText, emptyText

  block outputTexts:
    # Text header templates: written beside the name patterns, read back as
    # written, an old document with none, a bad one left out and said, an
    # unknown child kept.
    var d = ProjectDoc(name: "Land 2026", hasOutputTexts: true, outputText: "Ascii \"one\"")
    d.outputTexts = @[
      OutputText(name: "Ebcdic", encoding: teEbcdic, lines: @["C 1 {stem}", "", "caf\xc3\xa9"]),
      OutputText(name: "Ascii \"one\"", encoding: teAscii, lines: @["{{x}} {record:5}"])]
    let text = projectDocument(d)
    doAssert "(outputTexts" in text and "(text \"Ebcdic\"" in text, text
    doAssert text.count("(encoding ") == 1 and "(encoding \"ascii\")" in text, text
    doAssert "(line \"\")" in text and "(outputText \"Ascii \\22one\\22\")" in text, text
    var problems: seq[string] = @[]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.hasOutputTexts and back.outputTexts == d.outputTexts, $back.outputTexts
    doAssert back.outputText == d.outputText
    let old = projectDocument(ProjectDoc(name: "old"))
    doAssert "(outputTexts" notin old and "(outputText " notin old, old
    let oldBack = readProject(old, "project.nif", problems)
    doAssert not oldBack.hasOutputTexts and oldBack.outputTexts.len == 0 and
      oldBack.outputText.len == 0 and problems.len == 0, $problems
    proc readDoc(body: string): ProjectDoc =
      problems.setLen 0
      readProject("(project (version 1) (name \"h\") " & body & ")", "project.nif", problems)
    let bad = readDoc("(outputTexts (text \"Bad\" (line \"{nope}\")) " &
      "(text \"Enc\" (encoding \"utf8\")) (text \"Good\" (line \"C 1\")))")
    doAssert bad.outputTexts.len == 1 and bad.outputTexts[0].name == "Good", $bad.outputTexts
    doAssert problems.len == 2 and "{nope}" in problems[0] and "utf8" in problems[1],
      $problems
    let dup = readDoc("(outputTexts (text \"A\" (line \"1\")) (text \"a\" (line \"2\")))")
    doAssert dup.outputTexts.len == 1 and dup.outputTexts[0].lines == @["1"] and
      problems.len == 1 and "twice" in problems[0], $problems
    var thirty9 = "(outputTexts (text \"Long\""
    for i in 1 .. 39: thirty9.add " (line \"x\")"
    thirty9.add ")"
    let long = readDoc(thirty9 & ")")
    doAssert long.outputTexts.len == 0 and problems.len == 1, $problems
    let miss = readDoc("(outputText \"Nope\") (outputTexts (text \"A\" (line \"1\")))")
    doAssert miss.outputText.len == 0 and miss.outputTexts.len == 1 and problems.len == 1 and
      problems[0] == "project.nif line 1: the output text \"Nope\" is not in this project; " &
      "Output writes the viewSEG default text header, " &
      "a slice by shot log writes its own header", $problems
    let chosen = readDoc("(outputText \"a\") (outputTexts (text \"A\" (line \"1\")))")
    doAssert chosen.outputText == "A" and problems.len == 0, $problems
    var many = "(outputTexts"
    for i in 1 .. MaxOutputTexts + 1: many.add " (text \"t" & $i & "\" (line \"x\"))"
    let capped = readDoc(many & ")")
    doAssert capped.outputTexts.len == MaxOutputTexts and problems.len == 1, $problems
    # An unknown child of a template and of the node is kept and written back.
    let extra = readDoc("(outputTexts (text \"A\" (line \"1\") (kept (n 1))) (future 2))")
    doAssert problems.len == 0 and extra.outputTexts.len == 1, $problems
    doAssert extra.outputTextLater.len == 1 and extra.outputTextLater[0][0].tag == "kept"
    doAssert extra.outputTextsLater.len == 1 and extra.outputTextsLater[0].tag == "future"
    let again = projectDocument(extra)
    doAssert "(kept (n 1))" in again and "(future 2)" in again, again
    doAssert again.find("(line \"1\")") < again.find("(kept"), again
    # The name patterns beside them are not disturbed.
    let both = readDoc("(outputPatterns (pattern \"Line\" (part \"srcLine\"))) " &
      "(outputPattern \"Line\") (outputTexts (text \"A\" (line \"1\"))) (outputText \"A\")")
    doAssert both.outputPattern == "Line" and both.outputText == "A" and problems.len == 0

  block unknownChildren:
    # An unknown child of a part is kept and written back inside that part.
    # An extra child of a scalar (pad, text, separator, the chosen label) does
    # not drop the value, and is not written back.
    var problems: seq[string] = @[]
    proc readDoc(body: string): ProjectDoc =
      problems.setLen 0
      readProject("(project (version 1) (name \"h\") " & body & ")", "project.nif", problems)
    let partUnk = readDoc("(outputPatterns (pattern \"Line\" (part \"srcLine\" (pad 5) " &
      "(futurePart 1))))")
    doAssert problems.len == 0 and partUnk.outputPatterns.len == 1, $problems
    doAssert partUnk.outputPatterns[0].parts[0].pad == 5
    let partText = projectDocument(partUnk)
    doAssert "(part \"srcLine\" (pad 5) (futurePart 1))" in partText, partText
    # A separator's extra child is not written back; the separator is kept.
    let sep = readDoc("(outputPatterns (pattern \"Line\" (separator \"_\" (futureSep 1)) " &
      "(part \"srcLine\")))")
    doAssert problems.len == 0 and sep.outputPatterns.len == 1, $problems
    doAssert sep.outputPatterns[0].separator == nsUnderscore
    let sepText = projectDocument(sep)
    doAssert "(separator \"_\")" in sepText and "futureSep" notin sepText, sepText
    # An extra child of pad does not drop the width or the choice.
    let padX = readDoc("(outputPatterns (pattern \"Line\" (part \"srcLine\" " &
      "(pad 5 (futurePad 1))))) (outputPattern \"Line\")")
    doAssert problems.len == 0 and padX.outputPatterns.len == 1, $problems
    doAssert padX.outputPatterns[0].parts[0].pad == 5 and padX.outputPattern == "Line"
    let padText = projectDocument(padX)
    doAssert "(pad 5)" in padText and "futurePad" notin padText, padText
    doAssert "(outputPattern \"Line\")" in padText, padText
    # An extra child of text does not drop the string.
    let textX = readDoc("(outputPatterns (pattern \"Line\" (part \"text\" " &
      "(text \"abc\" (futureText 1)))))")
    doAssert problems.len == 0 and textX.outputPatterns.len == 1, $problems
    doAssert textX.outputPatterns[0].parts[0].text == "abc"
    let textBack = projectDocument(textX)
    doAssert "(text \"abc\")" in textBack and "futureText" notin textBack, textBack
    # An extra child of the chosen label does not clear the choice.
    let ch = readDoc("(outputPatterns (pattern \"Line\" (part \"srcLine\"))) " &
      "(outputPattern \"Line\" (futureChoice 1))")
    doAssert problems.len == 0 and ch.outputPattern == "Line" and ch.outputPatterns.len == 1, $problems
    let chText = projectDocument(ch)
    doAssert "(outputPattern \"Line\")" in chText and "futureChoice" notin chText, chText

  block refusalSentences:
    var problems: seq[string] = @[]
    proc readDoc(body: string): ProjectDoc =
      problems.setLen 0
      readProject("(project (version 1) (name \"h\") " & body & ")", "project.nif", problems)
    proc said(text: string) =
      doAssert problems.len == 1 and problems[0] == "project.nif line 1: " & text, $problems
    let sep = readDoc("(outputPatterns (pattern \"Line\" (separator \"x\") (part \"srcLine\")))")
    doAssert sep.outputPatterns.len == 0
    said("the name pattern \"Line\": a name pattern's separator is \".\", \"_\" or \"-\"; " &
      "it is left out")
    let wide = readDoc("(outputPatterns (pattern \"Line\" (part \"srcLine\" (pad 13))))")
    doAssert wide.outputPatterns.len == 0
    said("the name pattern \"Line\": Source line's width is from 0 to 12; it is left out.")
    let tabbed = readDoc("(outputPatterns (pattern \"Li\\tne\" (part \"srcLine\")))")
    doAssert tabbed.outputPatterns.len == 0
    said("the name pattern \"Li\tne\": the label has a control character; it is left out")
    let unnamed = readDoc("(outputPatterns (pattern (part \"srcLine\")))")
    doAssert unnamed.outputPatterns.len == 0
    said("A name pattern needs a name; it is left out.")
    var many = "(outputPatterns"
    for i in 1 .. MaxOutputPatterns + 1:
      many.add " (pattern \"p" & $i & "\" (part \"record\"))"
    many.add ")"
    let got33 = readDoc(many)
    doAssert got33.outputPatterns.len == MaxOutputPatterns
    said("At most " & $MaxOutputPatterns & " name patterns are kept; the 1 after the first " &
      $MaxOutputPatterns & " are left out.")
    let head = repeat('A', 20)
    let longChoice = readDoc("(outputPattern \"" & repeat('A', 65) & "\") " &
      "(outputPatterns (pattern \"Line\" (part \"srcLine\")))")
    doAssert longChoice.outputPattern.len == 0 and longChoice.outputPatterns.len == 1
    said("the chosen name pattern \"" & head & "\" is too long; today's naming is used")
    let huge = readDoc("(outputPattern \"" & repeat('B', MaxPatternName * 4 + 65) & "\")")
    doAssert huge.outputPattern.len == 0
    said("the chosen name pattern \"" & repeat('B', 20) & "\" is too long; today's naming is used")

  block separatorInText:
    # Text that holds this pattern's separator cannot be a file-name piece, so
    # the stored pattern is left out and the sentence names the label. The same
    # text with another separator is a piece, and is kept.
    var problems: seq[string] = @[]
    proc readDoc(body: string): ProjectDoc =
      problems.setLen 0
      readProject("(project (version 1) (name \"h\") " & body & ")", "project.nif", problems)
    let held = readDoc("(outputPatterns (pattern \"Line\" (separator \"_\") " &
      "(part \"text\" (text \"a_b\"))))")
    doAssert held.outputPatterns.len == 0 and problems.len == 1, $problems
    doAssert problems[0] == "project.nif line 1: the name pattern \"Line\": " &
      "Text has the separator _ in it; it is left out.", $problems
    let other = readDoc("(outputPatterns (pattern \"Line\" (separator \"-\") " &
      "(part \"text\" (text \"a_b\"))))")
    doAssert problems.len == 0 and other.outputPatterns.len == 1, $problems
    doAssert other.outputPatterns[0].separator == nsHyphen
    doAssert other.outputPatterns[0].parts[0].text == "a_b"

  echo "tproject: done"

when isMainModule:
  main()
