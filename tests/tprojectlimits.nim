## What the project document may hold, so that what the program saves it can open again
## (`projectDocumentProblem`, `nifProblem`, `fitsDocument`, the caps on station moves and
## trace rules):
##
## - a document holding the most the program lets a project keep of everything (moves, rules
##   of every kind, filter rules with eight notches, sensors, presets, vibrator roles, shot
##   logs, patterns, texts, binary sets, folders, survey files, pictures under the map) is
##   read back equal and holds far fewer nodes than the reader takes; with the longest notes
##   on every move it is over the size limit, and the save refuses it in a plain sentence;
## - the measured bytes and nodes of a move and of a rule (what `fitsDocument` counts with);
## - the reader and the writer agree, over many sizes around both limits (nodes, bytes) and
##   the nesting: `(projectDocumentProblem(text).len == 0) == readerAccepts(text)`;
## - the caps: a move or a rule past them is refused, a replacement still fits, and a document
##   that holds more than the caps is still read whole;
## - the click: an add that would make the document too large to save is refused at once with
##   a sentence, by the command, and `fitsDocument` is never more hopeful than the save.
##
## Seen to fail: with `projectDocumentProblem` testing only the size, "the nodes limit";
## with `MaxFilterRules` not enforced, "a filter rule past the cap is refused"; with
## `MaxStationMoves` not enforced, "a move past the cap is refused"; with `MaxTraceRules` not
## enforced, "a rule past the cap is refused"; with `fitsDocument` always true, "the click
## refuses a move" and "never more hopeful"; with the command not asking `fitsDocument`,
## "the click refuses a move".

import std/[options, sequtils, strutils]
import parseSEG
import viewSEG/core/[displaypresets, edits, join, nif, outputbinary, outputnames,
  outputtext, panels, processing, project, projectnif, sensors, shotlog, stationindex,
  state, stationmoves, tracerules, underlays]
import utils/fixtures

proc nodeCount(text: string): int =
  nifProblem(text, "x", high(int)).nodes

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

proc fillMoves(d: var ProjectDoc; n: int; note = "n".repeat(MaxMoveNote)) =
  for i in 0 ..< n:
    d.stationMoves.add(move(i, note, elev = true), high(int))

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
  ## A document with the lists filled past their caps, a move with the longest note.
  result = ProjectDoc(name: "Forced")
  result.fillMoves moves
  result.fillRules plain, filters

