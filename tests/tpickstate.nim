## An agent's pick verdicts (`core/app/pickstate`): each refusal, the program's own numbers in a
## kept mark, a failed write's Messages line, and an answer of a records database no longer
## open; then the `pick verdict` command through the agent's `command` tool on a shown record
## of a project. Naming "Replace with pick verdict" fails "the agent's pick must name File memory".
##
## Seen to fail, each guard of `core/app/pickstate` taken out alone (its condition made false, or
## its words ""): every refusal's check (the origin, no project, each records database state,
## no panel, no record (a crash), a correlated record, each file standing,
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
## Before the content make was wired, the first verdict was refused and the make
## failure, file change, new lookup, Forget and project close had no "was not kept" message.
## Removing either gather cleanup left a verdict in wait without a warning. With the
## project departure check removed, a restart lost its warning.
## Taking away the request or file-state check handed a verdict after the file changed.
## Removing the basis or live-pick comparison, ignoring the killed trace numbers,
## misreading an absent pick, or treating a match as stale failed `staleMarks`.
## Cutting a blank reason crashed the readout check. Dropping the 60-character limit
## or omitting the override failed the stale override's readout check.
## Omitting the file-time label failed the stale override readout check.
## Including the verdict word for an override alone failed the override-only readout check.
## Without cached gather rows the shot verdict was missing. Resolving sources on each
## draw visited remembered files again over 100 frames.
## Dropping the gather flag failed the full gather stale readout check.
## Shortening the picks table's gather stale reason failed the exact check on the returned row.
## Restoring the old record wording failed the picks read.
## Before the hover field check, the tool accepted a panel on hover. With the field
## allowlist removed it refused a valid trace. Decoding after the check listed an
## unknown field twice. Both records restart paths originally lost the unconfirmed
## write without a warning.
## Without stored reads, the first confirmed content never had ready marks. Removing the
## write refresh lost a kept verdict. Allowing reads before confirmation or during verification
## offered marks without a confirmed content. Removing eviction or the request check let a
## late answer reach a reopened file. Without the outstanding and due checks, reads repeated.
## Removing the change checks refreshed unrelated contents. A superseded answer became visible
## without its dirty check. Removing the stale checks lost the basis or live-pick reason.
## Without the mark hashes a new source changed no revision, and without the marked filter
## the read included unmarked traces. Removing the store guard returned rows
## ("a removed store guard returned rows"). Counting every row failed
## "markedIn counted outside the record". A copying `markRows` failed
## "markRows copied the rows". Indexing without checking for the key failed "key not found: 99".
## Reading the first content for another record exposed the earlier marks.
## With the close queued ahead of the make, fvMakeFailed could reach the write refusal.
## Without the drop after handover, fvQuit lost its "not kept" message. Letting a stopped
## thread accept commands let the first verdict wait for a make. Including the panel in
## the hover schema offered a field the tool refuses. Without waiting for write answers,
## handover left a verdict outstanding. Ignoring frame mail or the inbox during a forced
## reopen reported writes with known answers as unconfirmed.
## Second-verdict answer, retry and revision (each guard removed alone): without `replaced` in
## the tool's answer a KeyError; without `waitsOn` an unwritten verdict's old mark was named;
## without the retry flag a failed read was kept at once; without the hover rule in `docAllows`
## hover offered fields it refuses; with the standing in the revision a read in progress
## changed it; without the source check a user's mark was named as replaced.
## Matching only survey-wide trace IDs missed an outstanding verdict in another panel.
## Ignoring content or file trace matched an unrelated write. Clearing a completed
## snapshot during refresh changed the marked table. Ignoring a due or in-flight read
## exposed a previous mark, and keeping the old refusal hid the next read.
## The direct cached agent-mark lookup returned unknown for a ready mark.
## Without waiting for the read after verification, the first shot verdict sometimes
## reported "unknown" while the marks were still being read.
## Using the gather window for pickMs accepted zeros before a shifted trace and after
## its last sample. The exact source endpoints must still be accepted.
## The blanket gather refusal blocked the first source write. Removing the identity checks
## let changed files take a verdict. Ignoring a held or bound content lost its mark. Using
## the gather index for the write or previous mark lost the replacement across panels.
## Removing a source refusal lost its specific advice. Ignoring verification exposed an
## unconfirmed mark. Subtracting the gather base before the lower bound check overflowed.
## Forcing the previous override's `pickMs` to null lost its 120 ms time.

## Receiver gather reads: without the source confirmation or identity check, an unconfirmed
## or changed source exposed marks. Omitting the source trace, cache lookup or store check
## lost its unknown status or took another store's marks. Without the reading state, the
## gather said ready with reads due. Omitting the name deduplication or the note's bounds
## named the same failed source twice or said that zero more files were unknown.
## Omitting request removal on eviction, completion, store switch or restart let a stale
## reply still match. The 20,000-content fixture follows and then evicts half its contents.
## Comparing an unstamped session with the gather's stamp called the source changed.
## Restoring the old refusal claimed the database had no content for a now-known source.
## Without the content count assertion a gather accepted an extra content. Dropping
## the final read failure left only the file name after the retry.
## Without the spans assertion, asGathered accepted one span for a two-trace gather.
## Skipping visible gathers missed the initial read. Ignoring the store missed a database
## switch, and ignoring the inputs kept an old source after rebinding the same gather.
## Resolving an unchanged gather visited all 20,000 sources again. The old follow key
## visited 64 remembered files even when unchanged. Removing the held-edit revision bump
## made the next follow skip its source resolutions. Skipping due reads
## on reuse lost a refresh. Replacing the request index with a scan compared 20,000
## requests for one answer. Using a sequence for membership made 200,010,000 comparisons.

import std/[assertions, hashes, json, math, options, os, sequtils, sets, strutils, tables, times]
from std/importutils import privateAccess
import parseSEG
from processSEG/synth import addNoise, addRicker
import viewSEG/core/[breakmodel, edits, firstbreaks, inbox, log, panels, project,
  projectnif, references]
from viewSEG/core/receivergather import sfSegd
import viewSEG/core/session {.all.}
import viewSEG/core/state {.all.}
import viewSEG/core/app/dbfind
import viewSEG/core/app/pickstate {.all.} except `==`
from viewSEG/core/app/gatheredits import SourceFacts, WriteEntry, ask, noteSent, seen
import viewSEG/core/app/gathersources
from utils/gatherfiles import gatherSession, shotTrace
from viewSEG/core/appstate import RecWrite, Remembered, rwGather
from viewSEG/core/pathlist import `[]`, add, removeAt
from viewSEG/core/reads/files import rememberedAt, recordsWanted
from viewSEG/core/flows/files import identify
from viewSEG/core/flows/records import
  adoptRecords, handOverRecords, followRecords, rememberedVisits, sourceResolutions
from viewSEG/core/records/projectdbfiles import FoundDb, ProjectDb
import viewSEG/core/records/[pickstore, queries, schema, storeprotocol, storethread, travelnames]
import viewSEG/core/store/db
from viewSEG/remote/schema import takes
from viewSEG/remote/tools import Frontend, busy, runCommand, stateReport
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
  block failedGuide:
    var breaks = handMade()
    breaks.guided = gdFailed
    breaks.guideWhy = "stopped"
    p.refused(th, aim(breaks = breaks), ask(), "could not be made: stopped")
  p.refused(th, aim(standing = fsIdentifying), ask(), "still being identified")
  p.refused(th, aim(standing = fsSession), ask(), "is remembered in this run")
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

proc readAnswers(th: StoreThread; box: Inbox; store: StoreId): seq[Answer] =
  doAssert th.ask(fenceRequest(store), WaitMs).kind == akOk
  var mail: seq[Msg] = @[]
  box.drainInto(mail)
  for m in mail:
    if m.kind == mkRecordsPage: result.add m.recAnswer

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

