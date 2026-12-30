## Runs alone: the UI-thread and store-thread CPU budgets in manySources.
## When the gather kind was lost, a CMP step and its write named a receiver gather.
## Without the empty-step check a repeated kill made another step. Ignoring a pending
## write lost its CMP label.
## Edits made on a receiver gather (`core/app/gatheredits`): each is made in the source file of
## the trace, as one step of each file's history, and kept in the records database in one
## request, all or none.
##
## - The edit's module: a kill of traces from two files is one step in each, marked with the
##   gather step's tag; Undo and Redo on the gather act in both, and Undo is refused, naming the
##   file, while a file has a newer step of its own. The edit is made in the step that asks it:
##   no job reads the files again. A file rewritten after the gather read it still takes the
##   edit, stored for the identity the gather read; gathered again holding other content, an
##   edit on it is refused until the edits held for the first content leave it (`seen`). One
##   being checked, or not known to be the
##   content whose edits are remembered, refuses it before anything is changed. Reverse-all
##   reverses each gathered trace as shown, a file's own reverse-all counted. The write is one
##   request: an edits write for a remembered content at its revision, a content made for a file
##   with none; another program's write to one file first takes the step back in every file and
##   nothing is bound; a write made binds the files to the revisions written.
## - 5000 sources: no job, the step and its one request built on the UI thread within a 33 ms
##   processor-time budget in release. Elapsed times are printed.
##   The request of 5000 made contents is written within a store-thread CPU budget.
##   With one second of CPU work added on the store thread, "the store task took 1729 CPU ms".
##   Undo and Redo of that step each probe a path a constant number of times, not once per
##   file of the step.
## - The program: an edit on a real gather reaches the source files never opened in the run,
##   Undo and Redo on the gather act in each, a source opened alone shows the gather's edit and
##   undoes it there; a later run's gather shows what was kept. Another viewSEG's write to one
##   source first refuses the whole edit and the gather says which file. A source rewritten on
##   disk after the gather read it does not show the edit when opened, in a later run or in
##   the same one; an unchanged one does. A source not open, rewritten and gathered again: the
##   gather shows none of the edits held for its earlier content, parked for that content.
##   A source open in a panel takes the edit in memory and in the one request, so its own next
##   write keeps it. The edit is applied in the step that asks it: no re-read job, and opening
##   a source afterwards cannot apply it late. Two files opened in the run with nothing
##   remembered get a content each in the one request; with the records database unavailable,
##   the edit is kept for the session. A source whose gather write is still in flight, then seen
##   holding other content (opened, or gathered again): the write does not bind the path, and a
##   refusal is taken back in the parked edits. An older gather still open on another panel
##   after a source not open was rewritten and gathered again: its edit touching that source
##   is refused, naming it, nothing changed or taken back (kept or for the session, window and
##   agent); one not touching it is made, and the newer gather edits it.
##
## Seen to fail: a 550 ms busy loop inside the 5000-source ask exceeded the processor
## budget; a 1100 ms sleep inside the ask exceeds the 1000 ms own-time bound. With an agent's
## gather edit written (the send not skipped when `keeps` is false), "an agent's gather edit sent a
## write"; with a file left out of `taken`, "the
## session-only file is taken back too"; with a write in flight not refused before the edit,
## "being written"; with an unchanged list written, "unchanged lists are written", "an
## unchanged bound file is written", "an empty new file is written", "an unchanged bound file
## not open is written" or "a file with nothing kept is written".
## Seen to fail: with every gather edit refused as before (`GatherReadOnly` in `editTraces`),
## the program's first edit on the gather; with `noteStep` giving no tag, "Undone" (the undo
## said a file had a newer step); with the newer-step test in `ask` taken out, "a newer step
## refuses the undo"; with the edit still refused when a file was rewritten after the gather
## read it, "a rewrite after the gather read is not a refusal"; with `refusal`'s tests taken
## out one at a time, "checking refuses", "not yet known to be the file", "ssChanged",
## "ssUnread" and "changed on disk since the gather read it"; with `withdraw` not called in
## `taken`, "f1's step is taken back"; with the gather's request not `whole`, "a's exclusion
## was written though b's write was refused"; with every made file taking the request's first
## content (`takeMade` matching the request alone), "b and c bound to one content"; with the
## open file left out of the request, "the open source was left out of the gather's write";
## with the edit applied only after a re-read, "the edit was not applied in the step that
## asked it"; with the disk-change sentence left off the message, "will not take it"; with a
## write in flight binding the path after the file left, "bound the path that left"; with that
## refusal not taken back in the parked edits, "the refused edit stayed parked"; with the path
## still departed after the write comes back, "a later write was not bound"; with Undo's step a
## seq tested per source, "examined"; with the refusal by `current` taken out of `ask`, "the
## older gather's edit of f1 was not refused" and "gather 1's edit of b was not refused"; with
## `seen` not noting the content a gather or an open read, "the older gather's edit of f1 was not
## refused" and "the open's newer content".
## With an unavailable project database, the survey join timed out before the session edit.

import std/[assertions, atomics, monotimes, options, os, sequtils, strutils, tables, times]
import std/importutils
import parseSEG
import viewSEG/core/[command, edits, identity, jobs, receivergather, session]
import viewSEG/core/state {.all.}
import viewSEG/core/reads/files
import viewSEG/core/appstate
import viewSEG/core/app/[gatheredits, gathersources]
import viewSEG/core/records/[queries, storeprotocol, storethread]
import viewSEG/view/editwait
import utils/[cputime, fixtures, gatherfiles, owntime, records, waiting]

privateAccess(AppState)
privateAccess(Bound)
privateAccess(GatherEdits)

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

proc run(ge: var GatherEdits; cmd: Command; s: Session; looks: seq[SourceLook];
    edits: var Table[string, FileEdits]; facts: seq[SourceFacts] = @[];
    paths: var seq[string]; keep = true): string =
  ## Asks `cmd` on gather `s`: what it said. The edit is made in this call, or refused.
  let facts = if facts.len > 0: facts else: newSeq[SourceFacts](looks.len)
  var keys: seq[string]
  for look in looks: keys.add look.path
  var refused: bool
  let said = ge.ask(cmd, s, looks, facts, 2.0, keep, keys, edits, paths, refused)
  if refused: return "refused: " & said
  said

