## Skipping a bare file exclusion gave a different filter indication from a project rule.
## Reading the stored placement left an excluded trace's band-pass at fpAfter.
## Applying placement to a closed session still showed a bare exclusion.
## Searching sessions for an unedited trace reached the nil session in the lookup check.
## Trace rules (`core/tracerules`) read by everything that is made from a trace's edits, not only by
## the plot: a written file (a killed trace left out, a reversed one negated, the summary counting
## those a rule held and saying so), a stored reference (the trace's own or rule's reversal, never
## reverse-all), the inspector's samples as displayed (blank, negated, filtered as the plot shows
## them), a spectrum (a killed trace left out, the phase of a reversed one, the amplitude of a
## filtered one), and the header strip's marks on the first frame.
##
## The station 1001/101 is killed and 1001/102 reversed from the second record on; 103 has an
## own filter by rule. Each reader is compared with the same edit made as the file's own.
##
## Seen to fail: with `writeOutput` not folding the rules in, "a rule-killed trace was written";
## with the own-filter line not counting a rule's filters, the summary's "5 of them by a project
## rule" was missing; with the stored reference's flip read from the file's own edits, "the stored
## reference is not the negated trace"; with its flip taken as the plot shows it (reverse-all
## counted), "the stored reference is not the negated trace" (and the plain one is negated); with
## the inspector's own filter read from the file's edits, "the rule's filter was not applied"; with
## the spectrum's reversals and filters read from the file's edits, "the reversed trace's phase did
## not follow its rule"; with the header strip's effective edits not made each frame, "the first
## frame does not say"; with the Compare slot reading the file's own filter, "the Compare slot did
## not run the rule's filter"; with the pilot's kill or flip read from the file's edits, "a
## rule-killed trace was taken as the pilot" and "a rule-reversed pilot was not flipped".

import std/[assertions, importutils, json, math, os, sequtils, strutils, tables]
import parseSEG
import viewSEG/core/[correlatejobs, edits, headers, jobs, outputjobs, processing, references,
  session, spectra, state, tracerules, stationindex]
from viewSEG/remote/tools import Frontend, stateReport
import utils/[fixtures, records, waiting]

const
  Land = currentSourcePath.parentDir.parentDir / "samples" / "land" / "shots.sgy"
  Second = 1772323230.0 ## the time of the second record
  Comp = 12
  Killed = StationKey(line: 1001, point: 101, index: 1)
  Turned = StationKey(line: 1001, point: 102, index: 1)
  Filtered = StationKey(line: 1001, point: 103, index: 1)
  Band = Processing(band: pbHighCut, f3: 20, f4: 30)

proc samplesOf(f: SeismicFile; trace: int): seq[float32] =
  let x = f.readTraces(trace .. trace)
  result.setLen x.shape[1]
  for j in 0 ..< result.len: result[j] = x[0, j]

func negated(v: seq[float32]): seq[float32] = v.mapIt(-it)

proc rule(station: StationKey; kind: RuleKind; filter = false): TraceRule =
  result = TraceRule(station: station, component: Comp, kind: kind, on: true, fromTime: Second)
  if filter: result.filter = OwnFilter(spec: Band, place: fpAfter)

proc ruleCmd(station: StationKey; kind: RuleKind; forget = false): Command =
  Command(kind: ckTraceRule, ruleLine: station.line, rulePoint: station.point,
    ruleIndex: station.index, ruleComponent: Comp, ruleKind: kind, ruleOn: true,
    ruleFrom: Second, ruleForget: forget, ruleProcessing: Band, rulePlace: fpAfter)

proc written(src, dest: string; rules: TraceRules; own: FileEdits;
    filters = false): OutputResult =
  ## Writes `src` to `dest` dropping killed and applying reversals (with `filters`, the own
  ## filters and the plot's `Band` too), under `rules`.
  var file = openSeismic(src, keys = true)
  let opts = OutputOptions(format: ofSegy, applyReversals: true, dropKilled: true,
    rules: rules, applyOwnFilters: filters, applyProcessing: filters,
    processing: (if filters: Band else: Processing()))
  let jobs = initJobs()
  let sink = OutputSink()
  let id = jobs.submit(outputSpec(src, dest), outputWork(addr file, src, dest, opts, own,
    @[src], addr sink[]))
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled}),
    "the write did not finish"
  doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error & sink.result.reason
  file.close()
  sink.result

