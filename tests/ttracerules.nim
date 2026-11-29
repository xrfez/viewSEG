## Trace rules (`core/tracerules`): an edit that holds for one receiver's component from a record
## on, kept in the project. The lookup (the latest `fromTime` not after the trace's time; the
## time itself is in; a later entry that is off ends the rule; another component, another
## station, a trace with no time are matched by nothing; the same four replace each other), the
## project document written and read back with an own filter and read as none from an old
## project, a record read under the rules (a killed station's trace blank from the second record
## on and not in the first, a reversed one reversed, the file's own edit kept beside a rule, an
## own filter of the file winning over a rule's), the command (kept for this run with no project,
## forgotten, refused when it does not fit), a time no record can have refused everywhere, and
## the status words.
##
## An `always` rule (no start) holds in every record, a trace with no time included; a dated
## entry later overrides it; it is written to the project and read back, an old project reads
## as before, and the command refuses it with no station and forgets it.
##
## Seen to fail (the all-records rule): with `inForce` ignoring `always` for a time that is
## not a number, "the rule does not hold at"; with the `always` entry sorted after the dated ones, "a dated
## entry ends it"; with the writer dropping `always`, "the document writes it";
## with the command not checking the station for an `always` rule, "no station".
##
## Seen to fail: with the lookup taking `fromTime < time`, "the time itself is in"; with
## `effectiveEdits` not folding the kills in, "record 2's trace 97 is not blank"; with a rule's
## filter replacing the file's own, "the file's own filter wins"; with `traceRules` left out of
## `projectDocument`, "the document writes the rules"; with `utcWords` not bounded, an
## OverflowDefect at 1e300; with the reader taking any finite `fromTime`, "(fromTime) needs a
## time" is not said for a rule or a move from 1e300; with the hidden traces, the first breaks'
## key or the reversal words searching the keys each frame, "a frame searched N traces";
## without `rulesRevision` bumped when a project is opened, made or left, "the made project's
## rules" (the kept effective edits are keyed on it alone); with the rules and moves made
## with no project open dropped unsaid when a project is opened, "is dropped" not said.

