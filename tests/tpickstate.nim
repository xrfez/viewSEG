## An agent's pick verdicts (`core/app/pickstate`): each refusal, the program's own numbers in a
## kept mark, a failed write's Messages line, and an answer of a records database no longer
## open; then the `pick verdict` command through the agent's `command` tool on a shown record
## of a project.
##
## Seen to fail, each guard of `core/app/pickstate` taken out alone (its condition made false, or
## its words ""): every refusal's check (the origin, no project, each records database state,
## no panel, no record (a crash), a correlated record, a receiver gather, each file standing,
## the overlay off, picks not made, being made or failed, a trace not in the record, a blank
## reason, neither verdict nor pick, good or bad with no pick, a pick not finite or outside
## the samples) failed `refusals` with "wanted ..., got ..."; the failed write's line failed
## `failedWriteSaid`; `written` taking an unknown answer failed `failedWriteSaid` ("taken
## twice"); `restart` keeping the writes failed `oldStoreDropped`. Without the take line in
## `core/flows/records` the write is never answered (the settle after the command); without
## `handed` in the tool's answer, a KeyError; without the `wait` line, `busy` named nothing.
## A record-wide span, a default trace, or ignoring reidentification each let the tool
## hand a verdict to the database that should have been refused.
## Without the guide and project database checks, old picks or the user's database
## were accepted. Checking the origin first called a gather correlated. Leaving out
## the panel chose panel 0. Omitting the component or killed traces gave equal bases.
## Checking the original reason accepted a blank stored note. Subtracting the file
## base first overflowed on the lowest id. Removing the stopped-thread check handed
## a write. Removing either database restart left a verdict in the wait list.

import std/[assertions, json, math, options, os, sequtils, strutils, times]
from std/importutils import privateAccess
import parseSEG
from processSEG/synth import addNoise, addRicker
import viewSEG/core/[breakmodel, edits, firstbreaks, inbox, log, panels, project, projectnif]
import viewSEG/core/session {.all.}
import viewSEG/core/state {.all.}
import viewSEG/core/app/[dbfind, pickstate]
from viewSEG/core/flows/files import identify
from viewSEG/core/flows/records import adoptRecords
from viewSEG/core/records/projectdbfiles import FoundDb, ProjectDb
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, storethread, travelnames]
import viewSEG/core/store/db
from viewSEG/remote/tools import Frontend, busy, runCommand
import utils/[breakfiles, fixtures, records, waiting]

privateAccess(Session)

const
  WaitMs = 30_000
  Base = 1000 ## the survey-wide id of the test file's trace 0
  Panel = PanelId(1)

proc handMade(): FirstBreaks =
  ## Four traces from file trace 0: trace 1 has no pick, trace 3 no model time.
  FirstBreaks(state: bkDone, first: 0, pickMs: @[10.0, NaN, 30.0, 40.0],
    modelMs: @[12.0, 20.0, 28.0, NaN], dtMs: 2)

proc aim(storeState = ssReady; storeWhy = ""; project = true; panelFound = true;
    file: Session = Session(path: "/data/shot.sgy", base: Base); standing = fsConfirmed;
    content = ContentId(1); store = StoreId(1); overlay = true; made = true;
    breaks = handMade()): MarkTarget =
  markTarget(project, store, storeState, storeWhy, Panel, panelFound, file, standing, content,
    overlay, made, breaks)

proc ask(trace = Base; verdict = pvGood; reason = "a clear break, 2 ms early";
    pickMs = none(float64); origin = coAgent): Command =
  Command(kind: ckPickVerdict, origin: origin, panel: Panel, trace: trace, verdict: verdict,
    reason: reason, pickMs: pickMs)

proc refused(p: var PickState; th: StoreThread; t: MarkTarget; cmd: Command; words: string) =
  let why = p.verdict(th, cmd, t, 1)
  doAssert words in why, "wanted \"" & words & "\", got \"" & why & "\""
  doAssert p.writesOut.len == 0, "a refused verdict was sent: " & why

