## What is remembered about a file in the records database (`core/records`), through
## `core/state`, run after run (each run an `AppState` of its own, shut down as at a quit):
##
## - a file's kills, reversals and all-reversed (the user's; an agent's is not kept) are written
##   while the program runs (read from the database by a connection of the test's own before the
##   quit), and the next run brings them back under another name, confirmed by the stamp (size,
##   first and last 64 KiB, modification time) with no hash, the history empty;
## - a file rewritten while the program runs (another content, the same size, a later time) and
##   opened again loses the edits made on its earlier content, said ("was rewritten"); it is new,
##   and the earlier content's edits are offered (Project window): Apply brings them as one step
##   (Undo takes it off), Forget removes them from the database; the next run shows nothing on it;
## - the same, then an edit: a new content is made for it, beside the earlier one, and the next
##   run brings back that edit and not the earlier content's;
## - a file only touched (its time later, its content the same) is checked by the hash of every
##   byte: meanwhile an edit is refused with words and nothing remembered is shown; once the hash
##   confirms it its all-reversed comes, and a reversal then does what the user sees (it is never
##   applied to a base that changed under it);
## - rewrites seen by a later run: another size, the same size with other first bytes, and the
##   same size and ends with another middle (checked, then new, said: "holds other content");
## - two programs on one database: the second's write conflicts with the first's, is merged
##   (both edits kept), and both are told;
## - a database that cannot be opened: said once, and edits work for the session, nothing
##   written.
##
## Seen to fail: with `detach` not called when an open file's stamp moved, "the rewrite was not
## said"; with `refusesEdits` not asked by `editTraces`, "the reversal was taken while the file
## was checked"; with `takeTheirs` taking the stored row as it is (no merge), "the second
## program's merge lost a kill".

import std/[options, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[edits, state]
import utils/[fixtures, records, steps, waiting]

const
  Time0 = 1_700_000_000.0
  Traces = 30

proc shotFile(path: string; record: int64; time: float64; samples = 16; bump = 0'f32;
    traces = Traces; bumpTrace = -1) =
  ## A shot of `traces` traces of `samples` samples; `bump` added to every sample (to trace
  ## `bumpTrace` only, when it is not -1): another content of the same size.
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  for ch in 1 .. traces:
    var k = initTraceKeys()
    k.record = float64(record)
    k.channel = float64(ch)
    k.srcPoint = 1000.0 + float64(record)
    k.time = time
    (k.intervalUs, k.status) = (2000.0, tsLive)
    var buf = newSeq[float32](samples)
    for i in 0 ..< samples:
      buf[i] = float32(int(record) * 1000 + ch * 10) + float32(i) * 0.37'f32
      if bumpTrace < 0 or bumpTrace == ch - 1: buf[i] += bump
    w.writeTrace(k, buf)
  doAssert w.close().len == 0

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc shownPath(st: AppState): string =
  let i = st.shownFile(0)
  if i >= 0: st.sessions[i].path else: ""

proc openFile(st: var AppState; path: string) =
  ## Shows `path` in the main panel and waits until what is remembered of it is decided.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.anyIt(it.path == path and not it.derived) and
    st.shownPath == path and st.decided(path) and not st.remembering(path).looking),
    "not opened: " & path & " (" & $st.recordState(path) & ")"

proc shownSession(st: AppState): Session =
  st.sessions[st.shownFile(0)]

proc edit(st: var AppState; edit: TraceEdit; trace: int; on = true; by = coWindow) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: edit,
    edited: @[st.shownSession.base + trace], on: on, origin: by)

proc said(st: AppState; words: string; severity = sevInfo): int =
  for e in st.log:
    if words in e.text and e.severity == severity: inc result

proc written(st: var AppState): bool =
  ## Every edit handed to the store thread and answered, and no hash under way.
  st.settle(st.allWritten and st.jobs.active.len == 0)