proc staleMarks() =
  var b = handMade()
  b.key.killed = @[0]
  let basis = basisOf(b)
  let live = 410.0
  let mark = PickMark(source: psAgent, verdict: pvBad, reason: "late break",
    algorithmMs: some(live), basis: basis)

  block current:
    doAssert mark.staleOf(basis, live) == msCurrent, "a matching pick was stale"
    var unpicked = mark
    unpicked.algorithmMs = none(float64)
    doAssert unpicked.staleOf(basis, NaN) == msCurrent, "a matching missing pick was stale"
    doAssert unpicked.staleOf(basis, live) == msLivePickDiffers, "a new live pick was current"
  block differentLivePick:
    doAssert mark.staleOf(basis, live + 1) == msLivePickDiffers, "a changed live pick was current"
    doAssert mark.staleOf(basis, NaN) == msLivePickDiffers, "a missing live pick was current"
  block differentSettings:
    var changed = b
    changed.pickWindowMs += 1
    doAssert mark.staleOf(basisOf(changed), live + 1) == msBasisChanged,
      "the live pick took precedence over different settings"
  block differentKills:
    var changed = b
    changed.key.killed = @[1]
    doAssert mark.staleOf(basisOf(changed), live) == msBasisChanged,
      "a change to just the killed traces was current"
  block readout:
    doAssert mark.markWords(msCurrent, gathered = false) == "agent: bad, late break",
      "the current mark's words"
    doAssert mark.markWords(msLivePickDiffers, gathered = false) ==
      "agent: bad, late break, the live pick changed",
      "the mark's words after a live pick change"
    var overridden = mark
    overridden.pickMs = some(412.0)
    let shortReason = repeat("é", 60)
    overridden.reason = shortReason & " extra evidence"
    doAssert overridden.markWords(msBasisChanged, gathered = false) ==
      "agent: bad, " & shortReason & ", override 412.0 ms file time, judged with other pick settings",
      "the stale override's words and 60-character reason"
    let user = PickMark(source: psUser, pickMs: some(412.0))
    doAssert user.markWords(msCurrent, gathered = false) ==
      "user: override 412.0 ms file time",
      "an override-only readout included a verdict or an empty field"
    const GatherStale = "judged with other pick settings or on another view of the trace"
    let unjudged = PickMark(source: psAgent, verdict: pvCannotJudge, reason: "low SNR")
    doAssert unjudged.markWords(msBasisChanged, gathered = true) ==
      "agent: cannot judge, low SNR, " & GatherStale, "the gather readout lost its full stale reason"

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
    doAssert not p.waitsOn(ContentId(int64(content) + 1), 0),
      "an outstanding verdict matched another content"
    doAssert not p.waitsOn(content, 1), "an outstanding verdict matched another file trace"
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

  let shown = [int64(content)].toHashSet

  block oneReadAndLateAnswer:
    var cache = PickState()
    cache.followMarks(th, store, shown)
    cache.followMarks(th, store, shown)
    let reads = th.readAnswers(box, store)
    doAssert reads.len == 1, "the two panels asked for more than one read"
    let read = reads[0]
    doAssert cache.readContent(read) == content
    doAssert cache.readContent(Answer(store: NoStore, request: read.request)) == ContentId(0),
      "a reply from another store matched a read"
    cache.followMarks(th, store, default(HashSet[int64]))
    doAssert cache.readContent(read) == ContentId(0), "a hidden content kept its request"
    cache.takeRead(content, read)
    cache.followMarks(th, store, shown)
    cache.takeRead(content, read)
    doAssert cache.marksFor(store, content).standing == pmReading,
      "a late answer reached a reopened content"
    let reopened = th.readAnswers(box, store)
    doAssert reopened.len == 1, "a reopened content did not get its own read"
    cache.takeRead(content, reopened[0])
    doAssert cache.readContent(reopened[0]) == ContentId(0), "a completed read stayed in flight"
    doAssert cache.marksFor(store, content).rows.len == 2
    let borrowed {.cursor.} = cache.markRows(store, content)
    doAssert borrowed.len == 2
    doAssert cache.markRows(store, ContentId(99)).len == 0
    doAssert cache.markRows(NoStore, content).len == 0,
      "a removed store guard returned rows"
    doAssert cast[pointer](borrowed[0].unsafeAddr) ==
      cast[pointer](cache.markRows(store, content)[0].unsafeAddr),
      "markRows copied the rows"
    doAssert @[PickMark(trace: 2), PickMark(trace: 9)].markedIn(0 .. 3) == 1,
      "markedIn counted outside the record"
    doAssert cache.agentMarkAt(store, content, 3).known and
      cache.agentMarkAt(store, content, 3).mark.get.trace == 3,
      "the cached agent-mark lookup missed a ready mark"
    doAssert cache.agentMarkAt(store, content, 99).known and
      cache.agentMarkAt(store, content, 99).mark.isNone,
      "the cached agent-mark lookup matched another trace"
    doAssert not cache.agentMarkAt(NoStore, content, 3).known and
      not cache.agentMarkAt(store, ContentId(999), 3).known,
      "the cached agent-mark lookup crossed a store or content"
    doAssert cache.marksFor(NoStore, content).standing == pmReading, "marks crossed databases"
    cache.changed(StoreChange(store: NoStore, ids: @[content]))
    cache.changed(StoreChange(store: store, ids: @[ContentId(0)]))
    let unchanged = cache.marksFor(store, content)
    doAssert unchanged.standing == pmReady and unchanged.rows.len == 2,
      "an unrelated change cleared marks"
    cache.followMarks(th, store, shown)
    doAssert th.readAnswers(box, store).len == 0, "an unchanged content was read again"
    cache.changed(StoreChange(store: store, ids: @[content]))
    doAssert cache.marksFor(store, content, fresh = true).standing == pmReading,
      "a refresh due supplied a replacement snapshot"
    doAssert not cache.agentMarkAt(store, content, 3, fresh = true).known,
      "the direct lookup supplied a stale mark during refresh"
    cache.followMarks(th, store, shown)
    doAssert cache.marksFor(store, content, fresh = true).standing == pmReading,
      "a refresh in flight supplied a replacement snapshot"
    cache.changed(StoreChange(store: store, overflow: true))
    cache.followMarks(th, store, shown)
    let changed = th.readAnswers(box, store)
    doAssert changed.len == 1, "two reads were in flight for the same content"
    var superseded = changed[0]
    superseded.picks = @[]
    cache.takeRead(content, superseded)
    doAssert cache.marksFor(store, content).rows.len == 2,
      "a superseded read became visible"
    cache.followMarks(th, store, shown)
    let refreshed = th.readAnswers(box, store)
    doAssert refreshed.len == 1, "the change during a read was lost"
    cache.takeRead(content, refreshed[0])
    doAssert cache.marksFor(store, content).rows.len == 2
    doAssert cache.readContent(Answer(store: store)) == ContentId(0),
      "an answer without a request matched a completed read"
    cache.changed(StoreChange(store: store, ids: @[content]))
    cache.followMarks(th, store, shown)
    let departing = th.readAnswers(box, store)
    doAssert departing.len == 1
    let other = StoreId(9999)
    cache.followMarks(th, other, shown)
    doAssert cache.readContent(Answer(store: other, request: departing[0].request)) == ContentId(0),
      "a store switch kept the old read request"
    let failed = th.readAnswers(box, store)
    doAssert failed.len == 1 and failed[0].kind == akUnavailable,
      "a store switch did not ask the new store"
    cache.takeRead(content, failed[0])
    doAssert cache.marksFor(other, content).standing == pmReading,
      "a failed read was kept without a second try"
    cache.followMarks(th, other, shown)
    let second = th.readAnswers(box, store)
    doAssert second.len == 1, "a failed read was not asked again"
    cache.takeRead(content, second[0])
    doAssert cache.marksFor(other, content).whyNot == second[0].why,
      "the marks did not give the read failure's reason"
    cache.followMarks(th, other, shown)
    doAssert th.readAnswers(box, store).len == 0, "a failed read was asked a third time"
    cache.changed(StoreChange(store: other, ids: @[content]))
    doAssert cache.marksFor(other, content).standing == pmReading,
      "a refresh kept the previous read's refusal"

  block restartDropsRequest:
    var cache: PickState
    cache.followMarks(th, store, shown)
    let departing = th.readAnswers(box, store)
    doAssert departing.len == 1
    cache.restart(log)
    doAssert cache.readContent(Answer(store: NoStore, request: departing[0].request)) ==
      ContentId(0), "a restart kept the old read request"

  block partialGatherRead:
    let gather = gatherSession([1, 0, 2])
    gather.gatherFile[2] = 1
    defer: discard gather.close()
    let other = ContentId(int64(content) + 1)
    let contents = @[content, other, ContentId(0)]
    let both = [int64(content), int64(other)].toHashSet
    var cache: PickState
    cache.followMarks(th, store, default(HashSet[int64]))
    let due = cache.gatherMarks(store, gather, contents)
    doAssert due.standing == pmReading and due.unknown == @[0, 1, 2],
      "a gather with reads due did not show unknown marks"
    cache.followMarks(th, store, both)
    for ans in th.readAnswers(box, store):
      if cache.readContent(ans) == content: cache.takeRead(content, ans)
      else:
        var failed = ans
        failed.kind = akUnavailable
        failed.why = "read failed"
        cache.takeRead(other, failed)
    let reading = cache.gatherMarks(store, gather, contents)
    doAssert reading.standing == pmReading and reading.unknown == @[1, 2],
      "the gather did not show one source still reading"
    doAssert reading.rows.len == 1 and reading.rows[0].trace == 0,
      "a pending source hid the completed source's marks"
    let differentDb = cache.gatherMarks(StoreId(9999), gather, contents)
    doAssert differentDb.standing == pmReading and differentDb.rows.len == 0,
      "a gather read exposed another store's marks"
    gather.gatherTrace[1] = -1
    let sameContent = @[content, content, ContentId(0)]
    let missingTrace = cache.gatherMarks(store, gather, sameContent)
    doAssert missingTrace.unknown == @[1],
      "a gather row whose source trace is missing was treated as known"
    gather.gatherTrace[1] = int32(shotTrace(0))
    doAssert cache.gatherMarks(store, gather, sameContent).note.len == 0,
      "the gather named unknown sources when its marks were ready"
    cache.followMarks(th, store, both)
    let retry = th.readAnswers(box, store)
    doAssert retry.len == 1 and cache.readContent(retry[0]) == other
    var failed = retry[0]
    failed.kind = akUnavailable
    failed.why = "read failed again"
    cache.takeRead(other, failed)
    let ready = cache.gatherMarks(store, gather, contents, {1: "old lookup reason"}.toTable)
    doAssert ready.standing == pmReady and ready.rows.len == 1 and ready.unknown == @[1, 2],
      "a failed source read hid the completed source's marks"
    doAssert ready.note == "Stored marks are unknown for shot-01.sgy (read failed again).",
      "the failed source was not named once: " & ready.note

  block stoppedRead:
    var cache = PickState()
    cache.followMarks(StoreThread(), store, shown)
    doAssert "thread has stopped" in cache.marksFor(store, content).whyNot,
      "a read that could not be queued still said reading"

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
    q.restart(log)
    doAssert q.writesOut.len == 0, "a write of the database left is still named"
    doAssert log.len == 2 and "may not have been kept" in log[1].text
    let answers = th.doneAnswers(box, store)
    doAssert answers.len >= 1 and answers.anyIt(it.kind != akOk), "the failed write's answer"
    doAssert q.take(answers, log) == 0 and log.len == 2,
      "the failed answer of a database no longer open was said"