proc module(dir: string) =
  let paths = @[dir / "f0.sgy", dir / "f1.sgy", dir / "f2.sgy"]
  for i, p in paths: smallFile(p, char(ord('a') + i))
  let s = gatherSession([0, 1, 2]) # trace g from file g, its trace shotTrace(g) there
  var looks = looksOf(paths)
  var ge = GatherEdits()
  var edits = initTable[string, FileEdits]()
  var changed: seq[string]
  let (t0, t1, t2) = (shotTrace(0), shotTrace(1), shotTrace(2))
  block oneStepEach:
    let said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true,
      edited: @[s.base + 0, s.base + 1]), s, looks, edits, paths = changed)
    doAssert said.startsWith("Edited on the receiver gather"), said
    doAssert changed == paths[0 .. 1], $changed
    doAssert edits[paths[0]].has(teKilled, t0) and edits[paths[1]].has(teKilled, t1)
    doAssert edits[paths[0]].steps.undos == 1 and edits[paths[1]].steps.undos == 1
    doAssert ge.undoText(s.path).len > 0 and ge.busy.len == 0
  block undoRedo:
    changed.setLen 0
    var said = ge.run(Command(kind: ckUndoEdit), s, looks, edits, paths = changed)
    doAssert said.startsWith("Undone"), said
    doAssert not edits[paths[0]].has(teKilled, t0), "undo: f0 is killed"
    doAssert not edits[paths[1]].has(teKilled, t1), "undo: f1 is killed"
    said = ge.run(Command(kind: ckRedoEdit), s, looks, edits, paths = changed)
    doAssert said.startsWith("Redone"), said
    doAssert edits[paths[0]].has(teKilled, t0) and edits[paths[1]].has(teKilled, t1)
  block newerStepRefuses:
    discard edits[paths[1]].change(teExcluded, [0], true) # (f1 opened alone: a newer step)
    var said = ge.run(Command(kind: ckUndoEdit), s, looks, edits, paths = changed)
    doAssert "f1.sgy has a newer edit step" in said, "a newer step refuses the undo: " & said
    doAssert edits[paths[0]].has(teKilled, t0), "nothing changed in f0"
    discard edits[paths[1]].undo()
    said = ge.run(Command(kind: ckUndoEdit), s, looks, edits, paths = changed)
    doAssert said.startsWith("Undone") and not edits[paths[0]].has(teKilled, t0), said
  block storedForReadIdentity:
    # f2 rewritten after the looks were taken: no re-read, so the edit is made for the
    # identity the gather read. Seen to fail when the re-read still refused the edit.
    smallFile(paths[2], 'z')
    let said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 2]),
      s, looks, edits, paths = changed)
    doAssert said.startsWith("Edited"), "a rewrite after the gather read is not a refusal: " & said
    doAssert edits[paths[2]].has(teKilled, t2), "f2's edit was not stored for the identity read"
  block heldForReadContent:
    # Gathered again, f2 reads other content: an edit on it is refused while the edits held for
    # the content read first are f2's; once seen, they leave it (no content: none is parked).
    # Seen to fail with `held` taken out of `refusal` ("not refused"), with `seen` a no-op
    # ("did not leave"), and with a file of no content parked ("parked for no content").
    looks = looksOf(paths)
    let said = ge.run(Command(kind: ckEdit, edit: teExcluded, on: true, edited: @[s.base + 2]),
      s, looks, edits, paths = changed)
    doAssert said.startsWith("refused: f2.sgy has changed on disk since this gather read it: " &
      "gather again"),
      "an edit on other content than the held edits' was not refused: " & said
    var parked = initTable[int64, FileEdits]()
    ge.seen(looks, edits, parked)
    doAssert paths[2] notin edits, "f2's edits for the content read first did not leave it"
    doAssert parked.len == 0, "parked for no content"
  block refusedBeforeAnyJob:
    var facts = newSeq[SourceFacts](3)
    facts[0] = SourceFacts(opened: true, same: true, wait: "f0.sgy is being checked")
    var said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 0]),
      s, looks, edits, facts, changed)
    doAssert said == "refused: its edits wait: f0.sgy is being checked", "checking refuses: " &
      said
    var unconfirmed = looks
    unconfirmed[1].standing = ssUnconfirmed
    said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 1]),
      s, unconfirmed, edits, paths = changed)
    doAssert "not yet known to be the file its edits were kept for" in said, said
    for (standing, words) in [(ssChanged, "has changed on disk since its edits were kept"),
        (ssUnread, "what is remembered of f1.sgy is not known")]:
      unconfirmed[1].standing = standing
      said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 1]),
        s, unconfirmed, edits, paths = changed)
      doAssert words in said, $standing & ": " & said
    facts[0] = SourceFacts(opened: true, same: false)
    said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 0]),
      s, looks, edits, facts, changed)
    doAssert "f0.sgy has changed on disk since this gather read it: gather again" in said, said
    doAssert ge.busy.len == 0, "a refused edit left a write under way"
  block reverseAll:
    discard edits[paths[0]].setAllReversed(true) # (f0 reversed as a whole already)
    let said = ge.run(Command(kind: ckReverseAll, reverse: true), s, looks, edits,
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
    var parked = initTable[int64, FileEdits]()
    let w = ge.taken(ans, edits, parked, said)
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
    discard ge.taken(made, edits, parked, said)
    var held: seq[WriteEntry]
    let skipped = ge.writeOps(@[paths[1]], remembered, paths, opened, edits, held)
    doAssert skipped.len == 0, "an unchanged bound file not open is written: " & $skipped.len
    discard edits[paths[1]].change(teExcluded, [0], true)
    var e3: seq[WriteEntry]
    let again = ge.writeOps(@[paths[1]], remembered, paths, opened, edits, e3)
    doAssert again.len == 1 and again[0].kind == wkEdits and again[0].id == ContentId(9) and
      again[0].expected == 1, "the made content is bound: " & $again[0].kind
  block unchangedNotWritten:
    var fresh = GatherEdits()
    var e = initTable[string, FileEdits]()
    var entries: seq[WriteEntry]
    let remembered = looksOf(paths, ssRemembered)
    let ops = fresh.writeOps(@[paths[0], paths[1]], remembered, paths, newSeq[OpenedWrite](3),
      e, entries)
    doAssert ops.len == 0 and entries.len == 0, "unchanged lists are written: " & $ops.len
  block boundUnchanged:
    var fresh = GatherEdits()
    var e = initTable[string, FileEdits]()
    discard e.mgetOrPut(paths[0], FileEdits()).change(teKilled, [0], true)
    var opened = newSeq[OpenedWrite](1)
    opened[0] = OpenedWrite(kind: okBound, content: ContentId(3), revision: 1,
      savedRev: e[paths[0]].keptRevision)
    var entries: seq[WriteEntry]
    let ops = fresh.writeOps(@[paths[0]], looksOf(@[paths[0]], ssRemembered), @[paths[0]],
      opened, e, entries)
    doAssert ops.len == 0, "an unchanged bound file is written: " & $ops.len
  block newEmpty:
    var fresh = GatherEdits()
    var e = initTable[string, FileEdits]()
    var opened = newSeq[OpenedWrite](1)
    opened[0].kind = okNew
    var entries: seq[WriteEntry]
    let ops = fresh.writeOps(@[paths[0]], looksOf(@[paths[0]]), @[paths[0]], opened, e, entries)
    doAssert ops.len == 0, "an empty new file is written: " & $ops.len
  block nothingEmpty:
    var fresh = GatherEdits()
    var e = initTable[string, FileEdits]()
    var entries: seq[WriteEntry]
    let ops = fresh.writeOps(@[paths[0]], looksOf(@[paths[0]]), @[paths[0]],
      newSeq[OpenedWrite](1), e, entries)
    doAssert ops.len == 0, "a file with nothing kept is written: " & $ops.len
  block sessionOnlyTakenBack:
    var ge2 = GatherEdits()
    var edits2 = initTable[string, FileEdits]()
    var mine = looksOf(paths)
    mine[0].standing = ssRemembered
    (mine[0].content, mine[0].revision) = (ContentId(11), 2'i64)
    changed.setLen 0
    let said = ge2.run(Command(kind: ckEdit, edit: teExcluded, on: true,
      edited: @[s.base + 0, s.base + 1]), s, mine, edits2, paths = changed)
    doAssert said.startsWith("Edited"), said
    var opened = newSeq[OpenedWrite](3)
    opened[1].kind = okApart
    var entries: seq[WriteEntry]
    let ops = ge2.writeOps(@[paths[0], paths[1]], mine, paths, opened, edits2, entries)
    doAssert ops.len == 1 and entries[0].path == paths[0], "a session-only file was written"
    ge2.noteSent(RequestId(77), entries)
    let ans = Answer(request: RequestId(77), kind: akOk, results: @[
      WriteResult(edits: EditsWrite(outcome: ewConflict, stored: some(EditsRow(revision: 3,
        changedAt: 1))))])
    var said2 = ""
    var parked = initTable[int64, FileEdits]()
    let w = ge2.taken(ans, edits2, parked, said2)
    doAssert w.refused and "f0.sgy" in said2, said2
    doAssert not edits2[paths[1]].has(teExcluded, t1), "the session-only file is taken back too"
  block cmpStep:
    let cmp = gatherSession([0, 1, 2])
    cmp.markCmpGather()
    var steps = GatherEdits()
    var files = initTable[string, FileEdits]()
    var parked = initTable[int64, FileEdits]()
    for cmd in [Command(kind: ckEdit, edit: teKilled, on: true, edited: @[cmp.base]),
        Command(kind: ckUndoEdit), Command(kind: ckRedoEdit)]:
      let words = steps.run(cmd, cmp, looks, files, paths = changed)
      doAssert "on the CMP gather" in words, words
    let again = steps.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[cmp.base]),
      cmp, looks, files, paths = changed)
    doAssert again.startsWith("Nothing changed") and changed.len == 0, "a repeated kill made a step"
    steps.noteSent(RequestId(78), @[])
    doAssert "CMP gather" in steps.busy, "the pending write lost its CMP label"
    var said = ""
    let written = steps.taken(Answer(request: RequestId(78), kind: akFailed, why: "store"),
      files, parked, said)
    doAssert written.source == "CMP gather" and "on the CMP gather" in said, said
  block sessionStepNotKept:
    var ge2 = GatherEdits()
    var edits2 = initTable[string, FileEdits]()
    changed.setLen 0
    var keys: seq[string]
    for look in looks: keys.add look.path
    var refused: bool
    let why = ge2.ask(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 2]),
      s, looks, newSeq[SourceFacts](looks.len), 2.0, false, keys, edits2, changed, refused)
    doAssert not refused and why.startsWith("Edited"), why
    doAssert "saved in the background" notin why, "an agent's edit was said to be saved: " & why
    doAssert not ge2.writesKept, "an agent's gather edit would be written"
    doAssert edits2[paths[2]].has(teKilled, t2) and
      not edits2[paths[2]].keptOf(t2).contains(teKilled)

