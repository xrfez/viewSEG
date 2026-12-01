## What the project document may hold, so that what the program saves it can open again
## (`projectDocumentChecked`, `projectDocumentProblem`, `nifProblem`, `breaksDocument`, the
## writer's counts, the caps on station moves and trace rules):
##
## - the writer's counts (`nodes`, `deepest`, `bytes`) equal what the reader's walk counts, over
##   random documents with escaped strings, odd bytes and nesting past the bound;
## - a document holding the most the program lets a project keep of everything is read back
##   equal; with the longest notes on every move it is over the size limit and the save
##   refuses it in a plain sentence;
## - the add check is exact: for documents just under and just over each limit (bytes, nodes),
##   with the worst entries (full-precision numbers, notes of quotes and of bytes that are not
##   UTF-8, the largest filter rule), a move or a rule is refused at the click exactly when the
##   save would refuse the document with it, in both directions, and the reader agrees;
## - the reader and the writer agree, over many sizes around both limits and the nesting;
## - the caps: a move or a rule past them is refused, a replacement still fits, and a document
##   that holds more than the caps is still read whole.
##
## The job's QC limits (`qcLimits`): a stored spike factor changes a quality finding; noise
## and position tolerance override today's settings without writing them; a document without
## the node is unchanged by open and close; a read-only project refuses a store; a bad spike
## factor is refused; a stored value survives close and reopen. Giving a group back
## (`qcClearAmplitude`, `qcClearNoise`, `qcClearTolerance`) drops its fields: the file matches
## the one from before the set, readers use the program's value and follow a later change of
## it, a read-only project and an agent below keep are refused as a store is, and clearing a
## group that is not set writes nothing and says nothing.
##
## Seen to fail: with `exceeded` ignoring the nodes, "the nodes"; with a string not counted by
## the writer, "the counts"; with `breaksDocument` always false, "the click refuses"; with
## the writer's byte count one short, "the bytes"; with `MaxFilterRules`, `MaxStationMoves` or
## `MaxTraceRules` not enforced, "a filter rule past the cap is refused", "a move past the cap
## is refused" and "a rule past the cap is refused". With a refused `(positionTolerance -1)`
## still counted as stored, "refused positionTolerance is absent" (the reader used 0, and the
## save wrote the number). With an unknown child of amplitude kept on the limits' own later
## list, "unknown child stays inside amplitude". With a clear that does not drop the group,
## "amplitude clear is not the file before the set".

import std/[monotimes, options, os, sequtils, strutils, tables, times]
import parseSEG
import processSEG/qc/amplitude
import viewSEG/core/[displaypresets, edits, geometryqc, jobs, join, nif, outputbinary,
  outputnames, outputtext, panels, processing, project, projectnif, qclimits, qualityjobs,
  noisearea,
  optiondocs,
  qualityreport, recordingkind, reportside, sensors, shotlog, stationindex,
  state, stationmoves, surveyunit, tracerules, underlays]