proc pendingMakes() =
  var p = PickState()
  var log = initMessageLog()
  let box = initInbox()
  let th = newStoreThread(box.poster())
  defer: th.stop()
  let first = aim(standing = fsNew)
  let otherPath = "/data/other.sgy"
  let other = aim(standing = fsNew, file = Session(path: otherPath, base: Base))
  let path = "/data/shot.sgy"
  block makeCouldNotQueue:
    doAssert p.verdict(th, ask(), first, 77) == ""
    p.awaitContent(path, path, NoRequest, log)
    doAssert p.writesOut.len == 0 and log.len == 1 and
      "was not kept: the records database's thread has stopped" in log[0].text,
      "a make that could not be sent was left waiting"

  block makeInAnotherGroup:
    let id = RequestId(1)
    doAssert p.verdict(th, ask(), first, 78) == ""
    p.awaitContent(path, path, id, log)
    doAssert p.verdict(th, ask(), other, 79) == ""
    p.awaitContent(otherPath, otherPath, id, log)
    doAssert p.makingPaths(id, path) == @[path], "an answer named another file group's verdict"
    doAssert p.makingPaths(id, "") == @[path, otherPath], "a plain make lost its paths"
    doAssert p.makingPaths(RequestId(2), "").len == 0, "an old reply took a newer verdict"

  block stoppedWriteAfterMake:
    doAssert th.stop()
    p.made(path, th, StoreId(1), ContentId(1), log)
    doAssert p.writesOut.len == 1 and log.len == 2 and
      "was not kept: the records database's thread has stopped" in log[1].text,
      "the verdict could not be handed on but no failure was recorded"

  block stoppedVerdict:
    var q = PickState()
    q.refused(th, first, ask(), "the records database's thread has stopped")
    q.refused(th, aim(), ask(), "the records database's thread has stopped")

proc projectDb(config, job: string): string =
  ## The records database of the writable project in `job`.
  var problems: seq[string] = @[]
  let doc = readProject(readFile(documentOf(job)), ProjectFileName, problems)
  doAssert isProjectId(doc.id), $doc.id & " " & $problems
  localDir(config, projectKey(doc.id, canonicalFolder(job))) / WorkingName