proc manySources(dir: string) =
  # Measure the UI step separately from the store write for 5000 source files.
  privateAccess(StoreThread)
  const
    N = 5000
    CpuBudgetMs = when defined(release): 33 else: 500
    OwnBudgetMs = 1000
    CpuClockSlack = initDuration(microseconds = int64(CpuClockTickMs * 1000))
  createDir(dir)
  var paths: seq[string]
  var order: seq[int]
  for i in 0 ..< N:
    paths.add dir / ("s" & $i & ".sgy")
    smallFile(paths[^1], char(ord('a') + i mod 26))
    order.add i
  let s = gatherSession(order)
  let looks = looksOf(paths)
  var ge = GatherEdits()
  var edits = initTable[string, FileEdits]()
  var keys = paths
  var changed: seq[string]
  var refused: bool
  # Own time, not the wall clock: a wait for a core is left out, but a sleep or a lock is kept.
  let uiStart = ownTime()
  let cpu0 = threadCpuTime()
  let said = ge.ask(Command(kind: ckReverseAll, reverse: true), s, looks,
    newSeq[SourceFacts](N), 2.0, true, keys, edits, changed, refused)
  var entries: seq[WriteEntry]
  let ops = ge.writeOps(changed, looks, keys, newSeq[OpenedWrite](N), edits, entries)
  let uiCpu = threadCpuTime() - cpu0
  let uiOwn = ownTime() - uiStart
  doAssert not refused and changed.len == N and ops.len == N, said
  doAssert uiCpu < initDuration(milliseconds = CpuBudgetMs) + CpuClockSlack,
    "the UI thread's share used " & $uiCpu.inMilliseconds & " ms of processor time"
  doAssert uiOwn < initDuration(milliseconds = OwnBudgetMs),
    "the UI step took " & $uiOwn.inMilliseconds & " ms of its own time"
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
  privateAccess(typeof(th.p[]))
  let request = writeRequest(store, ops, whole = true)
  let storeStart = getMonoTime()
  let storeCpuStart = threadCpuTime(th.p.thread)
  let ans = th.ask(request, 60_000)
  let storeCpu = threadCpuTime(th.p.thread) - storeCpuStart
  let storeMs = (getMonoTime() - storeStart).inMilliseconds
  doAssert ans.kind == akOk and ans.results.allIt(it.failed.len == 0 and
    it.edits.outcome == ewWritten), "the 5000 writes were not all made"
  echo "5000 sources: the step ", uiCpu.inMilliseconds, " CPU ms, ",
    uiOwn.inMilliseconds, " ms own time; store ", storeMs, " ms elapsed, ",
    float64(storeCpu.inMicroseconds) / 1000, " CPU ms"
  # The slowest measured store task used 836 ms. Allow extra time under AddressSanitizer.
  const SlowBuild = when defined(addressSanitizer): 3 else: 1
  doAssert storeCpu < initDuration(milliseconds = 1600 * SlowBuild) + CpuClockSlack,
    "the store task took " & $storeCpu.inMilliseconds & " CPU ms"
  th.stop()
  # Undo and Redo of the step over the 5000 files: each path is probed a constant number of
  # times, not once per file of the step. Seen to fail with the step's files a seq tested per
  # source (O(N^2): "examined").
  for undo in [true, false]:
    let cmd = if undo: Command(kind: ckUndoEdit) else: Command(kind: ckRedoEdit)
    let said = ge.ask(cmd, s, looks, newSeq[SourceFacts](N), 2.0, true, keys,
      edits, changed, refused)
    doAssert not refused and changed.len == N and edits[paths[^1]].steps.undos ==
      (if undo: 0 else: 1), said
    doAssert ge.exams > 0 and ge.exams <= N * 3, $cmd.kind & " examined " & $ge.exams & " paths"


# ----------------------------------------------------------------- the program ---

var laneHold, afterHold: Gate

proc shownBase(st: AppState; path: string): int =
  ## The base of the file `path` when the main panel shows it; -1 otherwise.
  let k = st.findPanel(MainPanel)
  if k < 0: return -1
  let i = st.shownFile(k)
  if i >= 0 and (st.sessions[i].path == path or st.sessions[i].diskPath == path):
    st.sessions[i].base
  else: -1

proc showShot(st: var AppState; path: string): int =
  ## Shows `path` in the main panel, in place of a gather, and returns its base.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.shownBase(path) >= 0 and st.panel(MainPanel).laidOut),
    "not shown: " & path
  st.shownBase(path)

proc sessionOnly(st: var AppState; path: string) =
  ## Opens `path` and stops its lookup while queued, so its edits are for this session only.
  laneHold.close()
  discard st.jobs.submit(JobSpec(title: "Holds the lane", lane: jlInteractive),
    proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      laneHold.waitAt(ctx))
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  afterHold.close()
  discard st.jobs.submit(JobSpec(title: "Holds after the open", lane: jlInteractive),
    proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      afterHold.waitAt(ctx))
  laneHold.open()
  doAssert waitUntil(st.jobs.list.anyIt(it.spec.title == "Holds after the open" and
    it.state == jsRunning)), "the second holder did not take the lane"
  doAssert st.settle(st.jobs.list.anyIt(it.spec.title.startsWith(
    "Look up what is remembered about") and it.state == jsQueued)),
    "the lookup was not queued"
  var id = NoJob
  for j in st.jobs.list:
    if j.spec.title.startsWith("Look up what is remembered about") and j.state == jsQueued:
      id = j.id
  doAssert id != NoJob and st.jobs.cancel(id)
  afterHold.open()
  doAssert st.settle(st.remembering(path).state == rsSession and
    not st.remembering(path).looking and st.jobs.active.len == 0 and
    st.log.anyIt("cannot be looked up" in it.text and "it was stopped" in it.text)),
    "not session-only: " & $st.remembering(path).state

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
  doAssert st.settle(not st.importing and st.survey.layers.layers.len >= 3 and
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
    origin = coWindow; panel = MainPanel) =
  ## An edit of the gather's traces from files `names`, as one selection, and its write.
  var ids: seq[int]
  for n in names: ids.add g.base + g.indexOf(n)
  st.apply Command(kind: ckEdit, panel: panel, edit: edit, edited: ids, on: on,
    origin: origin)
  doAssert st.settle(st.gatherEditsWait(g.path).len == 0 and st.allWritten and
    st.jobs.active.len == 0), "the gather's edit did not end: " & st.gatherEditsWait(g.path)

