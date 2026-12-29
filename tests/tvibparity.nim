## The folder QC judges each file as a Vibrator window opened on that file judges it, with the
## same settings: what the user set in one window on one sweep (limits, statistics window,
## harmonics, drive level, the one 100 % force set from that sweep, the ground force's polarity
## chosen for the file layout, the options the files are opened with, the top frequency typed
## for the layout) is what every row of the run is judged with, limit by limit, and the counts
## under the table follow the rows ("not judged" is never a fail). A setting changed after a
## run is the next run's, and the run shown says the settings changed. Without a project the
## folder QC names the setup it needs and where to set it.
##
## The folder holds four sweeps of two vibrators, their ground force recorded opposite to the
## pilot (as some controllers wire it): three at the force of the sweep the 100 % force was set
## on, one at 40 % of it; and the external converter's SEG-Y of a sweep, whose recorded ground
## force is in its own unit: a window on it has no 100 % force, so neither has its row (force
## not judged, said, and counted as a pass with force not judged, never as a fail).
##
## Seen to fail: with the folder's roles as recorded whatever the layout's choice, every row
## failed the phase limits that the windows passed; with every file decoded with the default
## options, the rows of files opened at another sample interval were not the windows'; with the
## signature files' 100 % force applied raw to the converter's SEG-Y, its row read 0 % average
## force and failed; with the top frequency of the window's layout used for every file, the
## converter's row was judged in another band than its window; with the unclear polarity lines
## left without the reversal, a reversed ground force of noise was not said to be reversed; with
## the profile's top kept when the project's top for the stored reference was typed again on a
## SEG-Y window, the row's distortion was measured in another band than its window's; with the
## profile's ground force switch taken over each layout's own (and the weights only when the
## profile makes it), a converter's file chosen made was judged on the record without its 100 %
## force, and a .dat left in the record on the made signal; with the run shown kept current while
## its configuration's lines alone did not change, the ground force reversed, a top typed on a
## converter's window, and a file reopened at another interval each left it current; with the
## converter's row's word on its window's own limits left out, and with it said always, its row
## did not say it when the limits differ, and said it when they agree. The
## comparison itself (`differences`) was seen to fail on a row's polarity line changed, on its
## reason for the force not judged changed to one the window does not give, and on a limit the
## row has and the window lacks.
## With the harmonic limit set to the sweep's top, the 8-110 Hz sweep reports an average
## below 10 % in the window, folder verdict, CSV and report. With the limit at 220 Hz,
## the same sweep reports an average above 13 %.
## Each force measure has one name and one number for one sweep in the window's table, the
## folder table, the CSV and both of an agent's reports. Seen to fail: with the folder's head
## "Average force (%)", with the window's cell opening with the % of the 100 % force, and with an
## agent's `measures` or `qcLimits` under the bare "average force", each in `oneNameOneNumber`.
## With a file whose force is dead counted among those with no 100 % force, "3 of 5 files"; with
## the .vib's or the converter's unit not told apart, "for 1 of them"; with the direction for an
## opposite ground force given whatever the phase, or to a reversed one, `oppositeNamesThePlace`.

import std/[assertions, json, math, os, parsecsv, streams, strutils, tables]
import viewSEG/core/units
import parseSSDAT
import viewSEG/core/[analysis, jobs, openchoice, project, references, settings, signatures,
  state, sweepinfo, threads, vibdocs, vibfolderconf, vibfolderjobs, vibfolderqc, vibjudge,
  vibprofile]
import viewSEG/remote/tools
import viewSEG/view/vibfolderwords
import utils/[chosenref, fixtures, gfsynth, sigfiles, vibsynth, waiting]

const Samples = 6000

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc sessionOf(st: AppState; path: string): int =
  result = -1
  for i, s in st.sessions:
    if s.path == path: result = i

proc window(st: var AppState; path: string): int =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessionOf(path) >= 0 and st.panel(MainPanel).laidOut and
    st.jobs.active.len == 0)
  st.apply Command(kind: ckOpenPlot, plotView: avVibrator,
    plotTraces: @[st.sessions[st.sessionOf(path)].base], plotParams: AnalysisParams())
  result = st.plots.high
  doAssert st.settle(st.plots[result].result.gen > 0 and not st.plots[result].waiting and
    (st.plots[result].result.plots.len > 0 or st.plots[result].result.problem.len > 0))

proc change(st: var AppState; w: int; p: AnalysisParams) =
  let before = st.plots[w].result.gen
  st.apply Command(kind: ckPlotDisplay, plot: st.plots[w].id, plotParams: p, origin: coWindow)
  doAssert st.settle(st.plots[w].result.gen > before and not st.plots[w].waiting)

proc close(st: var AppState; w: int) =
  st.apply Command(kind: ckClosePlot, plot: st.plots[w].id)

proc tone(n: int; gain: float64): seq[int32] =
  result = newSeq[int32](n)
  for i in 0 ..< n:
    let t = float64(i) / 1000.0
    result[i] = int32(gain * 6000.0 * sin(2 * PI * (8.0 * t + 12.0 * t * t)))

proc sweep(dir, name: string; vibrator, number: int; gain: float64): string =
  ## A `.dat` whose ground force (the sum of its two channels) is opposite to its pilot, at
  ## `gain` of the pilot.
  var s = SynthDat(samples: Samples, vibrator: vibrator, fileNumber: number)
  s.data[dcReference] = tone(Samples, 1)
  s.data[dcMass] = tone(Samples, -0.5 * gain)
  s.data[dcBaseplate] = tone(Samples, -0.5 * gain)
  datFile(dir, name, s)

proc listed(path: string): FolderListed =
  if convertedSegy(path): return FolderListed(path: path, converted: true)
  var head: seq[byte] = @[]
  let size = readHead(path, head)
  FolderListed(path: path, info: readSweepInfo(path, signatureKindOf(head), size))

proc run(st: AppState; files: seq[FolderListed]): FolderTable =
  let config = vibQcConfig(st)
  doAssert config.configured and config.blocked.len == 0, config.blocked
  let jobs = initJobs()
  let sink = FolderQcSink()
  let id = jobs.submit(folderQcSpec(files, config.reference.path),
    folderQcWork(config.ask, config.weights, files, addr sink[], usMetric,
        reference = config.reference,
    choices = folderChoices(st, files)))
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
  doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
  sink.result

func same(a, b: float64): bool =
  (a.isNaN and b.isNaN) or abs(a - b) <= 1e-9 * max(1.0, max(abs(a), abs(b)))