proc main*() =
  block measured:
    # what `fitsDocument` counts with: the most one entry takes (the longest note, the
    # largest numbers, the most notches)
    let empty = ProjectDoc(name: "x")
    let base = projectDocument(empty)
    var a, b, c = ProjectDoc(name: "x")
    for i in 0 ..< 200:
      a.stationMoves.add(StationMove(station: StationKey(line: 12345678.99,
        point: 12345678.99 - float64(i), index: 1), x: 12345678.25, y: 12345678.5,
        fromTime: some(1.7e9 + 0.123), elev: some(12345.5), note: "n".repeat(MaxMoveNote)), 999)
      var r = TraceRule(station: StationKey(line: 12345678.99,
        point: 12345678.99 - float64(i), index: 1), component: 255, kind: rkKilled, on: true,
        fromTime: 1.7e9 + 0.123)
      doAssert b.traceRules.put(r, 999, 999)
      r.kind = rkFilter
      r.filter.spec.band = pbBandPass
      r.filter.spec.dc = dcMean
      for k in 0 ..< MaxNotches:
        r.filter.spec.notches.add NotchFilter(hz: 1234.567 + float64(k), widthHz: 12.345,
          harmonics: MaxHarmonics)
      doAssert c.traceRules.put(r, 999, 999)
    let nodes0 = nodeCount(base)
    doAssert (projectDocument(a).len - base.len) div 200 <= MoveBytes, "bytes of a move"
    doAssert (nodeCount(projectDocument(a)) - nodes0) div 200 <= MoveNodes
    doAssert (projectDocument(b).len - base.len) div 200 <= RuleBytes
    doAssert (nodeCount(projectDocument(b)) - nodes0) div 200 <= RuleNodes
    doAssert (projectDocument(c).len - base.len) div 200 <= FilterBytes
    doAssert (nodeCount(projectDocument(c)) - nodes0) div 200 <= FilterNodes

  block most_of_everything:
    var d = ProjectDoc(name: "Full")
    d.fillMoves MaxStationMoves, "moved"
    d.fillRules MaxTraceRules - MaxFilterRules, MaxFilterRules
    d.fillRest
    doAssert d.stationMoves.len == MaxStationMoves and d.traceRules.len == MaxTraceRules
    let text = projectDocument(d)
    let nodes = nodeCount(text)
    echo "full document: ", nodes, " nodes, ", text.len, " bytes"
    doAssert nodes < MaxNifNodes div 2, "the most of everything is " & $nodes & " nodes"
    doAssert projectDocumentProblem(text).len == 0, projectDocumentProblem(text)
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
    # with the longest note on every move it is over 4 MB: refused, in a plain sentence
    var long = d
    long.stationMoves = StationMoves()
    long.fillMoves MaxStationMoves
    let longText = projectDocument(long)
    let why = projectDocumentProblem(longText)
    echo "with the longest notes: ", nodeCount(longText), " nodes, ", longText.len, " bytes"
    doAssert "larger than 4 MB" in why and "could not be opened again" in why, why
    doAssert not readerAccepts(longText) and nodeCount(longText) < MaxNifNodes
    doAssert not long.fitsDocument(long.stationMoves.len, long.traceRules.len,
      long.traceRules.filterCount), "the estimate says so too"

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
      doAssert rules.put(rule(20000 + i, rkKilled))
    doAssert rules.len == MaxTraceRules
    doAssert not rules.put(rule(39999, rkKilled)), "a rule past the cap is refused"
    # A document with more than the caps is read whole.
    var big = ProjectDoc(name: "Big")
    big.fillMoves MaxStationMoves + 200, "m"
    big.fillRules 0, MaxFilterRules + 50
    big.fillRules MaxTraceRules - MaxFilterRules - 100, 0
    let text = projectDocument(big)
    let readBack = block:
      var problems: seq[string] = @[]
      let back = readProject(text, "x", problems)
      doAssert problems.len == 0, $problems
      back
    doAssert readBack.stationMoves.len == big.stationMoves.len and
      readBack.traceRules.len == big.traceRules.len

  block writer_agrees_with_reader:
    # bytes: a move with the longest note is about 400 bytes, so 4 MB is near 10,500 moves
    var refused, accepted = 0
    for n in countup(10000, 11600, 400):
      let text = projectDocument(forced(n, 0, 0))
      let why = projectDocumentProblem(text)
      doAssert (why.len == 0) == readerAccepts(text), $n & " moves: " & why
      if why.len > 0:
        inc refused
        doAssert "larger than 4 MB" in why, why
      else: inc accepted
    doAssert refused > 0 and accepted > 0, "both sides of the size limit were tried"
    # nodes: a document of numbers only, two bytes a node, so the nodes bind first
    let empty = ProjectDoc(name: "x")
    var bare = empty
    bare.later.add NifNode(kind: nkTree, tag: "numbers")
    let room = MaxNifNodes - nodeCount(projectDocument(bare))         # kids that still fit
    refused = 0
    accepted = 0
    for kids in [room - 1, room, room + 1]:
      var d = empty
      var tree = NifNode(kind: nkTree, tag: "numbers")
      for i in 0 ..< kids: tree.kids.add NifNode(kind: nkInt, intVal: 1)
      d.later.add tree
      let text = projectDocument(d)
      let why = projectDocumentProblem(text)
      doAssert text.len < MaxNifBytes and (why.len == 0) == readerAccepts(text),
        $kids & " nodes: " & why
      doAssert (why.len == 0) == (kids <= room), $kids & ": " & why
      if why.len > 0:
        inc refused
        doAssert "grown too large" in why and "items" in why, why
      else: inc accepted
    doAssert refused == 1 and accepted == 2, "the node limit is exact: " & $room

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

  block never_more_hopeful:
    # `fitsDocument` says yes only for a document that saves, with the longest notes
    var d = ProjectDoc(name: "Rest")
    d.fillRest
    var yes, no = 0
    for n in countup(8500, 10000, 250):
      let text = projectDocument(forced(n, 0, 0))
      let saves = projectDocumentProblem(text).len == 0
      let says = d.fitsDocument(n, 0, 0)
      doAssert not says or saves, $n & " moves: it says yes and the save refuses"
      if says: inc yes else: inc no
    doAssert yes > 0 and no > 0, "both answers were seen"
    doAssert d.fitsDocument(100, 100, 10) and d.fitsDocument(0, 0, 0)

  block the_click:
    withFixtures fx:
      var st = initAppState()
      # a project that is nearly too large to save, with the longest notes
      var moves: StationMoves
      for i in 0 ..< 9700: moves.add(move(i, "n".repeat(MaxMoveNote)), high(int))
      var rules: TraceRules
      for i in 0 ..< 3000: doAssert rules.put(rule(i, rkKilled))
      st.setStationMoves moves
      st.setTraceRules rules
      # it saves as it is; the estimate (the most each entry takes) says one more might not
      doAssert projectDocumentProblem(projectDocument(st.project.doc)).len == 0
      let before = st.project.doc.stationMoves.len
      var cmd = Command(kind: ckStationMove, moveLine: 900, movePoint: 1, moveIndex: 1,
        moveX: 1, moveY: 2, moveNote: "n".repeat(MaxMoveNote))
      st.apply cmd
      doAssert st.project.doc.stationMoves.len == before,
        "the click refuses a move that would not save"
      doAssert st.log.anyIt("too large to hold more station moves" in it.text)
      let ruleCount = st.project.doc.traceRules.len
      st.apply Command(kind: ckTraceRule, ruleLine: 900, rulePoint: 1, ruleIndex: 1,
        ruleComponent: 2, ruleKind: rkKilled, ruleOn: true, ruleFrom: 1.7e9)
      doAssert st.project.doc.traceRules.len == ruleCount,
        "the click refuses a rule that would not save"
      doAssert st.log.anyIt("too large to hold more trace rules" in it.text)
      # a replacement is not an addition, and a small project takes both
      cmd.moveLine = 1
      cmd.movePoint = 3
      cmd.moveHasFrom = true
      cmd.moveFrom = 1.7e9 + 3
      cmd.moveX = 777
      st.apply cmd
      doAssert st.project.doc.stationMoves.len == before and
        st.project.doc.stationMoves.anyIt(it.x == 777), "a replacement is taken"
      var small = initAppState()
      small.apply cmd
      doAssert small.project.doc.stationMoves.len == 1
      small.shutdown()
      st.shutdown()

  echo "tprojectlimits: done"

when isMainModule:
  main()