proc lastText(st: AppState): string = st.log[st.log.len - 1].text

proc agentLevels(fx: Fixtures) =
  ## Each trace edit on one file and on a receiver gather, by the window and by an agent at
  ## change, keep and write: kept with the files from keep up (and a later run shows it), for
  ## this session only at change. Seen to fail with each of the gates of `state.editTraces`,
  ## `state.editGather` and `state.fileAuxMark` set back to `keeps(cmd.origin)`.
  let dir = fx.dir / "level-shots"
  createDir(dir)
  let (a, b, d) = (dir / "a-shot1.sgy", dir / "b-shot2.sgy", dir / "d-shot5.sgy")
  shotFile(a, 1, Time0 + 300)
  shotFile(b, 2, Time0 + 200)
  shotFile(d, 5, Time0 + 400)
  for (origin, level) in [(coWindow, alChange), (coAgent, alChange), (coAgent, alKeep),
      (coAgent, alWrite)]:
    let kept = origin == coWindow or level >= alKeep
    for onTheGather in [false, true]:
      let who = $origin & " at " & $level & (if onTheGather: " on a gather" else: " on a file")
      let cfg = fx.dir / ("config-level-" & $origin & $level & $onTheGather)
      var st = start(cfg)
      st.useLiveAgentLevel(level)
      var base = 0
      var edited: seq[int] = @[]
      var g: Session = nil
      if onTheGather:
        st.openFile(d)
        st.joinSurvey(fx)
        g = st.gather(dir)
        doAssert st.settle(st.panel(MainPanel).laidOut), who & ": the gather is not laid out"
        edited = @[g.base + g.indexOf("a-shot1.sgy"), g.base + g.indexOf("b-shot2.sgy")]
      else:
        st.openFile(a)
        base = st.sessions[^1].base
        edited = @[base + AtStation]
      var steps = @[
        Command(kind: ckEdit, edit: teKilled, edited: edited, on: true),
        Command(kind: ckEdit, edit: teReversed, edited: edited, on: true),
        Command(kind: ckEdit, edit: teExcluded, edited: edited, on: true),
        Command(kind: ckOwnFilter, edited: edited, on: true,
          processing: Processing(band: pbLowCut, f1: 8, f2: 16), filterPlace: fpAfter),
        Command(kind: ckTimeShift, edited: edited, on: true, ms: 4.0),
        Command(kind: ckReverseAll, reverse: true),
        Command(kind: ckUndoEdit), Command(kind: ckRedoEdit),
        Command(kind: ckClearEdits), Command(kind: ckUndoEdit)]
      if not onTheGather: # (a gather has no auxiliary traces)
        steps.add Command(kind: ckFileAuxMark, auxFile: a, auxPosition: 1, auxMarked: amMarked,
          auxShiftMs: 10.0)
      let files = if onTheGather: @[a, b] else: @[a]
      var shown: seq[EditLists] = @[]
      for i, step in steps:
        var cmd = step
        cmd.origin = origin
        if cmd.kind != ckFileAuxMark: cmd.panel = MainPanel
        let logged = st.log.len
        st.apply cmd
        doAssert st.settle((not onTheGather or st.gatherEditsWait(g.path).len == 0) and
          st.allWritten and st.jobs.active.len == 0), who & ": step " & $i & " did not end"
        for f in files:
          let e = st.editsAt(f)
          if kept:
            doAssert e.kept == e.shown, who & ": step " & $i & " " & $cmd.kind & " is not kept"
          else:
            doAssert e.kept.isEmpty, who & ": step " & $i & " " & $cmd.kind & " is kept"
        var session = false
        for n in logged ..< st.log.len:
          if "For this session only" in st.log[n].text: session = true
        if not (onTheGather and cmd.kind in {ckUndoEdit, ckRedoEdit}): # (those say what they did)
          doAssert session == not kept, who & ": step " & $i & " " & $cmd.kind & " said " &
            st.lastText
      for f in files:
        doAssert not st.editsAt(f).shown.isEmpty, who & ": nothing shown of " & f
        shown.add st.editsAt(f).shown
      st.shutdown()
      var o = start(cfg)
      for i, f in files:
        o.openFile(f)
        if kept:
          doAssert o.editsAt(f).shown == shown[i], who & ": a later run does not show " & f
        else:
          doAssert o.editsAt(f).shown.isEmpty, who & ": a later run shows " & f
      o.shutdown()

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
    for ext in [".csv", ".nif"]:
      let dest = fx.dir / ("gather" & ext)
      st.apply Command(kind: ckExportEdits, panel: MainPanel, listPath: dest)
      doAssert "the file on disk is not open" in st.lastText and not fileExists(dest), st.lastText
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
    # an agent's edit at change is for the session: shown, not kept
    st.useLiveAgentLevel(alChange)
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
    # c rewritten on disk after the gather read it: the edit is stored for that content.
    # Opening the rewritten file does not show it; an unchanged file does.
    # Seen to fail when the re-read refused the whole edit.
    shotFile(c, 3, Time0 + 100, extra = 0.5)
    let before = st.log.len
    st.onGather(g, teExcluded, true, ["c-shot3.sgy", "a-shot1.sgy"])
    doAssert st.log.len > before, st.lastText
    doAssert st.log.anyIt("saved in the background" in it.text and "will not take it" in it.text),
      st.lastText
    doAssert st.editsAt(a).has(teExcluded, AtStation), "unchanged a was not edited"
    block opened:
      var o = start(config)
      o.openFile(a)
      doAssert o.editsAt(a).has(teExcluded, AtStation),
        "unchanged a does not show the edit"
      o.openFile(c)
      doAssert not o.editsAt(c).has(teExcluded, AtStation),
        "rewritten c shows an edit stored for the content the gather read"
      o.shutdown()
    # The same run: rewritten c opened now does not take the edit held for the content the
    # gather read, nor is a content made for it with that edit. Seen to fail with `seen` not
    # called when the stamp is read ("rewritten c opened in the same run").
    var bLook = SourceLook()
    for look in st.gatherSourcesOf(g):
      if look.path == b: bLook = look
    st.openFile(c)
    doAssert not st.editsAt(c).has(teExcluded, AtStation) and st.editsAt(c).kept.isEmpty,
      "rewritten c opened in the same run takes the edit made for the content the gather read"
    doAssert st.editsAt(a).has(teExcluded, AtStation), "a, not open, keeps the gather's edit"
    # b, not open, rewritten and gathered again: the gather shows none of the edits held for
    # b's earlier content, parked for that content. Seen to fail without `seen` at the
    # gather's answer ("were not parked"), and with `seen` on opening leaving an unchanged file
    # too (b opened alone in the second run has no step to undo).
    doAssert st.editsAt(b).has(teKilled, AtStation) and bLook.standing == ssRemembered
    shotFile(b, 2, Time0 + 200, extra = 0.5)
    let old = g.id
    discard st.gather(dir)
    doAssert st.settle(st.sessions.anyIt(it.gathered and it.id != old)), "no new gather came"
    var g2: Session = nil
    for s in st.sessions:
      if s.gathered and s.id != old: g2 = s
    let bNow = g2.indexOf("b-shot2.sgy")
    doAssert bNow notin st.editsAt(g2.path).shown.lists[teKilled],
      "the regather shows b's edits held for its earlier content"
    doAssert st.keyOf(b) notin st.edits and int64(bLook.content) in st.parked,
      "b's edits for its earlier content were not parked for it"
    st.shutdown()
  block olderGather:
    # Gather 1 kept on a second panel, a and b edited on it (kept and written, or an agent's at
    # change: for the session), b rewritten and gathered again: an edit on gather 1 touching b is
    # refused, naming b, nothing changed or taken back anywhere (a untouched, nothing written);
    # one not touching b is made; gather 2 edits b (when b's earlier edits were written, gather
    # 2 does not show them: it is refused as for any file changed since its edits were kept).
    # From the window (kept) and from the agent (for the session). Seen to fail with the
    # refusal by `current` taken out of `ask`: "gather 1's edit of b was not refused" (it was
    # taken back in a with "another viewSEG changed the edits of b-shot2.sgy").
    for firstBy in [coWindow, coAgent]:
      let cfg = fx.dir / ("config-older-" & $firstBy)
      shotFile(b, 2, Time0 + 200)
      var st = start(cfg)
      st.useLiveAgentLevel(alChange)
      st.openFile(d)
      st.joinSurvey(fx)
      let g1 = st.gather(dir)
      let side = st.addPanel()
      st.showReplacing(st.findPanel(side), g1.id, 0)
      st.onGather(g1, teReversed, true, ["a-shot1.sgy", "b-shot2.sgy"], firstBy, side)
      doAssert st.editsAt(a).has(teReversed, AtStation) and st.editsAt(b).has(teReversed,
        AtStation), st.lastText
      shotFile(b, 2, Time0 + 200, extra = 0.25)
      discard st.gather(dir)
      var g2: Session = nil
      for x in st.sessions:
        if x.gathered and x.id != g1.id: g2 = x
      doAssert g2 != nil and st.sessions.anyIt(it.id == g1.id), "gather 1 left or no gather 2"
      for origin in [coWindow, coAgent]:
        let (sent, logged, steps) = (st.gatherWrites, st.log.len, st.gatherSteps(g1.path).undo)
        st.onGather(g1, teExcluded, true, ["a-shot1.sgy", "b-shot2.sgy"], origin, side)
        doAssert "b-shot2.sgy has changed on disk since this gather read it: gather again" in
          st.lastText, "gather 1's edit of b was not refused (" & $firstBy & ", " & $origin &
          "): " & st.lastText
        doAssert not st.editsAt(a).has(teExcluded, AtStation) and
          st.editsAt(a).has(teReversed, AtStation), "a was changed or taken back"
        doAssert st.gatherWrites == sent and st.gatherSteps(g1.path).undo == steps
        for n in logged ..< st.log.len:
          doAssert "another viewSEG" notin st.log[n].text, "taken back: " & st.log[n].text
        let e = if origin == coWindow: teKilled else: teExcluded
        st.onGather(g2, e, true, ["b-shot2.sgy"], origin)
        if firstBy == coWindow:
          doAssert "since its edits were kept" in st.lastText and not st.editsAt(b).has(e,
            AtStation), "gather 2's edit of b: " & st.lastText
        else:
          doAssert st.editsAt(b).has(e, AtStation), "gather 2's edit of b (" & $origin &
            "): " & st.lastText
          # gather 1 does not show it. Seen to fail with `holds` taken out of `showsOpen`
          for look in st.gatherSourcesOf(g1):
            if look.path == b:
              doAssert not st.showsOpen(look), "gather 1 shows edits held for b's current content"
        st.onGather(g1, e, true, ["a-shot1.sgy"], origin, side)
        doAssert st.editsAt(a).has(e, AtStation), "gather 1's edit not touching b (" &
          $origin & "): " & st.lastText
        if origin == coAgent and firstBy == coAgent: # (Undo touches b: refused too)
          st.apply Command(kind: ckUndoEdit, panel: side, origin: origin)
          doAssert st.settle(st.gatherEditsWait(g1.path).len == 0 and st.allWritten)
          doAssert not st.editsAt(a).has(e, AtStation), "undo not touching b: " & st.lastText
          st.apply Command(kind: ckUndoEdit, panel: side, origin: origin) # (the window's kill)
          doAssert st.settle(st.gatherEditsWait(g1.path).len == 0 and st.allWritten)
          doAssert not st.editsAt(a).has(teKilled, AtStation), st.lastText
          st.apply Command(kind: ckUndoEdit, panel: side, origin: origin)
          doAssert "b-shot2.sgy has changed on disk since this gather read it" in st.lastText,
            "undo on gather 1 touching b: " & st.lastText
      st.shutdown()
      var o = start(cfg)
      o.openFile(b)
      doAssert o.editsAt(b).has(teKilled, AtStation) == (firstBy == coAgent) and
        not o.editsAt(b).has(teReversed, AtStation) and not o.editsAt(b).has(teExcluded,
        AtStation), "b does not show gather 2's kept edit alone (" & $firstBy & ")"
      o.openFile(a)
      doAssert o.editsAt(a).has(teReversed, AtStation) == (firstBy == coWindow) and
        o.editsAt(a).has(teKilled, AtStation) and not o.editsAt(a).has(teExcluded, AtStation),
        "a's kept edits (" & $firstBy & "; the agent's undo is not kept)"
      o.shutdown()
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
    createDir(locked)
    writeFile(locked / "records", "not a folder")
    var st = start(locked)
    doAssert st.settle(st.recordsStatus.state == ssUnavailable and
      st.jobs.active.len == 0), "the database was not reported unavailable"
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    st.onGather(g, teKilled, true, ["b-shot2.sgy"])
    doAssert st.editsAt(b).has(teKilled, AtStation), "session edit: " & st.lastText
    doAssert st.editsAt(g.path).shown.lists[teKilled].len >= 1
    st.shutdown()
  block agentNotWritten:
    # an agent's gather edit at change sends no write: two files never opened, and one
    # remembered, matching that agent's edit of one file
    let cfg = fx.dir / "config-agent"
    block remember:
      var st = start(cfg)
      st.openFile(a)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[^1].base + AtStation], on: true)
      doAssert st.settle(st.allWritten)
      st.shutdown()
    var st = start(cfg)
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    let db = st.recordsFile
    let (sent, contents, rev) = (st.gatherWrites, countsOf(db).contents,
      rowAtDb(db, a).get.edits.get.revision)
    discard st.edits.mgetOrPut(st.editKeyOf(a), FileEdits()).change(teKilled, [AtStation], true)
    st.useLiveAgentLevel(alChange)
    st.onGather(g, teExcluded, true, ["b-shot2.sgy", "c-shot3.sgy", "a-shot1.sgy"], coAgent)
    doAssert st.gatherWrites == sent, "an agent's gather edit sent a write"
    doAssert countsOf(db).contents == contents, "an agent's gather edit made a content"
    doAssert rowAtDb(db, b).isNone and rowAtDb(db, c).isNone
    doAssert rowAtDb(db, a).get.edits.get.revision == rev, "a's revision moved"
    doAssert st.editsAt(b).has(teExcluded, AtStation)
    doAssert not st.editsAt(a).keptOf(AtStation).contains(teExcluded)
    let base = st.showShot(a)
    let one = rowAtDb(db, a).get.edits.get.revision
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed,
      edited: @[base + AtStation], on: true, origin: coAgent)
    doAssert st.settle(st.allWritten and st.editsAt(a).has(teReversed, AtStation) and
      not st.editsAt(a).keptOf(AtStation).contains(teReversed)), st.lastText
    doAssert st.gatherWrites == sent and rowAtDb(db, a).get.edits.get.revision == one,
      "the same agent's edit of one file was written"
    st.shutdown()
  block writeInFlight:
    # the write is started while d is shown, and held, before the gather opens: showing d
    # afterwards would close the gather
    let cfg = fx.dir / "config-inflight"
    var st = start(cfg)
    try:
      st.openFile(d)
      st.joinSurvey(fx)
      pauseHits.store(0)
      pauseRelease.store(0)
      pauseGate = true
      doAssert st.records.send(bulkWriteRequest(st.recordsStore, @[@[pauseOp(1)]])) != NoRequest
      doAssert waitUntil(pauseHits.load >= 1), "the store did not pause"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teExcluded,
        edited: @[st.sessions[^1].base + AtStation], on: true)
      doAssert st.settle(st.editsWriteWait(d).len > 0), "no write in flight: " & st.lastText
      var g = st.gather(dir)
      doAssert "being written" in st.editsWaitTip(g.path) and "d-shot5.sgy" in
        st.editsWaitTip(g.path), "being written: " & st.editsWaitTip(g.path)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[
        g.base + g.indexOf("a-shot1.sgy"), g.base + g.indexOf("d-shot5.sgy")], on: true)
      doAssert "being written" in st.lastText and "d-shot5.sgy" in st.lastText, st.lastText
      doAssert st.gatherSteps(g.path).undo.len == 0, "a refused edit made a step"
      doAssert not st.editsAt(a).has(teKilled, AtStation)
      doAssert not st.editsAt(d).has(teKilled, AtStation)
      pauseRelease.store(1_000_000)
      pauseGate = false
      doAssert st.settle(st.allWritten)
      doAssert not st.editsAt(a).has(teKilled, AtStation), "the refused edit was applied later"
    finally:
      pauseRelease.store(1_000_000)
      pauseGate = false
      st.shutdown()
  block sessionAndStale:
    let cfg = fx.dir / "config-session"
    block remember:
      var st = start(cfg)
      st.openFile(a)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[^1].base + AtStation], on: true)
      doAssert st.settle(st.allWritten)
      st.shutdown()
    var st = start(cfg)
    st.openFile(d)
    st.joinSurvey(fx)
    st.sessionOnly(b)
    # an edit while it is shown, so the gather shows this session's edits of it
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed,
      edited: @[st.shownBase(b) + AtStation], on: true)
    doAssert st.editsAt(b).has(teReversed, AtStation), "b's session edit was not made"
    var g = st.gather(dir)
    st.onGather(g, teKilled, true, ["b-shot2.sgy", "c-shot3.sgy"])
    doAssert st.editsAt(b).has(teKilled, AtStation) and st.editsAt(c).has(teKilled, AtStation)
    st.apply Command(kind: ckUndoEdit, panel: MainPanel)
    doAssert st.settle(not st.editsAt(b).has(teKilled, AtStation) and
      not st.editsAt(c).has(teKilled, AtStation) and st.allWritten), "undo: " & st.lastText
    st.apply Command(kind: ckRedoEdit, panel: MainPanel)
    doAssert st.settle(st.editsAt(b).has(teKilled, AtStation) and
      st.editsAt(c).has(teKilled, AtStation) and st.allWritten), "redo: " & st.lastText
    block other:
      var o = start(cfg)
      o.openFile(a)
      o.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed,
        edited: @[o.sessions[^1].base + AtStation], on: true)
      doAssert o.settle(o.allWritten)
      o.shutdown()
    st.onGather(g, teExcluded, true, ["a-shot1.sgy", "b-shot2.sgy"])
    doAssert st.log.anyIt("another viewSEG changed the edits of a-shot1.sgy" in it.text),
      st.lastText
    doAssert not st.editsAt(a).has(teExcluded, AtStation), "a's step is taken back"
    doAssert st.editsAt(a).has(teReversed, AtStation), "a does not show what was kept"
    doAssert not st.editsAt(b).has(teExcluded, AtStation),
      "the session-only file kept the refused step"
    doAssert st.editsAt(b).has(teKilled, AtStation), "b's earlier step stays"
    doAssert st.editsAt(b).has(teReversed, AtStation), "b's session edit is gone"
    st.apply Command(kind: ckUndoEdit, panel: MainPanel)
    doAssert st.settle(not st.editsAt(b).has(teKilled, AtStation) and
      not st.editsAt(c).has(teKilled, AtStation) and st.allWritten),
      "undo after a refusal: " & st.lastText
    st.apply Command(kind: ckRedoEdit, panel: MainPanel)
    doAssert st.settle(st.editsAt(b).has(teKilled, AtStation) and
      st.editsAt(c).has(teKilled, AtStation) and st.allWritten),
      "redo after a refusal: " & st.lastText
    st.shutdown()
  block appliedInTheStep:
    # The edit is applied before the call returns: no re-read job, so a file opened
    # afterwards cannot be edited while it is being checked. Seen to fail when the
    # edit waited for a check job.
    let cfg = fx.dir / "config-step"
    var st = start(cfg)
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    let before = st.gatherWrites
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[
      g.base + g.indexOf("b-shot2.sgy")], on: true)
    doAssert st.editsAt(b).has(teKilled, AtStation),
      "the edit was not applied in the step that asked it"
    doAssert st.gatherWrites == before + 1, "the write was not sent in that step"
    doAssert not st.jobs.list.anyIt(it.spec.title.startsWith("Check the files")),
      "a re-read job was started"
    doAssert "saved in the background" in st.lastText and "will not take it" in st.lastText,
      st.lastText
    doAssert st.settle(st.allWritten)
    st.shutdown()
  block openKeepsNextWrite:
    # A source open and confirmed takes the edit in memory and in the one request, so
    # its own next write keeps it. Seen to fail when the open file was left out.
    let cfg = fx.dir / "config-open"
    block remember:
      var st = start(cfg)
      st.openFile(a)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[^1].base + AtStation], on: true)
      doAssert st.settle(st.allWritten)
      st.shutdown()
    var st = start(cfg)
    st.openFile(d)
    st.joinSurvey(fx)
    var g = st.gather(dir)
    let side = st.addPanel()
    st.apply Command(kind: ckShowFile, panel: side, path: a)
    let sk = st.findPanel(side)
    doAssert st.settle(sk >= 0 and st.shownFile(sk) >= 0 and
      st.sessions[st.shownFile(sk)].diskPath == a and
      st.remembering(a).state == rsConfirmed and not st.remembering(a).looking),
      "a was not confirmed: " & $st.remembering(a).state & " " & st.lastText
    let before = st.gatherWrites
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed, edited: @[
      g.base + g.indexOf("a-shot1.sgy"), g.base + g.indexOf("b-shot2.sgy")], on: true)
    let content = st.remembering(a).content
    doAssert int64(content) in st.bound and st.bound[int64(content)].writing != NoRequest,
      "the open source was left out of the gather's write (" & $st.remembering(a).state &
      ", " & st.lastText & ")"
    doAssert st.editsAt(a).has(teReversed, AtStation)
    doAssert st.gatherWrites == before + 1, "the open source was a second write"
    doAssert st.settle(st.allWritten and st.gatherEditsWait(g.path).len == 0)
    let base = st.showShot(a)
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teExcluded,
      edited: @[base + AtStation], on: true)
    doAssert st.settle(st.allWritten)
    st.shutdown()
    var o = start(cfg)
    o.openFile(a)
    doAssert o.editsAt(a).has(teReversed, AtStation), "a's own write dropped the gather edit"
    doAssert o.editsAt(a).has(teExcluded, AtStation)
    o.openFile(b)
    doAssert o.editsAt(b).has(teReversed, AtStation), "the closed source was not stored"
    o.shutdown()
  block checkedRefusesWhole:
    # A source being checked when the edit is asked refuses the whole edit. Nothing is
    # written, and the edit is not applied after the check ends.
    let cfg = fx.dir / "config-checking"
    var st = start(cfg)
    try:
      st.openFile(d)
      st.joinSurvey(fx)
      var g = st.gather(dir)
      laneHold.close()
      discard st.jobs.submit(JobSpec(title: "Holds the lane", lane: jlInteractive),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}:
          laneHold.waitAt(ctx))
      let side = st.addPanel()
      st.apply Command(kind: ckShowFile, panel: side, path: b)
      afterHold.close()
      discard st.jobs.submit(JobSpec(title: "Holds after the open", lane: jlInteractive),
        proc (ctx: JobContext) {.gcsafe.} =
        {.cast(gcsafe).}:
          afterHold.waitAt(ctx))
      laneHold.open()
      doAssert waitUntil(st.jobs.list.anyIt(it.spec.title == "Holds after the open" and
        it.state == jsRunning)), "the second holder did not take the lane"
      doAssert st.settle(st.jobs.list.anyIt(it.spec.title.startsWith(
        "Look up what is remembered about") and it.state == jsQueued)),
        "the lookup was not queued"
      doAssert "being checked" in st.editsWaitTip(b), st.editsWaitTip(b)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[
        g.base + g.indexOf("b-shot2.sgy"), g.base + g.indexOf("a-shot1.sgy")], on: true)
      doAssert "being checked" in st.lastText and "b-shot2.sgy" in st.lastText, st.lastText
      doAssert st.gatherSteps(g.path).undo.len == 0, "a refused edit made a step"
      doAssert not st.editsAt(a).has(teKilled, AtStation)
      doAssert not st.editsAt(b).has(teKilled, AtStation)
      afterHold.open()
      doAssert st.settle(st.decided(b) and st.jobs.active.len == 0)
      doAssert not st.editsAt(b).has(teKilled, AtStation), "the refused edit was applied later"
      doAssert not st.editsAt(a).has(teKilled, AtStation)
    finally:
      laneHold.open()
      afterHold.open()
      st.shutdown()