import std/[math, options, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[edits, processing, project, projectnif, state, stationindex, stationmoves,
  tracerules]
import utils/[fixtures, waiting]

const
  Land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"
  Second = 1772323230.0 ## the time of the second record
  Station = StationKey(line: 1001, point: 101, index: 1)
  Comp = 12             ## the component the land samples carry

proc rule(kind: RuleKind; fromTime: float64; on = true; component = Comp;
    station = Station): TraceRule =
  TraceRule(station: station, component: component, kind: kind, on: on, fromTime: fromTime)

proc answered(st: AppState): bool =
  let p = st.panel(MainPanel)
  not p.pending.isEmpty and p.pending.gen == p.requestGen and st.tiles(0).len > 0 and
    st.tiles(0)[^1].request == p.pending

proc rowOf(t: Tile; trace: int): seq[float32] =
  let r = t.traces.find(trace)
  doAssert r >= 0, "trace " & $(trace + 1) & " is not in the tile"
  t.data[r * t.columns ..< (r + 1) * t.columns]

func blank(v: openArray[float32]): bool =
  for x in v:
    if x != 0: return false
  true

proc said(st: AppState; words: string): bool =
  st.log.anyIt(words in it.text)

proc ruleCmd(kind: RuleKind; fromTime: float64; on = true; forget = false;
    always = false): Command =
  Command(kind: ckTraceRule, ruleLine: 1001, rulePoint: 101, ruleIndex: 1, ruleComponent: Comp,
    ruleKind: kind, ruleOn: on, ruleFrom: fromTime, ruleForget: forget, ruleAlways: always)

proc main*() =
  block lookup:
    var rules: TraceRules
    doAssert rules.put(rule(rkKilled, 100.0))
    doAssert rules.put(rule(rkKilled, 200.0, on = false))
    doAssert rules.put(rule(rkReversed, 150.0))
    doAssert rules.len == 3
    doAssert rules.inForce(Station, Comp, rkKilled, 99.0).isNone, "before the first entry"
    doAssert rules.holds(Station, Comp, rkKilled, 100.0), "the time itself is in"
    doAssert rules.holds(Station, Comp, rkKilled, 199.5)
    doAssert rules.inForce(Station, Comp, rkKilled, 200.0).get.on == false and
      not rules.holds(Station, Comp, rkKilled, 5000.0), "a later entry that is off ends it"
    doAssert not rules.holds(Station, Comp, rkReversed, 149.0) and
      rules.holds(Station, Comp, rkReversed, 1e9)
    doAssert not rules.holds(Station, Comp + 1, rkKilled, 150.0), "another component"
    doAssert not rules.holds(StationKey(line: 1001, point: 102, index: 1), Comp, rkKilled, 150.0)
    doAssert not rules.holds(Station, Comp, rkKilled, NaN), "a trace with no time"
    doAssert not rules.holds(StationKey(line: NaN, point: 1, index: 1), Comp, rkKilled, 150.0)
    # the same station, component, kind and time replace each other; the list stays sorted
    doAssert rules.put(rule(rkKilled, 100.0, on = false))
    doAssert rules.len == 3 and not rules.holds(Station, Comp, rkKilled, 150.0)
    doAssert not rules.put(rule(rkKilled, NaN)) and not rules.put(rule(rkKilled, 1.0,
      component = 256)) and rules.len == 3
    doAssert rules.forget(Station, Comp, rkKilled, 100.0) and
      not rules.forget(Station, Comp, rkKilled, 100.0) and rules.len == 2
    var last = low(float64)
    for r in rules:
      doAssert r.fromTime >= last or r.kind != rkKilled
      last = r.fromTime
    # an own filter's entries replace each other whatever the filter
    var f = TraceRule(station: Station, component: Comp, kind: rkFilter, on: true, fromTime: 5)
    f.filter.spec.band = pbBandPass
    doAssert rules.put(f)
    f.filter.spec.band = pbLowCut
    doAssert rules.put(f) and rules.len == 3
    doAssert rules.inForce(Station, Comp, rkFilter, 5).get.filter.spec.band == pbLowCut

  block allRecords:
    var rules: TraceRules
    doAssert rules.put(TraceRule(station: Station, component: Comp, kind: rkKilled, on: true,
      always: true))
    for t in [-1e9, 0.0, Second, 1e10, NaN]:
      doAssert rules.holds(Station, Comp, rkKilled, t), "the rule does not hold at " & $t
    doAssert not rules.holds(Station, Comp + 1, rkKilled, Second), "another component"
    doAssert not rules.holds(Station, Comp, rkReversed, Second), "another kind"
    var keys: TraceKeys
    keys.rcvLine = 1001
    keys.rcvPoint = 101
    keys.rcvIndex = 1
    keys.component = uint8(Comp)
    keys.time = NaN
    doAssert rules.holdsFor(keys, rkKilled), "a trace with no time"
    doAssert rules.markOf(keys).everywhere == {rkKilled}
    doAssert rules.ruleWords(keys, utcWords) == @["killed in all records by a project rule"]
    # a dated entry after it overrides it from its time on, as two dated entries combine
    doAssert rules.put(rule(rkKilled, 200.0, on = false))
    doAssert rules.holds(Station, Comp, rkKilled, 199.0) and
      rules.holds(Station, Comp, rkKilled, -5.0)
    doAssert not rules.holds(Station, Comp, rkKilled, 200.0), "a dated entry ends it"
    doAssert not rules.holds(Station, Comp, rkKilled, 1e9)
    doAssert rules.holds(Station, Comp, rkKilled, NaN), "no time: the base state"
    doAssert rules.put(rule(rkKilled, 300.0)) and rules.holds(Station, Comp, rkKilled, 301.0)
    doAssert rules.markOf(keys).since[rkKilled] == 0
    doAssert rules.len == 3
    # the always entry is one for a station, component and kind; it is replaced, not doubled
    doAssert rules.put(TraceRule(station: Station, component: Comp, kind: rkKilled, on: true,
      always: true, fromTime: 77)) and rules.len == 3
    doAssert rules.alwaysOf(Station, Comp, rkKilled).get.fromTime == 0
    # the round trip through the project file
    var d = ProjectDoc(name: "All")
    d.traceRules = rules
    let text = projectDocument(d)
    doAssert "(always true)" in text, "the document writes it"
    var problems: seq[string]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.traceRules.len == 3 and back.traceRules.alwaysOf(Station, Comp, rkKilled)
      .isSome, "the round trip keeps it"
    doAssert back.traceRules.holds(Station, Comp, rkKilled, 100.0) and
      not back.traceRules.holds(Station, Comp, rkKilled, 250.0)
    # an old project's rule has a start and no `always`: it reads as before
    var dated: TraceRules
    doAssert dated.put(rule(rkKilled, Second))
    d.traceRules = dated
    let old = projectDocument(d)
    doAssert "always" notin old, "a dated rule writes no field"
    let was = readProject(old, "project.nif", problems)
    doAssert was.traceRules.len == 1 and not was.traceRules[0].always and
      was.traceRules[0].fromTime == Second and not was.traceRules.holds(Station, Comp,
      rkKilled, NaN)
    # a rule with neither a start nor `always` is left out and said
    problems.setLen 0
    let none = readProject(old.replace("(fromTime ", "(nothing "), "project.nif", problems)
    doAssert none.traceRules.len == 0 and problems.anyIt("a trace rule is left out" in it)
    # a rule with both a start and `always` is ambiguous: left out and said
    problems.setLen 0
    let both = readProject(old.replace("(fromTime ", "(always true) (fromTime "), "project.nif",
      problems)
    doAssert both.traceRules.len == 0 and
      problems.anyIt("gives both a start time and all records" in it), $problems
    # forgetting it
    doAssert rules.forget(Station, Comp, rkKilled, 0.0, always = true) and
      not rules.forget(Station, Comp, rkKilled, 0.0, always = true)
    doAssert not rules.holds(Station, Comp, rkKilled, 100.0) and rules.len == 2
    # the command: kept, said, forgotten; refused without a station
    var st = initAppState()
    st.apply ruleCmd(rkKilled, 0.0, always = true)
    doAssert st.project.doc.traceRules.len == 1 and
      st.project.doc.traceRules[0].always and st.said("in all records"), $st.log.mapIt(it.text)
    st.apply ruleCmd(rkKilled, NaN, always = true, forget = true)
    doAssert st.project.doc.traceRules.len == 0 and st.said("is removed"),
      $st.log.mapIt(it.text)
    st.apply ruleCmd(rkKilled, 0.0, always = true, forget = true)
    doAssert st.said("no killed rule of"), $st.log.mapIt(it.text)
    var noStation = ruleCmd(rkKilled, 0.0, always = true)
    noStation.ruleLine = NaN
    st.apply noStation
    doAssert st.project.doc.traceRules.len == 0 and
      st.said("a receiver station is a line, a point and an index"), "no station"
    st.shutdown()

  block document:
    var d = ProjectDoc(name: "Rules")
    var rules: TraceRules
    doAssert rules.put(rule(rkKilled, Second))
    var f = TraceRule(station: Station, component: 2, kind: rkFilter, on: true,
      fromTime: 1.5e9 + 0.25, filter: OwnFilter(place: fpInstead))
    f.filter.spec = Processing(band: pbBandPass, f1: 5, f2: 10, f3: 50, f4: 70,
      notches: @[NotchFilter(on: true, hz: 50, widthHz: 2, harmonics: 3)])
    doAssert rules.put(f)
    d.traceRules = rules
    let text = projectDocument(d)
    doAssert "(traceRules" in text, "the document writes the rules"
    var problems: seq[string]
    let back = readProject(text, "project.nif", problems)
    doAssert problems.len == 0, $problems
    doAssert back.traceRules.len == 2
    let g = back.traceRules.inForce(Station, 2, rkFilter, 1.6e9).get
    doAssert g.filter.place == fpInstead and g.filter.spec.band == pbBandPass and
      g.filter.spec.f3 == 50 and g.filter.spec.notches.len == 1 and
      g.filter.spec.notches[0].harmonics == 3 and g.fromTime == 1.5e9 + 0.25
    doAssert back.traceRules.holds(Station, Comp, rkKilled, Second)
    # an old project has none; one with nothing to write writes no node
    doAssert readProject(projectDocument(ProjectDoc(name: "Old")), "x", problems)
      .traceRules.len == 0
    doAssert "traceRules" notin projectDocument(ProjectDoc(name: "Old"))
    # a rule that cannot be used is said and left out
    problems.setLen 0
    let bad = text.replace("(component 12)", "(component 300)")
    doAssert readProject(bad, "x", problems).traceRules.len == 1 and problems.len > 0
    # hostile: the list stops at what a project keeps (the NIF reader's own node bound is
    # reached first through a document)
    var full: TraceRules
    for i in 0 ..< MaxTraceRules:
      doAssert full.put(rule(rkKilled, 1.0, station = StationKey(line: 1, point: float64(i),
        index: 1)))
    doAssert not full.put(rule(rkKilled, 1.0, station = StationKey(line: 2, point: 1,
      index: 1))) and full.len == MaxTraceRules
    doAssert full.put(rule(rkKilled, 1.0, on = false, station = StationKey(line: 1, point: 5,
      index: 1))), "a replacement still fits"

  block farTimes:
    # a time no record can have is refused by the list, by the reader (said) and by the
    # command, for a rule and for a station move; its words never raise
    var rules: TraceRules
    for t in [1e300, -1e300, 2e11, -2e11, NaN, Inf]:
      doAssert not rules.put(rule(rkKilled, t)), "a rule from " & $t & " was kept"
    doAssert rules.put(rule(rkKilled, MaxKeptTime)) and rules.put(rule(rkKilled, -MaxKeptTime))
    for t in [1e300, -1e300, 1e18, -1e18, 9.3e18, NaN, Inf, -Inf, -7e10]:
      doAssert "not a calendar time" in utcWords(t), utcWords(t)
    doAssert utcWords(Second) == "2026-03-01 00:00:30 UTC"
    doAssert utcWords(MaxKeptTime) == "5138-11-16 09:46:40 UTC"
    var moves: StationMoves
    moves.add StationMove(station: Station, fromTime: some(1e300), x: 1, y: 2)
    doAssert moves.len == 0, "a move from 1e300 was kept"
    func withTime(text, node, number: string): string =
      ## `text` with the number of the first `(fromTime ...)` after `node` made `number`
      let at = text.find("(fromTime ", text.find(node)) + "(fromTime ".len
      doAssert text.find(node) >= 0 and at >= "(fromTime ".len
      text[0 ..< at] & number & text[text.find(')', at) .. ^1]
    var d = ProjectDoc(name: "Far")
    var one: TraceRules
    doAssert one.put(rule(rkKilled, Second))
    d.traceRules = one
    d.stationMoves.add StationMove(station: Station, fromTime: some(Second), x: 1, y: 2)
    let text = projectDocument(d)
    var problems: seq[string]
    let near = readProject(text.withTime("(traceRules", "5.0"), "project.nif", problems)
    doAssert near.traceRules.len == 1 and near.stationMoves.len == 1 and problems.len == 0,
      $problems
    let far = readProject(text.withTime("(traceRules", "1.0e300"), "project.nif", problems)
    doAssert far.traceRules.len == 0 and far.stationMoves.len == 1 and
      problems.anyIt("(fromTime) needs a time (UTC seconds from 1970" in it) and
      problems.anyIt("a trace rule is left out" in it), $problems
    problems.setLen 0
    let farMove = readProject(text.withTime("(stationMoves", "-1.0e300"), "project.nif",
      problems)
    doAssert farMove.stationMoves.len == 0 and farMove.traceRules.len == 1 and
      problems.anyIt("(fromTime) needs a time (UTC seconds from 1970" in it) and
      problems.anyIt("a station move is left out" in it), $problems
    withFixtures fx:
      # a project file holding such a time opens; the rule is left out and said in Messages
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      let job = fx.dir / "job"
      createDir(fx.dir / "field")
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and not st.project.readOnly)
      st.apply ruleCmd(rkKilled, Second)
      st.flushFiles()
      let saved = readFile(documentOf(job))
      doAssert "(traceRules" in saved
      writeFile(documentOf(job), saved.withTime("(traceRules", "1.0e300"))
      var other = initAppState()
      other.rememberFilesIn(fx.dir / "config")
      other.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert other.settle(other.inProject and other.projectOpening.len == 0)
      doAssert other.project.doc.traceRules.len == 0 and other.said("a trace rule is left out"),
        $other.log.mapIt(it.text)
      # the command refuses such a time with words, for a rule and for a move
      other.apply ruleCmd(rkKilled, 1e300)
      doAssert other.project.doc.traceRules.len == 0 and
        other.said("a time is UTC seconds from 1970"), $other.log.mapIt(it.text)
      other.apply Command(kind: ckStationMove, moveLine: 1001, movePoint: 101, moveIndex: 1,
        moveX: 1, moveY: 2, moveHasFrom: true, moveFrom: -1e300)
      doAssert other.project.doc.stationMoves.len == 0
      other.shutdown()
      st.shutdown()

  block records:
    var f = openSeismic(Land, keys = true)
    # trace 0: station 1001/101 in record 1; trace 96: the same in record 2
    let k0 = f.traceKeys(0)
    let k96 = f.traceKeys(96)
    doAssert k0.rcvPoint == 101 and k96.rcvPoint == 101 and k96.time == Second and
      int(k0.component) == Comp
    var rules: TraceRules
    doAssert rules.put(rule(rkKilled, Second))
    doAssert rules.put(rule(rkReversed, Second))
    doAssert rules.put(rule(rkExcluded, Second))
    let e = FileEdits()
    let first = rules.effectiveEdits(f, e, 0 .. 95)
    doAssert first.killed.len == 0 and first.reversed.len == 0 and first.own.len == 0,
      "record 1 is before the rule"
    let second = rules.effectiveEdits(f, e, 96 .. 191)
    doAssert second.killed == @[96] and second.reversed == @[96] and second.excluded == @[96]
    doAssert second.own.len == 1 and second.own[0].trace == 96 and
      second.own[0].filter.place == fpInstead, "excluded runs its filter instead"
    doAssert rules.killedIn(f, e, 0 .. 575) == @[96, 192, 288, 384, 480], "every later record"
    # OR with the file's own edit; the file's own filter wins
    var own: FileEdits
    doAssert own.change(teKilled, [97, 96], true) == 2
    discard own.setOwnFilters([96], OwnFilter(spec: Processing(band: pbLowCut), place: fpAfter),
      keep = true)
    var withFilter = rules
    var rf = TraceRule(station: Station, component: Comp, kind: rkFilter, on: true,
      fromTime: Second)
    rf.filter.spec.band = pbHighCut
    doAssert withFilter.put(rf)
    let both = withFilter.effectiveEdits(f, own, 96 .. 191)
    doAssert both.killed == @[96, 97], "the file's kill stays beside the rule's"
    doAssert both.own.len == 1 and both.own[0].filter.spec.band == pbLowCut,
      "the file's own filter wins"
    let alone = withFilter.effectiveEdits(f, FileEdits(), 96 .. 191)
    doAssert alone.own[0].filter.spec.band == pbHighCut and alone.own[0].filter.place ==
      fpInstead, "a rule's filter on a trace the file has none on (excluded: instead)"
    doAssert rules.ruleWords(f.traceKeys(96), proc (t: float64): string = "T").len == 3
    doAssert rules.ruleWords(f.traceKeys(0), proc (t: float64): string = "T").len == 0
    doAssert rules.ruleWords(f.traceKeys(96), proc (t: float64): string = "T")[0] ==
      "polarity reversed from T on by a project rule"
    # a rule ended later: from the third record on the trace is whole again
    doAssert rules.put(rule(rkKilled, Second + 30, on = false))
    doAssert rules.killedIn(f, e, 0 .. 575) == @[96]
    f.close()

  block theReadRecord:
    withFixtures fx:
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      var d = st.panel(MainPanel).layers[0].display
      d.gain = dgNone
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      let lay = st.panel(MainPanel).layout
      st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(lay, 640, 2 * lay.samples))
      doAssert st.settle(st.answered)
      let base = st.sessions[0].base
      let plain = st.tiles(0)[^1].rowOf(0)
      doAssert not plain.blank
      # no project: kept for this run, and said
      st.apply ruleCmd(rkKilled, Second)
      doAssert st.project.doc.traceRules.len == 1
      doAssert st.said("for this run only (no project is open)") and
        st.said("killed from 2026-03-01 00:00:30 UTC on"), $st.log.mapIt(it.text)
      doAssert st.settle(st.answered)
      doAssert not st.tiles(0)[^1].rowOf(0).blank, "record 1 is before the rule"
      doAssert st.traceRuleWords(base + 0).len == 0
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.answered and st.tiles(0)[^1].traces.len > 0 and
        96 in st.tiles(0)[^1].traces)
      var t = st.tiles(0)[^1]
      doAssert t.rowOf(96).blank, "record 2's trace 97 is not blank"
      doAssert not t.rowOf(97).blank
      doAssert st.traceRuleWords(base + 96) ==
        @["killed from 2026-03-01 00:00:30 UTC on by a project rule"]
      # the file's own kill beside the rule
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 97],
        on: true)
      doAssert st.settle(st.answered)
      t = st.tiles(0)[^1]
      doAssert t.rowOf(96).blank and t.rowOf(97).blank and not t.rowOf(98).blank
      st.apply ruleCmd(rkKilled, Second, forget = true)
      doAssert st.settle(st.answered)
      let plain96 = st.tiles(0)[^1].rowOf(96)
      let plain98 = st.tiles(0)[^1].rowOf(98)
      doAssert not plain96.blank
      func negated(v: seq[float32]): seq[float32] = v.mapIt(-it)
      # another component of the same station is not touched by a reversed rule
      var other = ruleCmd(rkReversed, Second)
      other.ruleComponent = Comp + 1
      st.apply other
      doAssert st.settle(st.answered)
      doAssert st.tiles(0)[^1].rowOf(96) == plain96, "another component was reversed"
      st.apply ruleCmd(rkReversed, Second)
      doAssert st.settle(st.answered)
      t = st.tiles(0)[^1]
      doAssert t.rowOf(96) == plain96.negated, "ours is not the negated row"
      doAssert t.rowOf(98) == plain98, "a neighbour changed"
      doAssert st.traceEdits(base + 96) == {teReversed} and
        st.traceFileEdits(base + 96) == {} and st.gatherEdited(0)
      doAssert "reversed from 2026-03-01 00:00:30 UTC on by a project rule" in
        st.reverseLine(st.panel(MainPanel)), st.reverseLine(st.panel(MainPanel))
      # the file's own reversal as well: reversed once, not twice
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[base + 96],
        on: true)
      doAssert st.settle(st.answered)
      doAssert st.tiles(0)[^1].rowOf(96) == plain96.negated, "reversed by both is not once"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[base + 96],
        on: false)
      doAssert st.settle(st.answered)
      # a rule-excluded trace is left alone by the plot's filters, the others are filtered
      st.apply ruleCmd(rkReversed, Second, forget = true)
      doAssert st.settle(st.answered)
      let passes = effectivePasses
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: Processing(
        band: pbBandPass, f1: 10, f2: 12, f3: 40, f4: 60))
      doAssert st.settle(st.answered)
      doAssert st.tiles(0)[^1].rowOf(98) != plain98, "the plot's filter changed nothing"
      # (a new read of the same gather with nothing else changed: the same effective edits)
      doAssert effectivePasses == passes, "a new read of the same gather made a pass"
      st.apply ruleCmd(rkExcluded, Second)
      doAssert st.settle(st.answered)
      t = st.tiles(0)[^1]
      doAssert t.rowOf(96) == plain96, "a rule-excluded trace was filtered"
      doAssert t.rowOf(98) != plain98
      doAssert st.traceEdits(base + 96) == {teExcluded}
      st.apply ruleCmd(rkExcluded, Second, forget = true)
      # forgetting something that is not there is said
      st.apply ruleCmd(rkExcluded, Second, forget = true)
      doAssert st.said("no excluded rule of component 12 of receiver 1001/101")
      var bad = ruleCmd(rkKilled, Second)
      bad.ruleComponent = 300
      let n = st.project.doc.traceRules.len
      st.apply bad
      doAssert st.project.doc.traceRules.len == n and st.said("a component is a number")
      st.shutdown()

  block theScreenSearchesNothing:
    # with rules in force, killed traces hidden and the first breaks on, a frame's words and
    # keys come from the effective edits the panel keeps: no trace's entries are searched
    var st = initAppState()
    var settings = st.settings
    settings.hideKilled = true
    st.apply Command(kind: ckSettings, settings: settings)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    var d = st.panel(MainPanel).layers[0].display
    d.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    let lay = st.panel(MainPanel).layout
    st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(lay, 640, 2 * lay.samples))
    st.apply ruleCmd(rkKilled, Second)
    var turned = ruleCmd(rkReversed, Second)
    turned.rulePoint = 102
    st.apply turned
    var filtered = ruleCmd(rkFilter, Second)
    filtered.rulePoint = 103
    filtered.ruleProcessing = Processing(band: pbHighCut, f3: 20, f4: 30)
    st.apply filtered
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.settle(st.answered and 97 in st.tiles(0)[^1].traces)
    discard st.drainInbox()
    let p = st.panel(MainPanel)
    doAssert "Trace 98: reversed from 2026-03-01 00:00:30 UTC on by a project rule" in
      st.reverseLine(p), st.reverseLine(p)
    doAssert st.ownLine(p) == "1 trace has its own filter", st.ownLine(p)
    doAssert 96 notin p.shown, "the rule-killed trace is not hidden"
    let looked = ruleLookups
    for frame in 0 ..< 3:
      discard st.drainInbox()
      discard st.reverseLine(p)
      discard st.ownLine(p)
      discard st.gatherEdited(0)
    doAssert ruleLookups == looked, "a frame searched " & $(ruleLookups - looked) & " traces"
    st.shutdown()

  block projectSwitch:
    # the effective edits a panel keeps are those of the project's rules now: through a
    # project made from the run's rules, the project left and opened again, the list changes
    # are seen (`rulesRevision`) and no kept result is stale
    withFixtures fx:
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      let job = fx.dir / "job"
      createDir(fx.dir / "field")
      proc showSecond(st: var AppState) =
        if st.sessions.len == 0:
          st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
          doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
        doAssert st.settle(st.panel(MainPanel).laidOut)
        discard st.drainInbox()
      proc killedNow(st: AppState): seq[int] =
        ## what the panel keeps, checked against the rules of now
        let s = st.sessions[0]
        let want = st.project.doc.traceRules.effectiveEdits(s.filePtr[], st.editsAt(s.path),
          s.gathers[1].traces)
        result = st.cachedEffective(0).killed
        doAssert result == want.killed, "a stale result: " & $result & " for " & $want.killed
      st.showSecond()
      st.apply ruleCmd(rkKilled, Second)
      discard st.drainInbox()
      doAssert st.killedNow == @[96]
      var rev = st.rulesRevision
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and not st.project.readOnly)
      st.showSecond()
      doAssert st.rulesRevision > rev and st.project.doc.traceRules.len == 1 and
        st.killedNow == @[96], "the made project's rules"
      rev = st.rulesRevision
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      doAssert st.rulesRevision > rev, "leaving the project changed the rules unseen"
      st.showSecond()
      doAssert st.project.doc.traceRules.len == 0 and st.killedNow.len == 0
      rev = st.rulesRevision
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      doAssert st.rulesRevision > rev, "opening the project changed the rules unseen"
      st.showSecond()
      doAssert st.project.doc.traceRules.len == 1 and st.killedNow == @[96]
      st.shutdown()

  block linkedPaths:
    # A path moved onto another path's edits (a link of the same file, joined once both are
    # known) shows those edits: the kept effective edits follow (`editsMoved`), though the
    # two sets of edits stand at the same revision
    withFixtures fx:
      let link = fx.dir / "land-link.sgy"
      let own = fx.dir / "land-own.sgy"
      copyFile(Land, own)
      createSymlink(own, link)
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply ruleCmd(rkKilled, Second + 1e6) # a rule that kills none of the file's traces
      proc show(st: var AppState; path: string) =
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
          st.panel(MainPanel).laidOut and st.remembering(path).known)
        st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
        doAssert st.settle(st.panel(MainPanel).laidOut)
      proc kill(st: var AppState; trace: int) =
        st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
          edited: @[st.sessions[^1].base + trace], on: true)
      proc wanted(st: AppState): seq[int] =
        let s = st.sessions[^1]
        st.project.doc.traceRules.effectiveEdits(s.filePtr[], st.editsAt(s.path),
          s.gathers[1].traces).killed
      st.show(own)
      st.kill(96)
      discard st.drainInbox()
      st.show(link)
      doAssert st.settle(st.said("share their kills")), "the paths were not linked"
      for _ in 0 .. 3: discard st.drainInbox()
      doAssert st.cachedEffective(0).killed == st.wanted,
        "the kept effective edits are not the linked path's: " & $st.cachedEffective(0).killed &
        " for " & $st.wanted
      st.shutdown()

  block droppedOnOpen:
    # rules and moves made with no project open are not carried into an existing project
    # opened: that is said, never silent
    withFixtures fx:
      let job = fx.dir / "job"
      createDir(fx.dir / "field")
      var maker = initAppState()
      maker.rememberFilesIn(fx.dir / "config")
      maker.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
      doAssert maker.settle(maker.inProject and maker.projectOpening.len == 0)
      maker.apply Command(kind: ckCloseProject)
      doAssert maker.settle(not maker.inProject)
      maker.shutdown()
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply ruleCmd(rkKilled, Second)
      st.apply Command(kind: ckStationMove, moveLine: 1001, movePoint: 101, moveIndex: 1,
        moveX: 1, moveY: 2)
      doAssert st.project.doc.traceRules.len == 1 and st.project.doc.stationMoves.len == 1
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      doAssert st.project.doc.traceRules.len == 0 and
        st.said("1 trace rule made with no project open is dropped") and
        st.said("1 station move made with no project open is dropped"), $st.log.mapIt(it.text)
      st.shutdown()

  block readOnlyOneLine:
    # a rule made in a read-only project is said once, as for this run only
    withFixtures fx:
      let job = fx.dir / "job"
      createDir(fx.dir / "field")
      var owner = initAppState()
      owner.rememberFilesIn(fx.dir / "config")
      owner.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir / "field"])
      doAssert owner.settle(owner.inProject and owner.projectOpening.len == 0)
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.readOnly)
      let before = st.log.len
      st.apply ruleCmd(rkKilled, Second)
      var lines: seq[string] = @[]
      for i in before ..< st.log.len: lines.add st.log[i].text
      doAssert lines.len == 1 and "for this run only (the project is read-only)" in lines[0],
        $lines
      st.shutdown()
      owner.shutdown()

  block nothingKeptWithoutRules:
    # the effective edits kept, one a panel, go when the last rule does
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    st.apply ruleCmd(rkKilled, Second)
    discard st.drainInbox()
    doAssert st.keptEffectives == 1
    st.apply ruleCmd(rkKilled, Second, forget = true)
    discard st.drainInbox()
    doAssert st.keptEffectives == 0, "kept with no rules"
    st.shutdown()

  block noRulesNoPass:
    var st = initAppState()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let lay = st.panel(MainPanel).layout
    st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(lay, 640, 2 * lay.samples))
    doAssert st.settle(st.answered)
    let passes = effectivePasses
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    doAssert st.settle(st.answered and st.tiles(0)[^1].traces.len > 0 and
      96 in st.tiles(0)[^1].traces)
    doAssert effectivePasses == passes, "a project with no rules made a pass"
    st.shutdown()

when isMainModule:
  main()
  echo "ttracerules: done"
