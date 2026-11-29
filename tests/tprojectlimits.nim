## What the project document may hold, so that what the program saves it can open again
## (`projectDocumentProblem`, `nifProblem`, the caps on station moves and trace rules):
##
## - a document holding the most the program lets a project keep of everything (moves, rules
##   of every kind, filter rules with eight notches, sensors, presets, vibrator roles, shot
##   logs, patterns, texts, binary sets, folders, survey files, pictures under the map) is
##   saved without a word, is read back equal, and uses less than 60 % of the node budget
##   of the reader and less than its size limit;
## - a document filled past the caps (the lists filled directly) that the reader refuses is
##   refused by `projectDocumentProblem` too, and one it accepts is not: over many sizes
##   around the limit, for the node count, the nesting and the size;
## - the caps: a station move or a rule past them is refused at the click, a replacement
##   still fits, and a document that holds more than the caps is still read whole.
##
## Seen to fail: with `projectDocumentProblem` not asking the reader's walk (the size test it
## began with), "5890 moves" (saved, and the reader refuses it); with the filter-rule cap not
## enforced, "a filter rule past the cap is refused".

import std/[options, strutils]
import parseSEG
import viewSEG/core/[displaypresets, edits, join, nif, outputbinary, outputnames,
  outputtext, panels, processing, project, projectnif, sensors, shotlog, stationindex,
  stationmoves, tracerules, underlays]

const Budget = MaxNifNodes * 6 div 10 ## what a project is held to, of the reader's nodes

proc nodeCount(text: string): int =
  nifProblem(text, "x").nodes

proc readerAccepts(text: string): bool =
  var problems: seq[string] = @[]
  try:
    discard readProject(text, "x", problems)
    result = true
  except NifError:
    result = false

proc move(i: int; note = ""; elev = false): StationMove =
  StationMove(station: StationKey(line: float64(1 + i div 1000), point: float64(i mod 1000),
    index: 1), fromTime: some(1.7e9 + float64(i)), x: 1234567.25 + float64(i),
    y: 7654321.5, elev: (if elev: some(12.5) else: none(float64)), note: note)

proc rule(i: int; kind: RuleKind; notches = 0): TraceRule =
  result = TraceRule(station: StationKey(line: float64(1 + i div 1000), point: float64(i mod 1000),
    index: 1), component: 2, kind: kind, on: true, fromTime: 1.7e9 + float64(i))
  if kind == rkFilter:
    result.filter.spec.band = pbBandPass
    result.filter.spec.dc = dcMean
    for k in 0 ..< notches:
      result.filter.spec.notches.add NotchFilter(hz: 50.0 + float64(k), widthHz: 2.0,
        harmonics: 3)

proc fillMoves(d: var ProjectDoc; n: int) =
  for i in 0 ..< n:
    d.stationMoves.add(move(i, "n".repeat(MaxMoveNote), elev = true), high(int))

proc fillRules(d: var ProjectDoc; plain, filters: int) =
  for i in 0 ..< plain:
    doAssert d.traceRules.put(rule(i, [rkReversed, rkKilled, rkExcluded][i mod 3]),
      high(int), high(int))
  for i in 0 ..< filters:
    doAssert d.traceRules.put(rule(plain + i, rkFilter, MaxNotches), high(int), high(int))

