## A folder QC table counts every file under its own verdict, apart from
## problems and skips, sorts stably, and filters without dropping the
## profile's problems. A paired file keeps that verdict and names its
## partner. Header weights that differ from the job's are words; nothing
## is rescaled. The Results columns name the electronics number, vibrator number, time
## and the shot log's FFID and source point, and a shot log's row is never guessed.
## With the setup directions omitted, the sentence and CSV only carry the original verdict.
## With the polarity line not asked, a file whose ground force gave no measurement was told to
## assign the GF role it has.
## With the chooser always named, the force direction for a row without GF contains "choose".
## Sorting by bare verdict text fails "Sentence order ignores displayed words".
##
  ## Seen to fail: with the measure columns untitled, `textAndCsv` does not
  ## find "Average phase (°)". With the totals always saying "files" and
  ## "problems", `plurals` still finds "1 problems". With a problem row's
  ## sentence left empty, `problemSentence` does not find the reason. With
  ## Kind still the shared "vibrator .dat" prefix, `kindLabels` cannot tell
  ## a `.dat` from a `.vib`. With the empty-reference problem left as the
  ## archive sentence, `recordedReference` still finds that fault. With the FFID
  ## cell left empty, `shotLogMatch` finds no "7001"; with a row taken when none
  ## fits, `shotOf` indexes past the log.
  ## With either .vib check removed, `folderWeightFindings` finds weight words on a
  ## .dat with no header weights. With kilograms used for the job box's pounds,
  ## the warning on the unusable .vib and its partner quotes "18143.6948 kg".

import std/[assertions, math, options, os, strutils]
import parseSSDAT
import parseSSVIB
import viewSEG/core/[jobs, project, reportrun, settings, shotfollow, shotlog, signatures, sigjudge,
  sigtypes, state, sweepinfo, units, vibfolderconf, vibfolderjobs, vibfolderqc, vibjudge, vibprofile]
from viewSEG/core/vibdocs import folderSentence
import viewSEG/view/vibfolderwords
import utils/[fixtures, sigfiles, waiting]

const TriggerNs = 981_173_106_789_000_000'i64 ## 2001-02-03 04:05:06.789 UTC

func row(path: string; outcome: FolderOutcome; verdict: QcVerdict; kind = sgDat;
    pair = ""; sentence = ""; polarity = ""; problem = ""): FolderRow =
  FolderRow(path: path, kind: kind, pair: pair, outcome: outcome, verdict: verdict,
    sentence: sentence, polarity: polarity, problem: problem)

proc listed(path: string): FolderListed =
  var head: seq[byte] = @[]
  let size = readHead(path, head)
  let kind = if size >= 0: signatureKindOf(head) else: sgNone
  FolderListed(path: path, info: readSweepInfo(path, kind, size))

