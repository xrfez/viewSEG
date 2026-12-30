## The command that cuts the shown continuous recording at the shots of the
## shot table: refused with no file or no shots in the table (and says which is
## missing), and with both it starts the cut job, writes the new file, logs the
## job's result sentences and keeps the outcome line and the file's path.
##
## Without the command's SEG-Y start check the answer allowed -4000.5 and queued a job.
## Seen to fail: with the command doing nothing, "the cut wrote no file". With
## the refusal not naming what is missing, "the refusal does not say what is
## missing". With the result's sentences not logged, "the result is not in the
## log". With the outcome line not kept, "the outcome line was not kept". With a
## wide-gap file read as continuous, the command wrote it ("the cut wrote no file"
## was the passing line, and the file existed). With the command leaving the options'
## `treatKind` empty, "the chosen kind was not used". With the refusal of a slice
## while the shot table holds no shot left out (`cutProblem`), the command read the
## missing table and the test crashed (SIGSEGV in `cutGatherCmd`). With the
## slice using Output's unused-template sentence, a failed template said the
## viewSEG default text header was written. Without writing the survey positions
## card after close, "joined-slice: wrong survey positions card". With the command not
## handing the units in force to the job, "the survey's unit did not reach the slice: 1".

import std/[assertions, importutils, json, options, os, sequtils, sets, strutils]
import parseSEG
import parseSEG/model/traceindex
import viewSEG/core/[agentask, cutgather, jobs, join, outputtext, recordingkind, session, shotlog]
import viewSEG/core/app/surveystate
import viewSEG/core/state {.all.}
import viewSEG/remote/tools
import utils/waiting

const
  BaseUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
  SegLen = 3000

proc said(st: AppState; text: string): bool =
  for e in st.log:
    if text in e.text: return true
  false

proc makeRecording(path: string) =
  ## Two components, two source traces each of 3000 samples at 2 ms, the
  ## second following the first. Each component has its own trace code: SEG-Y keeps no line
  ## or station, and an uncoded channel that changes reads as a shot gather.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for seg in 0 .. 1:
    for comp in 0 .. 1:
      var samples = newSeq[float32](SegLen)
      for j in 0 ..< SegLen: samples[j] = float32(100_000 * comp + seg * SegLen + j)
      var k = initTraceKeys()
      k.status = tsLive
      k.record = float64(seg + 1)
      k.channel = float64(comp + 11)
      k.traceCode = [12'i16, 14][comp]
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000) + float64(seg * SegLen) * 0.002
      k.rcvLine = 1
      k.rcvPoint = 7
      w.writeTrace(k, samples)
  discard w.close()

proc makeFile(path: string; rows: openArray[tuple[rcv, first, n: int; source: float64]]) =
  ## A trace per row: its receiver, first sample, length and source point (NaN: none).
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for r in rows:
    var k = initTraceKeys()
    k.status = tsLive
    k.record = 1
    k.channel = float64(r.rcv + 1)
    k.intervalUs = 2000
    k.t0Ms = 0
    k.time = float64(BaseUs div 1_000_000) + float64(r.first) * 0.002
    k.rcvLine = 1
    k.rcvPoint = float64(r.rcv + 1)
    k.srcPoint = r.source
    var samples = newSeq[float32](r.n)
    for j in 0 ..< r.n: samples[j] = float32(r.first + j)
    w.writeTrace(k, samples)
  discard w.close()

proc makeGather(path: string; rows: openArray[tuple[rcv, first: int]]) =
  ## SEG-D (SEG-Y has no receiver line): a trace per row of 2000 samples, one record each.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 2000))
  for i, r in rows:
    var k = initTraceKeys()
    k.status = tsLive
    k.record = float64(i + 1)
    k.channel = 1
    k.intervalUs = 2000
    k.t0Ms = 0
    k.time = float64(BaseUs div 1_000_000) + float64(r.first) * 0.002
    k.rcvLine = 1
    k.rcvPoint = float64(r.rcv + 1)
    var samples = newSeq[float32](2000)
    for j in 0 ..< 2000: samples[j] = float32(r.first + j)
    w.writeTrace(k, samples)
  discard w.close()

