## Edits made on a receiver gather (`core/app/gatheredits`): each is made in the source file of
## the trace, as one step of each file's history, and kept in the records database in one
## request, all or none.
##
## - The edit's module: a kill of traces from two files is one step in each, marked with the
##   gather step's tag; Undo and Redo on the gather act in both, and Undo is refused, naming the
##   file, while a file has a newer step of its own. A file changed on disk since the gather
##   read it refuses the whole edit; one being checked, or not known to be the content whose
##   edits are remembered, refuses it before any job. Reverse-all reverses each gathered trace
##   as shown, a file's own reverse-all counted. The write is one request: an edits write for a
##   remembered content at its revision, a content made for a file with none; another
##   program's write to one file first takes the step back in every file and nothing is bound;
##   a write made binds the files to the revisions written.
## - 5000 sources: one check job, the step made and its one request built on the UI thread in
##   well under a frame, the request of 5000 made contents written in one store task under 1 s.
## - The program: an edit on a real gather reaches the source files never opened in the run,
##   Undo and Redo on the gather act in each, a source opened alone shows the gather's edit and
##   undoes it there; a later run's gather shows what was kept. Another viewSEG's write to one
##   source first refuses the whole edit and the gather says which file; a source rewritten on
##   disk refuses the edit, naming it; two files opened in the run with nothing remembered get
##   a content each in the one request; with the records database unavailable, the edit is
##   kept for the session.
##
## Seen to fail: with every gather edit refused as before (`GatherReadOnly` in `editTraces`),
## the program's first edit on the gather, "the gather's edit controls are on while its edit
## is checked" (no check began); with `noteStep` giving no tag, "Undone" (the undo
## said a file had a newer step); with the newer-step test in `take` taken out, "a newer step
## refuses the undo"; with the check job's answer not looked at, "f2 changed: refused"; with
## `refusal`'s tests taken out one at a time, "checking refuses", "not yet known to be the file",
## "ssChanged", "ssUnread" and "changed on disk since the gather read it"; with no refusal while
## an edit is checked, "a second edit while one is checked is refused"; with `withdraw` not
## called in `taken`, "f1's step is taken back"; with the gather's request not `whole`, "a's
## exclusion was written though b's write was refused"; with every made file taking the
## request's first content (`takeMade` matching the request alone), "b and c bound to one
## content"; with `editsWaitTip` not asking the
## gather, "the gather's edit controls are on while its edit is checked".

import std/[monotimes, options, os, sequtils, strutils, tables, times]
import parseSEG
import viewSEG/core/[command, edits, identity, inbox, jobs, receivergather, session, state]
import viewSEG/core/app/[gatheredits, gathersources]
import viewSEG/core/records/[queries, storeprotocol, storethread]
import viewSEG/view/editwait
import utils/[fixtures, gatherfiles, records, waiting]

const
  Samples = 16
  Time0 = 1_700_000_000.0
  Station = (line: 100.0, point: 105.0) ## channel 5 of a record the X file lists
  AtStation = 4                         ## that trace's index in a shot file

# ------------------------------------------------------------------ the module ---

proc smallFile(path: string; fill: char) =
  writeFile(path, repeat(fill, 512))

proc looksOf(paths: openArray[string]; standing = ssNothing): seq[SourceLook] =
  for p in paths:
    var modified: Time
    let id = quickIdentity(p, modified)
    result.add SourceLook(path: p, traces: 30, identity: id, modified: modified,
      standing: standing)

proc checked(inbox: var Inbox): Msg =
  ## The check job's answer.
  var mail: seq[Msg]
  doAssert waitUntil((inbox.drainInto(mail); mail.anyIt(it.kind == mkGatherChecked))),
    "the check job did not answer"
  for m in mail:
    if m.kind == mkGatherChecked: result = m

