## What the user forces a file to be treated as (`ckTreatAs`): its kind of recording and the
## order of its traces, shown in the Files panel with a mark and the automatic answer, kept in
## the records database per content (one column and one time per part: kind, grouping, sort
## inside it) and read back with the kinds when the folder is listed again. A choice on a listed
## file is kept by a look-up of its content (made when there is none; the hash of every byte only
## when contents of its size and ends are remembered and the stamp proves none); on an open file
## bound to a content it is written at once. Each part is its own: a second program's choice of
## another part stays. An agent's choice is kept as the user's at keep and write; at change it is
## for the session only, and the user's choice replaces it. A
## choice found in a content the stamp does not prove is shown as not in use until the file's
## hash says whose it is. A look-up left at the quit or stopped is said. A forced kind is what
## the slice dialog's refusal and the slice job go by; forced continuous where the start times
## cannot be read takes the traces end to end and says so.
##
## Seen to fail with a deliberate fault: with `endToEndTimes` giving the file's own times, "the
## slice did not follow end to end"; with the sentence of the segment times written twice, it was
## counted twice; with the end-to-end sentence saying the start times "could not be read", the
## words were not those of a file whose starts are the same; without the check of the first start
## time, a file of starts at the epoch was sliced from 1970; returning early when the user's
## choice did not change, the user's pick after an agent's did nothing; without the check of the
## path, a missing, unlisted or non-seismic file took a choice; a look-up left at the quit was
## said nowhere. With the records database held between its file and its schema and read as
## soon as the file was there, `written` without the wait for it let the read find schema 0; with
## the look-up of an opened file made slow and no wait for it, the forced kind was refused and
## "the refusal did not follow the forced kind". With only the window's choice kept
## (`keeps(cmd.origin)`), "the agent's choice was not written at keep"; with every choice kept,
## "an agent's choice is kept" (at change).

import std/[importutils, options, os, sequtils, strutils, tables, times]
import parseSEG
import viewSEG/core/state {.all.}
import viewSEG/core/reads/files
import viewSEG/core/[agentlevel, cutgather, edits, filelist, identity, jobs, recordingkind, shotlog,
  traceorder, treatas]
import viewSEG/core/cutgatherjobs {.all.}
import viewSEG/view/[filetable, recordingwords]
import utils/[fixtures, kindfiles, records, waiting]

privateAccess(AppState)

func entry(name: string; kind: RecordingKind; order: TraceOrder; treat = TreatAs()): FileEntry =
  FileEntry(path: "/d/" & name, name: name, kind: fkSegd, size: 1, kindState: ksKnown,
    recording: kind, traceOrder: order, treat: treat)

proc appIn(dir: string): AppState =
  result = initAppState()
  result.rememberFilesIn(dir)

proc listed(st: AppState; n: int): bool =
  not st.fileList.scanning and st.fileList.entries.len == n and
    st.fileList.entries.allIt(it.kindState != ksUnread) and st.kindJob == NoJob

proc written(st: var AppState): bool =
  ## The records database open (its file can be there before its schema is), every look-up of
  ## a choice ended, no job left, and every write answered.
  st.settle(st.recordsReady and st.treatJobs.len == 0 and st.jobs.active.len == 0 and
    st.allWritten)

proc openFile(st: var AppState; path: string) =
  ## Shows `path` in the main panel and waits until what is remembered of it is decided.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == canonical(path) and
    st.decided(canonical(path)) and not st.remembering(canonical(path)).looking),
    "not opened: " & path & " (" & $st.recordState(canonical(path)) & ")"

proc kill(st: var AppState; trace: int) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
    edited: @[st.sessions[^1].base + trace], on: true, origin: coWindow)

proc lookUpLanes(st: AppState): seq[JobLane] =
  ## The lanes of the jobs that looked up what the files are treated as, in order.
  for j in st.jobs.list:
    if j.spec.title.startsWith("Remember what"): result.add j.spec.lane