proc main*() =
  block theWrittenFile:
    var rules: TraceRules
    doAssert rules.put(rule(Killed, rkKilled)) and rules.put(rule(Turned, rkReversed))
    var own: FileEdits
    doAssert own.change(teKilled, [2], true) == 1
    var f = openSeismic(Land, keys = true)
    let folded = foldedEdits(rules, f, own)
    doAssert folded.ruleKilled == @[96, 192, 288, 384, 480] and
      folded.ruleReversed == @[97, 193, 289, 385, 481]
    doAssert folded.edits.has(teKilled, 192) and folded.edits.has(teKilled, 2) and
      folded.edits.has(teReversed, 289) and not folded.edits.has(teKilled, 0) and
      not folded.edits.has(teReversed, 1), "the fold is not the rules' edits in time"
    doAssert foldedEdits(TraceRules(), f, own).edits.has(teKilled, 2)
    withFixtures fx:
      let plain = fx.dir / "plain.sgy"
      let ruled = fx.dir / "ruled.sgy"
      let was = written(Land, plain, TraceRules(), own)
      let got = written(Land, ruled, rules, own)
      doAssert "1 killed trace was left out." in was.lines, $was.lines
      doAssert "6 killed traces were left out, 5 of them by a project rule." in got.lines,
        $got.lines
      doAssert "5 traces had their polarity reversed, 5 of them by a project rule." in
        got.lines, $got.lines
      var a = openSeismic(plain, keys = true)
      var b = openSeismic(ruled, keys = true)
      doAssert a.len == 575 and b.len == 570, "a rule-killed trace was written"
      # the plain write has every trace but 2; the ruled one also not 96, 192, ...
      var at = 0
      for t in 0 ..< f.len:
        if t != 2 and t notin folded.ruleKilled:
          let want = if t in folded.ruleReversed: samplesOf(a, t - (if t > 2: 1 else: 0)
            ).negated else: samplesOf(a, t - (if t > 2: 1 else: 0))
          doAssert samplesOf(b, at) == want, "trace " & $t & " is not as the rules say"
          inc at
      doAssert at == b.len
      a.close()
      b.close()
      # a rule's filter and exclusion are counted as the rules' too, and said before
      var more = rules
      doAssert more.put(rule(Filtered, rkFilter, filter = true)) and
        more.put(rule(StationKey(line: 1001, point: 104, index: 1), rkExcluded))
      let all = written(Land, fx.dir / "filtered.sgy", more, own, filters = true)
      doAssert "5 traces had their own filters applied, 5 of them by a project rule." in
        all.lines and "5 traces were left out of the plot's filters by a project rule." in
        all.lines, $all.lines
      doAssert rulesSentence(more, true, true, true, true) == "Project rules " &
        "apply to the files written: 1 kill, 1 reversal, 1 filter and " &
        "1 exclusion rules; the summary counts the traces they change."
      doAssert rulesSentence(more, false, true, false, false) == "Project rules " &
        "apply to the files written: 1 reversal rule; the summary " &
        "counts the traces they change.", "a kill is said when killed traces are kept"
      doAssert rulesSentence(more, false, false, false, false) == ""
      doAssert rulesSentence(TraceRules(), true, true, true, true) == ""
      # exclusions are written (and said) only when the plot's filters are applied and filter
      var band = Processing()
      band.band = pbBandPass
      doAssert band.filtering and exclusionsWritten(true, band)
      doAssert not exclusionsWritten(true, Processing()), "an exclusion is said with no filter"
      doAssert not exclusionsWritten(false, band), "an exclusion is said with processing off"
    f.close()

  block closedPlacement:
    privateAccess(AppState)
    let s = newSession(Land, openSeismic(Land, keys = true))
    var own = FileEdits()
    discard own.change(teExcluded, [98], true)
    let rules = TraceRules()
    var st = AppState()
    st.sessions = @[s]
    st.edits[Land] = own
    doAssert shownOwnAt(rules, s, own, 98).has, "the open file lost its exclusion"
    doAssert st.shownOwnAt(Land, 98).has, "the open path lost its exclusion"
    doAssert s.close()
    doAssert not shownOwnAt(rules, s, own, 98).has, "the closed file still showed an exclusion"
    doAssert not st.shownOwnAt(Land, 98).has, "the closed path still showed an exclusion"
    let stored = OwnFilter(spec: Band, place: fpAfter)
    discard own.setOwnFilters([98], stored)
    st.edits[Land] = own
    doAssert shownOwnAt(rules, s, own, 98) == (true, stored), "the closed file lost its filter"
    doAssert st.shownOwnAt(Land, 98) == (true, stored), "the closed path lost its filter"

  block skipsUneditedLookup:
    privateAccess(AppState)
    var st = AppState()
    # Any attempt to inspect a session for this unedited trace fails.
    st.sessions = @[Session(nil)]
    doAssert not st.shownOwnAt(Land, 98).has
    doAssert not shownOwnAt(TraceRules(), st.sessions[0], FileEdits(), 98).has

  withFixtures fx:
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
      st.decided(Land))
    doAssert st.settle(st.referencesLoaded), "the archive was not read"
    var d = st.panel(MainPanel).layers[0].display
    d.gain = dgNone
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
    let base = st.sessions[0].base
    block placement:
      let bandPass = Processing(band: pbBandPass, f1: 4, f2: 8, f3: 60, f4: 80)
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 98], on: true,
        processing: bandPass, filterPlace: fpAfter)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teExcluded, edited: @[base + 98],
        on: true)
      let shown = st.shownOwnAt(Land, 98)
      doAssert shown.has and shown.filter.spec == bandPass
      doAssert shown.filter.place == fpInstead, "file exclusion still says after"
      doAssert st.ownAt(Land, 98).filter.place == fpAfter
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teExcluded, edited: @[base + 98],
        on: false)
      doAssert st.shownOwnAt(Land, 98).filter.place == fpAfter
      st.apply ruleCmd(Filtered, rkExcluded)
      let rulePlaced = st.shownOwnAt(Land, 98).filter
      doAssert rulePlaced.place == fpInstead, "rule exclusion still says after"
      let response = parseJson(st.stateReport(Frontend(), """{"parts":["panels"]}"""))
      let panels = parseJson(response["content"][0]["text"].getStr)["panels"]
      let filters = panels[0]["ownFilters"]
      doAssert filters.len == 1 and filters[0]["trace"].getInt == 98
      doAssert filters[0]["place"].getStr == "instead" and
        filters[0]["words"].getStr == filterWords(rulePlaced),
        "the panel's filter row differs from the rule's effective placement"
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 98], on: false)
      let ruleOnly = st.shownOwnAt(Land, 98)
      doAssert ruleOnly.has and ruleOnly.filter.place == fpInstead
      st.apply ruleCmd(Filtered, rkExcluded, forget = true)
      doAssert not st.shownOwnAt(Land, 98).has, "an unedited trace showed a filter"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teExcluded, edited: @[base + 98],
        on: true)
      let fileOnly = st.shownOwnAt(Land, 98)
      doAssert fileOnly == ruleOnly, "bare file and rule exclusions show different filters"
      doAssert filterWords(fileOnly.filter) == "No filter: the plot's filters are not applied"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teExcluded, edited: @[base + 98],
        on: false)
    var raw = openSeismic(Land, keys = true)
    # the header strip says a rule's edit on the first frame of the record that has it
    st.apply ruleCmd(Killed, rkKilled)
    st.apply ruleCmd(Turned, rkReversed)
    st.apply ruleCmd(Filtered, rkFilter)
    st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
    discard st.drainInbox()
    doAssert st.cachedEffective(0).ruled.len == 3 and st.gatherEdited(0),
      "the first frame does not say"
    doAssert st.settle(st.panel(MainPanel).laidOut)

    block theStoredReference:
      # reverse-all is the plot's, never the stored trace's: on, a trace without an edit is
      # stored as recorded and a rule-reversed one negated
      st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
      doAssert st.editsAt(Land).allReversed
      for (name, trace) in [("turned", base + 97), ("plain", base + 99)]:
        # one at a time: a store holds the file, and a second asked at once is refused
        st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: name,
          trace: trace, fromMs: 0, toMs: -1))
        doAssert st.settle(st.references.entries.anyIt(it.name == name) and
          st.jobs.active.len == 0), "the reference " & name & " was not stored: " &
          $st.log.mapIt(it.text)
      for e in st.references.entries:
        var stored = openSeismic(segyPath(st.referencesHome, e.file), keys = true)
        let samples = samplesOf(stored, 0)
        stored.close()
        if e.name == "turned":
          doAssert samples == samplesOf(raw, 97).negated,
            "the stored reference is not the negated trace"
        else:
          doAssert samples == samplesOf(raw, 99),
            "a trace without an edit was not stored as recorded under reverse-all"
      st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: false)

    block theInspector:
      var settings = st.settings
      settings.headers.asDisplayed = true
      st.apply Command(kind: ckSettings, settings: settings)
      st.apply Command(kind: ckSelect, traces: @[base + 96, base + 97, base + 98],
        mode: smReplace)
      st.apply Command(kind: ckInspect, inspect: {ipTraceSamples})
      doAssert st.settle(st.inspection.answer.traces.len == 3 and
        st.inspection.answer.traces[0].displayed and not st.inspection.waiting)
      var ruleFiltered: seq[float32]
      for t in st.inspection.answer.traces:
        case t.trace
        of 96: doAssert t.samples.allIt(it == 0), "a rule-killed trace shows as live"
        of 97: doAssert t.samples == samplesOf(raw, 97).negated, "a rule-reversed one is not"
        else:
          ruleFiltered = t.samples
          doAssert t.samples != samplesOf(raw, 98), "the rule's filter was not applied"
      # the same filter as the file's own gives the same samples
      st.apply ruleCmd(Filtered, rkFilter, forget = true)
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 98], on: true,
        processing: Band, filterPlace: fpAfter)
      doAssert st.settle(st.inspection.answer.traces.len == 3 and not st.inspection.waiting and
        st.inspection.answer.traces[2].samples != samplesOf(raw, 98))
      doAssert st.inspection.answer.traces[2].samples == ruleFiltered,
        "a rule's filter and the file's own differ"
      st.apply Command(kind: ckInspect, inspect: {})
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 98], on: false)
      st.apply ruleCmd(Filtered, rkFilter)

    block theCompareAndPilot:
      # the Compare slot runs the rule's filter, as the plot does
      let (hasOwn, _) = st.ownAt(Land, 98)
      let (hasShown, shownF) = st.shownOwnAt(Land, 98)
      doAssert not hasOwn and hasShown and shownF.spec == Band, "the shown filter is not the rule's"
      st.apply Command(kind: ckSetCompare, compareSlot: cwA, compareTrace: base + 98)
      doAssert st.settle(st.compareA.filled and not st.compareA.waiting and
        st.compareA.samples.len > 0)
      let plain = samplesOf(raw, 98)
      doAssert st.compareA.samples.len == plain.len and st.compareA.samples != plain,
        "the Compare slot did not run the rule's filter"
      # a correlation's pilot: a rule-killed trace is no pilot, a rule-reversed one is flipped
      let file = st.sessions[0].filePtr
      let rules = st.project.doc.traceRules
      let first = PilotRule(trace: 1, spanMs: 100)
      let killedPilot = pilotInSpan(file, 96 .. 191, "FFID 2", first, FileEdits(), rules)
      doAssert killedPilot.trace < 0 and "killed" in killedPilot.problem,
        "a rule-killed trace was taken as the pilot"
      doAssert pilotInSpan(file, 96 .. 191, "FFID 2", first, FileEdits(), TraceRules()).trace ==
        96
      let turned = recordPilots(file, PilotRule(trace: 2, spanMs: 100), FileEdits(),
        rules = rules)
      doAssert turned.len > 2 and not turned[0].load.flip and turned[1].load.flip and
        turned[2].load.flip, "a rule-reversed pilot was not flipped"
      doAssert not recordPilots(file, PilotRule(trace: 2, spanMs: 100), FileEdits())[1].load.flip

    block theSpectra:
      proc open(st: var AppState; traces: seq[int]): int =
        st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel, spectrumTraces: traces)
        result = st.spectra.high
        doAssert st.settle(not st.spectra[result].waiting and
          st.spectra[result].spectrum.raw.len > 0), "no spectrum"
      let turned = st.open(@[base + 97])
      let killed = st.open(@[base + 96, base + 99])
      let filtered = st.open(@[base + 98])
      let (turnedRule, killedRule, filteredRule) = (st.spectra[turned].spectrum,
        st.spectra[killed].spectrum, st.spectra[filtered].spectrum)
      doAssert killedRule.killed == 1 and killedRule.averaged == 1,
        "a rule-killed trace was averaged: " & $killedRule.killed & "/" & $killedRule.averaged
      # the same edits as the file's own
      for r in [ruleCmd(Killed, rkKilled, true), ruleCmd(Turned, rkReversed, true),
          ruleCmd(Filtered, rkFilter, true)]:
        st.apply r
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[base + 97],
        on: true)
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[base + 98], on: true,
        processing: Band, filterPlace: fpAfter)
      let turnedOwn = st.open(@[base + 97])
      let filteredOwn = st.open(@[base + 98])
      doAssert st.spectra[turnedOwn].spectrum.reverseNote == turnedRule.reverseNote and
        "reversed" in turnedRule.reverseNote, "the reversed trace did not follow its rule"
      doAssert st.spectra[turnedOwn].spectrum.raw == turnedRule.raw
      doAssert st.spectra[filteredOwn].spectrum.raw == filteredRule.raw,
        "the rule's filter did not reach the spectrum"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[base + 97],
        on: false)
      let unturned = st.open(@[base + 97])
      doAssert st.spectra[unturned].spectrum.raw == turnedRule.raw and
        st.spectra[unturned].spectrum.reverseNote == "",
        "reversing changed the amplitude, or the words stayed"
    raw.close()
    st.shutdown()

when isMainModule:
  main()
  echo "ttracerulereaders: done"