proc main*() =
  block totals:
    let rows = @[
      row("a.dat", foJudged, qvPass),
      row("b.dat", foJudged, qvFail),
      row("c.dat", foJudged, qvNotJudged),
      row("d.dat", foProblem, qvNotJudged, problem = "cannot be read"),
      row("e.dat", foSkipped, qvNotJudged, problem = "Cancelled."),
      row("f.vib", foJudged, qvFail, kind = sgVib, pair = "a.dat")]
    let t = totalsOf(rows)
    doAssert t.files == 6, $t.files
    doAssert t.passed == 1 and t.failed == 2 and t.notJudged == 1, $t
    doAssert t.problems == 1 and t.skipped == 1, $t

  block setupInReport:
    const verdict = "NOT JUDGED: no limit could be judged"
    let phase = @[FolderMeasure(limit: qlAvgPhase, measured: 1, bound: NaN),
      FolderMeasure(limit: qlAvgForce, measured: NaN, bound: 90)]
    let noForce = FolderRow(path: "a.sgy", verdict: qvNotJudged, outcome: foJudged,
      measures: phase, sentence: verdict, forceWhy: "the force limits are not judged: no 100 % force is " &
        "typed for a SEG-Y file's recorded ground force (the project's 100 % force is a " &
        "signature file's, in another unit)")
    let noMadeForce = FolderRow(path: "made.sgy", verdict: qvNotJudged, outcome: foJudged,
      measures: phase, sentence: verdict, forceWhy: "the force limits are not judged: no 100 % force is set " &
        "for the ground force made from mass and baseplate",
      polarity: "Ground force as recorded")
    var madeAlone = noMadeForce # GF has no role: no polarity line, and no choice to make
    madeAlone.polarity = ""
    doAssert "Set the made ground force's 100 % force" in sentenceOf(madeAlone) and
      "choose" notin sentenceOf(madeAlone), sentenceOf(madeAlone)
    let noRef = FolderRow(path: "b.sgy", outcome: foProblem,
      problem: "no Ref: give the trace that holds the recorded reference that role")
    let noLimits = FolderRow(path: "c.dat", outcome: foJudged, verdict: qvNotJudged,
      sentence: verdict, measures: @[FolderMeasure(limit: qlAvgPhase, bound: NaN)])
    let complete = FolderRow(path: "d.vib", outcome: foJudged, verdict: qvPass,
      sentence: "PASS")
    for (row, words) in [(noForce, "Set from this sweep"),
        (noMadeForce, "Made from mass and baseplate"), (noRef, "Reference archive"),
        (noLimits, "Limits..."), (complete, "PASS")]:
      let table = FolderTable(rows: @[row])
      doAssert words in sentenceOf(row), sentenceOf(row)
      doAssert words in resultsCsv(table), resultsCsv(table)
    doAssert "assign Ref in Roles" in sentenceOf(noRef), sentenceOf(noRef)
    var fixedRoles = noRef
    fixedRoles.kind = sgVib
    doAssert "Roles" notin sentenceOf(fixedRoles), sentenceOf(fixedRoles)
    var noMeasurements = noForce
    noMeasurements.sentence = "NOT JUDGED: no window of the sweep's flat part has a measurement"
    doAssert "assign GF in Roles" in sentenceOf(noMeasurements), sentenceOf(noMeasurements)
    noMeasurements.polarity = "Ground force against the reference: unclear"
    doAssert sentenceOf(noMeasurements) == noMeasurements.sentence, sentenceOf(noMeasurements)
    var enabledLimit = noLimits
    enabledLimit.measures = @[FolderMeasure(limit: qlAvgPhase, bound: 5)]
    doAssert sentenceOf(enabledLimit) == verdict, sentenceOf(enabledLimit)
    doAssert sentenceOf(complete) == "PASS"

  block stable:
    var table = FolderTable(rows: @[
      row("b.dat", foJudged, qvFail, sentence = "FAIL"),
      row("a.dat", foJudged, qvFail, sentence = "FAIL"),
      row("c.dat", foJudged, qvPass, sentence = "PASS")])
    let sorted = sortedBy(table, [fcVerdict, fcPath], folderSentence)
    doAssert sorted.rows[0].path == "a.dat", sorted.rows[0].path
    doAssert sorted.rows[1].path == "b.dat", sorted.rows[1].path
    doAssert sorted.rows[2].path == "c.dat", sorted.rows[2].path
    let same = sortedBy(table, [], folderSentence)
    doAssert same.rows[0].path == "b.dat"

  block sortDisplayedSentence:
    let table = FolderTable(rows: @[
      FolderRow(path: "a.dat", outcome: foJudged, sentence: "PASS",
        forceWhy: "the force limits are not judged: no drive level is set",
        measures: @[FolderMeasure(limit: qlAvgPhase, measured: 1, bound: 5)]),
      FolderRow(path: "b.dat", outcome: foProblem, problem: "Trace header is incomplete"),
      FolderRow(path: "c.dat", outcome: foJudged, sentence: "PASS")])
    let sorted = sortedBy(table, [fcSentence], folderSentence)
    doAssert sorted.rows[0].path == "c.dat" and sorted.rows[1].path == "a.dat" and
      sorted.rows[2].path == "b.dat", "Sentence order ignores displayed words"

  block filterKeepsProblems:
    var table = FolderTable(problems: @["No 100 % force: the force limits are not judged."],
      rows: @[row("keep.dat", foJudged, qvPass, sentence = "PASS"),
        row("drop.dat", foJudged, qvFail, sentence = "FAIL")])
    let kept = filtered(table, "keep", folderSentence)
    doAssert kept.rows.len == 1 and kept.rows[0].path == "keep.dat"
    doAssert kept.totals.passed == 1 and kept.totals.files == 1
    doAssert kept.problems == table.problems
    let all = filtered(table, "", folderSentence)
    doAssert all.rows.len == 2 and all.totals.files == 2

  block weightsAreWords:
    let header = VibWeights(holdDownLb: 40000, baseplateLb: 6000, massLb: 4000)
    let sameKg = 40000.0 * KgPerLb
    doAssert weightFindings(header, sameKg, 6000.0 * KgPerLb, 4000.0 * KgPerLb,
      usMetric).len == 0
    let found = weightFindings(header, 10000, NaN, NaN, usMetric)
    doAssert found.len == 1, $found
    doAssert "differ" in found[0] and "hold-down" in found[0], found[0]
    doAssert "Nothing is corrected or rescaled" in found[0], found[0]
    doAssert weightFindings(VibWeights(), NaN, 10000, 10000, usMetric).len == 0

  block mismatchUsesJobBoxUnit:
    ## Seen to fail when mismatch words quote the job weight in kg in a pounds run.
    let header = VibWeights(holdDownLb: 40000)
    let found = weightFindings(header, 10000, NaN, NaN, usImperial)
    doAssert found.len == 1, $found
    doAssert "the job's 22046.2 lb" in found[0], found[0]

  block unusableHoldDownIsFinding:
    ## With a hold-down job weight typed, an unusable header hold-down weight
    ## (NaN, infinite, above 1,000,000 lb) is a finding. Seen to fail when
    ## the finding was removed: NaN and infinity went unreported, while
    ## 2,000,000 lb produced the generic mismatch.
    let jobKg = 10000.0
    let words = "hold-down weight unavailable (job: " & sensible(jobKg) & " kg)"
    for bad in [NaN, Inf, -Inf, 2_000_000.0]:
      let header = VibWeights(holdDownLb: bad, baseplateLb: 6000, massLb: 4000)
      doAssert weightFindings(header, jobKg, NaN, NaN, usMetric) == @[words], $bad
    let allNan = weightFindings(VibWeights(), jobKg, NaN, NaN, usMetric)
    doAssert allNan == @[words], $allNan
    let usable = VibWeights(holdDownLb: 40000, baseplateLb: 6000, massLb: 4000)
    doAssert weightFindings(usable, 40000.0 * KgPerLb, NaN, NaN, usMetric).len == 0
    doAssert weightFindings(VibWeights(holdDownLb: NaN), NaN, NaN, NaN, usMetric).len == 0

  block folderWeightFindings:
    withFixtures fx:
      let dir = fx.dir / "sweeps"
      let matched = datFile(dir, "matched.dat", SynthDat(samples: 600,
        trigger: DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5, second: 6,
          nanosecond: 500_000_000)))
      let vib = vibFile(dir, "0001.VIB")
      let standalone = datFile(dir, "standalone.dat", SynthDat(samples: 600,
        trigger: DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 6, second: 6)))
      let lost = datFile(dir, "lost.dat", SynthDat(samples: 600,
        trigger: DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 7, second: 6)))
      let inherits = datFile(dir, "inherits.dat", SynthDat(samples: 600,
        trigger: DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 8, second: 6,
          nanosecond: 500_000_000)))
      var unusable = SynthVib(start: VibTime(year: 2001, month: 2, day: 3,
        hour: 4, minute: 8, second: 6))
      unusable.header.holdDownLb = NaN
      let badVib = vibFile(dir, "0002.VIB", unusable)
      let files = @[listed(standalone), listed(matched), listed(vib), listed(lost),
        listed(inherits), listed(badVib)]
      removeFile(lost) # A listed .dat can disappear before a worker opens it.

      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job")
      doAssert st.settle(st.inProject), "the project did not open"
      st.apply Command(kind: ckVibProfile, vibProfile: VibQcProfile())
      var settings = st.settings
      settings.units = usImperial
      st.apply Command(kind: ckSettings, settings: settings)
      st.apply Command(kind: ckVibWeights, vibWeights: VibJobWeights(
        holdDownKg: storeMass(40000, usImperial)))
      let config = vibQcConfig(st)
      doAssert st.vibratorRunWhy(config) == "", st.vibratorRunWhy(config)
      let sink = st.judgeFiles(config, files, FolderChoice(folder: dir))
      doAssert st.settle(st.folderRun(frVibrator).stage == rsDone), $st.folderRun(frVibrator)

      let finding = @["hold-down weight unavailable (job: 40000 lb)"]
      let expectations = [(standalone, foJudged, "", @[]), (matched, foJudged, vib, @[]),
        (vib, foJudged, matched, @[]), (lost, foProblem, "", @[]),
        (inherits, foJudged, badVib, finding), (badVib, foJudged, inherits, finding)]
      doAssert sink.result.rows.len == expectations.len, $sink.result.totals
      var wrongWords: seq[string] = @[]
      for i, (path, outcome, partner, words) in expectations:
        let row = sink.result.rows[i]
        doAssert row.path == path and row.outcome == outcome and row.pair == partner, $row
        if row.weightWords != words:
          wrongWords.add path.extractFilename & " expected " & $words & ", got " & $row.weightWords
      doAssert wrongWords.len == 0, wrongWords.join("\n")

  block pairKeepsOwnVerdict:
    ## A paired `.vib` that fails keeps that verdict, sentence and measures,
    ## and is counted as a failure. Pairing only adds the partner's name.
    ## Seen to fail when the `.vib` was marked contributed and its fail vanished.
    var rows = @[
      row("a.dat", foJudged, qvPass, sentence = "PASS"),
      row("a.vib", foJudged, qvFail, kind = sgVib, pair = "a.dat", polarity = "opposite",
        sentence = "FAIL: peak force")]
    rows[0].pair = "a.vib"
    rows[1].warnings = @["Sweep fit: too few crossings"]
    rows[1].measures = @[FolderMeasure(limit: qlPeakForce, measured: 400.0, bound: 10.0,
      status: qsFail)]
    attachPairs(rows)
    doAssert rows[1].outcome == foJudged, $rows[1].outcome
    doAssert rows[1].verdict == qvFail and rows[1].sentence == "FAIL: peak force"
    doAssert rows[1].measures.len == 1
    doAssert rows[0].outcome == foJudged and rows[0].verdict == qvPass
    doAssert rows[0].extraPolarity == "opposite", rows[0].extraPolarity
    doAssert rows[0].extraWarnings == @["Sweep fit: too few crossings"]
    var vibNamed = false
    var datNamed = false
    for w in rows[1].warnings:
      if w == "Paired with a.dat": vibNamed = true
    for w in rows[0].warnings:
      if w == "Paired with a.vib": datNamed = true
    doAssert vibNamed, $rows[1].warnings
    doAssert datNamed, $rows[0].warnings
    let t = totalsOf(rows)
    doAssert t.passed == 1 and t.failed == 1, $t
    doAssert t.notJudged == 0 and t.problems == 0
    let text = resultsText(FolderTable(rows: rows))
    doAssert "Paired with a.dat" in text and "Paired with a.vib" in text, text
    doAssert "contributed" notin text

  block pairProblemKeepsVerdict:
    ## A problem or a skipped partner does not take the other file's verdict.
    var rows = @[
      row("bad.dat", foProblem, qvNotJudged, pair = "ok.vib", problem = "cannot be read"),
      row("ok.vib", foJudged, qvPass, kind = sgVib, pair = "bad.dat", sentence = "PASS"),
      row("skip.dat", foSkipped, qvNotJudged, pair = "late.vib", problem = "Cancelled."),
      row("late.vib", foJudged, qvFail, kind = sgVib, pair = "skip.dat", sentence = "FAIL")]
    attachPairs(rows)
    doAssert rows[0].outcome == foProblem and rows[0].problem == "cannot be read"
    doAssert rows[1].outcome == foJudged and rows[1].verdict == qvPass
    doAssert rows[1].sentence == "PASS"
    doAssert rows[2].outcome == foSkipped
    doAssert rows[3].outcome == foJudged and rows[3].verdict == qvFail
    doAssert rows[3].sentence == "FAIL"

  block plurals:
    let one = summaryLine(FolderTotals(files: 1, passed: 1, failed: 1,
      notJudged: 1, problems: 1, skipped: 1))
    doAssert "1 file," in one, one
    doAssert "1 pass," in one, one
    doAssert "1 fail," in one, one
    doAssert "1 problem," in one, one
    doAssert "1 skipped" in one, one
    doAssert "1 files" notin one and "1 problems" notin one, one
    let many = summaryLine(FolderTotals(files: 2, passed: 0, failed: 2,
      problems: 2, skipped: 2))
    doAssert "2 files," in many and "0 passes," in many, many
    doAssert "2 fails," in many and "2 problems," in many, many
    doAssert "2 skipped" in many, many

  block problemSentence:
    let bad = row("corrupt.dat", foProblem, qvNotJudged, problem = "it cannot be read")
    doAssert rowCells(bad)[10] == "it cannot be read", rowCells(bad)[10]
    let judged = row("good.dat", foJudged, qvPass, sentence = "PASS: within limits")
    doAssert rowCells(judged)[10] == "PASS: within limits", rowCells(judged)[10]

  block kindLabels:
    let dat = row("a.dat", foJudged, qvPass, kind = sgDat, sentence = "PASS")
    let vib = row("a.vib", foJudged, qvFail, kind = sgVib, sentence = "FAIL")
    doAssert rowCells(dat)[7] != rowCells(vib)[7], rowCells(dat)[7] & " / " & rowCells(vib)[7]
    doAssert ".dat" in rowCells(dat)[7] and "vibrator" notin rowCells(dat)[7], rowCells(dat)[7]
    doAssert ".vib" in rowCells(vib)[7] and rowCells(vib)[7] != "vibrator", rowCells(vib)[7]

  block recordedReference:
    var table = FolderTable(problems: @[
      "The project's reference is not in the archive.",
      "The project's reference \"pilot\" is not in the archive."],
      rows: @[row("a.dat", foJudged, qvPass, sentence = "PASS")])
    table.totals = totalsOf(table.rows)
    let text = resultsText(table)
    doAssert "Measured against each file's recorded reference." in text, text
    doAssert "The project's reference is not in the archive." notin text, text
    doAssert "The project's reference \"pilot\" is not in the archive." in text, text
    let csv = resultsCsv(table)
    doAssert RecordedReference in csv, csv
    doAssert "pilot" in csv and ArchiveMissing notin csv, csv

  block textAndCsv:
    var measured = FolderRow(path: "/tmp/one.dat", kind: sgDat, outcome: foJudged,
      verdict: qvFail, sentence: "FAIL: peak phase", problem: "a, \"quote\"")
    measured.measures = @[FolderMeasure(limit: qlPeakPhase, measured: 12.0, bound: 10.0,
      status: qsFail)]
    var table = FolderTable(problems: @["No 100 % force: the force limits are not judged."],
      rows: @[measured], weightWords: @["two sets"])
    table.totals = totalsOf(table.rows)
    let text = resultsText(table)
    doAssert text.countLines >= 4, $text.countLines
    doAssert "No 100 % force" in text
    doAssert "Average phase (°)" in text and "one.dat" in text
    doAssert "Peak phase (°)" in text and "Average distortion (%)" in text
    doAssert "Peak distortion (%)" in text and "Average force (% of target)" in text
    doAssert "Peak force (% of 100 %)" in text
    doAssert "Average phase (°)" in resultsCsv(table)
    doAssert "1 file, 0 passes, 1 fail" in text
    doAssert "two sets" in text
    let csv = resultsCsv(table)
    doAssert "\"a, \"\"quote\"\"\"" in csv, csv
    doAssert "No 100 % force" in csv

  block identityColumns:
    ## The columns after File: electronics number, vibrator number, time, then the
    ## shot log's FFID, source line and source point; File is the name only.
    doAssert headers()[0 .. 6] == @[ColFile, ColController, ColVibrator, ColTime, ColFfid,
      ColSourceLine, ColSourcePoint], $headers()
    doAssert headers()[7 .. 10] == @[ColKind, ColPair, ColVerdict, ColSentence]
    let info = SweepInfo(kind: sgDat, controller: 4321, vibrator: 12, triggerNs: TriggerNs,
      fileNumber: 7001, line: 100, station: 1010)
    let r = stamped(row("/some/dir/a.dat", foJudged, qvPass), info, SweepInfo(), "")
    let cells = rowCells(r)
    doAssert cells[0] == "a.dat", cells[0]
    doAssert cells[1] == "4321" and cells[2] == "12", $cells
    doAssert cells[3] == "2001-02-03 04:05:06.789", cells[3]
    doAssert cells[4].len == 0 and cells[5].len == 0 and cells[6].len == 0, $cells
    let missing = rowCells(row("b.dat", foProblem, qvNotJudged))
    doAssert missing[1].len == 0 and missing[2].len == 0 and missing[3].len == 0, $missing

  block vibTakesItsPartner:
    ## A `.vib` has neither serial nor vibrator: the `.dat` of its sweep gives them, and
    ## the time and the query come from it too.
    let vib = SweepInfo(kind: sgVib, triggerNs: TriggerNs - 2_000_000_000, timeIsStart: true)
    let dat = SweepInfo(kind: sgDat, controller: 99, vibrator: 7, triggerNs: TriggerNs,
      fileNumber: 7001)
    let paired = stamped(row("a.vib", foJudged, qvPass, kind = sgVib), vib, dat, "a.dat")
    doAssert paired.controller == 99 and paired.vibrator == 7
    doAssert paired.triggerNs == TriggerNs and not paired.timeIsStart
    doAssert paired.query.fileNumber == some(7001'i64)
    let lone = stamped(row("c.vib", foJudged, qvPass, kind = sgVib), vib, SweepInfo(), "")
    doAssert lone.controller == 0 and lone.triggerNs == vib.triggerNs and lone.timeIsStart
    doAssert rowCells(lone)[3].startsWith("began "), rowCells(lone)[3]

  block shotLogMatch:
    ## The row of the shot log found for the sweep: its FFID, line and point as the log has
    ## them; none when the log has no such shot, and never a guess.
    let view = ShotView(rows: @[
      Shot(fileNumber: some(7001'i64), sourceLine: 100.0, shotPoint: 1010.0,
        timeUtcUs: some(TriggerNs div 1000)),
      Shot(fileNumber: some(7002'i64), sourceLine: 100.0, shotPoint: 1011.5,
        timeUtcUs: some(TriggerNs div 1000 + 20_000_000))])
    let ix = buildShotIndex(view)
    let info = SweepInfo(kind: sgDat, controller: 1, vibrator: 2, triggerNs: TriggerNs,
      fileNumber: 7001, line: 100, station: 1010)
    let hit = stamped(row("a.dat", foJudged, qvPass), info, SweepInfo(), "")
    let found = shotOf(hit.query, ix, view)
    doAssert found.found and found.ffid == "7001", $found
    doAssert found.line == "100" and found.point == "1010", $found
    var second = info
    second.triggerNs = TriggerNs + 20_000_000_000
    second.fileNumber = 7002
    second.station = 1011
    let other = shotOf(stamped(hit, second, SweepInfo(), "").query, ix, view)
    doAssert other.found and other.ffid == "7002" and other.point == "1011.5", $other
    var elsewhere = info
    elsewhere.triggerNs = TriggerNs + 3_600_000_000_000
    elsewhere.fileNumber = 9999
    elsewhere.station = 5000
    let none = shotOf(stamped(hit, elsewhere, SweepInfo(), "").query, ix, view)
    doAssert not none.found and none.ffid.len == 0 and none.point.len == 0, $none
    var shown = hit
    shown.shot = found
    let cells = rowCells(shown)
    doAssert cells[4] == "7001" and cells[5] == "100" and cells[6] == "1010", $cells
    doAssert "7001" in resultsText(FolderTable(rows: @[shown]))
    doAssert "7001" in resultsCsv(FolderTable(rows: @[shown]))

  block identityFromTheDat:
    ## A `.vib`'s controller is its paired `.dat`'s serial; the number of a folder above it
    ## (a year, a day) is none and nothing is said of it. Through the real folder job.
    ## Seen to fail with the folder's number taken as the `.vib`'s controller: a warning
    ## named "The folder's number 2026", and the lone `.vib`'s row showed 2026.
    withFixtures fx:
      let jobs = initJobs()
      for i, under in ["2026/1207", "2026/1207/4321", "2026/4321"]:
        let dir = fx.dir / $i / under
        let dat = datFile(dir, "a.dat", SynthDat(samples: 600, serial: 4321,
          trigger: DatTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5, second: 6,
          nanosecond: 500_000_000)))
        let vib = vibFile(dir, "0001.VIB")
        let lone = vibFile(dir, "0002.VIB", SynthVib(start: VibTime(year: 2001, month: 2, day: 3,
          hour: 4, minute: 9, second: 0)))
        let files = @[listed(dat), listed(vib), listed(lone)]
        let sink = FolderQcSink()
        let id = jobs.submit(folderQcSpec(files), folderQcWork(applied(profileOf(QcLimits(),
          500.0, 5, asB, ForceScale(), NaN, NaN, "", NaN), []), VibJobWeights(), files,
          addr sink[], usMetric))
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
        doAssert jobs.info(id).get.state == jsDone, jobs.info(id).get.error
        var seen = 0
        for r in sink.result.rows:
          for w in r.warnings:
            doAssert "folder's number" notin w, under & ": " & w
          if r.path == vib:
            inc seen
            doAssert r.pair == dat and r.controller == 4321, under & ": " & $r.controller
          elif r.path == lone:
            inc seen
            doAssert r.controller == 0, under & ": " & $r.controller
        doAssert seen == 2, under & ": " & $sink.result.rows.len

  block same_sweep_limit_is_named:
    ## Seen to fail: the same-sweep suffix removed from profileLines, so only the six limits.
    let lines = profileLines(VibQcProfile())
    doAssert lines.len >= 2 and "same sweep 1%" in lines[1], lines[1]
    ## Seen to fail: the delay limit left out of the profile line, so only the six limits.
    doAssert "delay 0 samples" in lines[1], lines[1]

  echo "tvibfolderqc: ok"

when isMainModule:
  main()