proc picks(st: AppState; only = "all"): JsonNode =
  let request = %*{"parts": ["picks"], "only": only}
  let answer = parseJson(st.stateReport(Frontend(), $request))
  doAssert not answer["isError"].getBool, $answer
  result = parseJson(answer["content"][0]["text"].getStr)["picks"]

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
    if not malformed:
      doAssert st.picks(){"marks", "state"}.getStr == "reading", "marks did not say reading"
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
      doAssert st.picks(){"marks", "state"}.getStr == "whyNot",
        "stored marks were offered from the user's database"
      expectRefusal(parseJson(verdictJson(base + 5)), "the project's id cannot be read")
      return
    doAssert st.settle(st.picks(){"marks", "state"}.getStr == "ready")
    let unmarkedRevision = st.picks()["revision"].getInt

    block hoverFields:
      doAssert takes(ckHover) == @["trace"], "hover offered a field it refuses"
      let valid = command($(%*{"kind": "hover", "trace": base + 5}))
      doAssert not valid["isError"].getBool, $valid
      for (name, value) in [("panel", %7), ("path", %"shot.sgy"), ("verdict", %"good"),
          ("pickMs", %20.0), ("reason", %"a clear break"), ("gather", %0),
          ("processing", newJObject()), ("unknown", %true)]:
        var request = %*{"kind": "hover", "trace": base + 5}
        request[name] = value
        let reply = command($request)
        doAssert reply["isError"].getBool and ("takes no field " & escapeJson(name)) in
          reply["content"][0]["text"].getStr, "hover accepted " & name & ": " & $reply
      let extra = command($(%*{"kind": "hover", "trace": base + 5, "panel": 7,
        "unknown": true}))
      let reason = extra["content"][0]["text"].getStr
      doAssert extra["isError"].getBool and reason.count("takes no field") == 2 and
        ("takes no field " & escapeJson("panel")) in reason and
        ("takes no field " & escapeJson("unknown")) in reason, $extra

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
      doAssert st.picks(){"marks", "state"}.getStr == "whyNot",
        "marks were offered while the shown content was being verified"
      expectRefusal(parseJson(verdictJson(base + 5)), "still being identified")
      doAssert st.settle(not st.editsChecking(path))
    block sessionOnly:
      privateAccess(AppState)
      privateAccess(Remembered)
      let at = st.rememberedAt(path)
      let lookup = RequestId(high(uint64))
      st.remembered[at].lookup = lookup
      st.takeRecords(Msg(kind: mkRecordsLookedUp, recAnswer: Answer(
        store: st.recordsStore, request: lookup, kind: akFailed, why: "could not identify")))
      doAssert st.recordState(path) == rsSession
      expectRefusal(parseJson(verdictJson(base + 5)), "is remembered in this run")
      st.remembered[at].state = rsConfirmed

    doAssert st.settle(st.replacedPick(MainPanel, base + 5).known),
      "the shot's marks were not read again after verification"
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
    doAssert reply["replaced"].kind == JNull, "a first verdict said it replaced a mark: " & $reply
    # the answer is taken at the next drain: until then `wait` names the write
    doAssert busy(st, fe) == @["trace " & $(base + 5) & " of shot.sgy: its pick verdict's write"],
      $busy(st, fe)
    doAssert st.settle(st.pickWritesOut.len == 0 and busy(st, fe).len == 0)
    block readKeptVerdict:
      let table = st.picks()
      doAssert table{"columns"}[^1].getStr == "marks", "the kept verdict has no marks column"
      doAssert st.settle(st.picks(){"marks", "state"}.getStr == "ready")
      let marked = st.picks("marked")
      doAssert marked["total"].getInt == 1, "the kept verdict is missing: " & $marked
      doAssert marked["revision"].getInt != unmarkedRevision, "a kept mark changed no revision"
      let row = marked["rows"][0]
      let mark = row[^1][0]
      doAssert row[0].getInt == base + 5 and mark["source"].getStr == "agent" and
        mark["verdict"].getStr == "good" and mark["reason"].getStr == "a clear break" and
        mark["judgedPickMs"].getFloat == b.pickOf(5) and mark["madeAt"].getBiggestInt > 0 and
        mark["pickMs"].kind == JNull and mark["stale"].kind == JNull, $row
      privateAccess(AppState)
      let k = st.findPanel(MainPanel)
      let bi = st.breaksIndex(k)
      let saved = st.breaks[bi]
      block movedPick:
        st.breaks[bi].pickMs[5 - b.first] += 1
        inc st.breaks[bi].revision
        let moved = st.picks("marked")["rows"][0][^1][0]
        doAssert moved["stale"].getStr == "the live pick changed",
          "a moved pick did not say stale: " & $moved
        st.breaks[bi] = saved
      block changedBasis:
        st.breaks[bi].pickWindowMs += 1
        inc st.breaks[bi].revision
        let changed = st.picks("marked")["rows"][0][^1][0]
        doAssert changed["stale"].getStr == "the pick settings or killed traces changed",
          "a changed basis did not say stale: " & $changed
        st.breaks[bi] = saved
      block changedKills:
        st.breaks[bi].key.killed = @[5]
        inc st.breaks[bi].revision
        let changed = st.picks("marked")["rows"][0][^1][0]
        doAssert changed["stale"].getStr == "the pick settings or killed traces changed",
          "changed kills did not say stale: " & $changed
        st.breaks[bi] = saved
      block otherSource:
        var db = open(projectDb(config, job), RecordsAppId, Migrations, dmReadWrite)
        defer: db.close()
        let content = ContentId(st.remembering(path).content)
        let savedMark = PickMark(trace: 5, source: psUser, pickMs: some(25.0), reason: "break",
          algorithmMs: some(b.pickOf(5)), modelMs: some(20.0), residualMs: some(5.0),
          basis: basisOf(b), madeAt: 81)
        db.writePicks(content, @[savedMark])
        doAssert st.settle(st.picks("marked")["rows"].len == 1 and
          st.picks("marked")["rows"][0][^1].len == 2),
          "a records change did not refresh the stored marks"
        let edits = st.editsOn(base + 5)
        doAssert edits.len == 2, "the cached user and agent pick marks must both show"
        doAssert "user" in edits[0].what and "25.0 ms file time" in edits[0].what
        doAssert "File memory... > Remove" in edits[0].undo
        doAssert "forgets every edit and pick of the file" in edits[0].undo,
          "the user pick must say Remove forgets the file, got " & edits[0].undo
        doAssert "agent" in edits[1].what and
          "File memory... > Remove" in edits[1].undo and
          "forgets every edit and pick of the file" in edits[1].undo and
          "Only an agent can replace this mark" in edits[1].undo and
          "pick verdict" notin edits[1].undo,
          "the agent's pick must name File memory, got " & edits[1].undo
        let updated = st.picks("marked")
        let both = updated["rows"][0][^1]
        doAssert updated["total"].getInt == 1 and both[0]["source"].getStr == "user" and
          both[1] == mark and both[0]["pickMs"].getFloat == 25.0 and
          both[0]["judgedModelMs"].getFloat == 20.0 and both[0]["residualMs"].getFloat == 5.0,
          $updated
        doAssert updated["revision"].getInt != marked["revision"].getInt,
          "another source changed no revision"
    var rows: seq[(int64, string, float64)] = @[]
    readDb(projectDb(config, job), proc (db: Database) =
      let q = db.prepare("SELECT trace, verdict, algorithm_ms FROM pick_mark WHERE source='agent'")
      while q.step(): rows.add (q.columnInt(0), q.columnText(1), q.columnFloat(2)))
    doAssert rows == @[(5'i64, "good", b.pickOf(5))], $rows
    for ms in [50.0, 249.0]:
      let edge = command($(%*{"kind": "pick verdict", "panel": 1, "trace": base + 6,
        "pickMs": ms, "reason": "within 5 ms of neighbours"}))
      doAssert not edge["isError"].getBool, $edge
      doAssert st.settle(st.pickWritesOut.len == 0)

    block secondVerdictAnswer:
      doAssert st.settle(st.picks("marked")["rows"].elems.anyIt(
        it[0] == %(base + 6) and it[^1][0]["pickMs"] == %249.0))
      let again = parseJson(command($(%*{"kind": "pick verdict", "panel": 1,
        "trace": base + 5, "verdict": "bad", "reason": "second look"}))["content"][0]["text"]
        .getStr)
      doAssert again["handed"].getBool and again["replaced"]["verdict"].getStr == "good" and
        again["replaced"]["reason"].getStr == "a clear break" and
        again["replaced"]["pickMs"].kind == JNull and again["replaced"]["madeAt"].getBiggestInt > 0,
        "a second verdict did not say what it replaced: " & $again
      # the write refreshes the marks: until they are read again nothing is known
      let third = parseJson(command(verdictJson(base + 5))["content"][0]["text"].getStr)
      doAssert third["replaced"].getStr == "unknown", "unread marks gave a mark: " & $third
      doAssert st.settle(st.pickWritesOut.len == 0 and
        st.picks(){"marks", "state"}.getStr == "ready")
      let other = parseJson(command($(%*{"kind": "pick verdict", "panel": 1,
        "trace": base + 4, "verdict": "cannot judge", "pickMs": 120.0,
        "reason": "noisy"}))["content"][0]["text"].getStr)
      doAssert other["replaced"].kind == JNull, "another trace's mark was named: " & $other
      doAssert st.settle(st.pickWritesOut.len == 0 and
        st.picks(){"marks", "state"}.getStr == "ready")

    block refreshingMarkedTable:
      privateAccess(AppState)
      let store = st.recordsStore
      let content = ContentId(st.remembering(path).content)
      doAssert st.records.ask(fenceRequest(store), WaitMs).kind == akOk
      doAssert st.settle(st.picks("marked")["total"] == %3 and
        st.picks(){"marks", "state"}.getStr == "ready"), "the three marks were not read"
      let before = st.picks("marked")
      st.inbox.poster().post Msg(kind: mkRecordsChanged,
        recChange: StoreChange(store: store, ids: @[content]))
      discard st.drainInbox()
      let during = st.picks("marked")
      doAssert during["rows"] == before["rows"] and during["revision"] == before["revision"],
        "refreshing unchanged marks changed the marked table"
      doAssert not st.replacedPick(MainPanel, base + 4).known,
        "the pending refresh supplied a previous mark"
      doAssert st.records.ask(fenceRequest(store), WaitMs).kind == akOk
      discard st.drainInbox()
      let after = st.picks("marked")
      doAssert after["rows"] == before["rows"] and after["revision"] == before["revision"],
        "reading the same marks changed the marked table"

      let next = command($(%*{"kind": "pick verdict", "trace": base + 4,
        "verdict": "cannot judge", "reason": "second look at the override"}))
      doAssert not next["isError"].getBool, $next
      let replaced = parseJson(next["content"][0]["text"].getStr)["replaced"]
      doAssert replaced{"pickMs"} == %120.0, "the replaced override did not give its pick time"
      doAssert st.settle(st.pickWritesOut.len == 0)

    block verdictAcrossPanels:
      let copy = fx.dir / "copy.sgy"
      copyFile(path, copy)
      setLastModificationTime(copy, getLastModificationTime(path))
      let panel = st.addPanel()
      let k = st.findPanel(panel)
      st.apply Command(kind: ckShowFile, panel: panel, path: copy)
      doAssert st.settle(st.shownFile(k) >= 0 and st.panel(panel).laidOut and st.decided(copy))
      let file = st.sessions[st.shownFile(k)]
      st.apply Command(kind: ckDisplay, panel: panel, display: display)
      st.apply Command(kind: ckEdit, panel: panel, edit: teKilled, edited: @[file.base + 3],
        on: true)
      doAssert st.settle(st.allWritten and st.recordState(copy) == rsConfirmed and
        busy(st, fe).len == 0 and st.replacedPick(MainPanel, base + 7).known),
        "the second copy was not ready"
      doAssert file.base != base and
        st.remembering(copy).content == st.remembering(path).content
      let first = command($(%*{"kind": "pick verdict", "trace": base + 7,
        "verdict": "cannot judge", "reason": "noise"}))
      doAssert not first["isError"].getBool and st.pickWritesOut.len == 1, $first
      doAssert parseJson(first["content"][0]["text"].getStr)["replaced"].kind == JNull,
        "the first verdict did not have a current read"
      let second = command($(%*{"kind": "pick verdict", "panel": int(panel),
        "trace": file.base + 7, "verdict": "cannot judge", "reason": "second look"}))
      doAssert not second["isError"].getBool, $second
      let replaced = parseJson(second["content"][0]["text"].getStr)["replaced"]
      doAssert replaced == %"unknown", "an outstanding verdict in the other panel was missed"
      doAssert st.settle(st.pickWritesOut.len == 0 and st.picks("marked")["rows"].elems.anyIt(
        it[0] == %(base + 7) and it[^1][0]["reason"] == %"second look")),
        "the second panel's verdict did not replace the first"
      st.apply Command(kind: ckClose, file: file.id)

    block changingGuide:
      display.breakModel = BreakModel(source: bmGiven, v1: 2000, interceptMs: 20)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      doAssert st.shownBreaks(st.findPanel(MainPanel)).guided == gdMaking
      expectRefusal(parseJson(verdictJson(base + 5)), "are being made")
      doAssert st.settle(busy(st, fe).len == 0)

    proc expectUnconfirmed(before: int; traces: openArray[int]) =
      var warnings: seq[string] = @[]
      for i in before..<st.log.len:
        let entry = st.log[i]
        if entry.severity == sevWarning and "may not have been kept" in entry.text:
          warnings.add entry.text
      doAssert warnings.len == traces.len, "the switch reported unexpected verdicts: " & $warnings
      for i, trace in traces:
        doAssert ("trace " & $trace & " of shot.sgy") in warnings[i], $warnings[i]

    block handoverTakesWriteAnswer:
      privateAccess(AppState)
      let before = st.log.len
      answer = command(verdictJson(base + 5))
      doAssert not answer["isError"].getBool and st.pickWritesOut.len == 1, $answer
      doAssert st.records.ask(fenceRequest(st.recordsStore), WaitMs).kind == akOk
      discard st.handOverRecords(initDuration(seconds = 2), dropOldJoins)
      doAssert st.pickWritesOut.len == 0, "handover did not take the verdict's write answer"
      expectUnconfirmed(before, [])

    # Before another drain, only the switch can clear the pending verdicts.
    block reopenStore:
      privateAccess(AppState)
      let before = st.log.len
      answer = command(verdictJson(base + 5))
      # One answer is in the frame's current mail when the switch is processed.
      doAssert st.records.ask(fenceRequest(st.recordsStore), WaitMs).kind == akOk
      st.inbox.drainInto(st.mail)
      let second = command(verdictJson(base + 7))
      doAssert st.pickWritesOut.len == 2, $answer & $second
      # The other answer is posted and still in the inbox.
      doAssert st.records.ask(fenceRequest(st.recordsStore), WaitMs).kind == akOk
      st.adoptRecords(dropOldJoins, force = true)
      for m in st.mail.mitems: st.heldMail.add move m
      st.mail.setLen 0
      doAssert st.pickWritesOut.len == 0, "reopening left a verdict pending"
      expectUnconfirmed(before, [])
      expectRefusal(parseJson(verdictJson(base + 5)), "still opening: call wait")
      doAssert st.settle(st.recordsReady and st.recordState(path) == rsConfirmed and
        busy(st, fe).len == 0)

    block correlatedRecord:
      # A record with mixed sample intervals cannot be correlated.
      var samples = newSeq[float32](200)
      samples.addRicker(2, 40, 30, 1)
      # Include the trace ordinals marked on the first record.
      let uniform = fx.tracesSegy("uniform.sgy", newSeqWith(8, samples), dtMs = 2)
      let k = st.findPanel(MainPanel)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: uniform)
      doAssert st.settle(st.shownFile(k) >= 0 and st.sessions[st.shownFile(k)].path == uniform and
        st.panel(MainPanel).laidOut and st.decided(uniform))
      doAssert st.picks(){"marks", "state"}.getStr == "whyNot",
        "marks were offered on another file without confirmed content"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[st.shownFile(k)].base + 1], on: true)
      doAssert st.settle(st.recordState(uniform) == rsConfirmed and
        st.picks(){"marks", "state"}.getStr == "ready" and st.picks()["available"].getBool),
        "the new confirmed content did not get a read"
      doAssert st.picks("marked")["total"].getInt == 0,
        "another content showed the first record's marks"
      doAssert st.settle(st.referencesLoaded), "the reference archive was not read"
      st.apply Command(kind: ckStoreReference,
        refStore: StoredReference(name: "sweep", trace: st.sessions[st.shownFile(k)].base,
          fromMs: 0, toMs: 100))
      doAssert st.settle(st.references.entries.anyIt(it.name == "sweep"))
      let reference = st.references.entries.filterIt(it.name == "sweep")[0].id
      st.apply Command(kind: ckSelectReference, refId: reference)
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
      doAssert st.settle(st.shownFile(k) >= 0 and st.sessions[st.shownFile(k)].derived),
        "the correlated record was not shown"
      doAssert "as recorded" in st.picks(){"marks", "whyNot"}.getStr,
        "the correlated view did not say why stored marks are unavailable"
      expectRefusal(parseJson(verdictJson(st.sessions[st.shownFile(k)].base)),
        "shows a correlated record")
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
      doAssert st.settle(st.shownFile(k) >= 0 and st.sessions[st.shownFile(k)].path == uniform)

    block receiverGather:
      let receiver = fx.dir / "receiver.sgd"
      var writer = openSeismicWriter(receiver, SegdOutputOptions(sampleIntervalUs: 2000,
        numSamples: 100))
      var key = initTraceKeys()
      (key.record, key.channel, key.rcvLine, key.rcvPoint) = (1.0, 1.0, 100.0, 105.0)
      (key.srcLine, key.srcPoint) = (1.0, 1099.0)
      (key.component, key.sensorType) = (1'u8, 2'u8)
      (key.intervalUs, key.time, key.status) = (2000.0, 1_700_000_000.0, tsLive)
      key.t0Ms = 4.0
      writer.writeTrace(key, newSeq[float32](100))
      doAssert writer.close().len == 0
      # First in file order sets the window, second in shot time after sorting.
      var longer = openSeismicWriter(fx.dir / "a.sgd", SegdOutputOptions(sampleIntervalUs: 2000,
        numSamples: 200))
      key.time += 60.0
      key.t0Ms = 0.0
      longer.writeTrace(key, newSeq[float32](200))
      doAssert longer.close().len == 0
      st.apply Command(kind: ckBrowse, paths: @[fx.dir])
      doAssert st.settle(st.fileList.folder == fx.dir and not st.fileList.scanning)
      st.apply Command(kind: ckReceiverGather, gatherLine: 100.0, gatherPoint: 105.0,
        gatherComponent: -1, gatherFamily: sfSegd)
      let k = st.findPanel(MainPanel)
      doAssert st.settle(st.shownFile(k) >= 0 and st.sessions[st.shownFile(k)].gathered),
        "the receiver gather was not shown"
      doAssert st.settle(st.picks()["available"].getBool)
      let picks = st.picks()
      let columns = picks["columns"].elems.mapIt(it.getStr)
      let marksCol = columns.find("marks")
      doAssert picks["rows"][0][marksCol].kind == JNull and
        "receiver.sgd" in $picks["notes"], "the unread source's marks were not named"
      expectRefusal(parseJson(verdictJson(st.sessions[st.shownFile(k)].base)),
        "receiver.sgd has no content in the records database yet: open it " &
          "(command open file) and send it again")
      let gather = st.sessions[st.shownFile(k)]
      doAssert gather.len == 2 and gather.gatherSource(0) == receiver
      doAssert gather.file.index.keys[0].t0Ms == 0.0 and
        gather.file.index.entries[0].numSamples == 200
      let g = gather.base
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[g], on: true)
      doAssert st.settle(st.allWritten and busy(st, fe).len == 0)
      let bound = rowAtDb(projectDb(config, job), receiver)
      doAssert bound.isSome, "the gather edit did not bind its source"
      let reply = command($(%*{"kind": "pick verdict", "trace": g, "verdict": "cannot judge",
        "reason": "no signal"}))
      doAssert not reply["isError"].getBool, "bound source refused " & $reply
      doAssert st.settle(busy(st, fe).len == 0)
      privateAccess(AppState)
      let kept = st.records.ask(picksReadRequest(st.recordsStore, bound.get.id), WaitMs).picks
      doAssert kept.len == 1 and kept[0].trace == 0 and kept[0].reason == "no signal", $kept
      doAssert st.settle(st.picks("marked")["total"].getInt == 1),
        "the read did not follow the content bound by the gather edit"
      doAssert st.picks("marked")["rows"][0][marksCol][0]["reason"].getStr == "no signal"
      for ms in [0.0, 204.0]:
        expectRefusal(%*{"kind": "pick verdict", "trace": g, "pickMs": ms,
          "reason": "check padding"}, "outside the samples of trace " & $g &
          " (trace 0 of receiver.sgd) (4.0 to 202.0 ms, file time)")
      for ms in [4.0, 202.0]:
        let edge = command($(%*{"kind": "pick verdict", "trace": g, "pickMs": ms,
          "reason": "at the sample boundary"}))
        doAssert not edge["isError"].getBool, $edge
      doAssert st.settle(busy(st, fe).len == 0)
      let last = st.records.ask(picksReadRequest(st.recordsStore, bound.get.id), WaitMs).picks
      doAssert last.len == 1 and last[0].pickMs == some(202.0), $last
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.shownFile(k) >= 0 and st.sessions[st.shownFile(k)].path == path and
        busy(st, fe).len == 0)

    let trace = st.sessions[st.shownFile(st.findPanel(MainPanel))].base + 5
    block waitForChoice:
      privateAccess(AppState)
      let before = st.log.len
      answer = command(verdictJson(trace))
      doAssert st.pickWritesOut.len == 1, $answer
      st.dbFind.offer(job, FoundDb(offered: ProjectDb(key: "old-folder")), config, st.recordsFile)
      st.adoptRecords(dropOldJoins)
      doAssert st.recordsFile.len == 0
      doAssert st.pickWritesOut.len == 0, "waiting for a database left a verdict pending"
      expectUnconfirmed(before, [])

    block readOnlyAndUnavailable:
      # Deliver status from real opens. A read-only store is never used to keep a verdict.
      privateAccess(AppState)
      st.recordsStore = st.records.openStore(projectDb(config, job), skProject, dmReadOnly)
      doAssert st.settle(st.recordsStatus.state == ssReadOnly)
      expectRefusal(parseJson(verdictJson(trace)), "records database is read-only")
      discard st.records.closeStore(st.recordsStore)
      st.recordsStore = st.records.openStore(fx.dir, skProject)
      doAssert st.settle(st.recordsStatus.state == ssUnavailable)
      expectRefusal(parseJson(verdictJson(trace)), "records database could not be opened")

