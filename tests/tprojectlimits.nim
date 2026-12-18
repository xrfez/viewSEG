## What the project document may hold, so that what the program saves it can open again
## (`projectDocumentChecked`, `projectDocumentProblem`, `nifProblem`, `fitsDocument`, the
## writer's counts, the caps on station moves and trace rules). Station moves and trace rules
## are not in the document:
##
## - the writer's counts (`nodes`, `deepest`, `bytes`) equal what the reader's walk counts, over
##   random documents with escaped strings, odd bytes and nesting past the bound;
## - a document holding the most the program lets a project keep of everything else is read back
##   equal; a filler past 4 MB is refused in a plain sentence;
## - the reader and the writer agree, over sizes around both limits and the nesting;
## - the caps: a move or a rule past them is refused, a replacement still fits; the document
##   does not hold the lists.
##
## The job's QC limits (`qcLimits`): a stored spike factor changes a quality finding; noise
## and position tolerance override today's settings without writing them; a document without
## the node is unchanged by open and close; a bad spike
## factor is refused; a stored value survives close and reopen. Giving a group back
## (`qcClearAmplitude`, `qcClearNoise`, `qcClearTolerance`) drops its fields: the file matches
## the one from before the set, readers use the program's value and follow a later change of
## it, an agent below keep is refused as a store is, and clearing a
## group that is not set writes nothing and says nothing.
##
## Seen to fail: with `exceeded` ignoring the nodes, "the nodes"; with a string not counted by
## the writer, "the counts"; with the writer's byte count one short, "the bytes"; with
## `MaxFilterRules`, `MaxStationMoves` or
## `MaxTraceRules` not enforced, "a filter rule past the cap is refused", "a move past the cap
## is refused" and "a rule past the cap is refused". With a refused `(positionTolerance -1)`
## still counted as stored, "refused positionTolerance is absent" (the reader used 0, and the
## save wrote the number). With an unknown child of amplitude kept on the limits' own later
## list, "unknown child stays inside amplitude". With a clear that does not drop the group,
## "amplitude clear is not the file before the set".
##
## Seen to fail: with a limits change clearing the job counts, "a limits change moved the
## stored job counts".
## Leaving the minimum SNR tag unrecognised failed "minimum SNR must be read as a limit".
## Omitting storage and omitting the writer each failed "minimum SNR did not round trip".
## Ignoring the open-project check failed "closed project supplied an SNR limit".
## Accepting non-finite SNR failed "invalid minimum SNR was stored". Taking a second
## copy failed "the first minimum SNR must count".

import std/[monotimes, options, os, sequtils, strutils, tables, times]
import parseSEG
import processSEG/qc/amplitude
import viewSEG/core/[displaypresets, edits, geometryqc, jobs, join, nif, outputbinary,
  outputnames, outputtext, panels, processing, project, projectnif, qclimits, qualityjobs,
  noisearea,
  optiondocs,
  qualityreport, recordingkind, reportside, sensors, stationindex,
  state, stationmoves, surveyunit, tracerules, underlays]
import viewSEG/core/records/schema
import viewSEG/core/store/db
import utils/[fixtures, jobseed, waiting]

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
    d.survey.add SurveyEntry(kind: jkSps,
      original: ProjectPath(path: "../survey/" & $i & ".sps", absolute: "/data/" & $i & ".sps"),
      size: 10, quick: uint64(i + 1), full: uint64(i + 100))
  for i in 0 ..< MaxSensors:
    discard d.sensors.put SensorRow(component: uint8(i), value: 80.0, unit: suVPerMPerS)
  for i in 0 ..< MaxDisplayPresets:
    d.displayPresets.add DisplayPreset(name: "preset " & $i)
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