proc main*() =
  block theWordsAndTheMark:
    let auto = TraceOrder(grouping: tgNone, subSort: tsByStation)
    var e = entry("a.sgd", rkShotGather, auto)
    doAssert kindText(e) == "Shot" and orderText(e) == "Station"
    doAssert kindTip(e) == "Shot gather"
    e.treat.kind = some rkReceiverSliced
    doAssert e.recordingOf == some(rkReceiverSliced) and e.autoRecordingOf == some(rkShotGather)
    doAssert kindText(e) == "Sliced *", kindText(e)
    doAssert kindTip(e) == "Time-sliced receiver gather. Set by you: right-click to return to " &
      "automatic. Automatic says: Shot gather.", kindTip(e)
    e.treat.grouping = some tgByFlag
    doAssert orderText(e) == "Flag · station *", orderText(e)
    doAssert orderTip(e).startsWith("Traces are grouped by flag") and
      "Set by you: right-click to return to automatic. Automatic says: Traces are sorted " &
      "by station." in orderTip(e), orderTip(e)
    # a file not read yet shows what is forced, and none of the rest
    let unread = FileEntry(path: "/d/u.sgd", name: "u.sgd", kind: fkSegd, size: 1,
      treat: TreatAs(kind: some rkReceiverContinuous))
    doAssert kindText(unread) == "Continuous *" and kindTip(unread).endsWith(
      "Automatic says: not read yet."), kindTip(unread)
    doAssert orderText(unread) == "" and orderText(e) != ""
    # sorted by the words shown: the forced kind counts as the kind
    var list = FileList(gen: 1, revision: 1)
    var forcedCont = entry("b.sgd", rkShotGather, auto, TreatAs(kind: some rkReceiverContinuous))
    list.merge([entry("a.sgd", rkReceiverSliced, auto), forcedCont,
      entry("c.sgd", rkShotGather, auto)])
    var t: FileTable
    t.update(list, "", FileOrder(column: fcKind))
    var names: seq[string] = @[]
    for r in t.rows: names.add list.entries[r].name
    doAssert names == @["b.sgd", "c.sgd", "a.sgd"], $names

  block theSegmentTimesAreSaidOnce:
    let lines = cutLines(CutResult(ok: true, segmentsFromHeaders: true), initCutOptions(1000, 0))
    doAssert lines.countIt(it == "Segment times were read from the trace headers.") == 1, $lines

  block aForcedKindChangesTheRefusalAndTheOrderIsShown:
    let auto = RecordingFacts(ready: true, kind: rkShotGather,
      order: TraceOrder(grouping: tgNone, subSort: tsByStation))
    doAssert cutRefusal(auto).len > 0 and "You set" notin cutRefusal(auto)
    let asContinuous = auto.applied(TreatAs(kind: some rkReceiverContinuous))
    doAssert cutRefusal(asContinuous) == "" and asContinuous.forced
    let continuous = RecordingFacts(ready: true, kind: rkReceiverContinuous)
    let asSliced = continuous.applied(TreatAs(kind: some rkReceiverSliced))
    doAssert "time-sliced" in cutRefusal(asSliced) and "You set this kind" in cutRefusal(asSliced)
    doAssert auto.applied(TreatAs(grouping: some tgByFlag)).order ==
      TraceOrder(grouping: tgByFlag, subSort: tsByStation)
    doAssert not auto.applied(TreatAs()).forced
    # a part forced leaves the other part's "inside each record" as it was
    let inRec = TraceOrder(grouping: tgByFlag, subSort: tsByStation, sortInRecords: true,
      groupInRecords: true)
    doAssert applied(inRec, TreatAs(grouping: some tgByComponent)) == TraceOrder(
      grouping: tgByComponent, subSort: tsByStation, sortInRecords: true)
    doAssert applied(inRec, TreatAs(subSort: some tsByTime)) == TraceOrder(
      grouping: tgByFlag, subSort: tsByTime, groupInRecords: true)

  withFixtures fx:
    let config = fx.dir / "config"
    let dir = fx.dir / "folder"
    let cont = writeSpecs(dir, "a", [spec(0, 0), spec(0, 1000), spec(0, 2000)])
    let shot = writeSpecs(dir, "c", [spec(0, 0), spec(1, 0), spec(2, 0)])
    var st = appIn(config)

    block forcingEachKindAndClearingIt:
      st.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert st.settle(st.listed(2)), "the kinds were not read"
      let i = st.fileList.find(canonical(shot))
      for k in RecordingKind:
        st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: kindName(k))
        doAssert st.fileList.entries[i].recordingOf == some(k), "the row did not take the " &
          "forced kind"
        doAssert st.fileList.entries[i].autoRecordingOf == some(rkShotGather)
        doAssert st.treatOf(shot).kind == some(k)
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "automatic")
      doAssert st.fileList.entries[i].recordingOf == some(rkShotGather)
      doAssert not st.treatOf(shot).isSet
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "wide") # refused, in words
      st.apply Command(kind: ckTreatAs, treatPath: shot) # nothing given: refused
      doAssert not st.treatOf(shot).isSet
      doAssert st.log.anyIt("is not a kind" in it.text)
      doAssert st.written, "the look-ups did not end"
      doAssert not treatAt(config, shot).isSet, "the last choice, automatic, was not kept"

    block onlyASeismicFileListedOrOpenIsTreated:
      let cfg = fx.dir / "refuse-config"
      var r = appIn(cfg)
      let notes = fx.dir / "notes.txt"
      writeFile(notes, "x")
      for p in [fx.dir / "nope.sgd", notes, shot]: # (`shot`: not listed in this one)
        r.apply Command(kind: ckTreatAs, treatPath: p, treatKind: "shot")
        doAssert not r.treatOf(p).isSet, "taken for " & p
        doAssert r.log.anyIt(canonical(p) & " is not a seismic file listed in Files or open" in
          it.text), "not said for " & p
        var agent = Command(kind: ckTreatAs, treatPath: p, treatKind: "shot")
        agent.origin = coAgent
        r.apply agent
        doAssert not r.treatOf(p).isSet, "an agent's taken for " & p
      doAssert r.written
      doAssert countsIn(cfg).contents == 0, "a content was made for a file that is not treated"
      r.shutdown()

    block theChoiceIsKeptForTheFileAndReadBack:
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "continuous",
        treatGrouping: "flag", treatSubSort: "time")
      let want = TreatAs(kind: some rkReceiverContinuous, grouping: some tgByFlag,
        subSort: some tsByTime)
      doAssert st.written, "the look-up did not end"
      doAssert treatAt(config, shot) == want, "the choice was not kept: " & dumpRows(config)
      # the kind changes alone: the other parts stay
      st.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "sliced")
      doAssert st.written
      doAssert treatAt(config, shot) == TreatAs(kind: some rkReceiverSliced,
        grouping: some tgByFlag, subSort: some tsByTime), dumpRows(config)
      doAssert countsIn(config).contents == 1, dumpRows(config)
      # another run of the program: listed again, the row has what was kept
      var again = appIn(config)
      again.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert again.settle(again.listed(2)), "the kinds were not read"
      let j = again.fileList.find(canonical(shot))
      doAssert again.fileList.entries[j].treat.kind == some(rkReceiverSliced) and
        again.fileList.entries[j].treat.grouping == some(tgByFlag),
        "the choice was not read back"
      doAssert again.fileList.entries[j].treatPending == {}, "a choice of the stamp is pending"
      doAssert again.fileList.entries[j].recordingOf == some(rkReceiverSliced)
      doAssert again.fileList.entries[again.fileList.find(canonical(cont))].treat == TreatAs()
      doAssert again.forcedKinds[canonical(shot)] == rkReceiverSliced,
        "the read-back choice is not what jobs use"
      # given back to automatic, the choice goes
      again.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: "automatic",
        treatGrouping: "automatic", treatSubSort: "automatic")
      doAssert again.written
      doAssert not treatAt(config, shot).isSet, "the choice was kept after it was taken off"
      again.apply Command(kind: ckTreatAs, treatPath: cont, treatKind: "shot")
      doAssert again.written
      doAssert treatAt(config, cont).kind == some(rkShotGather), dumpRows(config)
      doAssert countsIn(config).contents == 2, dumpRows(config)
      again.apply Command(kind: ckTreatAs, treatPath: cont, treatKind: "automatic")
      doAssert again.written
      doAssert not treatAt(config, cont).isSet
      again.shutdown()
      st.shutdown()

    block anAgentsChoiceIsKeptFromKeepUp:
      # a listed file (kept by a look-up) and an open one (written at once)
      for level in [alKeep, alWrite]:
        let cfg = fx.dir / ("agent-" & $level)
        var g = appIn(cfg)
        g.agentLevel = level
        g.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert g.settle(g.listed(2))
        g.openFile(cont)
        for p in [shot, cont]:
          var agent = Command(kind: ckTreatAs, treatPath: p, treatKind: "sliced")
          agent.origin = coAgent
          g.apply agent
        doAssert g.written
        for p in [shot, cont]:
          doAssert treatAt(cfg, p).kind == some(rkReceiverSliced),
            "the agent's choice was not written at " & $level & ": " & p
        g.shutdown()
        var next = appIn(cfg)
        next.apply Command(kind: ckBrowse, paths: @[dir])
        doAssert next.settle(next.listed(2))
        for p in [shot, cont]:
          doAssert next.treatOf(p).kind == some(rkReceiverSliced),
            "the next run does not know the agent's choice at " & $level & ": " & p
        next.shutdown()

    block anAgentsChoiceAtChangeIsForTheSessionOnly:
      let cfg = fx.dir / "agent-config"
      var g = appIn(cfg)
      g.agentLevel = alChange
      g.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert g.settle(g.listed(2))
      g.openFile(cont)
      var agent = Command(kind: ckTreatAs, treatPath: cont, treatKind: "shot")
      agent.origin = coAgent
      g.apply agent
      doAssert g.treatOf(cont).kind == some(rkShotGather), "the agent's choice was not taken"
      doAssert g.treatsKept.len == 0, "an agent's choice is kept"
      doAssert g.written
      doAssert not treatAt(cfg, cont).isSet, "the agent's choice was written"
      g.apply Command(kind: ckTreatAs, treatPath: cont, treatKind: "sliced")
      doAssert g.settle(g.recordState(canonical(cont)) == rsConfirmed and g.written)
      agent.treatKind = "continuous"
      g.apply agent
      doAssert g.treatOf(cont).kind == some(rkReceiverContinuous)
      doAssert g.treatsKept.getOrDefault(canonical(cont)).kind == some(rkReceiverSliced),
        "the user's choice was replaced by the agent's"
      doAssert g.written
      doAssert treatAt(cfg, cont).kind == some(rkReceiverSliced), "the agent's choice was written"
      # the user picks their own choice again: the agent's goes
      g.apply Command(kind: ckTreatAs, treatPath: cont, treatKind: "sliced")
      doAssert g.treatOf(cont).kind == some(rkReceiverSliced), "the user's pick did nothing"
      doAssert g.fileList.entries[g.fileList.find(canonical(cont))].recordingOf ==
        some(rkReceiverSliced)
      doAssert g.written
      doAssert treatAt(cfg, cont).kind == some(rkReceiverSliced)
      g.shutdown()
      var next = appIn(cfg) # the next run knows the user's choice only
      next.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert next.settle(next.listed(2))
      doAssert next.treatOf(cont).kind == some(rkReceiverSliced)
      next.shutdown()

    block anEditAndAChoiceAreBothKept:
      # an edit, a choice, and an edit after it, on an open file: one content keeps all
      let cfg = fx.dir / "race-config"
      let f = writeSpecs(fx.dir / "race", "r", [spec(0, 0), spec(0, 1000), spec(0, 2000)])
      var a = appIn(cfg)
      a.openFile(f)
      doAssert a.recordState(canonical(f)) == rsNew
      a.kill(0)
      a.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot")
      a.kill(1)
      doAssert a.settle(a.recordState(canonical(f)) == rsConfirmed and a.written)
      doAssert editsAt(cfg, canonical(f)).lists[teKilled] == @[0, 1], dumpRows(cfg)
      doAssert treatAt(cfg, canonical(f)).kind == some(rkShotGather), dumpRows(cfg)
      doAssert countsIn(cfg).contents == 1, dumpRows(cfg)
      a.shutdown()
      # the next run brings both back, and a choice and an edit after them are kept too
      var b = appIn(cfg)
      b.openFile(f)
      doAssert b.recordState(canonical(f)) == rsConfirmed
      doAssert b.editsOf(0).has(teKilled, 0) and b.editsOf(0).has(teKilled, 1)
      doAssert b.treatOf(f).kind == some(rkShotGather)
      b.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "sliced")
      b.kill(2)
      doAssert b.written
      doAssert editsAt(cfg, canonical(f)).lists[teKilled] == @[0, 1, 2], dumpRows(cfg)
      doAssert treatAt(cfg, canonical(f)).kind == some(rkReceiverSliced)
      doAssert countsIn(cfg).contents == 1, dumpRows(cfg)
      b.shutdown()

    block theLastChoiceIsTheOneKept:
      let cfg = fx.dir / "quick-config"
      var q = appIn(cfg)
      q.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert q.settle(q.listed(2))
      for k in ["shot", "continuous", "sliced", "automatic", "continuous"]:
        q.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: k)
      doAssert q.written
      doAssert treatAt(cfg, shot).kind == some(rkReceiverContinuous), dumpRows(cfg)
      doAssert countsIn(cfg).contents == 1, dumpRows(cfg)
      for k in ["shot", "automatic"]:
        q.apply Command(kind: ckTreatAs, treatPath: shot, treatKind: k)
      doAssert q.written
      doAssert not treatAt(cfg, shot).isSet, "the last choice, automatic, was not kept"
      q.shutdown()

    block aFileOpenedWithoutItsFolderHasItsChoice:
      # the choice was made in the list; opened by its path in another run, the file has it, and
      # its edits go to the same content
      let cfg = fx.dir / "open-config"
      let f = canonical(writeSpecs(fx.dir / "open", "o", [spec(0, 0), spec(0, 1000),
        spec(0, 2000)]))
      var a = appIn(cfg)
      a.apply Command(kind: ckBrowse, paths: @[fx.dir / "open"])
      doAssert a.settle(a.listed(1))
      a.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot")
      doAssert a.written
      a.shutdown()
      var b = appIn(cfg)
      b.openFile(f) # no listing
      doAssert b.recordState(f) == rsConfirmed, $b.recordState(f)
      doAssert b.treatOf(f).kind == some(rkShotGather), "the choice did not come with the open"
      b.kill(0)
      doAssert b.written
      doAssert countsIn(cfg).contents == 1, "the edit went to a second content: " & dumpRows(cfg)
      doAssert editsAt(cfg, f).lists[teKilled] == @[0]
      doAssert treatAt(cfg, f).kind == some(rkShotGather)
      b.shutdown()
      # and the next run has both, applied, with nothing offered
      var c = appIn(cfg)
      c.openFile(f)
      doAssert c.editsOf(0).has(teKilled, 0), "the edits did not come back applied"
      doAssert c.treatOf(f).kind == some(rkShotGather)
      doAssert c.earlierOf(f).len == 0, "the edits were offered"
      c.shutdown()

    block aChoiceOfAnotherContentIsPendingUntilTheHashSaysWhoseItIs:
      # contents of the file's size and ends that no stamp proves: a listing shows their choice
      # and no job uses it; the hash of every byte, once the file is opened, drops it (none is
      # the file's) or confirms it (one is)
      for (name, same, hashKnown) in [("unhashed", false, false), ("other", false, true),
          ("same", true, true)]:
        let cfg = fx.dir / ("pending-" & name & "-config")
        let f = canonical(writeSpecs(fx.dir / ("pending-" & name), "p", [spec(0, 0), spec(1, 0),
          spec(2, 0)]))
        var modified: Time
        let id = quickIdentity(f, modified)
        let real = fullHash(f)
        let full = if not hashKnown: none(uint64)
          elif same: some(real)
          else: some(real xor 1)
        discard seedContentWithChoice(cfg, id, "/elsewhere/p.sgd",
          modified - initDuration(hours = 2), full, TreatAs(kind: some rkReceiverContinuous))
        var a = appIn(cfg)
        a.apply Command(kind: ckBrowse, paths: @[fx.dir / ("pending-" & name)])
        doAssert a.settle(a.listed(1)), name & ": not listed"
        doAssert a.fileList.entries[0].treat.kind == some(rkReceiverContinuous) and
          tpKind in a.fileList.entries[0].treatPending, name & ": the choice is not shown pending"
        doAssert not a.treatInForce(f).isSet and a.forcedKinds.len == 0,
          name & ": a choice no hash confirmed is in use"
        a.openFile(f)
        doAssert a.settle(a.jobs.active.len == 0 and a.allWritten), name & ": not settled"
        doAssert a.fileList.entries[0].treatPending == {} and a.treatPendingOf(f) == {},
          name & ": still pending after the hash"
        if same:
          doAssert a.recordState(f) == rsConfirmed, name & ": " & $a.recordState(f)
          doAssert a.treatInForce(f).kind == some(rkReceiverContinuous), name & ": not confirmed"
          doAssert a.fileList.entries[0].treat.kind == some(rkReceiverContinuous)
        else:
          doAssert a.recordState(f) == rsNew, name & ": " & $a.recordState(f)
          doAssert not a.treatOf(f).isSet and not a.fileList.entries[0].treat.isSet,
            name & ": another content's choice taken by the open"
        a.shutdown()
        # the contents' own choice stands as it was written
        doAssert countsIn(cfg).withTreat == 1, name & ": " & dumpRows(cfg)

    block aLookUpHashesOnlyWhenTheStampDoesNotProveTheContent:
      let cfg = fx.dir / "lane-config"
      let f = canonical(writeSpecs(fx.dir / "lane", "l", [spec(0, 0), spec(0, 1000),
        spec(0, 2000)]))
      var a = appIn(cfg)
      a.apply Command(kind: ckBrowse, paths: @[fx.dir / "lane"])
      doAssert a.settle(a.listed(1))
      a.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot")
      doAssert a.jobs.info(a.memoryWork[^1]).get.spec.lane == jlInteractive
      doAssert a.written
      doAssert a.lookUpLanes == @[jlInteractive], "a new file's content was looked up with a hash"
      doAssert treatAt(cfg, f).kind == some(rkShotGather)
      doAssert rowAt(cfg, f).get.full.isNone, "a hash was taken for a choice"
      a.shutdown()
      # opened once, its content gains the hash of every byte
      var o = appIn(cfg)
      o.openFile(f)
      doAssert o.settle(o.jobs.active.len == 0 and o.allWritten)
      doAssert rowAt(cfg, f).get.full.isSome, "the open did not hash the content"
      o.shutdown()
      # the file touched: contents of its size and ends are remembered, and the stamp proves none:
      # the hash of every byte is taken, on the lane of hashes, and finds the same content
      setLastModificationTime(f, getLastModificationTime(f) + initDuration(hours = 1))
      var b = appIn(cfg)
      b.apply Command(kind: ckBrowse, paths: @[fx.dir / "lane"])
      doAssert b.settle(b.listed(1))
      b.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "sliced")
      doAssert b.written
      doAssert b.lookUpLanes == @[jlInteractive, jlHashes], $b.lookUpLanes
      doAssert treatAt(cfg, f).kind == some(rkReceiverSliced)
      doAssert countsIn(cfg).contents == 1, "the hash did not find the content: " & dumpRows(cfg)
      # the stamp is proven now: the next choice reads no byte more
      b.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "continuous")
      doAssert b.written
      doAssert b.lookUpLanes.countIt(it == jlHashes) == 1, "hashed again: " & $b.lookUpLanes
      doAssert treatAt(cfg, f).kind == some(rkReceiverContinuous)
      b.shutdown()

    block aTouchedFilesChoiceStaysWithItsEdits:
      # the choice made in the list; the file touched since; opened and edited: one content
      # holds both, and the next run shows the choice
      let cfg = fx.dir / "touched-config"
      let f = canonical(writeSpecs(fx.dir / "touched", "t", [spec(0, 0), spec(0, 1000),
        spec(0, 2000)]))
      var a = appIn(cfg)
      a.apply Command(kind: ckBrowse, paths: @[fx.dir / "touched"])
      doAssert a.settle(a.listed(1))
      a.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot")
      doAssert a.written
      a.openFile(f) # its content gains the hash of every byte, which a touch can be told by
      doAssert a.settle(a.jobs.active.len == 0 and a.allWritten)
      doAssert rowAt(cfg, f).get.full.isSome
      a.shutdown()
      setLastModificationTime(f, getLastModificationTime(f) + initDuration(hours = 1))
      var b = appIn(cfg)
      b.openFile(f) # checked by the hash, then the file's own
      doAssert b.recordState(f) == rsConfirmed, $b.recordState(f)
      b.kill(0)
      doAssert b.written
      doAssert countsIn(cfg).contents == 1, "a second content: " & dumpRows(cfg)
      doAssert treatAt(cfg, f).kind == some(rkShotGather) and
        editsAt(cfg, f).lists[teKilled] == @[0], dumpRows(cfg)
      b.shutdown()
      var c = appIn(cfg)
      c.apply Command(kind: ckBrowse, paths: @[fx.dir / "touched"])
      doAssert c.settle(c.listed(1))
      doAssert c.fileList.entries[0].treat.kind == some(rkShotGather), "the choice was lost"
      c.shutdown()

    block aChoiceWhoseLookUpDidNotEndIsSaid:
      let cfg = fx.dir / "quit-config"
      let f = canonical(writeSpecs(fx.dir / "quit", "q", [spec(0, 0), spec(0, 1000),
        spec(0, 2000)]))
      var a = appIn(cfg)
      a.apply Command(kind: ckBrowse, paths: @[fx.dir / "quit"])
      doAssert a.settle(a.listed(1))
      a.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "shot")
      a.shutdown() # its look-up not taken
      doAssert a.log.anyIt("The choice for q.sgd is kept for this session only: viewSEG quit " &
        "before its look-up ended." in it.text), "not said at the quit"
      # an open file bound to its content has the choice written at once
      var b = appIn(cfg)
      b.openFile(f)
      b.kill(0)
      b.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "sliced")
      doAssert b.written
      doAssert treatAt(cfg, f).kind == some(rkReceiverSliced),
        "the choice of an open file was not written"
      b.shutdown()
      # a look-up stopped in Jobs
      var c = appIn(cfg)
      c.treatJobs[canonical(f)] = JobId(987654)
      discard c.endMemoryWork(JobInfo(id: JobId(987654), state: jsCancelled))
      doAssert c.log.anyIt("The choice for q.sgd is kept for this session only: its look-up " &
        "was stopped." in it.text), "not said at the cancel"
      c.shutdown()

    block twoProgramsEachSetTheirOwnPart:
      let cfg = fx.dir / "two-config"
      let f = canonical(writeSpecs(fx.dir / "two", "w", [spec(0, 0), spec(0, 1000),
        spec(0, 2000)]))
      var p1 = appIn(cfg)
      var p2 = appIn(cfg)
      for st in [addr p1, addr p2]:
        st[].apply Command(kind: ckBrowse, paths: @[fx.dir / "two"])
        doAssert st[].settle(st[].listed(1))
      p1.apply Command(kind: ckTreatAs, treatPath: f, treatKind: "sliced")
      doAssert p1.written
      p2.apply Command(kind: ckTreatAs, treatPath: f, treatGrouping: "flag") # knows no kind
      doAssert p2.written
      doAssert treatAt(cfg, f).grouping == some(tgByFlag), dumpRows(cfg)
      doAssert treatAt(cfg, f).kind == some(rkReceiverSliced),
        "the other program's kind was erased"
      doAssert countsIn(cfg).contents == 1, dumpRows(cfg)
      # automatic for one part clears that part alone
      p1.apply Command(kind: ckTreatAs, treatPath: f, treatGrouping: "automatic")
      doAssert p1.written
      doAssert treatAt(cfg, f).grouping.isNone and
        treatAt(cfg, f).kind == some(rkReceiverSliced), dumpRows(cfg)
      p1.shutdown()
      p2.shutdown()

    block aForcedKindIsWhatTheDialogGoesBy:
      # the shown file's facts carry the forced kind: the refusal of the slice follows it
      let sliced = writeSpecs(dir, "b", [spec(0, 0), spec(0, 1000), spec(0, 2150), spec(0, 3150)])
      var v = appIn(config)
      v.apply Command(kind: ckBrowse, paths: @[dir])
      doAssert v.settle(v.listed(3))
      v.openFile(sliced) # (a choice is refused while what is remembered of the file is looked up)
      doAssert v.settle((v.watchRecording(true); v.recHave and v.recJob == NoJob)),
        "the facts were not read"
      doAssert "time-sliced" in cutRefusal(v.recordingFacts)
      v.apply Command(kind: ckTreatAs, treatPath: sliced, treatKind: "continuous")
      doAssert cutRefusal(v.recordingFacts) == "", "the refusal did not follow the forced kind"
      v.apply Command(kind: ckTreatAs, treatPath: sliced, treatKind: "shot")
      doAssert "You set this kind" in cutRefusal(v.recordingFacts)

  block theSliceTakesTracesEndToEndWhenEveryStartIsTheSame:
    const BaseUs = 1_772_323_200_000_000'i64
    let dir = getTempDir() / ("viewseg-treatas-" & $getCurrentProcessId())
    removeDir(dir)
    createDir(dir / "out")
    createDir(dir / "rec")
    defer: removeDir(dir)
    # four traces of one receiver that all carry one start time `time`: the file cannot say when
    # each began; the samples are a ramp over the four, as a recorder that kept going writes them
    proc record(name: string; time: float64): string =
      result = dir / "rec" / name
      var w = openSeismicWriter(result, SegdOutputOptions(sampleIntervalUs: 2000,
        numSamples: 3000))
      for seg in 0 .. 3:
        var samples = newSeq[float32](3000)
        for j in 0 ..< 3000: samples[j] = float32(seg * 3000 + j)
        var k = initTraceKeys()
        k.status = tsLive
        k.record = float64(seg + 1)
        k.channel = 11
        k.component = 1
        k.intervalUs = 2000
        k.t0Ms = 0
        k.time = time
        k.rcvLine = 1
        k.rcvPoint = 7
        w.writeTrace(k, samples)
      discard w.close()
    let path = record("same.sgd", float64(BaseUs div 1_000_000))
    var m = initShotLogMap()
    m.hasHeader = false
    m.roles = @[crFileNumber, crTime]
    m.dateTimePattern = EpochMicros
    let shots = shotsInTime(shots(parseShotLog("1," & $(BaseUs + 5_000_000) & "\n", m), m).rows)
    let jobs = initJobs()
    proc run(opts: CutOptions; dest: string; path = path): tuple[st: JobState; res: CutResult] =
      var src = openSeismic(path, keys = true)
      defer: src.close()
      let sink = CutSink()
      let id = jobs.submit(cutGatherSpec(path, dest), cutGatherWork(addr src, path, dest, shots,
        opts, addr sink[]))
      doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
      (jobs.info(id).get.state, sink.result)
    let refused = run(initCutOptions(2000, -100), dir / "out" / "auto.sgd")
    doAssert not refused.res.ok and "time-sliced" in refused.res.reason, refused.res.reason
    var opts = initCutOptions(2000, -100)
    opts.treatKind = some rkReceiverContinuous
    let got = run(opts, dir / "out" / "forced.sgd")
    doAssert got.st == jsDone and got.res.ok and got.res.endToEnd, got.res.reason
    doAssert "vendor header map" in got.res.lines.join(" "), $got.res.lines
    # the start times were read: they are the same, which is what is said
    doAssert "Every trace of a component carries the same start time" in
      got.res.lines.join(" ") and "could not be read" notin got.res.lines.join(" "),
      $got.res.lines
    var f = openSeismic(dir / "out" / "forced.sgd", keys = true)
    defer: f.close()
    let x = f.readTraces(0 .. 0)
    # 5.0 s less 100 ms is sample 2450: the window crosses from the first trace to the second
    for j in 0 ..< 1000:
      doAssert x[0, j] == float32(2450 + j), "the slice did not follow end to end at " & $j
    # a first trace without a start time (the epoch): nothing to place the traces from, refused
    let zero = record("zero.sgd", 0)
    let epoch = run(opts, dir / "out" / "zero-out.sgd", zero)
    doAssert not epoch.res.ok and epoch.res.reason == "The first trace of zero.sgd has no start " &
      "time, so its traces cannot be placed in time: load a vendor header map that reads the " &
      "start time.", epoch.res.reason
    doAssert not fileExists(dir / "out" / "zero-out.sgd")

when isMainModule:
  main()