type FirstVerdict = enum
  fvKept, fvMakeFailed, fvChanged, fvBoundElsewhere, fvNewAgain, fvForgotten, fvProjectClosed,
  fvProjectRestart, fvQuit, fvStoreReopened, fvGatherKept, fvGatherRefused, fvGatherChangedGroup

proc firstVerdict(outcome: FirstVerdict) =
  privateAccess(AppState)
  privateAccess(Remembered)
  privateAccess(RecWrite)
  withFixtures fx:
    let config = fx.dir / "config"
    let job = fx.dir / "project"
    var st = initAppState()
    var shut = false
    defer:
      if not shut: st.shutdown()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady)
    let path = fx.unevenShot()
    setLastModificationTime(path, initTime(getTime().toUnix - 3600, 0))
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
      st.recordState(path) == rsNew)
    var display = st.panel(MainPanel).layers[0].display
    display.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
    let fe = Frontend()
    doAssert st.settle(busy(st, fe).len == 0)
    let base = st.sessions[0].base
    let pick = st.shownBreaks(st.findPanel(MainPanel)).pickOf(5)
    doAssert not pick.isNaN
    let dbPath = projectDb(config, job)
    let r = st.rememberedAt(path)
    let store = st.recordsStore
    if outcome == fvMakeFailed:
      # Confirm the worker closed the store before queuing the make. Its close status
      # still waits in the inbox when the command accepts the verdict.
      doAssert st.records.ask(closeRequest(store), WaitMs).kind == akOk
    if outcome in {fvGatherKept, fvGatherRefused, fvGatherChangedGroup}:
      # Start the kind of batch a kept gather edit sends before issuing a verdict
      # from the source file's panel. Do not drain the batch's reply yet.
      let identity = st.remembered[r].identity
      let modified = nsOf(st.remembered[r].modified)
      var edits = EditLists()
      edits.lists[teKilled] = @[3]
      var ops = @[makeOp(identity.size, identity.quick, none(uint64), Traces,
        modified, path, path.extractFilename, modified, edits)]
      if outcome == fvGatherRefused:
        ops.add editsOp(ContentId(9999), 1, edits, modified)
      let id = st.records.send(writeRequest(store, ops, whole = true))
      st.gatherEdits.noteSent(id, @[WriteEntry(path: path, key: path, opened: true,
        make: true, sent: edits)])
      st.recRequests[uint64(id)] = RecWrite(kind: rwGather)
      st.remembered[r].making = id
      if outcome == fvGatherChangedGroup:
        st.editKey[path] = fx.dir / "new-group.sgy"
    st.useLiveAgentLevel(alKeep)
    proc submit(trace: int; verdict: string): JsonNode =
      var applied = false
      parseJson(st.runCommand(fe, $(%*{"kind": "pick verdict", "trace": base + trace,
        "verdict": verdict, "reason": "a clear break"}), applied))
    let answer = submit(5, "good")
    if outcome in {fvKept, fvGatherKept}:
      doAssert not answer["isError"].getBool, "first verdict was refused: " & $answer
      let reply = parseJson(answer["content"][0]["text"].getStr)
      doAssert reply["handed"].getBool and not reply["ignored"].getBool, $reply
      doAssert busy(st, fe) == @["trace " & $(base + 5) &
        " of shot.sgy: its pick verdict is waiting for the file's content"], $busy(st, fe)
      doAssert not submit(6, "cannot judge")["isError"].getBool
      doAssert not submit(5, "bad")["isError"].getBool
      doAssert st.settle(st.recordState(path) == rsConfirmed and busy(st, fe).len == 0),
        "the first verdict never reached the records database"
      let id = ContentId(st.remembering(path).content)
      let marks = st.records.ask(picksReadRequest(store, id), WaitMs).picks
      doAssert marks.len == 2, $marks
      doAssert marks[0].trace == 5 and marks[0].verdict == pvBad and
        marks[0].algorithmMs == some(pick) and marks[0].reason == "a clear break", $marks
      doAssert marks[1].trace == 6 and marks[1].verdict == pvCannotJudge, $marks
      doAssert st.settle(st.picks(){"marks", "state"}.getStr == "ready"),
        "marks of the first confirmed content did not become ready"
      doAssert st.picks("marked")["total"].getInt == 2, "first kept verdicts were not read"
      return
    let why =
      case outcome
      of fvKept, fvGatherKept: ""
      of fvGatherRefused:
        doAssert st.settle(st.allWritten)
        "the file's content could not be made"
      of fvGatherChangedGroup:
        doAssert st.settle(st.allWritten)
        "the file changed"
      of fvMakeFailed:
        doAssert st.settle(st.recordsStatus.state == ssClosed and st.allWritten)
        "the file's content could not be made"
      of fvChanged:
        # Reopening a file of a different size detaches it before the old make is taken.
        let old = st.sessions[0]
        let request = st.remembered[r].making
        st.identify(Session(path: path, size: old.size + 1, modified: old.modified))
        # The replacement may itself be new when the first make's answer arrives.
        st.remembered[r].state = rsNew
        st.takeRecords(Msg(kind: mkRecordsWritten, recAnswer: Answer(store: store,
          request: request, kind: akOk, results: @[WriteResult(id: ContentId(1))])))
        "the file changed"
      of fvNewAgain:
        # Deliver a fresh lookup before the queued make comes back.
        let lookup = RequestId(high(uint64))
        st.remembered[r].lookup = lookup
        st.takeRecords(Msg(kind: mkRecordsLookedUp, recAnswer: Answer(
          store: store, request: lookup, kind: akOk, lookups: @[Lookup()])))
        "the file was identified again"
      of fvBoundElsewhere, fvForgotten:
        # The file can bind to an existing copy while its make is outstanding.
        # Supply that binding without racing a hash job against the store reply.
        let made = st.records.ask(writeRequest(store, @[contentOp(999, 7, some(1'u64),
          0, 10, "copy.sgy", fx.dir / "copy.sgy", 10)]), WaitMs)
        let id = made.results[0].id
        (st.remembered[r].content, st.remembered[r].state) = (id, rsConfirmed)
        if outcome == fvForgotten:
          st.apply Command(kind: ckForgetFiles, forget: @[recordKey(id)])
          "the file was forgotten"
        else:
          doAssert st.settle(st.allWritten)
          "the file changed"
      of fvProjectClosed:
        st.apply Command(kind: ckCloseProject)
        "the project changed"
      of fvQuit:
        # The UI can lose records access with a make still waiting for its answer.
        st.recordsState = ssClosed
        doAssert not st.relaunchWanted
        doAssert st.shutdown()
        shut = true
        "viewSEG quit before the file's content was made"
      of fvProjectRestart:
        st.relaunchOnProjectChange(true)
        st.apply Command(kind: ckCloseProject)
        doAssert st.relaunchWanted, "the project close did not request a restart"
        doAssert st.shutdown()
        shut = true
        "the project changed"
      of fvStoreReopened:
        st.adoptRecords(dropOldJoins, force = true)
        "the records database changed"
    var warnings: seq[string] = @[]
    for entry in st.log:
      if entry.severity == sevWarning and "pick verdict" in entry.text:
        warnings.add entry.text
    doAssert warnings.len == 1 and "was not kept" in warnings[0] and why in warnings[0],
      $outcome & " expected one 'was not kept' message for " & why & ", got " & $warnings
    doAssert st.pickWritesOut.len == 0, "wait still names the dropped verdict"
    if not shut: doAssert st.settle(st.allWritten)
    readDb(dbPath, proc (db: Database) =
      doAssert not db.prepare("SELECT 1 FROM pick_mark").step(), "the dropped verdict was kept")

proc gatherVerdicts() =
  privateAccess(AppState)
  privateAccess(Remembered)
  withFixtures fx:
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady)
    let fe = Frontend()
    st.useLiveAgentLevel(alKeep)
    let path = fx.unevenShot()
    let panel = st.addPanel()
    st.apply Command(kind: ckShowFile, panel: panel, path: path)
    doAssert st.settle(st.panel(panel).laidOut and st.recordState(path) == rsNew)
    let r = st.rememberedAt(path)
    let shot = st.sessions[st.shownFile(st.findPanel(panel))]
    let gather = gatherSession(toSeq(0..<Traces))
    gather.gatherPaths[3] = path
    var looks: seq[SourceLook] = @[]
    for name in gather.gatherSources:
      looks.add SourceLook(path: name, standing: ssNothing, traces: Traces)
    looks[2].identity.size = 100
    looks[2].identity.quick = 99
    looks[3].identity = st.remembered[r].identity
    let store = st.recordsStore
    let made = st.records.ask(writeRequest(store, @[contentOp(100, 77, none(uint64),
      Traces, 10)]), WaitMs)
    doAssert made.kind == akOk
    let remembered = made.results[0].id
    looks[1].standing = ssRemembered
    looks[1].content = remembered
    looks[1].identity.size = 100
    looks[1].identity.quick = 77
    st.takeGathered(Msg(kind: mkGathered, gathered: gather, gatherLooks: looks))
    doAssert st.settle(st.panel(MainPanel).laidOut)
    for id in [panel, MainPanel]:
      var display = st.panel(id).layers[0].display
      display.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: id, display: display)
    doAssert st.settle(busy(st, fe).len == 0)
    proc send(id: PanelId; trace: int; reason: string): JsonNode =
      var applied = false
      let request = %*{"kind": "pick verdict", "panel": int(id), "trace": trace,
        "verdict": "cannot judge", "reason": reason}
      result = parseJson(st.runCommand(fe, $request, applied))
    proc submit(g: int; reason: string): JsonNode =
      let reply = send(MainPanel, gather.base + g, reason)
      doAssert not reply["isError"].getBool, reason & " refused " & $reply
      result = parseJson(reply["content"][0]["text"].getStr)
    proc refused(g: int; words: string) =
      let reply = send(MainPanel, gather.base + g, "noise")
      doAssert reply["isError"].getBool and words in $reply, words & " expected, got " & $reply
      doAssert st.pickWritesOut.len == 0
    proc marks(id: ContentId): seq[PickMark] =
      result = st.records.ask(picksReadRequest(store, id), WaitMs).picks
    proc readMarks(g: int): JsonNode =
      let table = st.picks()
      let col = table["columns"].elems.mapIt(it.getStr).find("marks")
      result = table["rows"][g][col]

    block openSource:
      let named = "trace " & $(gather.base + 3) & " (trace 5 of shot.sgy)"
      let pick = st.shownBreaks(st.findPanel(MainPanel)).pickOf(3)
      doAssert not pick.isNaN
      let answer = submit(3, "on gather")
      doAssert answer["handed"].getBool and named in $answer, $answer
      let waiting = named & ": its pick verdict is waiting for the file's content"
      doAssert st.pickWritesOut == @[waiting], $st.pickWritesOut
      doAssert st.settle(st.recordState(path) == rsConfirmed and busy(st, fe).len == 0 and
        st.replacedPick(panel, shot.base + 5).known)
      let id = st.remembered[r].content
      let kept = marks(id)
      doAssert kept.len == 1 and kept[0].trace == 5 and kept[0].algorithmMs == some(pick), $kept
      let reply = send(panel, shot.base + 5, "on shot")
      let body = parseJson(reply["content"][0]["text"].getStr)
      doAssert body{"replaced", "reason"}.getStr == "on gather", $body
      doAssert not st.replacedPick(MainPanel, gather.base + 3).known
      doAssert st.settle(busy(st, fe).len == 0 and st.replacedPick(panel, shot.base + 5).known)
      doAssert st.settle(readMarks(3){0}{"reason"}.getStr == "on shot"),
        "the gather did not read the shot's mark"
      block gatherFrames:
        let k = st.findPanel(MainPanel)
        st.followRecords()
        rememberedVisits = 0
        for frame in 0..<100:
          st.followRecords()
          let rows {.cursor.} = st.shownPickRows(k)
          doAssert rows.len == 1 and rows[0].trace == 3 and rows[0].reason == "on shot",
            "missing mapped shot verdict"
        doAssert rememberedVisits == 0, "unchanged frames revisited remembered files"
      block differentBasis:
        let bi = st.breaksIndex(st.findPanel(MainPanel))
        let saved = st.breaks[bi]
        st.breaks[bi].pickWindowMs = st.shownBreaks(st.findPanel(panel)).pickWindowMs + 1
        inc st.breaks[bi].revision
        doAssert readMarks(3){0}{"stale"}.getStr ==
          "judged with other pick settings or on another view of the trace",
          "the gather's picks table lost part of its stale reason"
        st.breaks[bi] = saved
      let again = submit(3, "again")
      doAssert again{"replaced", "reason"}.getStr == "on shot", $again
      doAssert st.pickWritesOut == @[named & ": its pick verdict's write"], $st.pickWritesOut
      doAssert st.settle(busy(st, fe).len == 0)
      doAssert st.settle(st.replacedPick(MainPanel, gather.base + 3).known)
      let latest = marks(id)
      doAssert latest.len == 1 and latest[0].reason == "again", $latest
      doAssert readMarks(3){0}{"reason"}.getStr == "again", "the open source's mark was missing"
      st.remembered[r].verifying = true
      doAssert readMarks(3).kind == JNull, "an unconfirmed source exposed marks"
      doAssert not st.replacedPick(MainPanel, gather.base + 3).known, "unconfirmed source mark"
      refused(3, "shot.sgy is still being identified")
      st.remembered[r].verifying = false
      st.remembered[r].state = rsSession
      let stamped = st.remembered[r].stamped
      inc st.remembered[r].identity.quick
      st.remembered[r].stamped = true
      refused(3, "shot.sgy has changed on disk since this gather read it: gather again")
      st.remembered[r].stamped = false
      refused(3, "nothing about shot.sgy is remembered in this run")
      dec st.remembered[r].identity.quick
      st.remembered[r].stamped = stamped
      st.remembered[r].state = rsConfirmed
      inc st.remembered[r].identity.quick
      doAssert readMarks(3).kind == JNull, "a source that changed exposed marks"
      doAssert not st.replacedPick(MainPanel, gather.base + 3).known, "stale source mark"
      refused(3, "shot.sgy has changed on disk since this gather read it: gather again")
      dec st.remembered[r].identity.quick

    block closedSource:
      discard submit(1, "remembered")
      doAssert st.settle(busy(st, fe).len == 0)
      let first = marks(remembered)
      doAssert first.len == 1 and first[0].trace == shotTrace(1), $first
      st.useLiveAgentLevel(alChange)
      st.apply Command(kind: ckEdit, origin: coAgent, panel: MainPanel, edit: teKilled,
        edited: @[gather.base + 1], on: true)
      st.useLiveAgentLevel(alKeep)
      looks[1].standing = ssNothing
      looks[1].content = ContentId(0)
      st.gatherSources.bindGather(gather.path, looks)
      doAssert st.settle(busy(st, fe).len == 0)
      discard submit(1, "held")
      doAssert st.settle(busy(st, fe).len == 0)
      doAssert marks(remembered)[0].reason == "held"
      doAssert st.settle(readMarks(1){0}{"reason"}.getStr == "held"),
        "the read did not follow the content held by the gather edit"
      var newer = looks[1]
      inc newer.identity.quick
      st.gatherEdits.seen([newer], st.edits, st.parked)
      doAssert readMarks(1).kind == JNull, "a newer gather made this source unknown"
      refused(1, "shot-02.sgy has changed on disk since this gather read it: gather again")

    block madeSinceGather:
      looks[2].standing = ssNothing
      st.gatherSources.bindGather(gather.path, looks)
      let source = looks[2].path
      let made = st.records.ask(writeRequest(store,
        @[contentOp(100, 99, none(uint64), Traces, 11, source, source.extractFilename, 10)]),
        WaitMs)
      doAssert made.kind == akOk and made.results[0].id != ContentId(0), made.why
      refused(2, "shot-03.sgy has no content in the records database yet: open it " &
        "(command open file) and send it again")
    block unknownSource:
      let lowTrace = send(MainPanel, low(int), "out of range")
      doAssert lowTrace["isError"].getBool and "the source trace of trace" in $lowTrace
      for standing in [ssUnconfirmed, ssChanged, ssNothing, ssUnread, ssNotLooked]:
        looks[2].standing = standing
        looks[2].why = "lookup failed"
        st.gatherSources.bindGather(gather.path, looks)
        case standing
        of ssUnconfirmed:
          refused(2, "shot-03.sgy is not yet known to be a remembered content: open it to " &
            "check (command open file), call wait and send it again")
        of ssNothing:
          refused(2, "shot-03.sgy has no content in the records database yet: open it " &
            "(command open file) and send it again")
        of ssChanged:
          refused(2, "shot-03.sgy is not known to this gather: open it " &
            "(command open file) and send it again")
        else: refused(2, "what is remembered of shot-03.sgy is not known (lookup failed)")