proc jobRows(path: string): seq[string] =
  ## Every stored job count and error figure that `seedJobCounts` wrote, as text.
  var d = db.open(path, RecordsAppId, Migrations, dmReadOnly)
  block:
    for sql in ["SELECT quote(expected_sources) || quote(loaded_sources) || quote(traces) " &
        "|| quote(unusable) || quote(fault_spiky) || quote(error_loaded) FROM job_receiver " &
        "ORDER BY id", "SELECT quote(valid) || quote(status_text) || " &
        "quote(expected_receivers) || quote(loaded_receivers) FROM job_source ORDER BY id",
        "SELECT quote(counts_started) || quote(count_revision) || quote(generation) " &
        "FROM job_meta"]:
      let st = d.prepare(sql)
      while st.step(): result.add st.columnText(0)
  d.close()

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
    doAssert "stationMoves" notin text and "traceRules" notin text,
      "the project file does not hold station moves"
    doAssert back.stationMoves.len == 0 and back.traceRules.len == 0
    doAssert back.sensors.len == d.sensors.len and back.vibRoles == d.vibRoles
    doAssert back.underlays.len == d.underlays.len
    doAssert projectDocument(back) == text, "what reads back writes the same"
    block timing:
      let t0 = getMonoTime()
      discard projectDocumentChecked(d)
      let t1 = getMonoTime()
      discard d.fitsDocument
      let t2 = getMonoTime()
      echo "save check ", (t1 - t0).inMilliseconds, " ms, add check ",
        (t2 - t1).inMilliseconds, " ms"
    # a filler past 4 MB is refused, in a plain sentence; the lists are not what makes it so
    var long = d
    long.later.add NifNode(kind: nkTree, tag: "filler",
      kids: @[NifNode(kind: nkString, text: "y".repeat(MaxNifBytes))])
    let longText = projectDocument(long)
    let why = projectDocumentProblem(longText)
    echo "with a filler past the limit: ", nodeCount(longText), " nodes, ", longText.len, " bytes"
    doAssert "larger than 4 MB" in why and "could not be opened again" in why, why
    doAssert not readerAccepts(longText)
    doAssert not long.fitsDocument, "and the add check"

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
    # Lists are not in the document, past the caps or not.
    var big = ProjectDoc(name: "Big")
    big.fillMoves MaxStationMoves + 200, "m"
    big.fillRules 0, MaxFilterRules + 50
    let text = projectDocument(big)
    doAssert "stationMoves" notin text and "traceRules" notin text
    var problems: seq[string] = @[]
    let readBack = readProject(text, "x", problems)
    doAssert problems.len == 0 and readBack.stationMoves.len == 0 and
      readBack.traceRules.len == 0, $problems

  block writer_agrees_with_reader:
    # bytes: a filler string, swept across the 4 MB limit
    var refused, accepted = 0
    let overhead = projectDocument(ProjectDoc(name: "x")).len
    for extra in countup(-800, 800, 200):
      var d = ProjectDoc(name: "x")
      d.later.add NifNode(kind: nkTree, tag: "filler",
        kids: @[NifNode(kind: nkString, text: "y".repeat(max(0, MaxNifBytes - overhead + extra)))])
      let text = projectDocument(d)
      let why = projectDocumentProblem(text)
      doAssert (why.len == 0) == readerAccepts(text), $extra & ": " & why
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
    var d = ProjectDoc(name: "Checked")
    let (text, problem) = projectDocumentChecked(d)
    doAssert text == projectDocument(d)
    doAssert problem.len == 0 and projectDocumentProblem(text).len == 0
    doAssert readerAccepts(text)
    var big = ProjectDoc(name: "Big")
    big.later.add NifNode(kind: nkTree, tag: "filler",
      kids: @[NifNode(kind: nkString, text: "y".repeat(MaxNifBytes))])
    let (bigText, bigProblem) = projectDocumentChecked(big)
    doAssert "larger than 4 MB" in bigProblem and bigProblem == projectDocumentProblem(bigText)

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
      let id = jobs.submit(qualitySpec(@[path]), fileScan(path, "", EditsSnapshot(), addr sink[],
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
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      let before = st.project.doc.qcLimits
      # stored job counts and their errors, to be found as they were after the changes
      doAssert st.settle(st.recordsStatus.state == ssReady and st.jobs.active.len == 0)
      let records = st.recordsFile
      seedJobCounts(records)
      let counted = jobRows(records)
      doAssert counted.len > 0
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
      st.apply Command(kind: ckQcLimits, qcClearNoise: true, qcClearTolerance: true)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert jobRows(records) == counted, "a limits change moved the stored job counts"
      st.apply Command(kind: ckQcLimits, qcSetSnr: true, qcMinSnrDb: 3.0)
      doAssert st.project.doc.qcLimits.minSnrDb == some(3.0)
      st.apply Command(kind: ckQcLimits, qcClearSnr: true)
      doAssert st.project.doc.qcLimits.minSnrDb.isNone
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert jobRows(records) == counted, "minimum SNR moved the stored job counts"
      st.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: noise,
        qcSetTolerance: true, qcPositionTolerance: 12.5)
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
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
      doAssert bare.settle(bare.inProject)
      bare.apply Command(kind: ckCloseProject)
      doAssert bare.settle(not bare.inProject and bare.jobs.active.len == 0)
      bare.flushFiles()
      doAssert readFile(plain / ProjectFileName) == text
      bare.shutdown()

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
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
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
    let snr = readText("(minSnrDb -3.25)")
    doAssert snr.problems.len == 0 and snr.doc.qcLimits.minSnrDb == some(-3.25),
      "minimum SNR must be read as a limit"
    doAssert snrLimitOf(false, snr.doc.qcLimits).isNone, "closed project supplied an SNR limit"
    doAssert "(minSnrDb -3.25)" in snr.written, "minimum SNR did not round trip"
    let duplicateSnr = readText("(minSnrDb 0) (minSnrDb -1)")
    doAssert duplicateSnr.doc.qcLimits.minSnrDb == some(0.0) and
      duplicateSnr.problems.mentions("given twice") == 1, "the first minimum SNR must count"
    for db in [NaN, Inf, -Inf]:
      let invalid = readNodes(tree("minSnrDb", NifNode(kind: nkFloat, floatVal: db)))
      doAssert invalid.doc.qcLimits.minSnrDb.isNone and "minSnrDb" notin invalid.written and
        invalid.problems.mentions("finite number") == 1, "invalid minimum SNR was stored"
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
    const lead = "The noisy-trace test leaves the traces near the source out of the judgement. "
    doAssert noiseAreaTip({NoiseKept.Radius, NoiseKept.TemplateOnly}) ==
      lead & "Project noise overrides: radius, template restriction."
    doAssert noiseAreaTip({}) == lead & "Noise settings come from the program."
    doAssert "robust z over 6" in filterTip(mfNoisy, FilterHits(), 6.0)
    doAssert "3.5" notin filterTip(mfNoisy, FilterHits(), 6.0)
    doAssert "robust z under -6" in filterTip(mfWeak, FilterHits(), 6.0)

  echo "tprojectlimits: done"

when isMainModule:
  main()