proc fillRest(d: var ProjectDoc) =
  ## Everything else a project holds, generously: the most of each list that has a bound.
  for i in 0 ..< MaxProjectData:
    d.data.add ProjectPath(path: "../field/day" & $i, absolute: "/mnt/field/day" & $i)
  for i in 0 ..< 64:
    d.survey.add SurveyCopy(kind: jkSps, copy: "survey/files/" & $i & ".sps",
      original: ProjectPath(path: "../survey/" & $i & ".sps", absolute: "/data/" & $i & ".sps"),
      size: 10, quick: uint64(i + 1), full: uint64(i + 100))
  for i in 0 ..< MaxSensors:
    discard d.sensors.put SensorRow(component: uint8(i), value: 80.0, unit: suVPerMPerS)
  for i in 0 ..< MaxDisplayPresets:
    d.displayPresets.add DisplayPreset(name: "preset " & $i)
  d.hasPresets = true
  for i in 0 ..< 256:
    d.vibRoles.add "role " & $i & " reference reference reference"
    d.vibTops.add "220.0 reference-" & $i
  for i in 0 ..< MaxUnderlays:
    d.underlays.add UnderlayEntry(name: "picture " & $i, path: "maps/" & $i & ".tif",
      absolute: "/data/maps/" & $i & ".tif", identified: true, size: 1, quick: 7, shown: true,
      opacity: 0.8)
  for i in 0 ..< MaxOutputPatterns:
    var p = OutputPattern(name: "pattern " & $i)
    for k in 0 ..< 12: p.parts.add NamePart(kind: npText, text: "part" & $k)
    d.outputPatterns.add p
  d.hasOutputPatterns = true
  for i in 0 ..< MaxOutputTexts:
    var t = OutputText(name: "text " & $i)
    for k in 0 ..< 38: t.lines.add "{stem} line " & $k
    d.outputTexts.add t
  d.hasOutputTexts = true
  for i in 0 ..< MaxOutputBinaries:
    var b = OutputBinary(name: "set " & $i)
    for info in BinaryFields:
      if b.entries.len < 30 and info.name notin Refused and twinOf(info.name) == "":
        b.entries.add BinaryEntry(field: info.name, value: "7")
    d.outputBinaries.add b
  d.hasOutputBinaries = true
  for i in 0 ..< MaxShotLogs:
    var s = StoredShotLog(name: "log " & $i, file: "log" & $i & ".csv")
    for k in 0 ..< 32:
      s.map.roles.add crText
      s.map.names.add "column " & $k
    d.shotLogs.add s

proc forced(moves, plain, filters: int): ProjectDoc =
  ## A document with the lists filled past their caps.
  result = ProjectDoc(name: "Forced")
  result.fillMoves moves
  result.fillRules plain, filters