proc refusals(th: StoreThread; shot: Session) =
  var p = PickState()

  p.refused(StoreThread(), aim(), ask(), "the records database's thread has stopped")
  p.refused(th, aim(), ask(origin = coWindow), "the windows do not give one")
  p.refused(th, aim(project = false), ask(), "no project is open")
  p.refused(th, aim(storeState = ssOpening), ask(), "still opening: call wait")
  p.refused(th, aim(storeState = ssReadOnly), ask(), "read-only")
  p.refused(th, aim(storeState = ssUnavailable, storeWhy = "locked"), ask(),
    "could not be opened (locked)")
  p.refused(th, aim(storeState = ssClosed), ask(), "is not open: call wait")
  p.refused(th, aim(panelFound = false), ask(), "there is no panel 1")
  p.refused(th, aim(file = nil), ask(), "no record is shown in panel 1")
  p.refused(th, aim(file = Session(path: "/data/shot.sgy", base: Base, origin: "/data/raw.sgy")),
    ask(), "shows a correlated record")
  block receiverGather:
    let gather = Session(path: freshGatherKey("R 7 1"), base: Base)
    gather.asGathered("R 7 1", @[], @[])
    p.refused(th, aim(file = gather), ask(), "shows a receiver gather")
  block failedGuide:
    var breaks = handMade()
    breaks.guided = gdFailed
    breaks.guideWhy = "stopped"
    p.refused(th, aim(breaks = breaks), ask(), "could not be made: stopped")
  p.refused(th, aim(standing = fsIdentifying), ask(), "still being identified")
  p.refused(th, aim(standing = fsSession), ask(), "is remembered in this run")
  p.refused(th, aim(standing = fsNew), ask(), "has no content in the project's records database")
  p.refused(th, aim(overlay = false), ask(), "the first-break overlay is off in panel 1")
  p.refused(th, aim(made = false), ask(), "are not being made")
  p.refused(th, aim(breaks = FirstBreaks(state: bkComputing)), ask(), "are being made")
  p.refused(th, aim(breaks = FirstBreaks(state: bkFailed, why: "no sample interval")), ask(),
    "could not be made: no sample interval")
  p.refused(th, aim(), ask(trace = Base + 4), "trace 1004 is not in the record")
  p.refused(th, aim(), ask(trace = low(int)), "is not in the record")
  p.refused(th, aim(), ask(trace = Base - 1), "trace 999 is not in the record")
  p.refused(th, aim(), ask(reason = " \t"), "a reason is needed")
  p.refused(th, aim(), ask(verdict = pvNone), "give a verdict, a pick (pickMs), or both")
  p.refused(th, aim(), ask(trace = Base + 1, verdict = pvBad), "has no pick of the program's")
  p.refused(th, aim(), ask(trace = Base + 1, verdict = pvGood, pickMs = some(25.0)),
    "has no pick of the program's")
  p.refused(th, aim(), ask(pickMs = some(Inf)), "not a finite time")
  p.refused(th, aim(), ask(pickMs = some(NaN)), "not a finite time")
  p.refused(th, aim(file = shot), ask(pickMs = some(198.5)), "outside the samples of trace 1000 (0.0 to 198.0")
  p.refused(th, aim(file = shot), ask(pickMs = some(-0.5)), "outside the samples")

proc doneAnswers(th: StoreThread; box: Inbox; store: StoreId): seq[Answer] =
  ## The answers in the inbox once every request sent before is done.
  discard th.ask(fenceRequest(store), WaitMs)
  var mail: seq[Msg] = @[]
  box.drainInto(mail)
  for m in mail:
    if m.kind == mkRecordsDone: result.add m.recAnswer

proc take(p: var PickState; answers: seq[Answer]; log: var MessageLog): int =
  ## How many of `answers` `p` took.
  for a in answers:
    if p.written(a, log): inc result