const NoForceMeasured = "no force was measured in the judged part"

proc forceDifference(win: AnalysisResult; row: FolderRow): string =
  ## How the row's reason for its force limits not being judged differs from the window's;
  ## "" when they agree. The window says it in its own words: a 100 % force not applied (its
  ## `hundredProblem`, which the row quotes), none given (its `forceNote`), or one applied with
  ## no force measured.
  var notJudged = false
  for q in win.qc.rows:
    if q.limit in {qlAvgForce, qlPeakForce} and q.status == qsNotJudged and not q.bound.isNaN:
      notJudged = true
  if notJudged != (row.forceWhy.len > 0):
    return "force judged: window " & $(not notJudged) & ", folder \"" & row.forceWhy & "\""
  if not notJudged: return ""
  if win.hundredProblem.len > 0:
    if win.hundredProblem notin row.forceWhy:
      result = "the window's 100 % force does not apply (" & win.hundredProblem &
        "), the folder says \"" & row.forceWhy & "\""
  elif (win.qc.forceNote.len == 0) != (NoForceMeasured in row.forceWhy):
    result = "the window " & (if win.qc.forceNote.len == 0: "applied a 100 % force"
      else: "has no 100 % force (" & win.qc.forceNote & ")") & ", the folder says \"" &
      row.forceWhy & "\""

proc differences(win: AnalysisResult; row: FolderRow): seq[string] =
  ## What the row says otherwise than the window, limit by limit, with its polarity line and its
  ## reason for not judging the force.
  if row.outcome != foJudged:
    return @["the row is " & $row.outcome & ": " & row.problem]
  if win.qc.verdict != row.verdict:
    result.add "verdict " & $win.qc.verdict & " / " & $row.verdict
  if win.qc.line != row.sentence:
    result.add "sentence \"" & win.qc.line & "\" / \"" & row.sentence & "\""
  if win.polarity.line != row.polarity:
    result.add "polarity \"" & win.polarity.line & "\" / \"" & row.polarity & "\""
  let force = forceDifference(win, row)
  if force.len > 0: result.add force
  for q in win.qc.rows:
    var found = false
    for m in row.measures:
      if m.limit == q.limit:
        found = true
        if m.status != q.status or not same(m.measured, q.measured) or
            not same(m.bound, q.bound):
          result.add $q.limit & ": window " & $q.status & " " & $q.measured & " (limit " &
            $q.bound & "), folder " & $m.status & " " & $m.measured & " (limit " &
            $m.bound & ")"
    if not found: result.add $q.limit & " is not in the row"
  # the recorded reference against the plan, and what the file was judged against
  if win.qc.plan.rows.len != row.plan.len:
    result.add "plan rows: window " & $win.qc.plan.rows.len & ", folder " & $row.plan.len
  else:
    for i, q in win.qc.plan.rows:
      let m = row.plan[i]
      if m.limit != q.limit or m.status != q.status or not same(m.measured, q.measured):
        result.add "the pilot's " & $q.limit & ": window " & $q.status & " " & $q.measured &
          ", folder " & $m.status & " " & $m.measured
  if win.qc.ownPilot != row.ownPilot:
    result.add "judged against its own pilot: window " & $win.qc.ownPilot & ", folder " &
      $row.ownPilot
  if win.qc.recordedPct.isNaN == row.partial:
    result.add "part recorded: window " & $win.qc.recordedPct & ", folder " & $row.partial
  for m in row.measures:
    var found = false
    for q in win.qc.rows:
      if q.limit == m.limit: found = true
    if not found: result.add $m.limit & " is in the row, not in the window"

proc rowOf(t: FolderTable; path: string): FolderRow =
  for row in t.rows:
    if row.path == path: return row
  doAssert false, "no row for " & path

proc shownWords(r: AnalysisResult; row: FolderRow): string =
  ## Every sentence the window and the folder's row show for a file, lower case.
  result = [r.problem, r.note, r.warning, r.judgeWarning, r.qc.line, r.qc.lengthWords,
    r.qc.plan.sweep, row.sentence, row.problem, row.polarity, row.warnings.join("; ")].join("\n")
  for line in tableOf(r.qc): result.add "\n" & line.join("|")
  for line in r.table: result.add "\n" & line.join("|")
  for p in r.plots:
    result.add "\n" & p.title
    for c in p.curves: result.add "\n" & c.name
  for cell in rowCells(row): result.add "\n" & cell
  result = result.toLowerAscii

proc parity(st: var AppState; files: seq[FolderListed]; t: FolderTable) =
  ## Every row is what a window opened on its file now says. A reference is never called a
  ## pilot in what either shows: it is the recorded reference or the project's reference.
  ## Seen to fail: with `refWords` answering "the recorded pilot", every run failed here.
  for f in files:
    let w = st.window(f.path)
    let said = differences(st.plots[w].result, rowOf(t, f.path))
    doAssert said.len == 0, f.path.extractFilename & ": " & said.join("; ")
    let all = shownWords(st.plots[w].result, rowOf(t, f.path))
    let at = all.find("pilot")
    doAssert at < 0, all[max(0, at - 80) .. min(all.high, at + 40)]
    st.close(w)

proc chirp(n: int; seconds: float64; gain = 1.0; stopS = seconds): seq[int32] =
  ## `n` samples at 1 ms of an 8-80 Hz linear sweep `seconds` long (0.1 s cos² tapers), zero
  ## after it; with `stopS`, stopped there (its end taper there).
  result = newSeq[int32](n)
  for i in 0 ..< n:
    let t = float64(i) / 1000
    if t <= stopS:
      let taper = if t < 0.1: pow(sin(PI / 2 * t / 0.1), 2)
        elif t > stopS - 0.1: pow(sin(PI / 2 * (stopS - t) / 0.1), 2)
        else: 1.0
      result[i] = int32(gain * 6000 * taper * sin(2 * PI * (8 * t + 72 / (2 * seconds) * t * t)))

proc planDat(dir, name: string; n: int; seconds: float64; number: int;
    stopS = seconds): string =
  ## A `.dat` whose ground force (its two channels' sum) follows its own pilot, `seconds` long
  ## in `n` samples (stopped at `stopS`).
  var s = SynthDat(samples: n, vibrator: 11, fileNumber: number)
  s.data[dcReference] = chirp(n, seconds, stopS = stopS)
  s.data[dcMass] = chirp(n, seconds, 0.5, stopS)
  s.data[dcBaseplate] = chirp(n, seconds, 0.5, stopS)
  datFile(dir, name, s)