proc gatherSpans() =
  when compileOption("assertions"):
    let gather = gatherSession([0, 1])
    defer: discard gather.close()
    doAssertRaises AssertionDefect:
      discard PickState().gatherMarks(StoreId(1), gather, newSeq[ContentId](3))
    doAssertRaises AssertionDefect:
      gather.asGathered("Receiver gather", @["first.sgy", "second.sgy"], @[0'i32, 1],
        spans = @[0.0 .. 100.0])

proc manyGatherSources() =
  privateAccess(AppState)
  privateAccess(Remembered)
  const Count = 20_000
  let gather = gatherSession([0])
  defer: discard gather.close()
  var st: AppState
  st.project.dir = getCurrentDir()
  st.project.doc.id = repeat('a', 32)
  st.recordsHome = st.project.dir
  st.recordsPath = st.recordsWanted
  st.recordsState = ssReady
  st.recordsStore = StoreId(1)
  st.sessions = @[gather]
  st.panels = @[Panel(layers: @[recordLayer(gather.id, 0)])]
  st.panels[0].layers[0].display.firstBreaks = true
  var looks = newSeq[SourceLook](Count)
  gather.gatherPaths.setLen(Count)
  for i in 0..<Count:
    let path = "shot-" & $i & ".sgy"
    gather.gatherPaths[i] = path
    looks[i] = SourceLook(path: path, standing: ssRemembered, content: ContentId(i + 1))
  st.gatherSources.bindGather(gather.path, looks)
  const RememberedCount = 64
  for i in 0..<RememberedCount:
    st.remembered.add Remembered(path: "other-" & $i & ".sgy")
  sourceResolutions = 0
  st.followRecords()
  doAssert sourceResolutions == Count, "first follow resolved " & $sourceResolutions
  sourceResolutions = 0
  rememberedVisits = 0
  st.followRecords()
  doAssert sourceResolutions == 0, "unchanged follow resolved " & $sourceResolutions
  doAssert rememberedVisits == 0, "unchanged follow visited " & $rememberedVisits &
    " remembered files"

  template checkVisible(id: int; visible: bool; why: string) =
    st.followRecords()
    let marks = st.verdicts.marksFor(st.recordsStore, ContentId(id))
    doAssert (marks.standing == pmWhyNot) == visible, why

  looks[0].content = ContentId(Count + 1)
  st.gatherSources.bindGather(gather.path, looks)
  checkVisible(1, false, "old look retained")
  st.remembered.add Remembered(path: looks[0].path, state: rsConfirmed, content: ContentId(1))
  checkVisible(1, true, "open source missed")
  st.remembered[RememberedCount].verifying = true
  checkVisible(1, false, "verifying source retained")
  st.remembered[RememberedCount].verifying = false
  checkVisible(1, true, "confirmed source missed")
  inc st.remembered[RememberedCount].identity.quick
  checkVisible(1, false, "rewritten source retained")
  st.remembered.removeAt(RememberedCount)
  checkVisible(Count + 1, true, "closed source missed")
  var newer = looks[0]
  inc newer.identity.quick
  st.gatherEdits.seen([newer], st.edits, st.parked)
  checkVisible(Count + 1, false, "newer gather ignored")
  st.gatherEdits.seen(looks[0].path, looks[0].identity, st.edits, st.parked)
  checkVisible(Count + 1, true, "new identity ignored")
  st.panels[0].layers[0].display.firstBreaks = false
  checkVisible(Count, false, "hidden gather retained")
  st.panels[0].layers[0].display.firstBreaks = true
  checkVisible(Count, true, "reshown gather missed")
  st.recordsStore = StoreId(2)
  checkVisible(Count, true, "new database missed")
  st.verdicts.changed(StoreChange(store: st.recordsStore, ids: @[ContentId(Count)]))
  st.followRecords()
  doAssert st.verdicts.marksFor(st.recordsStore, ContentId(Count)).standing == pmWhyNot,
    "unchanged follow skipped a due read"
  sourceResolutions = 0
  var paths: seq[string] = @[]
  var refused = false
  let edit = Command(kind: ckEdit, edit: teKilled, edited: @[gather.base], on: true)
  let words = st.gatherEdits.ask(edit, gather, looks, [SourceFacts()], 2.0, false,
    [looks[0].path], st.edits, paths, refused)
  doAssert not refused and paths == @[looks[0].path], words
  st.followRecords()
  doAssert sourceResolutions == Count, "held edit did not renew the followed sources"

  block visibleKeys:
    let store = StoreId(2)
    let gathered = [1].toHashSet
    let records = [1'i64].toHashSet
    var cache: PickState
    cache.followMarks(st.records, store, records, initGatherFollow(gathered, records, 1, 2, 3))
    doAssert not cache.resumeGather(st.records, store, [2].toHashSet, records, 1, 2, 3),
      "changed visible gather reused old contents"
    doAssert not cache.resumeGather(st.records, store, gathered, [2'i64].toHashSet, 1, 2, 3),
      "changed visible shot reused old contents"

type CountedId = distinct int64

var comparisons {.threadvar.}: int

proc `==`(a, b: CountedId): bool =
  inc comparisons
  result = int64(a) == int64(b)

func hash(id: CountedId): Hash {.inline.} = hash(int64(id))

proc manyShownContents() =
  const Count = 20_000
  let store = StoreId(1)
  var shown: HashSet[int64]
  for id in 1..Count: shown.incl int64(id)
  var cache: PickState
  cache.followMarks(StoreThread(), store, shown)
  var counted: HashSet[CountedId]
  for id in shown: counted.incl CountedId(id)
  comparisons = 0
  cache.reconcile(counted)
  doAssert comparisons in Count..4 * Count, "membership comparisons " & $comparisons
  requestComparisons = 0
  doAssert cache.readContent(Answer(store: store, request: RequestId(1))) == ContentId(0)
  doAssert requestComparisons == 0, "read comparisons " & $requestComparisons
  cache.followMarks(StoreThread(), store, shown)
  for id in shown:
    doAssert cache.marksFor(store, ContentId(id)).standing == pmWhyNot,
      "a shown content was missed"
  for id in 1..Count div 2: shown.excl int64(id)
  cache.followMarks(StoreThread(), store, shown)
  doAssert cache.marksFor(store, ContentId(1)).standing == pmReading,
    "a hidden content was retained"
  doAssert cache.marksFor(store, ContentId(Count)).standing == pmWhyNot,
    "a still-shown content was evicted"

proc pickDoorRemoves() =
  ## File memory's Remove forgets an agent's pick. The confirmation sends ckForgetFiles.
  withFixtures fx:
    let config = fx.dir / "config"
    createDir(config)
    var st = initAppState()
    defer: st.shutdown()
    st.rememberFilesIn(config)
    let fe = Frontend()
    st.useLiveAgentLevel(alKeep)
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
    doAssert st.settle(st.inProject and st.recordsReady)
    let path = fx.unevenShot()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and st.decided(path))
    let base = st.sessions[0].base
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[base + 3], on: true)
    doAssert st.settle(st.allWritten and st.recordState(path) == rsConfirmed)
    var display = st.panel(MainPanel).layers[0].display
    display.firstBreaks = true
    st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
    doAssert st.settle(busy(st, fe).len == 0)
    var applied = false
    let answer = parseJson(st.runCommand(fe, $(%*{"kind": "pick verdict", "panel": 1,
      "trace": base + 5, "verdict": "good", "reason": "a clear break"}), applied))
    doAssert not answer["isError"].getBool, $answer
    doAssert st.settle(st.pickWritesOut.len == 0 and st.picks("marked")["total"].getInt >= 1)
    let edits = st.editsOn(base + 5)
    doAssert edits.anyIt("agent" in it.what and "File memory... > Remove" in it.undo and
      "forgets every edit and pick of the file" in it.undo and "pick verdict" notin it.undo),
      "the agent's pick must name File memory, got " & $edits
    const memory = staticRead("../src/viewSEG/core/memorydocs.nim")
    const menus = staticRead("../src/viewSEG/ui/imgui/menus.nim")
    const window = staticRead("../src/viewSEG/ui/imgui/memorywindow.nim")
    doAssert "moRemove = \"memory.remove\"" in memory, "Remove has no button mark"
    doAssert "of moRemove:" in memory and "\"Remove\"" in memory, "Remove is not a button label"
    doAssert "maFileMemory = \"File memory...\"" in menus, "File memory... is not a menu label"
    doAssert "ckForgetFiles" in window, "Remove does not forget the file"
    privateAccess(AppState)
    st.apply Command(kind: ckForgetFiles, forget: @[recordKey(ContentId(st.remembering(
        path).content))])
    doAssert st.settle(st.editsOn(base + 5).allIt("agent" notin it.what)),
      "Remove left the agent's pick"

proc main*() =
  ## Checks refusals, the basis and stored marks, then drives the command on a
  ## project record through the tool, including database changes and an unreadable id.
  gatherSpans()
  manyShownContents()
  manyGatherSources()
  gatherVerdicts()
  for outcome in FirstVerdict: firstVerdict(outcome)
  pendingMakes()
  staleMarks()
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
  pickDoorRemoves()

when isMainModule:
  main()