proc run(ge: var GatherEdits; cmd: Command; s: Session; looks: seq[SourceLook];
    edits: var Table[string, FileEdits]; jobs: Jobs; inbox: var Inbox;
    facts: seq[SourceFacts] = @[]; paths: var seq[string]): string =
  ## Asks `cmd` on gather `s` and takes the check's answer: what it said.
  let facts = if facts.len > 0: facts else: newSeq[SourceFacts](looks.len)
  let why = ge.ask(cmd, s, looks, facts, 2.0, true, jobs, inbox.poster)
  if why.len > 0: return "refused: " & why
  doAssert ge.busy.len > 0, "an edit being checked is said"
  doAssert ge.ask(cmd, s, looks, facts, 2.0, true, jobs, inbox.poster) == ge.busy,
    "a second edit while one is checked is refused"
  let m = inbox.checked
  var keys: seq[string]
  for look in looks: keys.add look.path
  doAssert ge.plannedAs(m.job), "the answer names its job"
  result = ge.take(m.job, m, looks, keys, edits, paths)

proc module(dir: string) =
  let paths = @[dir / "f0.sgy", dir / "f1.sgy", dir / "f2.sgy"]
  for i, p in paths: smallFile(p, char(ord('a') + i))
  let s = gatherSession([0, 1, 2]) # trace g from file g, its trace shotTrace(g) there
  var looks = looksOf(paths)
  var jobs = initJobs()
  var inbox = initInbox()
  var ge = GatherEdits()
  var edits = initTable[string, FileEdits]()
  var changed: seq[string]
  let (t0, t1, t2) = (shotTrace(0), shotTrace(1), shotTrace(2))
  block oneStepEach:
    let said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true,
      edited: @[s.base + 0, s.base + 1]), s, looks, edits, jobs, inbox, paths = changed)
    doAssert said.startsWith("Edited on the receiver gather"), said
    doAssert changed == paths[0 .. 1], $changed
    doAssert edits[paths[0]].has(teKilled, t0) and edits[paths[1]].has(teKilled, t1)
    doAssert edits[paths[0]].steps.undos == 1 and edits[paths[1]].steps.undos == 1
    doAssert ge.undoText(s.path).len > 0 and ge.busy.len == 0
  block undoRedo:
    changed.setLen 0
    var said = ge.run(Command(kind: ckUndoEdit), s, looks, edits, jobs, inbox, paths = changed)
    doAssert said.startsWith("Undone"), said
    doAssert not edits[paths[0]].has(teKilled, t0), "undo: f0 is killed"
    doAssert not edits[paths[1]].has(teKilled, t1), "undo: f1 is killed"
    said = ge.run(Command(kind: ckRedoEdit), s, looks, edits, jobs, inbox, paths = changed)
    doAssert said.startsWith("Redone"), said
    doAssert edits[paths[0]].has(teKilled, t0) and edits[paths[1]].has(teKilled, t1)
  block newerStepRefuses:
    discard edits[paths[1]].change(teExcluded, [0], true) # (f1 opened alone: a newer step)
    var said = ge.run(Command(kind: ckUndoEdit), s, looks, edits, jobs, inbox, paths = changed)
    doAssert "f1.sgy has a newer edit step" in said, "a newer step refuses the undo: " & said
    doAssert edits[paths[0]].has(teKilled, t0), "nothing changed in f0"
    discard edits[paths[1]].undo()
    said = ge.run(Command(kind: ckUndoEdit), s, looks, edits, jobs, inbox, paths = changed)
    doAssert said.startsWith("Undone") and not edits[paths[0]].has(teKilled, t0), said
  block changedOnDisk:
    smallFile(paths[2], 'z')
    let said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 2]),
      s, looks, edits, jobs, inbox, paths = changed)
    doAssert "f2.sgy" in said and "changed on disk" in said, "f2 changed: refused: " & said
    doAssert paths[2] notin edits or not edits[paths[2]].has(teKilled, t2)
    looks = looksOf(paths) # (gathered again)
  block refusedBeforeAnyJob:
    var facts = newSeq[SourceFacts](3)
    facts[0] = SourceFacts(opened: true, same: true, wait: "f0.sgy is being checked")
    let before = jobs.list.len
    var said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 0]),
      s, looks, edits, jobs, inbox, facts, changed)
    doAssert said == "refused: its edits wait: f0.sgy is being checked", "checking refuses: " &
      said
    var unconfirmed = looks
    unconfirmed[1].standing = ssUnconfirmed
    said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 1]),
      s, unconfirmed, edits, jobs, inbox, paths = changed)
    doAssert "not yet known to be the file its edits were kept for" in said, said
    for (standing, words) in [(ssChanged, "has changed on disk since its edits were kept"),
        (ssUnread, "what is remembered of f1.sgy is not known")]:
      unconfirmed[1].standing = standing
      said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 1]),
        s, unconfirmed, edits, jobs, inbox, paths = changed)
      doAssert words in said, $standing & ": " & said
    facts[0] = SourceFacts(opened: true, same: false)
    said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 0]),
      s, looks, edits, jobs, inbox, facts, changed)
    doAssert "f0.sgy has changed on disk since the gather read it" in said, said
    doAssert jobs.list.len == before, "a refused edit started a job"
  block reverseAll:
    discard edits[paths[0]].setAllReversed(true) # (f0 reversed as a whole already)
    let said = ge.run(Command(kind: ckReverseAll, reverse: true), s, looks, edits, jobs, inbox,
      paths = changed)
    doAssert changed == paths[1 .. 2], said & " " & $changed
    doAssert edits[paths[0]].effectivelyReversed(t0) and edits[paths[1]].has(teReversed, t1) and
      edits[paths[2]].has(teReversed, t2)
  block oneWrite:
    var remembered = looks
    remembered[0].standing = ssRemembered
    (remembered[0].content, remembered[0].revision) = (ContentId(7), 3'i64)
    var entries: seq[WriteEntry]
    let opened = newSeq[OpenedWrite](3)
    let ops = ge.writeOps(paths[1 .. 2] & paths[0], remembered, paths, opened, edits, entries)
    doAssert ops.len == 3 and ops[0].kind == wkEdits and ops[0].id == ContentId(7) and
      ops[0].expected == 3 and ops[1].kind == wkMake and ops[2].kind == wkMake, $ops.mapIt(it.kind)
    doAssert ops[1].lists.lists[teReversed] == @[t1] and ops[1].path == paths[1]
    ge.noteSent(RequestId(41), entries)
    # another program wrote f0 first: the step is taken back in every file, nothing bound
    var stored = EditsRow(revision: 4, changedAt: 1)
    let ans = Answer(request: RequestId(41), kind: akOk, results: @[
      WriteResult(edits: EditsWrite(outcome: ewConflict, stored: some(stored))),
      WriteResult(failed: NotWhole), WriteResult(failed: NotWhole)])
    var said = ""
    let w = ge.taken(ans, edits, said)
    doAssert w.refused and "f0.sgy" in said, said
    doAssert not edits[paths[1]].has(teReversed, t1), "f1's step is taken back"
    doAssert not edits[paths[2]].has(teReversed, t2), "f2's step is taken back"
    doAssert edits[paths[1]].steps.redos == 0, "a step not kept is not offered again"
    doAssert ge.undoText(s.path).len == 0 or not ge.undoText(s.path).startsWith("reversed")
    # a write made binds the files not open to the revisions written
    var e2: seq[WriteEntry]
    discard edits[paths[1]].change(teKilled, [0], true)
    discard ge.writeOps(@[paths[1]], remembered, paths, opened, edits, e2)
    ge.noteSent(RequestId(42), e2)
    let made = Answer(request: RequestId(42), kind: akOk, results: @[WriteResult(id: ContentId(9),
      done: true, edits: EditsWrite(outcome: ewWritten, revision: 1))])
    discard ge.taken(made, edits, said)
    var e3: seq[WriteEntry]
    let again = ge.writeOps(@[paths[1]], remembered, paths, opened, edits, e3)
    doAssert again.len == 1 and again[0].kind == wkEdits and again[0].id == ContentId(9) and
      again[0].expected == 1, "the made content is bound: " & $again[0].kind
  jobs.stop()

proc manySources(dir: string) =
  ## 5000 sources, every trace edited: one job, the UI's share in well under a frame, the one
  ## request written in one store task under 1 s.
  const N = 5000
  createDir(dir)
  var paths: seq[string]
  var order: seq[int]
  for i in 0 ..< N:
    paths.add dir / ("s" & $i & ".sgy")
    smallFile(paths[^1], char(ord('a') + i mod 26))
    order.add i
  let s = gatherSession(order)
  let looks = looksOf(paths)
  var jobs = initJobs()
  var inbox = initInbox()
  var ge = GatherEdits()
  var edits = initTable[string, FileEdits]()
  let jobsBefore = jobs.list.len
  var t = getMonoTime()
  doAssert ge.ask(Command(kind: ckReverseAll, reverse: true), s, looks,
    newSeq[SourceFacts](N), 2.0, true, jobs, inbox.poster).len == 0
  let askMs = (getMonoTime() - t).inMilliseconds
  doAssert jobs.list.len - jobsBefore == 1, "one job checks every source"
  let m = inbox.checked
  var keys = paths
  var changed: seq[string]
  t = getMonoTime()
  let said = ge.take(m.job, m, looks, keys, edits, changed)
  let takeMs = (getMonoTime() - t).inMilliseconds
  var entries: seq[WriteEntry]
  let ops = ge.writeOps(changed, looks, keys, newSeq[OpenedWrite](N), edits, entries)
  let uiMs = (getMonoTime() - t).inMilliseconds
  doAssert changed.len == N and ops.len == N, said
  let config = dir / "db.vsdb"
  var box = initInbox()
  let th = newStoreThread(box.poster)
  let store = th.openStore(config, skProject)
  var ready = false
  for _ in 0 ..< 200:
    if not ready:
      ready = th.ask(writeRequest(store, @[touchOp(@[], 0)]), 30_000).kind == akOk
      if not ready: sleep 10
  doAssert ready, "the database did not open"
  t = getMonoTime()
  let ans = th.ask(writeRequest(store, ops, whole = true), 60_000)
  let storeMs = (getMonoTime() - t).inMilliseconds
  doAssert ans.kind == akOk and ans.results.allIt(it.failed.len == 0 and
    it.edits.outcome == ewWritten), "the 5000 writes were not all made"
  echo "5000 sources: ask ", askMs, " ms, take ", takeMs, " ms, take and request ", uiMs,
      " ms (UI thread), store ",
    storeMs, " ms"
  when defined(release): # (as the program is built; a debug build is several times slower)
    doAssert askMs + uiMs < 33, "the UI thread's share took " & $(askMs + uiMs) & " ms"
  else:
    doAssert askMs + uiMs < 500, "the UI thread's share took " & $(askMs + uiMs) & " ms"
  doAssert storeMs < 1000, "the store task took " & $storeMs & " ms"
  th.stop()
  jobs.stop()

# ----------------------------------------------------------------- the program ---

proc shotFile(path: string; record: int64; time: float64; extra = 0'f32) =
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. 30:
    var k = initTraceKeys()
    (k.record, k.channel, k.srcPoint, k.time) = (float64(record), float64(ch),
      1000.0 + float64(record), time)
    (k.intervalUs, k.status) = (2000.0, tsLive)
    var buf = newSeq[float32](Samples)
    for i in 0 ..< Samples: buf[i] = float32(int(record) * 1000 + ch * 10) + float32(i) + extra
    w.writeTrace(k, buf)
  doAssert w.close().len == 0, "shot file was not written: " & path

proc start(config: string): AppState =
  result = initAppState()
  if config.len > 0: result.rememberFilesIn(config)

proc show(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path

proc openFile(st: var AppState; path: string) =
  st.show(path)
  doAssert st.settle(st.decided(path) and not st.remembering(path).looking),
    "not decided: " & path

proc joinSurvey(st: var AppState; fx: Fixtures) =
  st.apply Command(kind: ckJoin, joinFile: st.sessions[^1].id, joinFiles: @[
    JoinFile(path: fx.mapSps.s, kind: jkSps), JoinFile(path: fx.mapSps.r, kind: jkSps),
    JoinFile(path: fx.mapXps, kind: jkSps)])
  doAssert st.settle(not st.importing and st.survey.layers.len >= 3 and
    st.jobs.active.len == 0)

proc gather(st: var AppState; dir: string): Session =
  st.apply Command(kind: ckBrowse, paths: @[dir])
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == dir)
  st.apply Command(kind: ckReceiverGather, gatherLine: Station.line, gatherPoint: Station.point,
    gatherComponent: 0, gatherFamily: sfSegy)
  doAssert st.settle(st.jobs.active.len == 0 and st.sessions.anyIt(it.gathered)),
    "no gather came"
  for s in st.sessions:
    if s.gathered: result = s

proc indexOf(g: Session; name: string): int =
  result = -1
  for t in 0 ..< g.len:
    if g.gatherSource(t).extractFilename == name: return t

proc onGather(st: var AppState; g: Session; edit: TraceEdit; on: bool; names: openArray[string];
    origin = coWindow) =
  ## An edit of the gather's traces from files `names`, as one selection, and its write.
  var ids: seq[int]
  for n in names: ids.add g.base + g.indexOf(n)
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: edit, edited: ids, on: on,
    origin: origin)
  doAssert "being checked" in st.editsWaitTip(g.path), "the gather's edit controls are on " &
    "while its edit is checked"
  doAssert st.settle(st.gatherEditsWait(g.path).len == 0 and st.allWritten and
    st.jobs.active.len == 0), "the gather's edit did not end: " & st.gatherEditsWait(g.path)

proc lastText(st: AppState): string = st.log[st.log.len - 1].text

proc program(fx: Fixtures) =
  let dir = fx.dir / "shots"
  createDir(dir)
  let config = fx.dir / "config"
  let (a, b, c, d) = (dir / "a-shot1.sgy", dir / "b-shot2.sgy", dir / "c-shot3.sgy",
    dir / "d-shot5.sgy")
  shotFile(a, 1, Time0 + 300)
  shotFile(b, 2, Time0 + 200)
  shotFile(c, 3, Time0 + 100)
  shotFile(d, 5, Time0 + 400)
  block firstRun: # a has a remembered kill
    var st = start(config)
    st.openFile(a)
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
      edited: @[st.sessions[^1].base + AtStation], on: true)
    doAssert st.settle(st.allWritten)
    st.shutdown()
  block secondRun:
    var st = start(config)
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    let (aAt, bAt) = (g.indexOf("a-shot1.sgy"), g.indexOf("b-shot2.sgy"))
    st.onGather(g, teReversed, true, ["a-shot1.sgy", "b-shot2.sgy"])
    doAssert st.editsAt(a).has(teReversed, AtStation), "the gather's reversal did not reach a: " &
      st.lastText
    doAssert st.editsAt(a).has(teKilled, AtStation), "a's remembered kill stays"
    doAssert st.editsAt(b).has(teReversed, AtStation)
    doAssert st.settle(st.editsAt(g.path).shown.lists[teReversed] == @[min(aAt, bAt),
      max(aAt, bAt)]), $st.editsAt(g.path).shown
    doAssert st.gatherSteps(g.path).undo.len > 0
    st.apply Command(kind: ckUndoEdit, panel: MainPanel)
    doAssert st.settle(not st.editsAt(a).has(teReversed, AtStation) and
      not st.editsAt(b).has(teReversed, AtStation) and st.allWritten and
      st.gatherEditsWait(g.path).len == 0), "undo on the gather: " & st.lastText
    st.apply Command(kind: ckRedoEdit, panel: MainPanel)
    doAssert st.settle(st.editsAt(a).has(teReversed, AtStation) and
      st.editsAt(b).has(teReversed, AtStation) and st.allWritten and
      st.gatherEditsWait(g.path).len == 0), "redo on the gather: " & st.lastText
    # an agent's edit is for the session: shown, not kept
    st.onGather(g, teExcluded, true, ["d-shot5.sgy"], coAgent)
    doAssert st.editsAt(d).has(teExcluded, AtStation) and
      not st.editsAt(d).keptOf(AtStation).contains(teExcluded), "the agent's edit was kept"
    # b opened alone shows the gather's edit and undoes it there
    st.openFile(b)
    doAssert st.editsAt(b).has(teReversed, AtStation)
    st.apply Command(kind: ckUndoEdit, panel: MainPanel)
    doAssert st.settle(not st.editsAt(b).has(teReversed, AtStation) and st.allWritten)
    doAssert st.editsAt(a).has(teReversed, AtStation), "a keeps the gather's reversal"
    st.shutdown()
  block thirdRun:
    var st = start(config)
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    let (aAt, bAt) = (g.indexOf("a-shot1.sgy"), g.indexOf("b-shot2.sgy"))
    doAssert st.editsAt(g.path).shown.lists[teReversed] == @[aAt], "kept: " &
      $st.editsAt(g.path).shown
    # another viewSEG writes b's edits first: the whole edit is refused, nothing written
    block other:
      var o = start(config)
      o.openFile(b)
      o.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[o.sessions[^1].base + AtStation], on: true)
      doAssert o.settle(o.allWritten)
      o.shutdown()
    st.onGather(g, teExcluded, true, ["a-shot1.sgy", "b-shot2.sgy"])
    doAssert st.log.anyIt("another viewSEG changed the edits of b-shot2.sgy" in it.text),
      "b's stale write refuses the whole edit: " & st.lastText
    doAssert not st.editsAt(a).has(teExcluded, AtStation), "a's step is taken back"
    block stored: # (nothing of it was written: another viewSEG opening a sees no exclusion)
      var o = start(config)
      o.openFile(a)
      doAssert not o.editsAt(a).has(teExcluded, AtStation),
        "a's exclusion was written though b's write was refused"
      o.shutdown()
    doAssert st.settle(bAt in st.editsAt(g.path).shown.lists[teKilled]),
      "the gather shows b's edits as kept now: " & $st.editsAt(g.path).shown
    # c rewritten on disk: an edit of its trace is refused, naming it
    shotFile(c, 3, Time0 + 100, extra = 0.5)
    let before = st.log.len
    st.onGather(g, teKilled, true, ["c-shot3.sgy", "a-shot1.sgy"])
    doAssert st.log.len > before and "c-shot3.sgy" in st.lastText and
      "changed on disk" in st.lastText, st.lastText
    doAssert st.editsAt(a).keptOf(AtStation) == {teKilled, teReversed}, "nothing changed in a"
    st.shutdown()
  block newFiles:
    # two files opened in this run with nothing remembered: each gets its own content, made
    # in the gather's one request
    let fresh = fx.dir / "config-fresh"
    var st = start(fresh)
    st.openFile(b)
    st.openFile(c)
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    doAssert st.remembering(b).state == rsNew and st.remembering(c).state == rsNew
    st.onGather(g, teKilled, true, ["b-shot2.sgy", "c-shot3.sgy"])
    let (cb, cc) = (st.remembering(b).content, st.remembering(c).content)
    doAssert cb != 0 and cc != 0 and cb != cc, "b and c bound to one content: " & $cb & " " & $cc
    st.shutdown()
    var o = start(fresh)
    o.openFile(c)
    doAssert o.editsAt(c).has(teKilled, AtStation), "c's kill was not kept with c"
    o.shutdown()
  block unavailable:
    let locked = fx.dir / "config-locked"
    createDir(locked / "records")
    writeFile(locked / "records" / "projects", "not a database")
    var st = start(locked)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "JobLocked")
    doAssert st.settle(st.recordsStatus.state == ssUnavailable and st.inProject and
      st.jobs.active.len == 0), "the database was not reported unavailable"
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    st.onGather(g, teKilled, true, ["b-shot2.sgy"])
    doAssert st.editsAt(b).has(teKilled, AtStation), "session edit: " & st.lastText
    doAssert st.editsAt(g.path).shown.lists[teKilled].len >= 1
    st.shutdown()

proc main*() =
  let dir = getTempDir() / "tgatheredits-" & $getCurrentProcessId()
  createDir(dir)
  try:
    module(dir)
    manySources(dir / "many")
  finally:
    removeDir(dir)
  withFixtures fx:
    program(fx)
  echo "tgatheredits: ok"

when isMainModule:
  main()