proc basis() =
  let b = handMade()
  var other = b
  doAssert basisOf(b) == basisOf(other), "equal settings, other bases"
  other.pickWindowMs = GuidedWindowMs
  doAssert basisOf(b) != basisOf(other), "the picker's window is not in the basis"
  other = b
  other.pickedOn = pbSmoothed
  doAssert basisOf(b) != basisOf(other), "what the picks were made on is not in the basis"
  other = b
  other.key.guide.v1 = 1800
  doAssert basisOf(b) != basisOf(other), "the guide model is not in the basis"
  other = b
  other.highCutHz = 60
  doAssert basisOf(b) != basisOf(other), "the high cut is not in the basis"
  block fittedComponent:
    var vertical = b
    vertical.fittedFrom = "the vertical traces"
    other = b
    other.fittedFrom = "the inline traces"
    doAssert basisOf(vertical) != basisOf(other), "same basis for vertical and inline fits"
  block componentSelection:
    other = b
    other.key.off = @[1'u8]
    doAssert basisOf(b) != basisOf(other), "same basis with a component switched off"
  block killedSelection:
    var first = b
    first.key.killed = @[1]
    other = b
    other.key.killed = @[2]
    doAssert basisOf(first) != basisOf(other), "same basis for different killed traces"
  doAssert basisOf(b) == 17547549666439492333'u64, "the basis changed between builds: " & $basisOf(b)

proc kept(dir: string; shot: Session) =
  let box = initInbox()
  let th = newStoreThread(box.poster())
  defer: th.stop()
  let store = th.openStore(dir / RecordsFile, skProject)
  let made = th.ask(writeRequest(store, @[contentOp(100, 1, none(uint64), 4, 10, "shot.sgy",
    "shot.sgy", 10)]), WaitMs)
  doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
  let content = made.results[0].id
  var p = PickState()
  var log = initMessageLog()

  block keptAndReadBack:
    doAssert p.verdict(th, ask(), aim(store = store, content = content), 77) == ""
    doAssert p.writesOut.len == 1 and "trace 1000 of shot.sgy" in p.writesOut[0], $p.writesOut
    doAssert p.take(th.doneAnswers(box, store), log) == 1, "the write's answer was not taken"
    doAssert p.writesOut.len == 0 and log.len == 0
    let marks = th.ask(picksReadRequest(store, content), WaitMs).picks
    doAssert marks.len == 1, $marks
    let m = marks[0]
    doAssert m.trace == 0 and m.source == psAgent and m.verdict == pvGood and m.pickMs.isNone
    doAssert m.algorithmMs == some(10.0) and m.modelMs == some(12.0) and
      m.residualMs == some(-2.0) and m.basis == basisOf(handMade()) and m.madeAt == 77, $m
    doAssert m.snr.isNone and m.polarity == 0

  block overrideReplaces:
    let cmd = ask(trace = Base + 3, verdict = pvCannotJudge, pickMs = some(41.5),
      reason = "weak; within 5 ms of the neighbours")
    doAssert p.verdict(th, cmd, aim(file = shot, store = store, content = content), 78) == ""
    doAssert p.take(th.doneAnswers(box, store), log) == 1 and log.len == 0
    let marks = th.ask(picksReadRequest(store, content), WaitMs).picks
    doAssert marks.len == 2 and marks[1].trace == 3 and marks[1].pickMs == some(41.5) and
      marks[1].algorithmMs == some(40.0) and marks[1].modelMs.isNone and
      marks[1].residualMs.isNone, $marks
    doAssert p.verdict(th, ask(trace = Base + 3, verdict = pvBad, reason = "late"),
      aim(store = store, content = content), 79) == ""
    doAssert p.take(th.doneAnswers(box, store), log) == 1 and log.len == 0
    let again = th.ask(picksReadRequest(store, content), WaitMs).picks
    doAssert again.len == 2 and again[1].verdict == pvBad and again[1].pickMs.isNone,
      "a second verdict did not replace the first: " & $again

  block failedWriteSaid:
    var q = PickState()
    doAssert q.verdict(th, ask(), aim(store = store, content = ContentId(999)), 80) == ""
    let answers = th.doneAnswers(box, store)
    doAssert q.take(answers, log) == 1 and log.len == 1, $log.len
    let e = log[0]
    doAssert e.severity == sevWarning and e.text.startsWith("The pick verdict on trace " &
      "1000 of shot.sgy was not kept: ") and "missing content 999" in e.text, e.text
    doAssert q.take(answers, log) == 0 and log.len == 1, "an answer was taken twice"

  block oldStoreDropped:
    var q = PickState()
    doAssert q.verdict(th, ask(), aim(store = store, content = ContentId(998)), 81) == ""
    q.restart()
    doAssert q.writesOut.len == 0, "a write of the database left is still named"
    let answers = th.doneAnswers(box, store)
    doAssert answers.len >= 1 and answers.anyIt(it.kind != akOk), "the failed write's answer"
    doAssert q.take(answers, log) == 0 and log.len == 1,
      "the failed answer of a database no longer open was said"

proc projectDb(config, job: string): string =
  ## The records database of the writable project in `job`.
  var problems: seq[string] = @[]
  let doc = readProject(readFile(documentOf(job)), ProjectFileName, problems)
  doAssert isProjectId(doc.id), $doc.id & " " & $problems
  localDir(config, projectKey(doc.id, canonicalFolder(job))) / WorkingName

proc unevenShot(fx: Fixtures): string =
  # Trace 6 runs from 50 to 249 ms. The others run from 0 to 1998 ms.
  result = fx.dir / "shot.sgy"
  var writer = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1))
  for i in 0..<Traces:
    var k = initTraceKeys()
    k.record = 1
    k.channel = float64(i + 1)
    k.status = tsLive
    k.offset = offsetOf(i)
    k.intervalUs = if i == 6: 1000 else: 2000
    k.t0Ms = if i == 6: 50 else: 0
    var buf = newSeq[float32](if i == 6: 200 else: 1000)
    buf.addRicker(k.intervalUs / 1000, arrivalMs(k.offset) + 25, 30, 1.0, t0Ms = k.t0Ms)
    buf.addNoise(0.03, int64(i + 1))
    writer.writeTrace(k, buf)
  let problems = writer.close()
  doAssert problems.len == 0, $problems

