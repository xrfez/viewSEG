## Removing the user branch in staleOf makes "a hand pick became stale" fail.
## Ignoring the edit shift fails the pixel round trip. With the bars left at the picker's own
## origin, "the program's bar is not where the plot draws its sample". Hiding weak picks
## unconditionally loses the comparison in both modes. Reusing the verdict refusal told the
## user to call wait. Removing the source restriction from DELETE removes the agent's row.
## Dropping the disk stamp accepts a write after replacement.
## Removing an availability guard loses its refusal, and removing the trace bounds, kill
## or sample checks loses the reason the pick was skipped.
## With a removal taken for a new file, "a removal made a content for a file with none"; with it
## left out while a pick waits, "a removal after a waiting pick was lost". With a pick that waits
## for the project being opened, "a pick was kept for the project being opened".

import std/[assertions, importutils, json, math, options, os, strutils, times]
from parseSEG import TraceKeys
import viewSEG/core/[agentlevel, edits, firstbreaks, geometry, identity, inbox, log,
  orientation, session, viewport]
from viewSEG/core/pick import Pick
import viewSEG/core/state {.all.}
from viewSEG/core/appstate import Remembered
from viewSEG/core/flows/base import NoContent
from viewSEG/core/pathlist import `[]`
from viewSEG/core/reads/files import rememberedAt
import viewSEG/core/app/[gathersources, pickstate]
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, storethread]
import viewSEG/remote/schema as commandSchema
from viewSEG/remote/tools import Frontend, runCommand
import viewSEG/view/breakbars
import utils/[breakfiles, fixtures, gatherfiles, waiting]

privateAccess(Session)
privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(Remembered)

const WaitMs = 30_000