proc rewrite(path: string; bump: float32; samples = 16; bumpTrace = -1; traces = Traces;
    record = 2'i64; time = Time0 + 201) =
  ## Another content at `path`, written 9 s later than the one there.
  let was = getLastModificationTime(path)
  removeFile(path)
  shotFile(path, record, time, samples = samples, bump = bump, bumpTrace = bumpTrace,
    traces = traces)
  setLastModificationTime(path, was + initDuration(seconds = 9))

proc main*() =
  installSteps()
  withFixtures fx:
    let dir = fx.dir / "shots"
    createDir(dir)
    let config = fx.dir / "config"

    block rememberedByContent:
      let a = dir / "a.sgy"
      shotFile(a, 1, Time0)
      block firstRun:
        var st = start(config)
        doAssert st.settle(st.recordsReady), $st.recordsStatus
        st.openFile(a)
        doAssert st.recordState(a) == rsNew
        st.edit(teKilled, 3)
        st.edit(teReversed, 5)
        st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
        st.agentLevel = alChange # (from keep up an agent's edit is remembered)
        st.edit(teKilled, 7, by = coAgent)
        doAssert st.written
        doAssert st.recordState(a) == rsConfirmed
        # on disk before the quit: what a crash now would leave
        let l = editsAt(config, a)
        doAssert l.lists[teKilled] == @[3], "the agent's kill was remembered: " & dumpRows(config)
        doAssert l.lists[teReversed] == @[5] and l.allReversed, dumpRows(config)
        doAssert rowAt(config, a).get.full.isSome, "the content has no hash of every byte"
        st.shutdown()
      let b = dir / "renamed.sgy"
      moveFile(a, b)
      block renamed:
        var st = start(config)
        holdStep("reading every byte") # none is taken: the stamp proves the content
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
        doAssert st.settle(st.shownPath == b and st.decided(b))
        doAssert st.recordState(b) == rsConfirmed, $st.recordState(b)
        doAssert st.editsOf(0).has(teKilled, 3) and st.editsOf(0).has(teReversed, 5),
          "the kill came at once"
        doAssert not st.editsOf(0).has(teKilled, 7), "the agent's kill came back"
        doAssert st.editsOf(0).allReversed and st.panel(MainPanel).layers[0].reversed
        doAssert not st.editsOf(0).canUndo, "the history is the session's"
        doAssert inStep("reading every byte").len == 0, "a hash was taken"
        releaseStep("reading every byte")
        doAssert st.written
        doAssert countsIn(config).contents == 1, dumpRows(config)
        doAssert sightingsIn(config).anyIt(it.path == b and it.name == "renamed.sgy")
        st.shutdown()

    let b = dir / "b-shot2.sgy"
    let c = dir / "c-shot3.sgy"
    proc firstRun(reverseAll: bool) =
      ## Run 1 of the rv1 scenarios: b's trace 4 killed (or all reversed), and hashed.
      removeDir(config)
      shotFile(b, 2, Time0 + 200)
      shotFile(c, 3, Time0 + 100)
      setLastModificationTime(b, initTime(1_700_000_000, 0))
      var st = start(config)
      st.openFile(b)
      if reverseAll:
        st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
      else:
        st.edit(teKilled, 4)
      doAssert st.written
      doAssert rowAt(config, b).get.full.isSome
      st.shutdown()

    block control:
      firstRun(reverseAll = false)
      block run2:
        var st = start(config)
        st.openFile(b)
        doAssert st.recordState(b) == rsConfirmed and st.editsOf(0).has(teKilled, 4)
        st.openFile(c)
        rewrite(b, 0.5)
        let before = st.said("was rewritten", sevWarning)
        st.openFile(b)
        doAssert st.said("was rewritten", sevWarning) == before + 1,
          "the rewrite was not said"
        doAssert st.recordState(b) == rsNew, $st.recordState(b)
        doAssert not st.editsOf(0).has(teKilled, 4),
          "the rewritten file shows the earlier content's kill"
        # the earlier content's edits, offered
        let offers = st.earlierOf(b)
        doAssert offers.len == 1 and offers[0].edits.lists[teKilled] == @[4] and
          not offers[0].unconfirmed, $offers.len
        st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: offers[0].doc)
        doAssert st.editsOf(0).has(teKilled, 4), "Apply did not bring the kill"
        st.apply Command(kind: ckUndoEdit, panel: MainPanel)
        doAssert not st.editsOf(0).has(teKilled, 4), "Undo did not take the applied kill off"
        let before2 = countsIn(config).contents
        st.apply Command(kind: ckForgetFiles, forget: @[offers[0].doc])
        doAssert st.earlierOf(b).len == 0
        doAssert st.written
        doAssert countsIn(config).contents == before2 - 1, dumpRows(config)
        doAssert st.said("Forgot", sevInfo) == 1
        st.shutdown()
      block run3:
        var st = start(config)
        st.openFile(b)
        doAssert st.recordState(b) == rsNew and not st.editsOf(0).has(teKilled, 4)
        doAssert st.earlierOf(b).len == 0, "the forgotten offer came back"
        st.shutdown()

    block openedChanged:
      firstRun(reverseAll = false)
      var made: int64
      block run2:
        var st = start(config)
        st.openFile(b)
        let first = st.remembering(b).content
        st.openFile(c)
        rewrite(b, 0.5)
        st.openFile(b)
        doAssert st.recordState(b) == rsNew and not st.editsOf(0).has(teKilled, 4)
        st.edit(teReversed, 4)
        doAssert st.written
        made = st.remembering(b).content
        doAssert st.recordState(b) == rsConfirmed and made != 0 and made != first
        doAssert countsIn(config).contents == 2, dumpRows(config)
        st.shutdown()
      block run3:
        var st = start(config)
        st.openFile(b)
        doAssert st.remembering(b).content == made
        doAssert st.editsOf(0).has(teReversed, 4) and not st.editsOf(0).has(teKilled, 4)
        st.shutdown()

    block touchedCheckedFirst:
      firstRun(reverseAll = true)
      setLastModificationTime(b, getLastModificationTime(b) + initDuration(seconds = 9))
      var st = start(config)
      holdStep("reading every byte")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: b)
      doAssert st.settle(st.shownPath == b and st.recordState(b) == rsChecking and
        inStep("reading every byte").len == 1), $st.recordState(b)
      doAssert st.editsChecking(b) and "being checked" in st.checkingWords(b)
      doAssert not st.editsOf(0).allReversed, "a remembered edit is shown while it is checked"
      st.edit(teReversed, 4, on = true)
      doAssert not st.editsOf(0).has(teReversed, 4),
        "the reversal was taken while the file was checked"
      doAssert st.said("its edits wait", sevWarning) == 1
      releaseStep("reading every byte")
      doAssert st.settle(st.recordState(b) == rsConfirmed)
      doAssert st.editsOf(0).allReversed and st.editsOf(0).effectivelyReversed(4)
      st.edit(teReversed, 4, on = not st.editsOf(0).has(teReversed, 4))
      doAssert not st.editsOf(0).effectivelyReversed(4), "the reversal was inverted"
      doAssert st.written
      st.shutdown()

    block rewritesSeenLater:
      # a file of about 480 KiB, so that its middle is past its first and last 64 KiB
      proc variant(name: string; change: proc (path: string)): AppState =
        removeDir(config)
        let x = dir / name
        shotFile(x, 5, Time0, samples = 4000)
        var st = start(config)
        st.openFile(x)
        st.edit(teKilled, 2)
        doAssert st.written
        st.shutdown()
        change(x)
        result = start(config)
      let other = dir / "other-size.sgy"
      var st = variant("other-size.sgy", proc (p: string) = rewrite(p, 0, samples = 4000,
        traces = Traces + 1))
      st.openFile(other)
      doAssert st.recordState(other) == rsNew and st.editsOf(0).isEmpty
      st.shutdown()
      let ends = dir / "other-ends.sgy"
      st = variant("other-ends.sgy", proc (p: string) = rewrite(p, 1, samples = 4000,
        bumpTrace = 0, record = 5, time = Time0))
      st.openFile(ends)
      doAssert st.recordState(ends) == rsNew and st.editsOf(0).isEmpty
      doAssert st.said("holds other content", sevWarning) == 0
      st.shutdown()
      let middle = dir / "other-middle.sgy"
      st = variant("other-middle.sgy", proc (p: string) = rewrite(p, 1, samples = 4000,
        bumpTrace = 15, record = 5, time = Time0))
      holdStep("reading every byte")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: middle)
      doAssert st.settle(st.shownPath == middle and st.recordState(middle) == rsChecking)
      st.edit(teKilled, 9)
      doAssert st.editsOf(0).isEmpty and st.said("its edits wait", sevWarning) == 1
      releaseStep("reading every byte")
      doAssert st.settle(st.recordState(middle) == rsNew)
      doAssert st.editsOf(0).isEmpty
      doAssert st.said("holds other content", sevWarning) == 1
      st.edit(teKilled, 9)
      doAssert st.editsOf(0).has(teKilled, 9), "an edit is refused once the file is decided"
      doAssert st.written
      doAssert countsIn(config).contents == 2, dumpRows(config)
      st.shutdown()

    block twoPrograms:
      removeDir(config)
      let x = dir / "two.sgy"
      shotFile(x, 7, Time0)
      var one = start(config)
      one.openFile(x)
      one.edit(teKilled, 3)
      doAssert one.written
      var two = start(config)
      two.openFile(x)
      doAssert two.recordState(x) == rsConfirmed and two.editsOf(0).has(teKilled, 3)
      one.edit(teKilled, 6)
      doAssert one.written
      two.edit(teKilled, 8) # expects the row as it read it: another program wrote since
      doAssert two.settle(two.said("Another viewSEG changed", sevInfo) == 1 and two.allWritten)
      doAssert two.editsOf(0).has(teKilled, 6) and two.editsOf(0).has(teKilled, 8) and
        two.editsOf(0).has(teKilled, 3), "the second program's merge lost a kill"
      doAssert editsAt(config, x).lists[teKilled] == @[3, 6, 8], dumpRows(config)
      doAssert one.settle(one.editsOf(0).has(teKilled, 8)), "the first program was not told"
      doAssert one.said("Another viewSEG changed", sevInfo) >= 1
      one.shutdown()
      two.shutdown()

    block unavailable:
      removeDir(config)
      createDir(config)
      writeFile(config / "records", "a file where the folder would be")
      let x = dir / "alone.sgy"
      shotFile(x, 8, Time0)
      var st = start(config)
      doAssert st.settle(st.recordsStatus.state == ssUnavailable), $st.recordsStatus
      doAssert st.said("cannot be kept in this run", sevWarning) == 1
      st.openFile(x)
      doAssert st.recordState(x) == rsSession
      st.edit(teKilled, 2)
      doAssert st.editsOf(0).has(teKilled, 2)
      st.shutdown()
      doAssert not fileExists(recordsFileIn(config))
      doAssert st.said("cannot be kept in this run", sevWarning) == 1

when isMainModule:
  main()