proc throughTheTool(malformed = false) =
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    let fe = Frontend()
    proc command(json: string): JsonNode =
      var applied = false
      parseJson(st.runCommand(fe, json, applied))
    proc verdictJson(trace: int): string =
      $(%*{"kind": "pick verdict", "panel": 1, "trace": trace, "verdict": "good",
        "reason": "a clear break"})
    st.useLiveAgentLevel(alKeep)
    var answer = command(verdictJson(0))
    doAssert answer["isError"].getBool and "no project is open" in $answer, $answer
    let job = fx.dir / "project"
    if malformed:
      createDir(job)
      writeFile(documentOf(job), "(project (version " & $ProjectVersion &
        ") (name \"Shot\") (id 1))")
      st.apply Command(kind: ckOpenProject, projectPath: job)
    else:
      st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady)
    let path = fx.unevenShot()
    setLastModificationTime(path, initTime(getTime().toUnix - 3600, 0))
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
      st.decided(path))
    let base = st.sessions[0].base
    if not malformed:
      answer = command(verdictJson(base + 5))
      doAssert answer["isError"].getBool and "has no content" in $answer, $answer
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 3],
      on: true)
    doAssert st.settle(st.allWritten and st.recordState(path) == rsConfirmed),
      $st.recordState(path)
    if not malformed:
      answer = command(verdictJson(base + 5))
      doAssert answer["isError"].getBool and "overlay is off" in $answer, $answer
    var display = st.panel(MainPanel).layers[0].display
    display.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
    doAssert st.settle(busy(st, fe).len == 0)
    let b = st.shownBreaks(st.findPanel(MainPanel))
    doAssert b.state == bkDone and not b.pickOf(5).isNaN
    st.useLiveAgentLevel(alChange)
    answer = command(verdictJson(base + 5))
    doAssert answer["isError"].getBool and "needs keep" in $answer, $answer
    st.useLiveAgentLevel(alKeep)
    proc expectRefusal(request: JsonNode; words: string) =
      let reply = command($request)
      doAssert reply["isError"].getBool and words in $reply, words & " expected, got " & $reply
      doAssert st.pickWritesOut.len == 0, "a refused verdict was handed"

    if malformed:
      doAssert st.project.doc.id.len == 0 and st.recordsFile == recordsFileIn(config)
      expectRefusal(parseJson(verdictJson(base + 5)), "the project's id cannot be read")
      return

    block shortTrace:
      for ms in [900.0, 49.9, 249.1]:
        expectRefusal(%*{"kind": "pick verdict", "panel": 1, "trace": base + 6,
          "pickMs": ms, "reason": "within 5 ms of neighbours"}, "50.0 to 249.0")
    block cleanedReason:
      let request = parseJson(verdictJson(base + 5))
      request["reason"] = %(repeat(' ', 256) & "late")
      expectRefusal(request, "a reason is needed")
    block missingTrace:
      expectRefusal(%*{"kind": "pick verdict", "panel": 1, "verdict": "cannot judge",
        "reason": "noise"}, "trace is required")
    block verifying:
      st.identify(st.sessions[0])
      doAssert st.editsChecking(path) and st.recordState(path) == rsConfirmed
      expectRefusal(parseJson(verdictJson(base + 5)), "still being identified")
      doAssert st.settle(not st.editsChecking(path))
    let before = st.log.len
    st.apply Command(kind: ckPickVerdict, origin: coWindow, panel: MainPanel, trace: base + 5,
      verdict: pvGood, reason: "a clear break")
    doAssert st.log.len == before + 1 and "the windows do not give one" in st.log[st.log.len - 1].text
    let defaultPanel = parseJson(verdictJson(base + 5))
    defaultPanel.delete("panel")
    answer = command($defaultPanel)
    doAssert not answer["isError"].getBool, $answer
    let reply = parseJson(answer["content"][0]["text"].getStr)
    doAssert reply["handed"].getBool and not reply["ignored"].getBool, $reply
    # the answer is taken at the next drain: until then `wait` names the write
    doAssert busy(st, fe) == @["trace " & $(base + 5) & " of shot.sgy: its pick verdict's write"],
      $busy(st, fe)
    doAssert st.settle(st.pickWritesOut.len == 0 and busy(st, fe).len == 0)
    var rows: seq[(int64, string, float64)] = @[]
    readDb(projectDb(config, job), proc (db: Database) =
      let q = db.prepare("SELECT trace, verdict, algorithm_ms FROM pick_mark")
      while q.step(): rows.add (q.columnInt(0), q.columnText(1), q.columnFloat(2)))
    doAssert rows == @[(5'i64, "good", b.pickOf(5))], $rows
    for ms in [50.0, 249.0]:
      let edge = command($(%*{"kind": "pick verdict", "panel": 1, "trace": base + 6,
        "pickMs": ms, "reason": "within 5 ms of neighbours"}))
      doAssert not edge["isError"].getBool, $edge
      doAssert st.settle(st.pickWritesOut.len == 0)

    block changingGuide:
      display.breakModel = BreakModel(source: bmGiven, v1: 2000, interceptMs: 20)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      doAssert st.shownBreaks(st.findPanel(MainPanel)).guided == gdMaking
      expectRefusal(parseJson(verdictJson(base + 5)), "are being made")
      doAssert st.settle(busy(st, fe).len == 0)

    # Before another drain, only the switch can clear the pending verdict.
    block reopenStore:
      answer = command(verdictJson(base + 5))
      doAssert st.pickWritesOut.len == 1, $answer
      st.adoptRecords(dropOldJoins, force = true)
      doAssert st.pickWritesOut.len == 0, "reopening left a verdict pending"
      doAssert st.settle(st.recordsReady and st.recordState(path) == rsConfirmed and
        busy(st, fe).len == 0)
    block waitForChoice:
      privateAccess(AppState)
      answer = command(verdictJson(base + 5))
      doAssert st.pickWritesOut.len == 1, $answer
      st.dbFind.offer(job, FoundDb(offered: ProjectDb(key: "old-folder")), config, st.recordsFile)
      st.adoptRecords(dropOldJoins)
      doAssert st.recordsFile.len == 0
      doAssert st.pickWritesOut.len == 0, "waiting for a database left a verdict pending"

proc main*() =
  ## Checks refusals, the basis and stored marks, then drives the command on a
  ## project record through the tool, including database changes and an unreadable id.
  basis()
  withFixtures fx:
    let box = initInbox()
    let th = newStoreThread(box.poster())
    defer: th.stop()
    let path = fx.tracesSegy("shot.sgy", newSeqWith(4, newSeq[float32](100)), dtMs = 2)
    let shot = Session(path: path, base: Base, file: openSeismic(path, keys = true))
    defer: discard shot.close()
    th.refusals(shot)
    kept(fx.dir, shot)
  throughTheTool()
  throughTheTool(malformed = true)

when isMainModule:
  main()