proc olderGather(dir: string) =
  ## Two gathers read two contents of a file not open (f1 rewritten between them): an edit on the
  ## older one touching f1 is refused, the whole edit, naming f1, before anything changes, and
  ## never holds f1 for its older content; one not touching f1 is made; the newer gather edits f1.
  ## Kept (written) and for this session only. Seen to fail with the refusal by `current` taken
  ## out of `ask` (`holds` alone, as before): "the older gather's edit of f1 was not refused".
  createDir(dir)
  let paths = @[dir / "f0.sgy", dir / "f1.sgy"]
  for i, p in paths: smallFile(p, char(ord('a') + i))
  let (t0, t1) = (shotTrace(0), shotTrace(1))
  for keep in [true, false]:
    smallFile(paths[1], 'b')
    var ge = GatherEdits()
    var edits = initTable[string, FileEdits]()
    var parked = initTable[int64, FileEdits]()
    let (older, newer) = (gatherSession([0, 1]), gatherSession([0, 1]))
    var first = looksOf(paths, ssRemembered)
    for f in 0 .. 1: (first[f].content, first[f].revision) = (ContentId(40 + f), 1'i64)
    ge.seen(first, edits, parked)
    var changed: seq[string]
    var said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true,
      edited: @[older.base, older.base + 1]), older, first, edits, paths = changed, keep = keep)
    doAssert said.startsWith("Edited"), said
    if keep:
      var entries: seq[WriteEntry]
      doAssert ge.writeOps(changed, first, paths, newSeq[OpenedWrite](2), edits,
        entries).len == 2
      ge.noteSent(RequestId(70), entries)
      var w = ""
      discard ge.taken(Answer(request: RequestId(70), kind: akOk, results: @[
        WriteResult(edits: EditsWrite(outcome: ewWritten, revision: 2)),
        WriteResult(edits: EditsWrite(outcome: ewWritten, revision: 2))]), edits, parked, w)
    smallFile(paths[1], 'y')
    let second = looksOf(paths)
    ge.seen(second, edits, parked)
    doAssert paths[1] notin edits and 41'i64 in parked, "f1's edits did not leave"
    let steps = edits[paths[0]].steps.undos
    said = ge.run(Command(kind: ckEdit, edit: teExcluded, on: true,
      edited: @[older.base, older.base + 1]), older, first, edits, paths = changed, keep = keep)
    doAssert said == "refused: f1.sgy has changed on disk since this gather read it: gather " &
      "again", "the older gather's edit of f1 was not refused (keep " & $keep & "): " & said
    doAssert not edits[paths[0]].has(teExcluded, t0) and edits[paths[0]].steps.undos == steps,
      "the refused edit changed f0"
    doAssert paths[1] notin edits and paths[1] notin ge.held, "f1 held for its older content"
    doAssert parked[41'i64].has(teKilled, t1) and not parked[41'i64].has(teExcluded, t1),
      "the refused edit reached f1's parked edits"
    said = ge.run(Command(kind: ckUndoEdit), older, first, edits, paths = changed, keep = keep)
    doAssert "f1.sgy has changed on disk since this gather read it" in said,
      "undo on the older gather touching f1: " & said
    said = ge.run(Command(kind: ckEdit, edit: teExcluded, on: true, edited: @[older.base]),
      older, first, edits, paths = changed, keep = keep)
    doAssert said.startsWith("Edited") and edits[paths[0]].has(teExcluded, t0),
      "an edit on the older gather not touching f1: " & said
    said = ge.run(Command(kind: ckEdit, edit: teReversed, on: true, edited: @[newer.base + 1]),
      newer, second, edits, paths = changed, keep = keep)
    doAssert said.startsWith("Edited") and edits[paths[1]].has(teReversed, t1),
      "the newer gather's edit of f1: " & said
    doAssert paths[1] in ge.held and ge.holds(second[1]) and not ge.holds(first[1]),
      "f1 not held for its newer content"
    said = ge.run(Command(kind: ckEdit, edit: teExcluded, on: true, edited: @[older.base + 1]),
      older, first, edits, paths = changed, keep = keep)
    doAssert said.startsWith("refused: f1.sgy has changed on disk since this gather read it"),
      "the older gather's edit of f1 after the newer one's: " & said
    doAssert not edits[paths[1]].has(teExcluded, t1)
  block opened:
    # f0 opened holding other content than a gather read, with no edits of it held: an edit on
    # that gather touching f0 is refused as well. Seen to fail with `seen` on opening not
    # noting the content ("the open's newer content").
    var ge = GatherEdits()
    var edits = initTable[string, FileEdits]()
    var parked = initTable[int64, FileEdits]()
    let older = gatherSession([0, 1])
    let first = looksOf(paths)
    ge.seen(first, edits, parked)
    smallFile(paths[0], 'o')
    ge.seen(paths[0], looksOf(@[paths[0]])[0].identity, edits, parked)
    var changed: seq[string]
    let said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[older.base]),
      older, first, edits, paths = changed)
    doAssert said.startsWith("refused: f0.sgy has changed on disk since this gather read it"),
      "the open's newer content: " & said
    doAssert paths[0] notin edits and paths[0] notin ge.held