proc main*() =
  block distortionInFolder:
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let sweeps = fx.dir / "sweeps"
      createDir(sweeps)
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let limits = QcLimits(avgDistortionPct: 10, peakDistortionPct: 13)
      st.apply Command(kind: ckVibProfile, vibProfile: VibQcProfile(harmonics: 5, limits: limits))
      var settings = st.settings
      settings.plotOptions.vibrator.qc = limits
      st.apply Command(kind: ckSettings, settings: settings)

      var files: seq[FolderListed] = @[]
      var windows: Table[string, AnalysisResult]
      for (name, f0, top, dt) in [("narrow.sgy", 8.0, 110.0, 1.0),
          ("wide.sgy", 6.0, 220.0, 1.0), ("slow.sgy", 8.0, 110.0, 4.0)]:
        let spec = SynthSweep(f0: f0, f1: top, dtMs: dt, h2: 0.12, h3: 0.08,
          seconds: 12, taperS: 0.2)
        let reference = spec.referenceOf.sweepRow
        let path = sweeps / name
        writeVibSegy(path, [reference, reference, reference, spec.sweepRow], dt,
          [21'i16, 19, 18, 20])
        files.add listed(path)
        let w = st.window(path)
        let window = st.plots[w].result
        doAssert window.problem.len == 0, name & ": " & window.problem
        doAssert abs(window.band.hz - top) < 3, name & ": " & $window.band.hz
        var shownTop = NaN
        for option in st.vibratorDocs:
          if option.label == "Top frequency (Hz)":
            shownTop = parseFloat(option.value)
        doAssert abs(shownTop - top) < 3, name & ": " & $shownTop
        windows[name] = window
        st.close(w)

      let table = st.run(files)
      doAssert table.rows.len == files.len
      var csv: CsvParser
      csv.open(newStringStream(resultsCsv(table)), "Vibrator QC")
      defer: csv.close()
      let columns = headers()
      while csv.readRow():
        if csv.row == columns: break
      doAssert csv.row == columns, $csv.row
      let avgCol = columns.find("Average distortion (%)")
      let peakCol = columns.find("Peak distortion (%)")
      doAssert st.settle(not st.fileList.scanning)
      st.useLiveAgentLevel(alChange)
      var applied = false
      let asked = st.runCommand(Frontend(), $(%*{"kind": "run vibrator qc", "vibFolder": sweeps}),
        applied)
      doAssert applied and not parseJson(asked)["isError"].getBool, asked
      doAssert st.settle(st.folderRun(frVibrator).stage in {rsDone, rsFailed})
      let response = parseJson(st.stateReport(Frontend(), """{"parts":["vibratorQc"],"rows":10}"""))
      let report = parseJson(response["content"][0]["text"].getStr)["vibratorQc"]
      doAssert report["state"].getStr == "done" and report["rows"].len == files.len, $report
      let measuresCol = report["columns"].getElems.find(%"measures")
      doAssert measuresCol >= 0, $report["columns"]
      var failures: seq[string] = @[]
      for folderRow in table.rows:
        let file = folderRow.path.extractFilename
        let window = windows[file]
        let avg = window.qc.stats.avgDistortionPct
        let mismatch = differences(window, folderRow)
        doAssert mismatch.len == 0, file & ": " & mismatch.join("; ")
        doAssert csv.readRow() and csv.row[0] == file, file
        let csvAvg = csv.row[avgCol]
        let csvPeak = csv.row[peakCol]
        doAssert csvAvg == measuredText(window.qc.rows[ord(qlAvgDistortion)]), csvAvg
        doAssert csvPeak == measuredText(window.qc.rows[ord(qlPeakDistortion)]), csvPeak
        if file == "narrow.sgy" and not (abs(avg - 12.4) <= 0.4):
          failures.add "window average " & $avg & ", folder CSV " & csvAvg
        if file == "wide.sgy": doAssert avg > 6 and avg < 7, $avg
        if file == "slow.sgy": doAssert not avg.isNaN, file
      for row in report["rows"]:
        let file = row[0].getStr
        for limit in [qlAvgDistortion, qlPeakDistortion]:
          let measure = row[measuresCol][limit.measureName]
          let window = windows[file].qc.rows[ord(limit)]
          doAssert same(measure["measured"].getFloat, window.measured), file & ": " & $measure
          if file == "narrow.sgy" and measure["status"].getStr != $qsFail:
            failures.add "report " & $limit & " " & $measure
      doAssert failures.len == 0, failures.join("\n")

  block againstThePlan:
    # the vibrator QC judges against the plan (the project's stored reference), in the window
    # and the folder alike: a 10 s file against a 12 s plan does not line up, so it fails in
    # one sentence, and against the same sweep stored with 2 s of listen time fails the count
    # (the reference's length);
    # with a pilot rule, both say it was judged against the file's own pilot, and the folder
    # counts it so; with the project reference switched off, the window says it too
    # Seen to fail: with the recorded reference's rows left out of the folder's row, "plan rows:
    # window 2, folder 0".
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let plans = fx.dir / "plans"
      let plan12 = planDat(plans, "plan12.dat", 12001, 12, 7101)
      let plan10 = planDat(plans, "plan10.dat", 12001, 10, 7102)
      let file10 = planDat(fx.dir / "sweeps", "file10.dat", 10001, 10, 7201)
      let files = @[listed(file10)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      proc storePlan(st: var AppState; path, name: string) =
        let w = st.window(path)
        let trace = st.plots[w].traces[st.plots[w].params.roles.reference]
        st.close(w)
        discard st.chooseStored(fx.dir / "refs", trace, name)
      st.storePlan(plan12, "plan 12 s")
      block profile:
        let w = st.window(file10)
        var p = st.plots[w].params
        p.harmonics = 4 # (the limits: a profile)
        st.change(w, p)
        st.close(w)
      var t = st.run(files)
      st.parity(files, t)
      let fail = rowOf(t, file10)
      # 12 s plan, 10 s file: they do not line up, so the record fails in one sentence.
      # Nothing is said against the project's reference (no phase, no "lie past the end").
      const missed = "✗ FAIL: the recorded reference does not match the project's " &
        "reference within 2 s: the sweep did not start at the planned time, or it is " &
        "not the planned sweep"
      doAssert fail.verdict == qvFail and fail.sentence == missed, fail.sentence
      doAssert fail.plan.len == 0 and fail.fileMeasures.len == 0 and fail.measures.len == 0 and
        not fail.ownPilot, $fail.plan.len
      doAssert rowCells(fail)[headers().find(ColPlan)] == "-", $rowCells(fail)
      doAssert "the last" notin resultsCsv(t) and "lie past" notin resultsCsv(t), resultsCsv(t)
      doAssert "average phase" notin fail.sentence and "8-80 Hz" notin fail.sentence,
        fail.sentence
      st.storePlan(plan10, "plan 10 s, listen 2 s")
      t = st.run(files)
      st.parity(files, t)
      let listen = rowOf(t, file10)
      doAssert listen.verdict == qvFail and "ends before it" in listen.sentence and
        "12 001" in listen.sentence and "10 001" in listen.sentence, listen.sentence
      doAssert not listen.partial and "part recorded" notin listen.sentence and
        OwnPilotWords notin listen.sentence, listen.sentence
      # a pilot rule: the file's own pilot is the reference, said and counted
      let before = st.references.entries.len
      st.apply Command(kind: ckPilotReference, refFromRecord: PilotRule(name: "trace rule",
        aux: true, trace: 1, startMs: 0, spanMs: 10000))
      doAssert st.settle(st.references.entries.len > before)
      for e in st.references.entries:
        if e.isPilot: st.apply Command(kind: ckSelectReference, refId: e.id)
      t = st.run(files)
      st.parity(files, t)
      let own = rowOf(t, file10)
      doAssert own.ownPilot and own.sentence.endsWith("; " & OwnPilotWords), own.sentence
      doAssert own.plan.len == 0 and rowCells(own)[headers().find(ColPlan)] == "own record"
      doAssert summaryLine(t.totals).endsWith(", 1 judged against its own recorded reference, not the " &
        "project's reference."), summaryLine(t.totals)
      # the project reference switched off in the window: its own pilot, said
      st.storePlan(plan12, "plan 12 s again")
      let w = st.window(file10)
      doAssert not st.plots[w].result.qc.ownPilot, st.plots[w].result.qc.line
      var p = st.plots[w].params
      p.projectReference = false
      st.change(w, p)
      doAssert st.plots[w].result.qc.ownPilot and
        st.plots[w].result.qc.line.endsWith("; " & OwnPilotWords), st.plots[w].result.qc.line
      st.close(w)
      st.shutdown()

  block lessThanHalfTheSweep:
    # files of 4 001 and 6 001 samples against a plan of 10 001: each ends before the plan, so
    # each fails the same sweep, said in words. The old "not judged: only 39 %" was the
    # coverage rule, which this count difference now fails before.
    # Seen to fail: the 4 s file still read "not judged: only 39 % of the reference sweep".
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let plan10 = planDat(fx.dir / "plans", "plan10.dat", 10001, 10, 7111)
      let cut4 = planDat(fx.dir / "sweeps", "cut4.dat", 4001, 10, 7211)
      let cut6 = planDat(fx.dir / "sweeps", "cut6.dat", 6001, 10, 7212)
      let files = @[listed(cut4), listed(cut6)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      block store:
        let w = st.window(plan10)
        let trace = st.plots[w].traces[st.plots[w].params.roles.reference]
        st.close(w)
        discard st.chooseStored(fx.dir / "refs", trace, "plan 10 s")
      block profile:
        let w = st.window(cut6)
        var p = st.plots[w].params
        p.harmonics = 4 # (the limits: a profile)
        st.change(w, p)
        st.close(w)
      let t = st.run(files)
      st.parity(files, t)
      let four = rowOf(t, cut4)
      doAssert four.verdict == qvFail and "4 001 samples" in four.sentence and
        "ends before it" in four.sentence, four.sentence
      doAssert four.measures.len == 6, $four.measures.len
      let six = rowOf(t, cut6)
      doAssert six.verdict == qvFail and "6 001 samples" in six.sentence, six.sentence
      doAssert t.totals.failed == 2 and t.totals.passed == 0, summaryLine(t.totals)
      st.shutdown()

  block aPilotStoppedEarly:
    # a file whose pilot, and ground force, stop at 5 s of the plan's 10 s sweep at its rate
    # passes the plan in phase where the two overlap and is still not the plan: the folder
    # row fails as its window does, the two sweeps first in its sentence and in the CSV
    # Seen to fail: with the difference left to the note when the pilot passed in phase, the
    # row read "✓ PASS: 4 of 6 limits met (2 not judged: ...)", as its window did.
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let plan10 = planDat(fx.dir / "plans", "plan10.dat", 10001, 10, 7121)
      let stopped = planDat(fx.dir / "sweeps", "stopped.dat", 10001, 10, 7221, stopS = 5)
      let files = @[listed(stopped)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      block store:
        let w = st.window(plan10)
        let trace = st.plots[w].traces[st.plots[w].params.roles.reference]
        st.close(w)
        discard st.chooseStored(fx.dir / "refs", trace, "plan 10 s")
      block profile:
        let w = st.window(stopped)
        var p = st.plots[w].params
        p.harmonics = 4 # (the limits: a profile)
        st.change(w, p)
        st.close(w)
      let t = st.run(files)
      st.parity(files, t)
      let row = rowOf(t, stopped)
      const said = "the project's reference sweeps 8-80 Hz in 10.0 s; the recorded reference " &
        "sweeps 8-44 Hz in 5.0 s"
      doAssert row.verdict == qvFail and row.sentence.startsWith(
        "✗ FAIL: the recorded reference " &
        "is not the project's reference sweep") and said in row.sentence and
        "difference is" in row.sentence, row.sentence
      # Seen to fail: the folder row still said the measured delay ("after lining up",
      # "ms earlier"). A different sweep does not.
      doAssert "lining up" notin row.sentence and "ms earlier" notin row.sentence and
        "ms later" notin row.sentence and "left out" notin row.sentence and
        "the delay is" notin row.sentence, row.sentence
      doAssert row.plan.len == 2 and row.plan[0].status == qsPass, $row.plan
      # its phase passes where the sweeps overlap: no tick in the plan cell
      doAssert "° ✗ other sweep" in resultsCsv(t), resultsCsv(t)
      doAssert said in resultsCsv(t) and t.totals.failed == 1, summaryLine(t.totals)
      st.shutdown()

  block oneNameOneNumber:
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let sweeps = fx.dir / "sweeps"
      let good = sweep(sweeps, "good.dat", 11, 7001, 1.0)
      let low = sweep(sweeps, "low.dat", 11, 7002, 0.8)
      var silent = SynthDat(samples: Samples, vibrator: 11, fileNumber: 7003)
      silent.data[dcReference] = tone(Samples, 1)
      silent.data[dcMass] = newSeq[int32](Samples)
      silent.data[dcBaseplate] = newSeq[int32](Samples)
      let dead = datFile(sweeps, "dead.dat", silent)
      let vib = vibFile(sweeps, "other.vib")
      let c = converterOf()
      let sgy = sweeps / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      let files = @[listed(good), listed(low), listed(dead), listed(vib), listed(sgy)]
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      # no 100 % force anywhere: nothing is in "another unit"
      let w = st.window(good)
      var p = st.plots[w].params
      p.harmonics = 4
      st.change(w, p)
      let bare = st.run(@[listed(good), listed(sgy)])
      doAssert bare.problems[^1] == "No 100 % force for 2 of 2 files: their force limits are " &
        "not judged.", $bare.problems
      doAssert "another unit" notin rowOf(bare, sgy).forceWhy, rowOf(bare, sgy).forceWhy
      let unset = st.plots[w].result.qc.tableOf(("counts", 1.0))
      doAssert unset[5][1 .. 2] == @["Average force (% of target)", "-"], $unset[5]
      # a force of 69.8 % of the 100 % force, at a target of 70 %
      p = st.plots[w].params
      p.targetPct = 70
      p.forceHundredPct = st.plots[w].result.qc.stats.avgForce / 0.698
      (p.forceHundredUnit, p.forceHundredHow) = ("counts", hhSweep)
      st.change(w, p)
      let table = st.run(files)
      doAssert table.problems[^1] == "No 100 % force for 2 of 5 files: their force limits are " &
        "not judged. The project's 100 % force is in another unit.", $table.problems
      doAssert rowOf(table, dead).forceWhy.endsWith(NoForceMeasured), rowOf(table, dead).forceWhy
      doAssert table.problems[^1] in resultsCsv(table) and table.problems[^1] in resultsText(table)

      st.apply Command(kind: ckBrowse, paths: @[sweeps])
      doAssert st.settle(not st.fileList.scanning)
      st.useLiveAgentLevel(alChange)
      var applied = false
      let asked = st.runCommand(Frontend(), $(%*{"kind": "run vibrator qc", "vibFolder": sweeps}),
        applied)
      doAssert applied and not parseJson(asked)["isError"].getBool, asked
      doAssert st.settle(st.folderRun(frVibrator).stage in {rsDone, rsFailed})
      proc report(ask: JsonNode): JsonNode =
        let answer = parseJson(st.stateReport(Frontend(), $ask))["content"][0]["text"].getStr
        doAssert answer.startsWith("{"), answer
        parseJson(answer)
      let run = report(%*{"parts": ["vibratorQc"], "rows": 10})["vibratorQc"]
      doAssert run["problems"].getElems[^1].getStr == table.problems[^1], $run["problems"]
      let measures = run["columns"].getElems.find(%"measures")

      for path in [good, low]:
        let at = st.window(path)
        let win = st.plots[at].result
        let shown = win.qc.tableOf(forceLimitOf(st.plots[at].judgedForceAxis, usMetric))
        for (limit, name) in [(qlAvgForce, "Average force (% of target)"),
            (qlPeakForce, "Peak force (% of 100 %)")]:
          let row = win.qc.rows[ord(limit)]
          var cell = ""
          for line in shown:
            if line[1] == name: cell = line[2]
          let column = headers().find(name)
          doAssert column >= 0, name & " is no head of " & $headers()
          let inTable = rowCells(rowOf(table, path))[column]
          doAssert cell.split(" (")[0] == inTable, name & ": " & cell & " / " & inTable
          var csv: CsvParser
          csv.open(newStringStream(resultsCsv(table)), "Vibrator QC")
          var csvAt = -1
          var inCsv = ""
          while csv.readRow():
            if name in csv.row: csvAt = csv.row.find(name)
            elif csvAt >= 0 and csv.row[0] == path.extractFilename: inCsv = csv.row[csvAt]
          csv.close()
          doAssert inCsv == inTable, name & ": " & inCsv & " / " & inTable
          var inWindow, inRun = NaN
          for entry in report(%*{"parts": ["plots"]})["plots"]:
            if entry["id"].getInt == int(st.plots[at].id):
              for one in entry["qcLimits"]:
                if one["limit"].getStr == name: inWindow = one["measured"].getFloat
          for line in run["rows"]:
            if line[0].getStr == path.extractFilename and line[measures].hasKey(name):
              inRun = line[measures][name]["measured"].getFloat
          doAssert same(inWindow, row.measured), name & " of the window's report: " & $inWindow
          doAssert same(inRun, row.measured), name & " of the run's report: " & $inRun
        let average = win.qc.stats.avgForce
        if path == good:
          doAssert shown[5][2] == "99.7 % (" & forceNumber(average) & " counts, 69.8 % of 100 %)",
            shown[5][2]
      # the force made from M and B has a 100 % force of its own: the project's is no other unit's
      let at = st.window(sgy)
      p = st.plots[at].params
      p.roles.judge = joWeighted
      (p.reactionMassKg, p.baseplateMassKg) = (Wm, Wb)
      st.change(at, p)
      let made = st.run(@[listed(sgy)])
      doAssert "on GF from M and B" in made.rows[0].sentence, made.rows[0].sentence
      doAssert made.problems[^1] == "No 100 % force for 1 of 1 file: its force limits are not " &
        "judged.", $made.problems

  block oppositeNamesThePlace:
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let sweeps = fx.dir / "sweeps"
      let opposite = sweep(sweeps, "opposite.dat", 11, 7001, 1.0)
      let follows = planDat(sweeps, "follows.dat", Samples, 6, 7002)
      let c = converterOf()
      let sgy = sweeps / "converted.sgy"
      var turnedOver = c.record
      for x in turnedOver.mitems: x = -x
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, turnedOver], 1.0, [21'i16, 19, 18, 20])
      let files = @[listed(opposite), listed(follows), listed(sgy)]
      const place = "To reverse it, open a .dat sweep in Vibrator signature, select a trace " &
        "of the sweep, then Roles... > GF > reversed."
      var st = initAppState()
      defer: st.shutdown()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.window(opposite)
      proc judged(polarity: Polarity; phase: float64): FolderTable =
        var p = st.plots[w].params
        p.roles.groundForcePolarity = polarity
        (p.qc.avgPhaseDeg, p.qc.peakPhaseDeg) = (phase, phase)
        st.change(w, p)
        st.run(files)
      let recorded = judged(poAsRecorded, 1e-6)
      doAssert rowOf(recorded, opposite).measures[0].status == qsFail and
        rowOf(recorded, follows).measures[0].status == qsFail, "both files fail the phase"
      doAssert place in sentenceOf(rowOf(recorded, opposite)), sentenceOf(rowOf(recorded, opposite))
      doAssert "wrong" notin sentenceOf(rowOf(recorded, opposite))
      doAssert place in resultsCsv(recorded), "the CSV lacks the place"
      doAssert "reverse" notin sentenceOf(rowOf(recorded, follows)), "said of one that follows"
      let passes = judged(poAsRecorded, 181)
      doAssert rowOf(passes, opposite).measures[0].status == qsPass
      doAssert "reverse" notin sentenceOf(rowOf(passes, opposite)), "said of one that passes"
      let turned = judged(poReversed, 1e-6)
      doAssert rowOf(turned, opposite).measures[0].status == qsFail
      doAssert "reverse" notin sentenceOf(rowOf(turned, opposite)), "said of a reversed one"
      # a converter's file: its recorded force has a GF row to reverse, the one made from M and B
      # has not (the GF row leaves it as it is)
      let converted = sentenceOf(rowOf(turned, sgy))
      doAssert "open a converted SEG-Y sweep in Vibrator signature, select a trace of the " &
        "sweep, then Roles > GF" in converted, converted
      let at = st.window(sgy)
      var q = st.plots[at].params
      q.roles.judge = joWeighted
      (q.reactionMassKg, q.baseplateMassKg, q.forceHundredWeighted) = (Wm, Wb, 1000.0)
      (q.qc.avgPhaseDeg, q.qc.peakPhaseDeg) = (1e-6, 1e-6)
      st.change(at, q)
      let made = rowOf(st.run(files), sgy)
      doAssert "on GF from M and B" in made.sentence and "opposite" in made.polarity and
        made.measures[0].status == qsFail, made.sentence & " / " & made.polarity
      doAssert "To reverse it" notin sentenceOf(made), "said of a force made from M and B"
      # a .dat's GF row reverses the force made from M and B too (a window of its own: the
      # first one followed the plot to the converter's file)
      let own = st.window(opposite)
      var d = st.plots[own].params
      (d.roles.judge, d.roles.groundForcePolarity) = (joWeighted, poAsRecorded)
      (d.qc.avgPhaseDeg, d.qc.peakPhaseDeg) = (1e-6, 1e-6)
      st.change(own, d)
      let madeDat = rowOf(st.run(files), opposite)
      doAssert "on GF from M and B" in madeDat.sentence and place in sentenceOf(madeDat),
        madeDat.sentence & " / " & sentenceOf(madeDat)

  block inProject:
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let sweeps = fx.dir / "sweeps"
      let a11 = sweep(sweeps, "a11.dat", 11, 7001, 1.0)
      let b11 = sweep(sweeps, "b11.dat", 11, 7002, 1.0)
      let a12 = sweep(sweeps, "a12.dat", 12, 7003, 1.0)
      let low12 = sweep(sweeps, "low12.dat", 12, 7004, 0.4)
      let c = converterOf()
      let sgy = sweeps / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      let files = @[listed(a11), listed(b11), listed(a12), listed(low12), listed(sgy)]
      doAssert files[^1].converted
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckBrowse, paths: @[sweeps])
      doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 5)
      # everything set in one window on one sweep
      let w = st.window(a11)
      doAssert "opposite" in st.plots[w].result.polarity.line, st.plots[w].result.polarity.line
      var p = st.plots[w].params
      p.roles.groundForcePolarity = poReversed
      st.change(w, p)
      p = st.plots[w].params
      (p.qc.avgPhaseDeg, p.qc.peakPhaseDeg, p.harmonics, p.qcWindowMs) = (40.0, 80.0, 4, 400.0)
      (p.targetPct, p.tops) = (60.0, p.tops.withTop(st.vibTopKey(st.plots[w]), 90.0))
      st.change(w, p)
      p = st.plots[w].params
      p.forceHundredPct = st.plots[w].result.qc.stats.avgForce / 0.6
      (p.forceHundredUnit, p.forceHundredHow) = ("counts", hhSweep)
      st.change(w, p)
      doAssert st.plots[w].result.qc.verdict == qvPass, st.plots[w].result.qc.line
      # the files opened at another sample interval, every .dat of the listing
      st.apply Command(kind: ckReopen, reopenPath: a11, reopenAll: true,
        openChoice: OpenChoice(signature: SignatureChoice(intervalUs: 2000)))
      doAssert st.settle(st.sessionOf(a11) >= 0 and
        st.sessions[st.sessionOf(a11)].signature.choice.intervalUs == 2000 and
        st.jobs.active.len == 0)
      st.close(w)
      let t = st.run(files)
      st.parity(files, t)
      doAssert rowOf(t, a11).verdict == qvPass and rowOf(t, b11).verdict == qvPass and
        rowOf(t, a12).verdict == qvPass, rowOf(t, a11).sentence
      doAssert rowOf(t, low12).verdict == qvFail, rowOf(t, low12).sentence
      let made = rowOf(t, sgy)
      doAssert OwnLimitsNote notin made.warnings, $made.warnings # (its window's are the same)
      doAssert made.forceWhy == "the force limits are not judged: no 100 % force is typed for " &
        "a SEG-Y file's recorded ground force (the project's 100 % force is a signature file's, " &
        "in another unit)", made.forceWhy
      doAssert made.verdict == qvPass, made.sentence
      doAssert "Set from this sweep" in sentenceOf(made), sentenceOf(made)
      doAssert summaryLine(t.totals) == "5 files, 4 passes, 1 fail, 0 not judged, 0 problems, " &
        "0 skipped, 1 with force not judged, 5 judged against their own recorded reference, not the " &
        "project's reference.", summaryLine(t.totals)
      for row in t.rows:
        if row.path != sgy:
          doAssert "reversed for the analysis, as you chose" in row.polarity, row.polarity
      # a setting changed after the run: the run shown says so, and the next run is judged with it
      let ran = configLines(vibQcConfig(st))
      let again = st.window(b11)
      p = st.plots[again].params
      p.qc.avgForcePct = 150
      st.change(again, p)
      doAssert configLines(vibQcConfig(st)) != ran, "the run shown does not say it is stale"
      st.close(again)
      let next = st.run(files)
      st.parity(files, next)
      doAssert next.totals.failed == 4 and next.totals.passed == 1, summaryLine(next.totals)
      st.shutdown()

  block unclearReversed:
    # a ground force reversed for the analysis whose relation to the reference is unclear (it is
    # noise) says it was reversed, in the window, the folder's row and its CSV
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      var s = SynthDat(samples: Samples, vibrator: 11, fileNumber: 7001)
      s.data[dcReference] = tone(Samples, 1)
      var x = 12345'u32
      for c in [dcMass, dcBaseplate]:
        s.data[c] = newSeq[int32](Samples)
        for v in s.data[c].mitems:
          x = x * 1103515245'u32 + 12345'u32
          v = int32(x shr 20) - 2048
      let noise = datFile(fx.dir / "sweeps", "noise.dat", s)
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.window(noise)
      var p = st.plots[w].params
      (p.roles.groundForcePolarity, p.harmonics) = (poReversed, 4) # (the limits: a profile)
      st.change(w, p)
      let line = st.plots[w].result.polarity.line
      doAssert "unclear" in line and "reversed for the analysis, as you chose" in line, line
      st.close(w)
      let files = @[listed(noise)]
      let t = st.run(files)
      doAssert rowOf(t, noise).polarity == line, rowOf(t, noise).polarity
      doAssert "reversed for the analysis, as you chose" in resultsCsv(t), resultsCsv(t)
      st.shutdown()

  block storedReferenceTop:
    # against a stored reference, a window takes the top the project keeps for it, whatever the
    # profile held when it was stored: 80 Hz in the profile, 90 Hz typed since on a converter's
    # window (which writes the project's tops, not the profile)
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let a11 = sweep(fx.dir / "sweeps", "a11.dat", 11, 7001, 1.0)
      let c = converterOf()
      createDir(fx.dir / "segy")
      let sgy = fx.dir / "segy" / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.window(a11)
      let r = st.chooseStored(fx.dir / "refs", st.plots[w].traces[
        st.plots[w].params.roles.reference], "sweep 11")
      var p = st.plots[w].params
      (p.harmonics, p.tops) = (4, p.tops.withTop(r, 80.0))
      st.change(w, p)
      doAssert st.vibTopKey(st.plots[w]) == r
      doAssert st.project.doc.vibProfile.referenceId == r and
        st.project.doc.vibProfile.topHz == 80, $st.project.doc.vibProfile.topHz
      st.close(w)
      let other = st.window(sgy)
      doAssert st.vibTopKey(st.plots[other]) == r
      p = st.plots[other].params
      p.tops = p.tops.withTop(r, 90.0)
      st.change(other, p)
      st.close(other)
      doAssert st.project.doc.vibProfile.topHz == 80 and
        topsOf(st.project.doc.vibTops).topOf(r) == 90
      doAssert vibQcConfig(st).ask.topHz == 90, $vibQcConfig(st).ask.topHz
      let files = @[listed(a11)]
      st.parity(files, st.run(files))
      st.shutdown()

  block judgeByLayout:
    # the ground force switch is the file layout's, as each window takes it: a converter's file
    # chosen "made" and a .dat chosen "in the record" are each judged so, whichever was set last
    # (the profile's), and the converter's made signal has its weights and its own 100 % force
    # even when the profile's switch is "in the record"
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let a11 = sweep(fx.dir / "sweeps", "a11.dat", 11, 7001, 1.0)
      let c = converterOf()
      let sgy = fx.dir / "sweeps" / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      let files = @[listed(a11), listed(sgy)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      proc judgeOn(st: var AppState; path: string; on: JudgeOn) =
        let w = st.window(path)
        var p = st.plots[w].params
        p.roles.judge = on
        if path == sgy:
          (p.reactionMassKg, p.baseplateMassKg, p.forceHundredWeighted) = (Wm, Wb, 1000.0)
        st.change(w, p)
        st.close(w)
      st.judgeOn(sgy, joWeighted)
      st.judgeOn(a11, joWeighted)
      st.judgeOn(a11, joRecorded)
      doAssert st.project.doc.vibProfile.judge == joRecorded
      let t = st.run(files)
      st.parity(files, t)
      doAssert "on GF from M and B" in rowOf(t, sgy).sentence, rowOf(t, sgy).sentence
      doAssert "from M and B" notin rowOf(t, a11).sentence, rowOf(t, a11).sentence
      # the converter's switch set last: the profile's is "made", the .dat's layout stays
      st.judgeOn(sgy, joRecorded)
      st.judgeOn(sgy, joWeighted)
      doAssert st.project.doc.vibProfile.judge == joWeighted
      let next = st.run(files)
      st.parity(files, next)
      doAssert "from M and B" notin rowOf(next, a11).sentence, rowOf(next, a11).sentence
      st.shutdown()

  block noChoiceIsRecorded:
    # a layout with no choice of its own judges the recorded ground force, as a window on it
    # does, whatever the profile's switch was set to last (the converter's, "made"): the .dat's
    # row equals its window and says nothing of a ground force made from M and B
    # Seen to fail with the profile's switch taken for such a layout: the .dat row was judged on
    # the made signal.
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let a11 = sweep(fx.dir / "sweeps", "a11.dat", 11, 7001, 1.0)
      let c = converterOf()
      let sgy = fx.dir / "sweeps" / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      let files = @[listed(a11), listed(sgy)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.window(sgy)
      var p = st.plots[w].params
      (p.reactionMassKg, p.baseplateMassKg, p.forceHundredWeighted) = (Wm, Wb, 1000.0)
      p.roles.judge = joWeighted
      st.change(w, p)
      st.close(w)
      doAssert st.project.doc.vibProfile.judge == joWeighted
      let t = st.run(files)
      st.parity(files, t)
      doAssert "on GF from M and B" in rowOf(t, sgy).sentence, rowOf(t, sgy).sentence
      doAssert "from M and B" notin rowOf(t, a11).sentence, rowOf(t, a11).sentence
      st.shutdown()

  block staleRun:
    # every setting a run is judged with marks the run shown stale when it changes, set or unset:
    # the polarity chosen for the layout, a file's open options, a top typed for a layout, even
    # where the configuration's lines do not show it
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let a11 = sweep(fx.dir / "sweeps", "a11.dat", 11, 7001, 1.0)
      let files = @[listed(a11)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckBrowse, paths: @[fx.dir / "sweeps"])
      doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 1)
      let w = st.window(a11)
      var p = st.plots[w].params
      p.harmonics = 4 # (the limits: a profile)
      st.change(w, p)
      type Ran = tuple[lines: seq[string]; key: FolderRunKey]
      proc ran(st: AppState): Ran =
        let c = vibQcConfig(st)
        (configLines(c), runKeyOf(c, folderChoices(st, files)))
      proc stale(st: AppState; r: Ran): bool =
        settingsChanged(r.lines, r.key, vibQcConfig(st), st.choicesAt(canonicalPaths(files)))
      var r = st.ran
      doAssert not st.stale(r), "a run is stale before anything changed"
      for (what, on) in [("reversed", poReversed), ("as recorded", poAsRecorded)]:
        p = st.plots[w].params
        p.roles.groundForcePolarity = on
        st.change(w, p)
        doAssert st.stale(r), "the ground force chosen " & what & " left the run current"
        r = st.ran
      st.close(w)
      # (a top typed on a converter's window is the project's alone: the profile's lines stay)
      let c = converterOf()
      let sgy = fx.dir / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      let other = st.window(sgy)
      let key = st.vibTopKey(st.plots[other])
      for (what, hz) in [("typed", 70.0), ("cleared", NaN)]:
        p = st.plots[other].params
        p.tops = p.tops.withTop(key, hz)
        st.change(other, p)
        doAssert st.stale(r), "a top " & what & " left the run current"
        r = st.ran
      st.close(other)
      for (what, us) in [("another interval", 2000.0), ("the default", 0.0)]:
        st.apply Command(kind: ckReopen, reopenPath: a11, reopenAll: true,
          openChoice: OpenChoice(signature: SignatureChoice(intervalUs: us)))
        doAssert st.settle(st.folderChoices(files)[0].intervalUs == us and
          st.jobs.active.len == 0), what
        doAssert st.stale(r), "a file reopened at " & what & " left the run current"
        r = st.ran
      # the same folder listed again (Include subfolders, Retry): its files are gone from the
      # list until the scan ends, so every path reads the default options meanwhile; the run
      # is not stale for that, and a run asked for in the meantime is refused
      # Seen to fail with the flag recomputed during the scan (the first assertion below).
      # (a file never reopened by itself takes the options given for every file of its kind,
      # and only while it is in the listing)
      let b12 = sweep(fx.dir / "sweeps", "b12.dat", 12, 7002, 1.0)
      st.apply Command(kind: ckBrowse, paths: @[fx.dir / "sweeps"])
      doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 2 and
        st.jobs.active.len == 0)
      st.apply Command(kind: ckReopen, reopenPath: a11, reopenAll: true,
        openChoice: OpenChoice(signature: SignatureChoice(intervalUs: 2000.0)))
      let others = @[listed(b12)]
      doAssert st.folderChoices(others)[0].intervalUs == 2000.0
      r = (configLines(vibQcConfig(st)), runKeyOf(vibQcConfig(st), st.folderChoices(others)))
      doAssert runRefusal(st).len == 0
      st.apply Command(kind: ckRetry)
      doAssert st.fileList.scanning
      let now = vibQcConfig(st)
      let during = st.choicesAt(canonicalPaths(others))
      doAssert settingsChanged(r.lines, r.key, now, during),
        "the listing scan did not hide the options (the test proves nothing)"
      doAssert not settingsChangedKept(true, false, r.lines, r.key, now, during),
        "a run was marked stale while its folder was listed again"
      doAssert runRefusal(st) == StillListing, runRefusal(st)
      doAssert st.settle(not st.fileList.scanning)
      doAssert not settingsChanged(r.lines, r.key, vibQcConfig(st),
        st.choicesAt(canonicalPaths(others))), "a run was stale after the listing ended"
      doAssert not settingsChangedKept(false, false, r.lines, r.key, now,
        st.choicesAt(canonicalPaths(others)))
      doAssert runRefusal(st).len == 0
      st.shutdown()

  block segyLimitsSaid:
    # the project's profile is the authority for the folder: a converter's SEG-Y row is judged
    # with its limits, and says so only when a window on that file would open with other ones
    # (the limits remembered for a SEG-Y window); a signature file's window opens with the
    # profile's, so its row never says it
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let a11 = sweep(fx.dir / "sweeps", "a11.dat", 11, 7001, 1.0)
      let c = converterOf()
      let sgy = fx.dir / "sweeps" / "converted.sgy"
      writeVibSegy(sgy, [c.reference, c.mass, c.plate, c.record], 1.0, [21'i16, 19, 18, 20])
      let files = @[listed(a11), listed(sgy)]
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", projectName: "Job")
      doAssert st.settle(st.inProject)
      let w = st.window(a11)
      var p = st.plots[w].params
      p.qc.avgPhaseDeg = 40
      st.change(w, p)
      st.close(w)
      var t = st.run(files)
      doAssert OwnLimitsNote notin rowOf(t, sgy).warnings, $rowOf(t, sgy).warnings
      var settings = st.settings
      settings.plotOptions.vibrator.qc.avgPhaseDeg = 3
      st.apply Command(kind: ckSettings, settings: settings)
      doAssert st.project.doc.vibProfile.limits.avgPhaseDeg == 40
      t = st.run(files)
      doAssert OwnLimitsNote in rowOf(t, sgy).warnings, $rowOf(t, sgy).warnings
      doAssert OwnLimitsNote notin rowOf(t, a11).warnings, $rowOf(t, a11).warnings
      doAssert OwnLimitsNote in warningsCell(rowOf(t, sgy))
      st.shutdown()

  block noProject:
    # without a project the window's settings are the window's alone: the folder QC is not
    # configured and says where to configure it, rather than judging with other settings
    withFixtures fx:
      let dir = fx.dir / "config"
      createDir(dir)
      let a11 = sweep(fx.dir / "sweeps", "a11.dat", 11, 7001, 1.0)
      var st = initAppState()
      st.keepSettingsIn(dir, loadSettings(dir / "settings.nif"))
      let w = st.window(a11)
      var p = st.plots[w].params
      p.qc.avgPhaseDeg = 4
      st.change(w, p)
      doAssert not vibQcConfig(st).configured
      st.shutdown()

when isMainModule:
  main()
  echo "tvibparity: ok"