proc main*() =
  block most_of_everything:
    var d = ProjectDoc(name: "Full")
    d.fillMoves MaxStationMoves
    d.fillRules MaxTraceRules - MaxFilterRules, MaxFilterRules
    d.fillRest
    doAssert d.stationMoves.len == MaxStationMoves and d.traceRules.len == MaxTraceRules
    let text = projectDocument(d)
    let nodes = nodeCount(text)
    echo "full document: ", nodes, " nodes, ", text.len, " bytes"
    doAssert projectDocumentProblem(text).len == 0, projectDocumentProblem(text)
    doAssert nodes < Budget, "the most of everything is " & $nodes & " nodes"
    doAssert text.len < MaxNifBytes * 6 div 10, $text.len
    var problems: seq[string] = @[]
    let back = readProject(text, "x", problems)
    doAssert problems.len == 0, $problems
    doAssert back.stationMoves.len == d.stationMoves.len
    for i in 0 ..< d.stationMoves.len: doAssert back.stationMoves[i] == d.stationMoves[i]
    doAssert back.traceRules.len == d.traceRules.len
    for i in 0 ..< d.traceRules.len: doAssert back.traceRules[i] == d.traceRules[i]
    doAssert back.sensors.len == d.sensors.len and back.vibRoles == d.vibRoles
    doAssert back.shotLogs.len == d.shotLogs.len and back.underlays.len == d.underlays.len
    doAssert projectDocument(back) == text, "what reads back writes the same"

  block the_caps:
    var moves: StationMoves
    for i in 0 ..< MaxStationMoves: moves.add move(i)
    doAssert moves.len == MaxStationMoves
    let extra = move(MaxStationMoves + 5)
    doAssert not moves.fits(extra.station, extra.fromTime), "a move past the cap is refused"
    moves.add extra
    doAssert moves.len == MaxStationMoves, "and not added"
    let again = move(3)
    doAssert moves.fits(again.station, again.fromTime), "a replacement still fits"
    var rules: TraceRules
    for i in 0 ..< MaxFilterRules:
      doAssert rules.put(rule(i, rkFilter))
    doAssert not rules.put(rule(MaxFilterRules + 1, rkFilter)),
      "a filter rule past the cap is refused"
    doAssert rules.put(rule(0, rkFilter, 2)), "a filter rule is replaced"
    doAssert rules.put(rule(5000, rkKilled)), "other rules still fit"
    for i in 0 ..< MaxTraceRules - MaxFilterRules - 1:
      doAssert rules.put(rule(6000 + i, rkKilled))
    doAssert rules.len == MaxTraceRules
    doAssert not rules.put(rule(9999, rkKilled)), "a rule past the cap is refused"
    # A document with more than the caps is read whole.
    let big = forced(MaxStationMoves + 200, MaxTraceRules + 300, 150)
    let text = projectDocument(big)
    var problems: seq[string] = @[]
    let back = readProject(text, "x", problems)
    doAssert back.stationMoves.len == big.stationMoves.len and
      back.traceRules.len == big.traceRules.len and problems.len == 0, $problems

  block writer_agrees_with_reader:
    # The node budget: 17 nodes a move (with a note), so 100,000 is near 5,880 moves; a filter rule with eight notches is 105, near 950.
    var refused, accepted = 0
    for n in countup(5800, 5950, 15):
      let text = projectDocument(forced(n, 0, 0))
      let why = projectDocumentProblem(text)
      doAssert (why.len == 0) == readerAccepts(text), $n & " moves: " & why
      if why.len > 0:
        inc refused
        doAssert "grown too large" in why and "station moves" in why, why
      else: inc accepted
    doAssert refused > 0 and accepted > 0, "both sides of the limit were tried"
    # rules, the same
    refused = 0
    accepted = 0
    for n in countup(930, 975, 5):
      let text = projectDocument(forced(0, 0, n))
      let why = projectDocumentProblem(text)
      doAssert (why.len == 0) == readerAccepts(text), $n & " filter rules: " & why
      if why.len > 0: inc refused else: inc accepted
    doAssert refused > 0 and accepted > 0, "both sides, for filter rules"
    # a document 7,000 moves long, as the program could once save
    let seven = projectDocument(forced(7000, 0, 0))
    doAssert not readerAccepts(seven) and projectDocumentProblem(seven).len > 0

  block nesting:
    # an unknown child of the document nested past what the reader follows
    for depth in 28 .. 36:
      var node = NifNode(kind: nkTree, tag: "deep")
      for i in 1 ..< depth: node = NifNode(kind: nkTree, tag: "deep", kids: @[node])
      var d = ProjectDoc(name: "Deep")
      d.later.add node
      let text = projectDocument(d)
      doAssert (projectDocumentProblem(text).len == 0) == readerAccepts(text), $depth
    var d = ProjectDoc(name: "Deep")
    var node = NifNode(kind: nkTree, tag: "deep")
    for i in 1 ..< MaxNifDepth + 3: node = NifNode(kind: nkTree, tag: "deep", kids: @[node])
    d.later.add node
    doAssert projectDocumentProblem(projectDocument(d)).len > 0

  block size:
    let text = "x".repeat(MaxNifBytes + 1)
    doAssert "could not be opened again" in projectDocumentProblem(text)
    doAssert not readerAccepts(text)
    var d = ProjectDoc(name: "Long")
    d.later.add NifNode(kind: nkTree, tag: "note",
      kids: @[NifNode(kind: nkString, text: "y".repeat(MaxNifBytes - 100))])
    let near = projectDocument(d)
    doAssert (projectDocumentProblem(near).len == 0) == readerAccepts(near)
    d.later[0].kids[0].text = "y".repeat(MaxNifBytes)
    let over = projectDocument(d)
    doAssert projectDocumentProblem(over).len > 0 and not readerAccepts(over)
  echo "tprojectlimits: done"

when isMainModule:
  main()