import utils/[faultyfs, fixtures, waiting]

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
    block timing:
      let t0 = getMonoTime()
      discard projectDocumentChecked(d)
      let t1 = getMonoTime()
      var more = d.traceRules
      discard more.put(rule(40000, rkKilled))
      discard d.breaksDocument(d.stationMoves, more)
      let t2 = getMonoTime()
      echo "save check ", (t1 - t0).inMilliseconds, " ms, add check ",
        (t2 - t1).inMilliseconds, " ms"
    # with the longest note on every move it is over 4 MB: refused, in a plain sentence
    var long = d
    long.stationMoves = StationMoves()
    long.fillMoves MaxStationMoves
    let longText = projectDocument(long)
    let why = projectDocumentProblem(longText)
    echo "with the longest notes: ", nodeCount(longText), " nodes, ", longText.len, " bytes"
    doAssert "larger than 4 MB" in why and "could not be opened again" in why, why
    doAssert not readerAccepts(longText) and nodeCount(longText) < MaxNifNodes
    doAssert not long.fitsDocument(long.stationMoves, long.traceRules), "and the add check"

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

  block writer_counts:
    # the writer counts what the reader counts, over random documents
    var seed = 12345'u32
    proc next(n: int): int =
      seed = seed * 1664525'u32 + 1013904223'u32
      int((seed shr 8) mod uint32(n))
    proc randomNode(depth: int): NifNode =
      case next(if depth > 3: 5 else: 7)
      of 0: result = NifNode(kind: nkInt, intVal: int64(next(1000)) - 500)
      of 1: result = NifNode(kind: nkFloat, floatVal: float64(next(100000)) / 7.0)
      of 2: result = NifNode(kind: nkIdent, text: "word" & $next(50))
      of 3, 4:
        var t = ""
        for i in 0 ..< next(12): t.add char(next(256)) # any byte, quotes and brackets too
        result = NifNode(kind: nkString, text: t)
      of 5:
        result = NifNode(kind: nkTree, tag: "t" & $next(9))
        for i in 0 ..< next(4): result.kids.add randomNode(depth + 1)
      else: # a tree with no tag, or a directive's, as `( a)` is read
        result = NifNode(kind: nkTree, tag: ["", ".", ".d"][next(3)])
        if next(2) == 0: result.kids.add NifNode(kind: nkIdent, text: "a" & $next(5))
        for i in 0 ..< next(3): result.kids.add randomNode(depth + 1)
    proc chain(depth: int): NifNode =
      result = NifNode(kind: nkTree, tag: "c")
      for i in 1 ..< depth: result = NifNode(kind: nkTree, tag: "c", kids: @[result])
    for round in 0 ..< 120:
      var w = initNifWriter(breakDepth = round mod 4)
      for i in 0 ..< 1 + next(5): w.add randomNode(0)
      if round mod 5 == 0: w.add chain(28 + round mod 9) # around the nesting bound
      let text = w.finish
      let (why, nodes) = nifProblem(text, "x", high(int), high(int))
      doAssert w.bytes == text.len, "the bytes"
      if "nesting" in why:
        doAssert w.deepest > MaxNifDepth and w.exceeded == nlDepth, "the depth: " & why
      else:
        doAssert why.len == 0 and w.nodes == nodes, "the counts " & $w.nodes & " " & $nodes
        doAssert w.deepest <= MaxNifDepth and w.exceeded == nlNone
    # exactly at the bounds
    var w = initNifWriter()
    w.add chain(MaxNifDepth)
    doAssert w.exceeded == nlNone and w.deepest == MaxNifDepth
    w.add chain(MaxNifDepth + 1)
    doAssert w.exceeded == nlDepth
    doAssert initNifWriter().exceeded == nlNone

  block raw_trees:
    # a tree with no tag reads back as it was: read, write, read
    for text in ["( a)", "()", "( \"s\")", "( 1)", "(( a) ( b))", "( a ( b ( c)))", "(a ( b))",
        "(.d ( x))", "( 1.5 a)"]:
      let first = parseNif("(.nif27)\n" & text, "x")
      var w = initNifWriter()
      for n in first[1 ..< first.len]: w.add n
      let again = parseNif(w.finish, "x")
      doAssert again[2 ..< again.len] == first[1 ..< first.len], text & " after a write"
      let (why, nodes) = nifProblem("(.nif27)\n" & text, "x")
      doAssert why.len == 0
      doAssert w.nodes - 3 == nodes - 1, text & ": the writer counts " & $w.nodes
    # a tag that is not a name is refused by the writer, not written as another shape
    var w = initNifWriter()
    var bad = false
    try:
      w.add NifNode(kind: nkTree, tag: "9tag")
    except AssertionDefect:
      bad = true
    doAssert bad, "a tag that does not start as a name is not written"

  block checked_document:
    # the writer's answer is the walk's and the reader's, for a document written whole
    for (n, why) in [(100, ""), (6000, "")]:
      var d = ProjectDoc(name: "Checked")
      d.fillMoves n, "m"
      let (text, problem) = projectDocumentChecked(d)
      doAssert text == projectDocument(d)
      doAssert (problem.len == 0) == (projectDocumentProblem(text).len == 0), $n
      doAssert (problem.len == 0) == readerAccepts(text), $n
    var d = ProjectDoc(name: "Big")
    d.fillMoves MaxStationMoves, "\"".repeat(MaxMoveNote)
    let (text, problem) = projectDocumentChecked(d)
    doAssert "larger than 4 MB" in problem and problem == projectDocumentProblem(text)

  block exact_at_the_click:
    # A document just under and just over each limit, with the worst entry added: the click
    # answers what the save answers, in both directions. The filler is one string (bytes) or
    # a run of numbers (nodes), sized so the document with the entry is `at` from the limit.
    let notes = ["\"".repeat(MaxMoveNote), "\xC3".repeat(MaxMoveNote), "n".repeat(MaxMoveNote)]
    proc worstMove(i: int; note: string): StationMove =
      StationMove(station: StationKey(line: -99999999.99,
        point: -99999999.99 + float64(i) * 0.01, index: 32767),
        fromTime: some(-99999999999.12345 + float64(i) * 1e-4), x: -987654321.1234568,
        y: -987654321.1234567, elev: some(-987654321.1234566), note: note)
    proc worstRule(i: int; kind: RuleKind): TraceRule =
      result = TraceRule(station: StationKey(line: -99999999.99,
        point: -99999999.99 + float64(i) * 0.01, index: 32767), component: 255, kind: kind,
        on: false, fromTime: -99999999999.12345 + float64(i) * 1e-4)
      if kind == rkFilter:
        result.filter.place = fpInstead
        result.filter.spec.band = pbBandPass
        result.filter.spec.dc = dcMean
        result.filter.spec.f1 = 1.2345678901234567
        result.filter.spec.f2 = 12.345678901234567
        result.filter.spec.f3 = 1234.5678901234567
        result.filter.spec.f4 = 9876.5432109876543
        for k in 0 ..< MaxNotches:
          result.filter.spec.notches.add NotchFilter(on: true,
            hz: 1234.5678901234567 + float64(k) * 1e-9, widthHz: 0.12345678901234567,
            harmonics: MaxHarmonics)
    proc fill(d: var ProjectDoc; bytes: bool; size: int) =
      d.later.setLen 0
      if bytes:
        d.later.add NifNode(kind: nkTree, tag: "filler",
          kids: @[NifNode(kind: nkString, text: "y".repeat(size))])
      else:
        var t = NifNode(kind: nkTree, tag: "filler")
        for i in 0 ..< size: t.kids.add NifNode(kind: nkInt, intVal: 1)
        d.later.add t
    proc checkEdge(label: string; bytes: bool; addMove: bool; note: string; kind: RuleKind) =
      # `size` is the filler length that makes the document with the entry exactly full
      var d = ProjectDoc(name: "Edge")
      var moves: StationMoves
      var rules: TraceRules
      if addMove: moves.add(worstMove(1, note), high(int))
      else: doAssert rules.put(worstRule(1, kind), 9, 9)
      var base = ProjectDoc(name: "Edge")
      base.fill bytes, 0
      var cand = base
      cand.stationMoves = moves
      cand.traceRules = rules
      let full =
        if bytes: MaxNifBytes - projectDocument(cand).len
        else: MaxNifNodes - nodeCount(projectDocument(cand))
      for size in [full, full + 1]:
        d.fill bytes, size
        var withEntry = d
        withEntry.stationMoves = moves
        withEntry.traceRules = rules
        let saves = projectDocumentProblem(projectDocument(withEntry)).len == 0
        doAssert saves == (size <= full), label & ": the walk at " & $size & " of " & $full
        doAssert d.fitsDocument(moves, rules) == saves, label & ": fits at " & $size
        doAssert d.breaksDocument(moves, rules) == not saves,
          label & ": the click refuses at " & $size & " of " & $full
        doAssert projectDocumentChecked(withEntry).problem.len == 0 == saves, label
        if bytes: doAssert readerAccepts(projectDocument(withEntry)) == saves, label
    for note in notes: checkEdge("move bytes", true, true, note, rkKilled)
    checkEdge("plain rule bytes", true, false, "", rkReversed)
    checkEdge("filter rule bytes", true, false, "", rkFilter)
    checkEdge("filter rule nodes", false, false, "", rkFilter)
    # a document that does not save already: an add that makes it larger is refused, one that
    # leaves it as it is is taken
    var over = ProjectDoc(name: "Over")
    over.later.add NifNode(kind: nkTree, tag: "filler",
      kids: @[NifNode(kind: nkString, text: "y".repeat(MaxNifBytes))])
    var one: StationMoves
    one.add worstMove(1, "n")
    doAssert not over.fitsDocument(one, over.traceRules)
    doAssert over.breaksDocument(one, over.traceRules), "larger: refused"
    doAssert not over.breaksDocument(over.stationMoves, over.traceRules), "the same: taken"

  block the_two_that_were_wrong:
    # 6000 moves whose notes are quotes (each quote is three bytes in the file): the document
    # does not save, and the add is refused: an estimate said yes
    let quotes = "\"".repeat(MaxMoveNote)
    var d = ProjectDoc(name: "Quotes")
    var moves: StationMoves
    for i in 0 ..< 6000: moves.add(move(i, quotes, elev = true), high(int))
    let text = projectDocument(ProjectDoc(name: "Quotes", stationMoves: moves))
    doAssert text.len > MaxNifBytes and not d.fitsDocument(moves, d.traceRules) and
      projectDocumentProblem(text).len > 0, "6000 quote notes: " & $text.len
    # the full document that saves takes one more rule: an estimate said no
    var full = ProjectDoc(name: "Full")
    full.fillMoves MaxStationMoves, "moved"
    full.fillRules MaxTraceRules - MaxFilterRules - 5, MaxFilterRules
    full.fillRest
    doAssert projectDocumentChecked(full).problem.len == 0
    var more = full.traceRules
    doAssert more.put(rule(40000, rkKilled)), "room under the cap for one more"
    doAssert not full.breaksDocument(full.stationMoves, more), "the 3 MB document takes a rule"
    # a lot of later nodes near 4 MB, and 100 moves more: the answer is right (not a skip)
    var later = ProjectDoc(name: "Later")
    later.later.add NifNode(kind: nkTree, tag: "filler",
      kids: @[NifNode(kind: nkString, text: "y".repeat(MaxNifBytes - 2000))])
    var hundred: StationMoves
    for i in 0 ..< 100: hundred.add(move(i, "n".repeat(256), elev = true), high(int))
    doAssert not later.fitsDocument(hundred, later.traceRules)
    doAssert projectDocumentProblem(projectDocument(ProjectDoc(name: "Later",
      later: later.later, stationMoves: hundred))).len > 0
    # a replacement that lengthens an entry past 4 MB: the save refuses it, nothing is written
    var tight = ProjectDoc(name: "Tight")
    tight.stationMoves.add(move(1, "n"), high(int))
    let room = MaxNifBytes - projectDocument(tight).len - 100
    tight.later.add NifNode(kind: nkTree, tag: "filler",
      kids: @[NifNode(kind: nkString, text: "y".repeat(room - 20))])
    doAssert projectDocumentChecked(tight).problem.len == 0
    var longer = tight.stationMoves
    longer.add(move(1, "\"".repeat(MaxMoveNote), elev = true), high(int))
    doAssert longer.len == 1 and tight.breaksDocument(longer, tight.traceRules)
    tight.stationMoves = longer
    let (_, problem) = projectDocumentChecked(tight)
    doAssert "larger than 4 MB" in problem, "the save refuses the lengthened entry"

  block over_the_limit_at_the_click:
    withFixtures fx:
      # a project already too large (through a list the click does not check): an add that
      # makes it larger is refused, a replacement that shrinks it and a removal are taken
      let each = "\"".repeat(200)
      var moves: StationMoves
      for i in 0 ..< 7000: moves.add(move(i, each), high(int))
      doAssert projectDocumentProblem(projectDocument(ProjectDoc(name: "",
        stationMoves: moves))).len > 0, "the setup is over the limit"
      var st = initAppState()
      st.setStationMoves(moves, coWindow)
      proc commandFor(i: int; note: string; forget = false): Command =
        Command(kind: ckStationMove, moveLine: float64(1 + i div 1000),
          movePoint: float64(i mod 1000), moveIndex: 1, moveHasFrom: true,
          moveFrom: 1.7e9 + float64(i), moveX: 1234567.25 + float64(i), moveY: 7654321.5,
          moveNote: note, moveForget: forget)
      st.apply commandFor(900_000, "n") # a new move
      doAssert st.project.doc.stationMoves.len == 7000, "a growing add is refused"
      doAssert st.log.anyIt("too large to hold more station moves" in it.text)
      st.apply commandFor(5, "\"".repeat(256)) # a longer note
      doAssert st.project.doc.stationMoves.anyIt(it.note.len == 200 and it.fromTime ==
        some(1.7e9 + 5.0)), "a growing replacement is refused"
      st.apply commandFor(5, "\"".repeat(50)) # a shorter note
      doAssert st.project.doc.stationMoves.anyIt(it.note.len == 50), "a shrinking one is taken"
      st.apply commandFor(6, each) # the same size
      doAssert st.project.doc.stationMoves.len == 7000
      st.apply commandFor(7, "", forget = true)
      doAssert st.project.doc.stationMoves.len == 6999, "a removal is taken"
      st.shutdown()

  block the_click:
    withFixtures fx:
      # the command refuses what the save would refuse, and only that: documents just under
      # and over the size with quote-note moves
      let quotes = "\"".repeat(MaxMoveNote)
      let key = stationKey(900, 1, 1)
      proc lengthOf(n: int): int =
        var moves: StationMoves
        for i in 0 ..< n: moves.add(move(i, quotes), high(int))
        projectDocument(ProjectDoc(name: "x", stationMoves: moves)).len
      let empty = lengthOf(0)
      let guess = 4000
      let each = (lengthOf(guess) - empty) div guess
      let around = guess + (MaxNifBytes - lengthOf(guess)) div each # about where it is full
 # a list that leaves 575 bytes below the limit (the last move's note is lengthened a
 # quote, three bytes, at a time), then the command's note lengthened to where its move
 # passes the limit
      proc listOf(count, k: int): StationMoves =
        for i in 0 ..< count: result.add(move(i, quotes), high(int))
        result.add(move(900_000, quotes[0 ..< k]), high(int))
      proc lenOf(count, k: int): int =
        projectDocument(ProjectDoc(name: "x", stationMoves: listOf(count, k))).len
      var count = around
      while lenOf(count, 0) > MaxNifBytes - 575: dec count
      var low = 0
      var high = MaxMoveNote
      while low < high - 1:
        let mid = (low + high) div 2
        if lenOf(count, mid) <= MaxNifBytes - 575: low = mid else: high = mid
      let moves = listOf(count, low)
      doAssert projectDocumentProblem(projectDocument(ProjectDoc(name: "",
        stationMoves: moves))).len == 0
      proc withCommand(j: int): bool =
        var more = moves
        more.add StationMove(station: key, x: 1, y: 2, note: quotes[0 ..< j])
        projectDocumentProblem(projectDocument(ProjectDoc(name: "",
          stationMoves: more))).len == 0
      var fits = 0 # the longest note of the command's move that still saves
      var top = MaxMoveNote
      doAssert withCommand(0) and not withCommand(MaxMoveNote), "a window to test in"
      while fits < top - 1:
        let mid = (fits + top) div 2
        if withCommand(mid): fits = mid else: top = mid
      var refused, taken = 0
      for j in max(0, fits - 3) .. min(MaxMoveNote, fits + 3):
        var st = initAppState()
        st.setStationMoves(moves, coWindow)
        st.apply Command(kind: ckStationMove, moveLine: 900, movePoint: 1, moveIndex: 1,
          moveX: 1, moveY: 2, moveNote: quotes[0 ..< j])
        let grew = st.project.doc.stationMoves.len == moves.len + 1
        doAssert grew == withCommand(j),
          "the click refuses what the save refuses, at " & $j & " quotes"
        if grew: inc taken
        else:
          inc refused
          doAssert st.log.anyIt("too large to hold more station moves" in it.text)
        st.shutdown()
      doAssert refused > 0 and taken > 0, "both answers: " & $around
      # a rule too
      var st = initAppState()
      st.setStationMoves(moves, coWindow)
      var rules: TraceRules
      st.apply Command(kind: ckTraceRule, ruleLine: 900, rulePoint: 1, ruleIndex: 1,
        ruleComponent: 2, ruleKind: rkKilled, ruleOn: true, ruleFrom: 1.7e9)
      let saved = st.project.doc.traceRules.len
      var cand = ProjectDoc(name: "", stationMoves: moves)
      doAssert rules.put(TraceRule(station: key, component: 2, kind: rkKilled, on: true,
        fromTime: 1.7e9))
      cand.traceRules = rules
      doAssert (saved == 1) == (projectDocumentProblem(projectDocument(cand)).len == 0)
      st.shutdown()

  block qcLimits:
    template settle(st: var AppState; cond: untyped): bool =
      waitUntil((discard st.drainInbox(); st.persist(); cond) and
        (discard st.drainInbox(); st.persist(); cond))
    proc said(st: AppState; part: string): bool =
      for e in st.log:
        if part in e.text: return true
    proc start(config: string): AppState =
      result = initAppState()
      result.rememberFilesIn(config)
    proc spikeFile(path: string) =
      var w = openSeismicWriter(path, SegyOutputOptions())
      var k = initTraceKeys()
      k.record = 1
      k.channel = 1
      k.srcLine = 1
      k.srcPoint = 1
      k.srcIndex = 1
      k.rcvLine = 2
      k.rcvPoint = 1
      k.rcvIndex = 1
      k.intervalUs = 2000
      k.component = 1
      k.status = tsLive
      var samples = newSeq[float32](41)
      for i in 0 ..< samples.len: samples[i] = if i mod 2 == 0: 1 else: -1
      samples[20] = 30
      w.writeTrace(k, samples)
      doAssert w.close().len == 0, path
    proc spikyOf(path: string; amp: AmplitudeParams): int =
      let jobs = initJobs()
      let sink = QualitySink()
      var forced = initTable[string, RecordingKind]()
      forced[forcedPath(path)] = rkShotGather
      let id = jobs.submit(qualitySpec(@[path]), fileScan(path, "", EditsSnapshot(), sink,
        NoiseSettings(), forced, amplitude = amp))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      let info = jobs.info(id).get
      doAssert info.state == jsDone, info.error
      doAssert sink.result.ok, sink.result.reason
      sink.result.receivers.totals.counts[qfSpiky]
    withFixtures fx:
      let config = fx.dir / "config"
      let spike = fx.dir / "spike.sgy"
      spikeFile(spike)
      let library = AmplitudeParams()
      doAssert spikyOf(spike, library) == 1, "factor 10 misses the spike"
      var loose = library
      loose.spikeFactor = 100
      doAssert spikyOf(spike, loose) == 0, "factor 100 flags the spike"
      let job = fx.dir / "Limits"
      var st = start(config)
      st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: loose)
      doAssert said(st, "No project is open: the QC limits were not stored.")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and not st.project.readOnly)
      let before = st.project.doc.qcLimits
      for bad in [-1.0, NaN, 0.0]:
        var amp = library
        amp.spikeFactor = bad
        st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: amp)
        doAssert st.project.doc.qcLimits == before
      doAssert said(st, "spike factor must be above 0 and at most 1000000000, not -1.0")
      doAssert said(st, "spike factor must be above 0 and at most 1000000000, not a number")
      doAssert said(st, "spike factor must be above 0 and at most 1000000000, not 0.0")
      var globals = st.settings
      globals.noise.edgeMs = 40
      globals.map.positionTolerance = 2
      st.apply Command(kind: ckSettings, settings: globals)
      let key0 = st.qualityInputsKey
      var noise = NoiseSettings()
      noise.edgeMs = 250
      st.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: noise,
        qcSetTolerance: true, qcPositionTolerance: 12.5, qcSetAmplitude: true,
        qcAmplitude: loose)
      doAssert st.settings.noise.edgeMs == 40
      doAssert st.settings.map.positionTolerance == 2
      doAssert st.noiseInEffect.edgeMs == 250
      doAssert st.positionToleranceSetting == 12.5
      doAssert st.amplitudeInEffect.spikeFactor == 100
      doAssert st.qualityInputsKey != key0
      doAssert spikyOf(spike, st.amplitudeInEffect) == 0
      var tight = library
      tight.spikeFactor = 10
      st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: tight)
      doAssert spikyOf(spike, st.amplitudeInEffect) == 1
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and not st.project.readOnly)
      doAssert st.project.doc.qcLimits.hasAmplitude and
        st.project.doc.qcLimits.amplitude.spikeFactor == 10
      doAssert st.project.doc.qcLimits.hasNoise and st.project.doc.qcLimits.noise.edgeMs == 250
      doAssert st.project.doc.qcLimits.hasPositionTolerance and
        st.project.doc.qcLimits.positionTolerance == 12.5
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      st.shutdown()
      let plain = fx.dir / "Plain"
      var bare = start(config)
      bare.apply Command(kind: ckNewProject, projectPath: plain)
      doAssert bare.settle(bare.inProject and bare.projectOpening.len == 0)
      bare.flushFiles()
      bare.apply Command(kind: ckCloseProject)
      doAssert bare.settle(not bare.inProject and bare.jobs.active.len == 0)
      bare.flushFiles()
      let text = readFile(plain / ProjectFileName)
      doAssert "(qcLimits" notin text
      bare.apply Command(kind: ckOpenProject, projectPath: plain)
      doAssert bare.settle(bare.inProject and not bare.project.readOnly)
      bare.apply Command(kind: ckCloseProject)
      doAssert bare.settle(not bare.inProject and bare.jobs.active.len == 0)
      bare.flushFiles()
      doAssert readFile(plain / ProjectFileName) == text
      bare.shutdown()
      install()
      fault(plain / LockName, fkFail, {foOpen})
      var locked = start(config)
      locked.apply Command(kind: ckOpenProject, projectPath: plain)
      doAssert locked.settle(locked.inProject and locked.project.readOnly)
      let frozen = readFile(plain / ProjectFileName)
      locked.apply Command(kind: ckQcLimits, qcSetTolerance: true, qcPositionTolerance: 1)
      doAssert said(locked, "The project is read-only: the QC limits were not stored.")
      doAssert not locked.project.doc.qcLimits.hasPositionTolerance
      locked.flushFiles()
      doAssert readFile(plain / ProjectFileName) == frozen
      fault(plain / LockName, fkNone)
      locked.shutdown()

  block clearLimits:
    ## Set then clear: the file is the one from before the set. A group not set is left
    ## alone, with no log and no write.
    template settle(st: var AppState; cond: untyped): bool =
      waitUntil((discard st.drainInbox(); st.persist(); cond) and
        (discard st.drainInbox(); st.persist(); cond))
    proc said(st: AppState; part: string): bool =
      for e in st.log:
        if part in e.text: return true
    proc start(config: string): AppState =
      result = initAppState()
      result.rememberFilesIn(config)
    withFixtures fx:
      let config = fx.dir / "config-clear"
      let job = fx.dir / "Clear"
      let nif = job / ProjectFileName
      var st = start(config)
      st.apply Command(kind: ckQcLimits, qcClearAmplitude: true)
      doAssert said(st, "No project is open: the QC limits were not stored.")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and not st.project.readOnly)
      var globals = st.settings
      globals.noise.edgeMs = 40
      globals.noise.radius = 12
      globals.map.positionTolerance = 2
      st.apply Command(kind: ckSettings, settings: globals)
      st.flushFiles()
      let bare = readFile(nif)
      var amp = AmplitudeParams()
      amp.spikeFactor = 25
      var noise = NoiseSettings()
      noise.choice = ncTime
      noise.edgeMs = 250
      proc back(prior, name: string; clearCmd: Command) =
        st.apply clearCmd
        st.flushFiles()
        doAssert readFile(nif) == prior, name & " clear is not the file before the set"
      st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: amp)
      st.flushFiles()
      doAssert "(spikeFactor" in readFile(nif)
      back(bare, "amplitude", Command(kind: ckQcLimits, qcClearAmplitude: true))
      doAssert not st.project.doc.qcLimits.hasAmplitude
      doAssert st.amplitudeInEffect.spikeFactor == AmplitudeParams().spikeFactor
      st.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: noise)
      st.flushFiles()
      doAssert "(timeMs" in readFile(nif)
      back(bare, "noise", Command(kind: ckQcLimits, qcClearNoise: true))
      doAssert not st.project.doc.qcLimits.hasNoise
      doAssert st.noiseInEffect.edgeMs == 40
      st.apply Command(kind: ckQcLimits, qcSetTolerance: true, qcPositionTolerance: 12.5)
      st.flushFiles()
      doAssert "(positionTolerance" in readFile(nif)
      back(bare, "tolerance", Command(kind: ckQcLimits, qcClearTolerance: true))
      doAssert not st.project.doc.qcLimits.hasPositionTolerance
      doAssert st.positionToleranceSetting == 2
      st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: amp,
        qcSetNoise: true, qcNoise: noise, qcSetTolerance: true, qcPositionTolerance: 12.5)
      st.flushFiles()
      doAssert readFile(nif) != bare
      st.apply Command(kind: ckQcLimits, qcClearAmplitude: true)
      st.flushFiles()
      doAssert not st.project.doc.qcLimits.hasAmplitude
      doAssert st.project.doc.qcLimits.hasNoise and st.project.doc.qcLimits.hasPositionTolerance
      doAssert "(spikeFactor" notin readFile(nif)
      doAssert "(timeMs" in readFile(nif) and "(positionTolerance" in readFile(nif)
      st.apply Command(kind: ckQcLimits, qcClearNoise: true, qcClearTolerance: true)
      st.flushFiles()
      doAssert readFile(nif) == bare, "clearing the three groups together is not the file before"
      globals.noise.edgeMs = 80
      globals.map.positionTolerance = 7.5
      st.apply Command(kind: ckSettings, settings: globals)
      doAssert st.noiseInEffect.edgeMs == 80
      doAssert st.positionToleranceSetting == 7.5
      doAssert st.amplitudeInEffect == AmplitudeParams()
      let quiet = st.log.len
      let rev = st.project.revision
      let whenWritten = getLastModificationTime(nif)
      st.apply Command(kind: ckQcLimits, qcClearAmplitude: true, qcClearNoise: true,
        qcClearTolerance: true)
      st.flushFiles()
      doAssert st.log.len == quiet, "clearing an unset group said something"
      doAssert st.project.revision == rev, "clearing an unset group marked the project changed"
      doAssert readFile(nif) == bare
      doAssert getLastModificationTime(nif) == whenWritten, "clearing an unset group wrote"
      st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcAmplitude: amp,
        qcSetNoise: true, qcNoise: noise, qcSetTolerance: true, qcPositionTolerance: 12.5)
      st.agentLevel = alChange
      let n0 = st.log.len
      st.apply Command(kind: ckQcLimits, origin: coAgent, qcSetTolerance: true,
        qcPositionTolerance: 1)
      st.apply Command(kind: ckQcLimits, origin: coAgent, qcClearAmplitude: true,
        qcClearNoise: true, qcClearTolerance: true)
      doAssert st.log.len == n0 + 2
      doAssert st.log[n0].text == st.log[n0 + 1].text, "a clear below keep is not refused as a set"
      doAssert "It needs keep" in st.log[n0].text
      doAssert st.project.doc.qcLimits.hasAmplitude and st.project.doc.qcLimits.hasNoise and
        st.project.doc.qcLimits.hasPositionTolerance
      st.agentLevel = alKeep
      st.apply Command(kind: ckQcLimits, qcSetAmplitude: true, qcClearAmplitude: true)
      doAssert said(st, "a group cannot be stored and given back in the same command")
      doAssert st.project.doc.qcLimits.amplitude.spikeFactor == 25
      st.flushFiles()
      let stored = readFile(nif)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      st.shutdown()
      install()
      fault(job / LockName, fkFail, {foOpen})
      var locked = start(config)
      locked.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert locked.settle(locked.inProject and locked.project.readOnly)
      locked.apply Command(kind: ckQcLimits, qcClearAmplitude: true, qcClearNoise: true,
        qcClearTolerance: true)
      doAssert said(locked, "The project is read-only: the QC limits were not stored.")
      doAssert locked.project.doc.qcLimits.hasAmplitude and
        locked.project.doc.qcLimits.amplitude.spikeFactor == 25
      doAssert locked.project.doc.qcLimits.hasNoise and
        locked.project.doc.qcLimits.hasPositionTolerance
      locked.flushFiles()
      doAssert readFile(nif) == stored
      fault(job / LockName, fkNone)
      locked.shutdown()

  block hostileLimits:
    ## A refused field is absent: said once, not stored, not written back as a number.
    ## NIF text cannot spell NaN (the parser refuses the document), so that case is a node.
    proc mentions(problems: seq[string]; part: string): int =
      for p in problems:
        if part in p: inc result
    proc readText(body: string): tuple[doc: ProjectDoc; problems: seq[string]; written: string] =
      var problems: seq[string] = @[]
      let text = "(.nif27)\n(project (version 1) (name \"p\") (qcLimits " & body & "))\n"
      result.doc = readProject(text, "hostile.nif", problems)
      result.problems = problems
      result.written = projectDocument(result.doc)
    proc tree(tag: string; kids: varargs[NifNode]): NifNode =
      result = NifNode(kind: nkTree, tag: tag)
      for k in kids: result.kids.add k
    proc readNodes(qc: NifNode): tuple[doc: ProjectDoc; problems: seq[string]; written: string] =
      var problems: seq[string] = @[]
      let project = tree("project", tree("version", NifNode(kind: nkInt, intVal: 1)),
        tree("name", NifNode(kind: nkString, text: "p")), tree("qcLimits", qc))
      result.doc = readProject([project], "nan.nif", problems)
      result.problems = problems
      result.written = projectDocument(result.doc)
    proc kidsOf(text, tag: string): seq[NifNode] =
      var found: seq[NifNode] = @[]
      proc walk(n: NifNode) =
        if found.len > 0 or n.kind != nkTree: return
        if n.tag == tag: found = n.kids
        else:
          for k in n.kids: walk(k)
      for n in parseNif(text, "w"): walk(n)
      found
    proc absent(body, tag, said: string) =
      let got = readText(body)
      doAssert got.problems.len == 1 and mentions(got.problems, said) == 1, body & " " &
        $got.problems
      doAssert tag notin got.written, body & " wrote " & got.written
    let refused = readText("(positionTolerance -1)")
    doAssert not refused.doc.qcLimits.hasPositionTolerance, "refused positionTolerance is absent"
    doAssert toleranceOf(true, refused.doc.qcLimits, 2.0) == 2.0, "today's global, not 0"
    doAssert positionTolerance(toleranceOf(true, refused.doc.qcLimits, 2.0), suMetres) == 2.0,
      "the filter uses the global, not the built-in 5 m"
    doAssert "positionTolerance" notin refused.written, "a save wrote " & refused.written
    doAssert mentions(refused.problems, "positionTolerance") == 1, $refused.problems
    absent("(positionTolerance no)", "positionTolerance", "needs a number")
    absent("(positionTolerance 1001)", "positionTolerance", "positionTolerance")
    let twice = readText("(positionTolerance 12.5) (positionTolerance 3)")
    doAssert twice.doc.qcLimits.hasPositionTolerance and
      twice.doc.qcLimits.positionTolerance == 12.5, "the first counts"
    doAssert mentions(twice.problems, "given twice") == 1, $twice.problems
    doAssert twice.written.count("(positionTolerance") == 1, twice.written
    let refusedThen = readText("(positionTolerance -1) (positionTolerance 12.5)")
    doAssert not refusedThen.doc.qcLimits.hasPositionTolerance, "a refused first still counts"
    doAssert mentions(refusedThen.problems, "given twice") == 1, $refusedThen.problems
    doAssert mentions(refusedThen.problems, "needs") == 1, $refusedThen.problems
    doAssert "positionTolerance" notin refusedThen.written
    let nanTol = readNodes(tree("positionTolerance", NifNode(kind: nkFloat, floatVal: NaN)))
    doAssert not nanTol.doc.qcLimits.hasPositionTolerance, "NaN positionTolerance is absent"
    doAssert mentions(nanTol.problems, "positionTolerance") == 1, $nanTol.problems
    doAssert "positionTolerance" notin nanTol.written, nanTol.written
    # one hostile file per field kind: number, whole, choice, flag
    absent("(amplitude (spikeFactor -1))", "spikeFactor", "spikeFactor")
    absent("(amplitude (spikeFactor big))", "spikeFactor", "needs a number")
    absent("(amplitude (spikeFactor 1000000001))", "spikeFactor", "spikeFactor")
    let nanAmp = readNodes(tree("amplitude", tree("spikeFactor",
      NifNode(kind: nkFloat, floatVal: NaN))))
    doAssert not nanAmp.doc.qcLimits.hasAmplitude, "NaN spikeFactor leaves amplitude absent"
    doAssert "spikeFactor" notin nanAmp.written, nanAmp.written
    doAssert amplitudeOf(true, nanAmp.doc.qcLimits).spikeFactor == AmplitudeParams().spikeFactor
    let dupAmp = readText("(amplitude (spikeFactor 12) (spikeFactor 4))")
    doAssert dupAmp.doc.qcLimits.amplitude.spikeFactor == 12, "the first number counts"
    doAssert mentions(dupAmp.problems, "given twice") == 1, $dupAmp.problems
    doAssert dupAmp.written.count("(spikeFactor") == 1, dupAmp.written
    absent("(amplitude (clipRun -1))", "clipRun", "clipRun")
    absent("(amplitude (clipRun big))", "clipRun", "whole number")
    absent("(amplitude (clipRun 1000001))", "clipRun", "clipRun")
    let nanWhole = readNodes(tree("amplitude", tree("clipRun",
      NifNode(kind: nkFloat, floatVal: NaN))))
    doAssert not nanWhole.doc.qcLimits.hasAmplitude and "clipRun" notin nanWhole.written
    let dupWhole = readText("(amplitude (clipRun 4) (clipRun 9))")
    doAssert dupWhole.doc.qcLimits.amplitude.clipRun == 4
    doAssert mentions(dupWhole.problems, "given twice") == 1, $dupWhole.problems
    absent("(noise (area sideways))", "area", "area")
    let nanChoice = readNodes(tree("noise", tree("area", NifNode(kind: nkFloat, floatVal: NaN))))
    doAssert not nanChoice.doc.qcLimits.hasNoise and "area" notin nanChoice.written
    let dupChoice = readText("(noise (area time) (area radius))")
    doAssert dupChoice.doc.qcLimits.noise.choice == ncTime, "the first choice counts"
    doAssert mentions(dupChoice.problems, "given twice") == 1, $dupChoice.problems
    doAssert dupChoice.written.count("(area") == 1, dupChoice.written
    absent("(noise (allLines yes))", "allLines", "true or false")
    let nanFlag = readNodes(tree("noise", tree("allLines",
      NifNode(kind: nkFloat, floatVal: NaN))))
    doAssert not nanFlag.doc.qcLimits.hasNoise and "allLines" notin nanFlag.written
    let dupFlag = readText("(noise (allLines true) (allLines false))")
    doAssert dupFlag.doc.qcLimits.noise.allLines
    doAssert mentions(dupFlag.problems, "given twice") == 1, $dupFlag.problems
    doAssert dupFlag.written.count("(allLines") == 1, dupFlag.written
    # every other field, one refusal each, so a missed check fails here
    for field in ["clipTolerance", "spikeHalfWindowMs", "dcRatio", "outlierZ"]:
      absent("(amplitude (" & field & " -1))", field, field)
    absent("(noise (timeMs -1))", "timeMs", "timeMs")
    absent("(noise (radius -1))", "radius", "radius")
    absent("(noise (steps -1))", "steps", "steps")
    absent("(noise (templateOnly yes))", "templateOnly", "true or false")
    let kept = readText("(amplitude (spikeFactor -1) (clipRun 4))")
    doAssert kept.doc.qcLimits.hasAmplitude and kept.doc.qcLimits.amplitude.clipRun == 4
    doAssert "spikeFactor" notin kept.written and "(clipRun" in kept.written, kept.written
    doAssert mentions(kept.problems, "spikeFactor") == 1, $kept.problems
    doAssert amplitudeOf(true, kept.doc.qcLimits).spikeFactor == AmplitudeParams().spikeFactor
    let mixed = readText("(noise (timeMs -1) (radius 40))")
    doAssert mixed.doc.qcLimits.hasNoise and NoiseKept.Time notin mixed.doc.qcLimits.noiseSet
    doAssert "timeMs" notin mixed.written and "(radius" in mixed.written, mixed.written
    var globalNoise = NoiseSettings()
    globalNoise.edgeMs = 40
    doAssert noiseOf(true, mixed.doc.qcLimits, globalNoise).edgeMs == 40,
      "a refused noise field uses today's setting"
    doAssert noiseOf(true, mixed.doc.qcLimits, globalNoise).radius == 40
    let moved = readText("(amplitude (clipRun 4) (futureThing 1)) " &
      "(noise (area auto) (alsoNew \"x\")) (other 2)")
    let ampKids = kidsOf(moved.written, "amplitude")
    doAssert ampKids.len == 2 and ampKids[0].tag == "clipRun" and ampKids[1].tag == "futureThing",
      "unknown child stays inside amplitude: " & moved.written
    let noiseKids = kidsOf(moved.written, "noise")
    doAssert noiseKids.len == 2 and noiseKids[0].tag == "area" and noiseKids[1].tag == "alsoNew",
      "unknown child stays inside noise: " & moved.written
    let limitKids = kidsOf(moved.written, "qcLimits")
    var otherInside = false
    for k in limitKids:
      if k.tag == "other": otherInside = true
      if k.tag in ["amplitude", "noise"]:
        for c in k.kids:
          doAssert c.tag != "other", "a qcLimits child moved into " & k.tag
    doAssert otherInside, "an unknown qcLimits child is kept: " & moved.written
    let onlyUnknown = readText("(amplitude (futureThing 1))")
    doAssert not onlyUnknown.doc.qcLimits.hasAmplitude
    doAssert amplitudeOf(true, onlyUnknown.doc.qcLimits).clipRun == AmplitudeParams().clipRun
    doAssert kidsOf(onlyUnknown.written, "amplitude")[0].tag == "futureThing", onlyUnknown.written
    doAssert noiseAreaTip(true) == "The noisy-trace test leaves the traces near the source " &
      "out of the judgement. The area is this project's."
    doAssert noiseAreaTip(false) == "The noisy-trace test leaves the traces near the source " &
      "out of the judgement. The area is the program's setting."
    doAssert "Tools" notin noiseAreaTip(true) and "Tools" notin noiseAreaTip(false)
    doAssert "robust z over 6" in filterTip(mfNoisy, FilterHits(), 6.0)
    doAssert "3.5" notin filterTip(mfNoisy, FilterHits(), 6.0)
    doAssert "robust z under -6" in filterTip(mfWeak, FilterHits(), 6.0)

  echo "tprojectlimits: done"

when isMainModule:
  main()