proc main*() =
  block userTime:
    let mark = PickMark(source: psUser, pickMs: some(120.5), basis: 7)
    doAssert mark.staleOf(8, 131.0) == msCurrent, "a hand pick became stale"
    doAssert PickMark(source: psAgent, basis: 7).staleOf(8, 131.0) == msBasisChanged

  block pixelRoundTrip:
    let breaks = FirstBreaks(state: bkDone, first: 3, dtMs: 2, shiftMs: @[-50.0, 0.0],
      pickMs: @[131.0, 140.0], modelMs: @[122.0, 125.0])
    var edits = FileEdits()
    doAssert edits.setTimeShifts(@[3], 8, 2) == 1
    let layout = PanelLayout(traces: 2, samples: 100, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 200))
    let plot = Rect(size: vec2(200, 200))
    let at = view.dataAt(plot, vec2(150, 82), TimeDown)
    # Trace 3 starts 50 ms after the plot does: what the hover says of it.
    let fileMs = Pick(at: at, trace: 3, laterMs: 50).fileTime(edits, layout.dtMs)
    doAssert abs(fileMs - 124) < 0.001, "the press did not undo both shifts"
    let rows = @[PickMark(trace: 3, source: psUser, pickMs: some(fileMs))]
    let g = breakGeometry(breaks, @[4, 3], layout, view, TimeDown, plot,
      edits = edits, stored = rows)
    var dots = 0
    for mark in g.marks:
      if mark.kind == bmHandDot:
        inc dots
        doAssert mark.trace == 3 and abs(mark.a.x - 150) < 0.01 and abs(mark.a.y - 82) < 0.01,
          "the hand pick did not return to the clicked pixel"
      if mark.kind == bmPick and mark.trace == 3:
        doAssert mark.faint, "the program's pick was not faint"
    doAssert dots == 1, "the hand pick has no filled centre"
    let zoomed = Rect(size: vec2(4, 200))
    let pair = @[rows[0], PickMark(trace: 4, source: psUser, pickMs: some(140.0))]
    let line = breakGeometry(breaks, @[4, 3], layout, view, TimeDown, zoomed,
      edits = edits, stored = pair)
    var segments = 0
    for mark in line.marks:
      doAssert mark.kind != bmHandDot, "the zoomed-out overlay drew dots"
      if mark.kind == bmHand: inc segments
    doAssert line.lines and segments >= 2, "two hand picks did not form a separate line"
    let killed = breakGeometry(breaks, @[4, 3], layout, view, TimeDown, plot,
      edits = edits, killed = @[3], stored = rows)
    for mark in killed.marks:
      doAssert mark.kind notin {bmHand, bmHandDot}, "a killed trace drew its hand pick"

  block weakComparison:
    let b = FirstBreaks(state: bkDone, pickMs: @[480.0, 418.0], confidence: @[0.0, 0.0])
    let layout = PanelLayout(traces: 2, samples: 500, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 600))
    for width in [4, 200]:
      let plot = Rect(size: vec2(width.float32, 600))
      let g = breakGeometry(b, @[0, 1], layout, view, TimeDown, plot, showWeak = false,
        stored = @[PickMark(trace: 0, source: psUser, pickMs: some(400.0))])
      var seen = false
      for m in g.marks:
        if m.kind == bmPick:
          doAssert m.trace == 0 and m.faint, "only the comparison should be visible and faint"
          seen = true
      doAssert seen, "missing weak comparison at width " & $width

  block oneOrigin:
    ## The record's first trace (2) starts 50 ms after the others and is filtered out: the
    ## picker's origin is 50, the plot's 0, and each sample of traces 3 and 4 is drawn at its
    ## own file time.
    let breaks = FirstBreaks(state: bkDone, first: 2, dtMs: 2, originMs: 50,
      shiftMs: @[0.0, 50.0, 50.0], pickMs: @[60.0, 131.0, 140.0], modelMs: @[55.0, 122.0, 125.0])
    let layout = PanelLayout(traces: 2, samples: 100, dtMs: 2)
    let view = Viewport(traces: Span(lo: -0.5, hi: 1.5), timeMs: Span(lo: 0, hi: 200))
    let plot = Rect(size: vec2(200, 200))
    let at = view.dataAt(plot, vec2(50, 120), TimeDown)
    let fileMs = Pick(at: at, trace: 3).fileTime(FileEdits(), layout.dtMs)
    doAssert abs(fileMs - 120) < 0.001, "the click is not at the time under the pointer"
    let g = breakGeometry(breaks, @[3, 4], layout, view, TimeDown, plot,
      stored = @[PickMark(trace: 3, source: psUser, pickMs: some(fileMs))])
    var seen: set[MarkKind]
    for mark in g.marks:
      if mark.trace == 3 and mark.kind in {bmModel, bmPick, bmHandDot}:
        seen.incl mark.kind
        let want = case mark.kind
          of bmModel: 122.0
          of bmPick: 131.0
          else: 120.0
        doAssert abs(mark.a.y - want) < 0.01,
          "the program's bar is not where the plot draws its sample: " & $mark.kind & " at " &
            $mark.a.y
    doAssert seen == {bmModel, bmPick, bmHandDot}, $seen

  block access:
    var st = initAppState()
    defer: st.shutdown()
    for level in AgentLevel:
      doAssert doorWords(ckHandPick, level, needOf(Command(kind: ckHandPick))).len > 0,
        "a control level admitted a hand pick"
      st.useLiveAgentLevel(level)
      var applied = false
      let reply = parseJson(st.runCommand(Frontend(), """{"kind":"hand pick"}""", applied))
      doAssert reply["isError"].getBool and not applied, "an agent reached the hand-pick command"
    var kind: CommandKind
    doAssert commandSchema.kindOf(%*{"kind": "hand pick"}, kind).len > 0
    st.apply Command(kind: ckHandPick, pickPanel: MainPanel, origin: coAgent)
    doAssert "Only the user" in st.log[st.log.len - 1].text, "the origin bypassed the window"
    st.apply Command(kind: ckHandPick, pickPanel: MainPanel)
    doAssert "No project" in st.log[st.log.len - 1].text, "an absent project allowed a pick"
    st.project.job = JobId(9)
    st.apply Command(kind: ckHandPick, pickPanel: MainPanel)
    st.project.job = NoJob
    doAssert "is opening" in st.log[st.log.len - 1].text,
      "a pick was kept for the project being opened"
    doAssert "read-only" in handWhy(true, StoreId(1), ssReadOnly, "", StoreThread(), nil)

  block stored:
    withFixtures fx:
      let box = initInbox()
      let th = newStoreThread(box.poster())
      defer: th.stop()
      let store = th.openStore(fx.dir / RecordsFile, skProject)
      let source = fx.dir / "source.sgy"
      writeFile(source, "first source content")
      var modified: Time
      let identity = quickIdentity(source, modified)
      let stamp = Stamp(size: identity.size, quick: identity.quick, modified: nsOf(modified))
      let made = th.ask(writeRequest(store, @[contentOp(stamp.size, stamp.quick, none(uint64),
        4, 10, source, "source.sgy", 10)]), WaitMs)
      doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
      let content = made.results[0].id
      let shot = Session(path: source)
      let correlated = Session(path: source, origin: source)
      doAssert "correlated record" in handWhy(true, store, ssReady, "", th, correlated)
      doAssert "Show a seismic record" in handWhy(true, store, ssReady, "", th, nil)
      doAssert "thread has stopped" in handWhy(true, store, ssReady, "", StoreThread(), shot)
      doAssert handWhy(true, store, ssReady, "", th, shot) == ""
      let valid = gatherSession([0, 1])
      doAssert handTraceWhy(valid, 0, 0..1, some(100.0), true) == "The trace is killed."
      doAssert handTraceWhy(shot, 4, 0..3, none(float64), false) ==
        "The trace is not in the record shown."
      let agent = PickMark(source: psAgent, trace: 1, verdict: pvBad, reason: "late")
      let user = PickMark(source: psUser, trace: 1, pickMs: some(124.0))
      let sent = th.ask(picksWriteRequest(store, content, @[agent, user]), WaitMs)
      doAssert sent.kind == akOk, sent.why
      let remove = th.ask(picksWriteRequest(store, content, @[], @[1'i64]), WaitMs)
      doAssert remove.kind == akOk, remove.why
      let read = th.ask(picksReadRequest(store, content), WaitMs)
      doAssert read.picks.len == 1 and read.picks[0].source == psAgent,
        "removal did not leave exactly the agent's row"
      writeFile(source, "changed source content")
      let late = th.ask(picksWriteRequest(store, content, @[user],
        sources = @[LookupItem(path: source, stamp: stamp)]), WaitMs)
      doAssert late.kind == akFailed and "has changed on disk" in late.why,
        "a changed source took a hand pick"
      doAssert th.ask(picksReadRequest(store, content), WaitMs).picks == read.picks

  block gathers:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.recordsState == ssReady and st.projectOpening.len == 0)
      let store = st.recordsStore
      var looks: seq[SourceLook] = @[]
      for i in 0 .. 1:
        let path = fx.customShot("source" & $i & ".sgy", Traces,
          proc (j: int; k: var TraceKeys): float64 = arrivalMs(k.offset) + float64(i))
        var modified: Time
        let id = quickIdentity(path, modified)
        let made = st.records.ask(writeRequest(store, @[contentOp(id.size, id.quick,
          none(uint64), Traces, 10, path, path.extractFilename, 10)]), WaitMs)
        doAssert made.kind == akOk and made.results[0].failed.len == 0, made.why
        looks.add SourceLook(path: path, standing: ssRemembered, identity: id,
          content: made.results[0].id, modified: modified, traces: Traces)
      for cmp in [false, true]:
        let gather = gatherSession([0, 1])
        if cmp: gather.markCmpGather()
        for i, look in looks: gather.gatherPaths[i] = look.path
        st.takeGathered(Msg(kind: mkGathered, gathered: gather, gatherLooks: looks))
        let panel = st.findPanel(MainPanel)
        doAssert st.settle(st.shownFile(panel) >= 0 and
          st.sessions[st.shownFile(panel)].id == gather.id and st.panels[panel].laidOut)
        st.apply Command(kind: ckHandPick, pickPanel: MainPanel,
          handPicks: @[HandPick(trace: gather.base, fileMs: some(220.5)),
                       HandPick(trace: gather.base + 1, fileMs: some(310.0)),
                       HandPick(trace: gather.base + 1, fileMs: some(1e9))])
        doAssert st.settle(st.pickWritesOut.len == 0)
        doAssert "outside the trace's samples" in st.log[st.log.len - 1].text
        for i, look in looks:
          let read = st.records.ask(picksReadRequest(store, look.content), WaitMs)
          let ms = if i == 0: 220.5 else: 310.0
          doAssert read.picks.len == 1 and read.picks[0].source == psUser and
            read.picks[0].trace == shotTrace(i) and read.picks[0].pickMs == some(ms),
            "receiver or CMP gather did not keep each source trace"
        st.apply Command(kind: ckHandPick, pickPanel: MainPanel,
          handPicks: @[HandPick(trace: gather.base), HandPick(trace: gather.base + 1)])
        doAssert st.settle(st.pickWritesOut.len == 0)
        for look in looks:
          doAssert st.records.ask(picksReadRequest(store, look.content), WaitMs).picks.len == 0

        var unknown = looks
        for standing in [ssUnconfirmed, ssNothing, ssChanged]:
          unknown[0].standing = standing
          st.gatherSources.bindGather(gather.path, unknown)
          st.apply Command(kind: ckHandPick, pickPanel: MainPanel,
            handPicks: @[HandPick(trace: gather.base, fileMs: some(220.5))])
          let message = st.log[st.log.len - 1].text
          doAssert "Open source0.sgy and try again." in message, message

  block words:
    for (count, want) in [(1, "1 hand-pick change on a.sgy was not kept: gone."),
        (2, "2 hand-pick changes on a.sgy were not kept: gone.")]:
      var picks = PickState()
      var log = initMessageLog()
      var batch = HandBatch()
      for trace in 0 ..< count: batch.add(trace, some(100.0), 0, LookupItem())
      picks.queueHand("a.sgy", "a.sgy", batch)
      picks.dropPending("a.sgy", "gone", log)
      doAssert log[log.len - 1].text == want, log[log.len - 1].text

  block removals:
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.recordsState == ssReady and st.projectOpening.len == 0)
      let path = fx.customShot("two.sgy", Traces, proc (i: int; k: var TraceKeys): float64 =
        k.record = if i < Traces div 2: 1 else: 2
        arrivalMs(k.offset))
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.rememberedAt(path) >= 0 and
        st.remembered[st.rememberedAt(path)].state == rsNew and st.sessions.len == 1 and
        st.panels[st.findPanel(MainPanel)].laidOut)
      let base = st.sessions[0].base
      template held: untyped = st.remembered[st.rememberedAt(path)]
      proc change(st: var AppState; time: Option[float64]; traces: varargs[int]) =
        var cmd = Command(kind: ckHandPick, pickPanel: MainPanel)
        for trace in traces: cmd.handPicks.add HandPick(trace: base + trace, fileMs: time)
        st.apply cmd
      let said = st.log.len
      st.change(none(float64), 1)
      doAssert held.making == NoRequest and held.content == NoContent and
        st.pickWritesOut.len == 0, "a removal made a content for a file with none"
      doAssert st.log.len == said, "a removal with nothing to remove was said"
      st.change(none(float64), 1, Traces - 1)
      doAssert "1 of 2 not removed." in st.log[st.log.len - 1].text, st.log[st.log.len - 1].text
      # The pick waits for the file's content; the removal after it waits behind it.
      st.change(some(100.0), 1, 2)
      doAssert held.making != NoRequest and st.pickWritesOut.len > 0
      st.change(none(float64), 1)
      doAssert st.settle(st.pickWritesOut.len == 0) and held.content != NoContent
      let read = st.records.ask(picksReadRequest(st.recordsStore, held.content), WaitMs)
      doAssert read.picks.len == 1 and read.picks[0].trace == 2,
        "a removal after a waiting pick was lost"

when isMainModule:
  main()