proc writeLog(path: string): ShotLogMap =
  ## Three timed shots, one row without a time.
  var text = ""
  for (file, offsetUs) in [(101, 1_000_000'i64), (102, 2_000_000), (103, 4_000_000)]:
    text.add $file & "," & $(BaseUs + offsetUs) & "\n"
  text.add "104,\n"
  writeFile(path, text)
  result = initShotLogMap()
  result.hasHeader = false
  result.roles = @[crFileNumber, crTime]
  result.dateTimePattern = EpochMicros

proc start(dir: string): AppState =
  result = initAppState()
  var settings = result.settings
  settings.files.prepareNext = false
  result.apply Command(kind: ckSettings, settings: settings)

proc main*() =
  let dir = getTempDir() / ("viewseg-cutcmd-" & $getCurrentProcessId())
  removeDir(dir)
  createDir(dir)
  defer: removeDir(dir)
  createDir(dir / "in")
  createDir(dir / "out")
  let rec = dir / "in" / "rec.sgy"
  makeRecording(rec)
  let logPath = dir / "shots.csv"
  let map = writeLog(logPath)
  let opts = initCutOptions(1000.0, 0.0)

  block refused_without_file_or_log:
    var st = start(dir)
    let dest = dir / "none.sgd"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert not st.cutRunning and not fileExists(dest)
    doAssert st.said(CutNeedBoth), "the refusal does not say what is missing"
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the recording was not shown"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert st.said(CutNeedLog), "the refusal does not say what is missing"
    doAssert not st.cutRunning and not fileExists(dest)
    doAssert st.cutProblem == CutNeedLog
    discard st.shutdown()

  block refused_without_file:
    var st = start(dir)
    st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
      "the log was not read"
    let dest = dir / "nofile.sgd"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert st.said(CutNeedFile), "the refusal does not say what is missing"
    doAssert not st.cutRunning and not fileExists(dest)
    discard st.shutdown()

  block cut_writes_the_file:
    var st = start(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the recording was not shown"
    st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
      "the log was not read"
    doAssert st.cutProblem == "", st.cutProblem
    let dest = dir / "out" / "rec_slice.sgd"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert st.cutRunning, "the cut did not start"
    doAssert st.cutProblem == CutRunning
    doAssert st.settle(not st.cutRunning and st.cutOutcome.len > 0), "the cut did not finish"
    doAssert fileExists(dest), "the cut wrote no file: " & st.cutOutcome
    doAssert st.cutWritten == dest.canonical, st.cutWritten
    doAssert st.said("Sliced 3 shots"), "the result is not in the log"
    doAssert "Written to rec_slice.sgd" in st.cutOutcome, "the outcome line was not kept: " &
      st.cutOutcome
    var f = openSeismic(dest, keys = true)
    doAssert f.len == 6, "records of two components for three shots: " & $f.len
    f.close()
    # A second cut to the same name is refused by the job, and said.
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert st.settle(not st.cutRunning and st.cutOutcome.startsWith("The slice failed")),
      "the refusal of a name in use was not said: " & st.cutOutcome
    doAssert st.cutWritten.len == 0
    let beforeShot = dir / "out" / "before-shot.sgd"
    st.agentLevel = alWrite
    var applied = false
    let answer = st.runCommand(Frontend(), $(%*{"kind": "slice by shot log", "cutDest": beforeShot,
      "cutOptions": {"recordMs": 1000, "startMs": -1200.5}}), applied)
    let ask = parseJson(parseJson(answer)["content"][0]["text"].getStr)
    doAssert not applied and ask{"status"}.getStr == "asked", answer
    doAssert st.answer(ask["ask"].getStr, aaRun) == ""
    st.takeAsks()
    doAssert st.settle(not st.cutRunning and fileExists(beforeShot)), st.cutOutcome
    var early = openSeismic(beforeShot, keys = true)
    doAssert early.len == 4, "a shot whose record starts before the file was kept"
    doAssert early.traceKeys(0).firstSampleUs == some(BaseUs + 799_500),
      "the fractional start did not reach the SEG-D clock"
    let samples = early.readTraces(0..0)
    early.close()
    doAssert samples.shape[1] == 500 and samples[0, 0] == 400 and samples[0, 499] == 899,
      "the record ending before the shot did not keep the requested samples"
    let rounded = dir / "out" / "rounded.sgy"
    let reply = st.runCommand(Frontend(), $(%*{"kind": "slice by shot log", "cutDest": rounded,
      "cutOptions": {"standard": "csSegy", "recordMs": 1000, "startMs": -4000.5}}), applied)
    let refusal = parseJson(parseJson(reply)["content"][0]["text"].getStr)
    doAssert refusal{"ignored"}.getBool and not st.cutRunning, "accepted -4000.5: " & reply
    doAssert "A SEG-Y header cannot state a start of -4000.5 ms; the nearest it can is -4001 ms." in
      $refusal["messages"], reply
    discard st.shutdown()

  block slice_position_card:
    var st = start(dir)
    defer: discard st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
    var segy = opts
    segy.standard = csSegy

    proc checkSlice(positions: bool; name: string) =
      let dest = dir / "out" / (name & ".sgy")
      st.apply Command(kind: ckCutGather, cutOptions: segy, cutDest: dest)
      doAssert st.settle(not st.cutRunning and st.cutOutcome.len > 0)
      doAssert fileExists(dest), st.cutOutcome
      var result = openSeismic(dest, keys = true)
      defer: result.close()
      if positions: doAssert result.traceKeys(0).rcvX == 123.0
      doAssert ("POSITIONS: from the project's survey" in result.textHeader) == positions,
        name & ": wrong survey positions card"
      if positions:
        # The card is numbered and styled as the cards before it, and nothing follows it.
        let cards = result.textHeader.split('\n')
        let at = cards.mapIt("POSITIONS:" in it).find(true)
        # The fixture's slice writes cards 1 and 2, then SHOT LOG as card 3: POSITIONS is C 4.
        doAssert at == 3, name & ": the card is not C 4: " & $(at + 1)
        doAssert "SHOT LOG" in cards[2], name & ": C 3 is not the shot log: " & cards[2]
        doAssert cards[at] == alignLeft(cardPrefix(at + 1) & SurveyPositionsText, MaxTextLine),
          name & ": the card's number or style: " & cards[at]
        doAssert cards[at - 1].startsWith(cardPrefix(at)), name & ": the card before it"
        doAssert cards[at + 1].strip == cardPrefix(at + 2).strip, name & ": a card follows it: " &
            cards[at + 1]

    let file = st.sessions[0].filePtr
    file[].ensureKeys()
    # Keep the receiver identities fixed while their coordinates change.
    for t in 0..<file[].len:
      file[].mindex.keys[t].rcvLine = 1.0
      file[].mindex.keys[t].rcvPoint = 7.0
    checkSlice(false, "unjoined-slice")
    file[].mindex.keys[2].rcvX = 123.0
    file[].mindex.keys[2].rcvY = 456.0
    file[].mindex.markJoined(2, {jgReceiverXy})
    checkSlice(false, "later-segment-only")
    file[].mindex.keys[0].rcvX = 123.0
    file[].mindex.keys[0].rcvY = 456.0
    file[].mindex.markJoined(0, {jgReceiverXy})
    checkSlice(true, "joined-slice")
    # The command hands the units in force to the job: the recording says metres.
    proc unitOf(name: string): int =
      let bytes = readFile(dir / "out" / (name & ".sgy"))
      result = ord(bytes[3254]) * 256 + ord(bytes[3255])
    doAssert unitOf("joined-slice") == 1, "no unit is in force: " & $unitOf("joined-slice")
    privateAccess(AppState)
    st.survey.setMapUnits(JoinUnits(survey: suUsFeet, fileFromHeaders: true))
    checkSlice(true, "survey-in-feet")
    doAssert unitOf("survey-in-feet") == 0,
      "the survey's unit did not reach the slice: " & $unitOf("survey-in-feet")
    doAssert st.said("(recording in metres, survey positions in US survey feet)"),
      "the units are not in the log"
    doAssert not st.said("Keep the file's own positions"), "a slice has no such choice"
    st.survey.setMapUnits(JoinUnits(survey: suUsFeet, file: suUsFeet))
    checkSlice(true, "said-feet")
    doAssert unitOf("said-feet") == 2,
      "the unit said for the seismic files did not reach the slice: " & $unitOf("said-feet")

  block refused_when_not_continuous:
    # a shot gather (four receivers, one trace each) and a time-sliced receiver
    # gather (one receiver, a trace every 0.5 s of 4 s)
    let shotRecord = dir / "in" / "record.sgd"
    makeGather(shotRecord, [(0, 0), (1, 0), (2, 0), (3, 0)])
    let sliced = dir / "in" / "sliced.sgd"
    makeGather(sliced, [(0, 0), (0, 250), (0, 500), (0, 750)])
    for (path, words) in [(shotRecord, "This file is a shot gather"),
        (sliced, "This file is a time-sliced receiver gather, not a continuous one. Trace 2")]:
      var st = start(dir)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
        "the file was not shown"
      st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
        "the log was not read"
      # what the dialog is told: the file is read as a recording by a job
      st.watchRecording(true)
      doAssert st.settle(st.recordingFacts.ready), "the recording was not described"
      doAssert cutRefusal(st.recordingFacts).startsWith(words), cutRefusal(st.recordingFacts)
      let dest = dir / "out" / (extractFilename(path) & ".sgd")
      st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
      doAssert st.settle(not st.cutRunning and st.cutOutcome.len > 0),
        "the cut did not end"
      doAssert st.cutOutcome.startsWith("The slice failed: " & words), st.cutOutcome
      doAssert not fileExists(dest) and st.cutWritten.len == 0
      discard st.shutdown()

  block a_wide_gap_receiver_gather_is_refused:
    # one receiver, a 4 s trace every 8 s: on the step, no trace follows the one before
    let wide = dir / "in" / "wide.sgd"
    makeGather(wide, [(0, 0), (0, 4000), (0, 8000)])
    var st = start(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: wide)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the file was not shown"
    st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
      "the log was not read"
    let dest = dir / "out" / "wide_slice.sgd"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert st.settle(not st.cutRunning and st.cutOutcome.len > 0), "the cut did not end: " &
      st.cutOutcome
    let why = "No trace follows the one before it: every gap is two or more trace lengths, " &
      "so this is a time-sliced receiver gather."
    doAssert why in st.cutOutcome, st.cutOutcome
    doAssert not fileExists(dest) and st.cutWritten.len == 0
    discard st.shutdown()

  block a_chosen_kind_wins_over_the_detected_one:
    # the wide-gap file reads as time sliced, and the user says it is continuous: the cut
    # runs by the chosen kind. The continuous recording read as a shot gather by the user's
    # word is refused by the chosen kind, and says it was set.
    let wide = dir / "in" / "wide.sgd"
    var st = start(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: wide)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the file was not shown"
    st.apply Command(kind: ckTreatAs, treatPath: wide, treatKind: "continuous")
    st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
    doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
      "the log was not read"
    let dest = dir / "out" / "wide_chosen.sgd"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: dest)
    doAssert st.settle(not st.cutRunning and st.cutOutcome.len > 0), "the cut did not end: " &
      st.cutOutcome
    doAssert "time-sliced" notin st.cutOutcome and fileExists(dest),
      "the chosen kind was not used: " & st.cutOutcome
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
    doAssert st.settle(st.shownFile(st.findPanel(MainPanel)) >= 0 and
      st.sessions.anyIt(it.path == canonical(rec))), "the recording was not shown"
    st.apply Command(kind: ckTreatAs, treatPath: rec, treatKind: "shot")
    let refused = dir / "out" / "rec_chosen.sgd"
    st.apply Command(kind: ckCutGather, cutOptions: opts, cutDest: refused)
    doAssert st.settle(not st.cutRunning and st.cutOutcome.len > 0), "the cut did not end: " &
      st.cutOutcome
    doAssert st.cutOutcome.startsWith("The slice failed: This file is a shot gather") and
      "You set this kind" in st.cutOutcome and not fileExists(refused), st.cutOutcome
    discard st.shutdown()

  block facts_of_a_continuous_recording:
    var st = start(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the recording was not shown"
    doAssert not st.recordingFacts.ready
    st.watchRecording(true)
    doAssert st.settle(st.recordingFacts.ready), "the recording was not described"
    doAssert st.recordingFacts.kind == rkReceiverContinuous and st.recordingFacts.components == 2
    st.watchRecording(false)
    doAssert not st.recordingFacts.ready and not st.recordingBusy
    discard st.shutdown()

  block a_file_with_no_live_trace_is_read_once:
    # every trace is dead: the facts come back not ready, and the dialog's per-frame call
    # must not start the job again (it did, every frame, and said "being read" for ever)
    let deadFile = dir / "in" / "dead.sgy"
    var w = openSeismicWriter(deadFile, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    for i in 0 ..< 3:
      var k = initTraceKeys()
      k.status = tsDead
      k.record = 1
      k.channel = float64(i + 1)
      k.intervalUs = 2000
      k.t0Ms = 0
      k.time = float64(BaseUs div 1_000_000)
      w.writeTrace(k, newSeq[float32](100))
    discard w.close()
    var st = start(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: deadFile)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the file was not shown"
    var jobsSeen = initHashSet[int]()
    var frames = 0
    doAssert st.settle((st.watchRecording(true); inc frames; st.recordingWhy.len > 0)),
      "the answer never came"
    for _ in 0 ..< 60:
      discard st.drainInbox()
      st.watchRecording(true)
      sleep(2)
    for j in st.jobs.list:
      if j.spec.title.endsWith("as a recording"): jobsSeen.incl int(j.id)
    doAssert jobsSeen.len == 1, "the job was started " & $jobsSeen.len & " times"
    doAssert not st.recordingBusy and not st.recordingFacts.ready
    doAssert st.recordingWhy == NoLiveTraceWords, st.recordingWhy
    discard st.shutdown()

  block a_file_without_a_sample_interval_is_answered_once:
    # only an auxiliary trace: no seismic trace has a sample interval; the answer is kept
    # under the key so no trace is walked and no job started on later frames
    let auxFile = dir / "in" / "aux.sgy"
    var w = openSeismicWriter(auxFile, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
    var k = initTraceKeys()
    k.status = tsAuxiliary
    k.traceCode = 4 # a time break
    k.record = 1
    k.channel = 1
    k.intervalUs = 2000
    k.time = float64(BaseUs div 1_000_000)
    w.writeTrace(k, newSeq[float32](100))
    discard w.close()
    var st = start(dir)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: auxFile)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
      "the file was not shown"
    st.watchRecording(true)
    doAssert not st.recordingBusy and not st.recordingFacts.ready
    doAssert st.recordingWhy == NoSampleIntervalWords, st.recordingWhy
    for _ in 0 ..< 20: st.watchRecording(true)
    doAssert st.jobs.list.allIt(not it.spec.title.endsWith("as a recording"))
    doAssert st.recordingWhy == NoSampleIntervalWords
    discard st.shutdown()

  block a_failed_template_names_the_slice_header:
    # Seen failing before the slice had its own sentence: Messages said the
    # viewSEG default text header was written, and the file held the slice's.
    proc cutText(lines: seq[string]; dest: string): tuple[said, text: string] =
      var st = start(dir)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: rec)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut),
        "the recording was not shown"
      st.apply Command(kind: ckImportShotLog, logPath: logPath, logMap: map, logMapped: true)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
        "the log was not read"
      var o = initCutOptions(1000.0, 0.0, standard = csSegy)
      o.headerText = some(OutputText(name: "Src", encoding: teAscii, lines: lines))
      st.apply Command(kind: ckCutGather, cutOptions: o, cutDest: dest)
      doAssert st.settle(not st.cutRunning and fileExists(dest)),
        "the cut did not write: " & st.cutOutcome
      for e in st.log: result.said.add e.text & "\n"
      var f = openSeismic(dest, keys = false)
      result.text = f.textHeader
      f.close()
      discard st.shutdown()
    let missing = cutText(@["SOURCE LINE {srcLine}"], dir / "out" / "badtpl.sgy")
    doAssert "The header it would have had was written." in missing.said, missing.said
    doAssert "The viewSEG default text header was written." notin missing.said, missing.said
    doAssert "SLICED BY viewSEG" in missing.text and "WRITTEN BY parseSEG" in missing.text,
      missing.text
    doAssert "WRITTEN BY viewSEG" notin missing.text, missing.text
    # a rendered template the library refuses (an ASCII header read as a tape label)
    let refused = cutText(@["0001SYTEST", repeat(' ', 48) & "CX"], dir / "out" / "label.sgy")
    doAssert "The header it would have had was written." in refused.said, refused.said
    doAssert "The viewSEG default text header was written." notin refused.said, refused.said

when isMainModule:
  main()