proc leftWhileWritten(dir: string) =
  ## A not-open source's gather edit is being written when the file is seen holding other
  ## content: opened, and gathered again. The write must not bind the path (a later edit of the
  ## content read now would be stored for the old one), and a refused write is taken back in the
  ## parked edits. Seen to fail with `taken` binding the path after `leave` ("bound the path that
  ## left") and with the refusal not reaching the parked edits ("the refused edit stayed parked").
## A write that comes back is forgotten, so the next write of the file binds ("a later write was
## not bound").
  createDir(dir)
  let paths = @[dir / "f0.sgy", dir / "f1.sgy", dir / "f2.sgy"]
  for i, p in paths: smallFile(p, char(ord('a') + i))
  let s = gatherSession([0, 1, 2])
  let t2 = shotTrace(2)
  proc edited(fill: char; refuse: bool; how: string) =
    var ge = GatherEdits()
    var edits = initTable[string, FileEdits]()
    var parked = initTable[int64, FileEdits]()
    var mine = looksOf(paths)
    mine[2].standing = ssRemembered
    (mine[2].content, mine[2].revision) = (ContentId(21), 1'i64)
    var changed: seq[string]
    let said = ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 2]),
      s, mine, edits, paths = changed)
    doAssert said.startsWith("Edited"), said
    var entries: seq[WriteEntry]
    let ops = ge.writeOps(changed, mine, paths, newSeq[OpenedWrite](3), edits, entries)
    doAssert ops.len == 1 and ops[0].id == ContentId(21), how & ": " & $ops.len
    ge.noteSent(RequestId(90), entries)
    smallFile(paths[2], fill)
    if how == "opened":
      ge.seen(paths[2], looksOf(@[paths[2]])[0].identity, edits, parked)
    else:
      ge.seen(looksOf(paths), edits, parked)
    doAssert paths[2] notin edits and 21'i64 in parked and parked[21'i64].has(teKilled, t2),
      how & ": edits did not leave"
    var saidW = ""
    if refuse:
      discard ge.taken(Answer(request: RequestId(90), kind: akOk, results: @[
        WriteResult(edits: EditsWrite(outcome: ewConflict, stored: some(EditsRow(revision: 4,
          changedAt: 1))))]), edits, parked, saidW)
      doAssert not parked[21'i64].has(teKilled, t2), "the refused edit stayed parked (" & how & ")"
      var now = looksOf(paths)
      changed.setLen 0
      let again = ge.run(Command(kind: ckEdit, edit: teExcluded, on: true,
        edited: @[s.base + 2]), s, now, edits, paths = changed)
      doAssert again.startsWith("Edited"), how & ": " & again
      var later: seq[WriteEntry]
      let ops2 = ge.writeOps(changed, now, paths, newSeq[OpenedWrite](3), edits, later)
      doAssert ops2.len == 1 and ops2[0].kind == wkMake, "bound the path that left (" & how & ")"
      ge.noteSent(RequestId(91), later)
      discard ge.taken(Answer(request: RequestId(91), kind: akOk, results: @[
        WriteResult(id: ContentId(30), done: true,
          edits: EditsWrite(outcome: ewWritten, revision: 1))]), edits, parked, saidW)
      changed.setLen 0
      discard ge.run(Command(kind: ckEdit, edit: teReversed, on: true, edited: @[s.base + 2]),
        s, now, edits, paths = changed)
      var after: seq[WriteEntry]
      let ops3 = ge.writeOps(changed, now, paths, newSeq[OpenedWrite](3), edits, after)
      doAssert ops3.len == 1 and ops3[0].kind == wkEdits and ops3[0].id == ContentId(30),
        "a later write was not bound (" & how & ")"
    else:
      discard ge.taken(Answer(request: RequestId(90), kind: akOk, results: @[
        WriteResult(edits: EditsWrite(outcome: ewWritten, revision: 2))]), edits, parked, saidW)
      doAssert parked[21'i64].has(teKilled, t2), how & ": a kept edit left its content"
      var now = looksOf(paths)
      changed.setLen 0
      let again = ge.run(Command(kind: ckEdit, edit: teExcluded, on: true,
        edited: @[s.base + 2]), s, now, edits, paths = changed)
      doAssert again.startsWith("Edited"), how & ": " & again
      var later: seq[WriteEntry]
      let ops2 = ge.writeOps(changed, now, paths, newSeq[OpenedWrite](3), edits, later)
      let kind = if ops2.len == 0: "none" else: $ops2[0].kind
      doAssert ops2.len == 1 and ops2[0].kind == wkMake, "bound the path that left (" & how &
        "): " & kind
      ge.noteSent(RequestId(91), later)
      discard ge.taken(Answer(request: RequestId(91), kind: akOk, results: @[
        WriteResult(id: ContentId(30), done: true,
          edits: EditsWrite(outcome: ewWritten, revision: 1))]), edits, parked, saidW)
      changed.setLen 0
      let third = ge.run(Command(kind: ckEdit, edit: teReversed, on: true,
        edited: @[s.base + 2]), s, now, edits, paths = changed)
      doAssert third.startsWith("Edited"), how & ": " & third
      var after: seq[WriteEntry]
      let ops3 = ge.writeOps(changed, now, paths, newSeq[OpenedWrite](3), edits, after)
      doAssert ops3.len == 1 and ops3[0].kind == wkEdits and ops3[0].id == ContentId(30),
        "a later write was not bound (" & how & ")"
  edited('q', false, "opened")
  edited('r', false, "gathered")
  edited('s', true, "opened")
  edited('t', true, "gathered")
  block failed:
    var ge = GatherEdits()
    var edits = initTable[string, FileEdits]()
    var parked = initTable[int64, FileEdits]()
    var mine = looksOf(paths)
    mine[2].standing = ssRemembered
    (mine[2].content, mine[2].revision) = (ContentId(21), 1'i64)
    var changed: seq[string]
    doAssert ge.run(Command(kind: ckEdit, edit: teKilled, on: true, edited: @[s.base + 2]),
      s, mine, edits, paths = changed).startsWith("Edited")
    var entries: seq[WriteEntry]
    discard ge.writeOps(changed, mine, paths, newSeq[OpenedWrite](3), edits, entries)
    ge.noteSent(RequestId(90), entries)
    smallFile(paths[2], 'u')
    ge.seen(paths[2], looksOf(@[paths[2]])[0].identity, edits, parked)
    var saidW = ""
    discard ge.taken(Answer(request: RequestId(90), kind: akFailed, why: "store"),
      edits, parked, saidW)
    var now = looksOf(paths)
    changed.setLen 0
    discard ge.run(Command(kind: ckEdit, edit: teExcluded, on: true, edited: @[s.base + 2]),
      s, now, edits, paths = changed)
    var later: seq[WriteEntry]
    let ops2 = ge.writeOps(changed, now, paths, newSeq[OpenedWrite](3), edits, later)
    doAssert ops2.len == 1 and ops2[0].kind == wkMake, "bound the path that left (failed)"
    ge.noteSent(RequestId(91), later)
    discard ge.taken(Answer(request: RequestId(91), kind: akOk, results: @[
      WriteResult(id: ContentId(30), done: true,
        edits: EditsWrite(outcome: ewWritten, revision: 1))]), edits, parked, saidW)
    changed.setLen 0
    discard ge.run(Command(kind: ckEdit, edit: teReversed, on: true, edited: @[s.base + 2]),
      s, now, edits, paths = changed)
    var after: seq[WriteEntry]
    let ops3 = ge.writeOps(changed, now, paths, newSeq[OpenedWrite](3), edits, after)
    doAssert ops3.len == 1 and ops3[0].kind == wkEdits and ops3[0].id == ContentId(30),
      "a later write was not bound (failed)"

proc main*() =
  let dir = getTempDir() / "tgatheredits-" & $getCurrentProcessId()
  createDir(dir)
  try:
    leftWhileWritten(dir / "left")
    olderGather(dir / "older")
    module(dir)
    manySources(dir / "many")
  finally:
    removeDir(dir)
  withFixtures fx:
    program(fx)
    agentLevels(fx)
  echo "tgatheredits: ok"

when isMainModule:
  main()
