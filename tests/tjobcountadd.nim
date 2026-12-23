## Add and clear job counts through the worker and the store (`jobcountadd`,
## `jobcountcommit`, `jobcountpark`, `jobcountsstate`, `ckAddJobCounts`, `ckClearJobCounts`).
## An add is built when it is pressed, from the selection of the preview on screen: it reads
## the job tables' generation, shot revision and grid once, counts each file once and parks
## its rows, then asks the store file by file. A refused selection is not asked. A cancel
## before the ask sends nothing. A cancel after a file was sent keeps that file. A raised
## ask does not mark that file applied. A timeout after the ask was handed counts as
## applied. An unconfirmed window press and an agent's own confirmation start nothing. A
## confirmed add or clear is ordered writing, so leaving asks, and an import, a shot log, a
## survey update and a join are refused while it runs.
##
## The map's copy of the stored fold holds the stored bins on its pre-plot grid. An add
## after a landed add counts the selection then on screen, not the landed one; a clear that
## lands between the add's read of the job tables and its ask refuses the file; job tables
## the add cannot read write nothing. Two copies of a remembered file are one content, the
## second found by its hash (`findContent`). With no loaded log the shot table's row is
## counted; a void shot credits no fold; a folder of both kinds writes nothing; a file in
## the middle that cannot be read is skipped and the files after it are asked.
##
## A counted shot voided in the shot table comes off the bins the add counted it in, by the
## edit, its redo and an import's merge, and the undo and a restoring import put the same
## fold back (`flipMovesFold`). A void before any receiver row exists takes that fold off
## and the undo puts it back (`voidBeforeFill`). An edit abandoned while it places the
## calls, then a survey file loaded, still takes the fold off (`abandonedVoid`).
## Seen to fail: with the calls source not held until the work is back
## (`holdShotWrites`), "read a freed join (POISON32): 4 fold, 0 bins off"; with the
## fold move limited to calls a receiver row holds, "did not take the fold off: 4 fold".
## Seen to fail: with the survey join left off the write's
## call source (`state.shotCallSource`), "a void in the shot table did not take the fold
## off the bins the add counted: 4 fold, 0 bins off"; with a bin's row found without the
## grid's first lines (`jobcountstatus.moveBins`), the same with "4 fold, 2 bins off".
##
## Seen to fail: with `surveyFoldGrid` returning none, "no survey fold grid". With
## `specOf` storing first inline and crossline 0, "stored first inline 0.0, crossline 0.0
## is not the survey grid's 1.0, 1.0"; with `putBins` writing the cell index, the fold
## read's "a stored bin is outside the grid (inline)". With the add's generation and
## shot revision 0, "the window add did not land" ("the shot table changed since the file
## was read"); without its `held.read` check, "an add that could not read the job tables
## was not refused". With `findContent` making a content without its lookup and hash, "a
## copy of a remembered file was made another content". Without `startAdd`'s busy check
## (`commitOn`), "an add during an add was not refused"; without `ensureGrid` reusing the
## stored grid, "the later commit's bins are not on the stored grid".
## Without the agent's add ask, "an agent confirmed the add itself".
## Without the agent's clear ask, "an agent confirmed the clear itself".
## Without the cancel check before each ask (`runAdd`), "a cancel after the ask
## asked the next file", and the held add "sent a file" after its cancel. The test
## holds the add in its phases through the job hook (`utils/steps`). Without
## `askApplied` treating a timeout as applied, "a timed-out ask was not applied".
## Without the per-file catch, the ask's "disk" error is not caught. With
## `userWrite` off the commit, "the add is not named". Without the import, shot
## log, survey or join guard, that command "was not refused".
## Each file is counted once (`onceEach`): with the feed counting every file again, as
## the add did before its rows were parked, each file that reads on its first look only
## was "the file could not be read" and the add was not applied. Without `unpark`'s check
## that a row was parked, `parkedRows` "expected raising 'ValueError', instead raised
## 'StoreError'". The shot table is moved into the add's inputs, not copied: with `arm`
## taking a plain `ShotView`, its `ensureMove` does not build ("cannot move 'shots', which
## introduces an implicit copy"). Without the add's check that its tab has a ready preview
## (`sel.found`), "a press with nothing selected was not refused with its reason"; without
## `startAdd`'s refusal of no work, `jobs.submit` fails its "work != nil".
##
## Seen to fail: without the switches handed to the add, "the add did not take the chosen
## switches". Without the word check, "an unknown switch word was taken".
##
## Before the first add no gathers are counted and the add takes the kind of its files
## (`unsetKind`): the add's question names for each side what that add then does. Seen to
## fail: with `switchWords` naming a side not chosen as shot gathers have it (what the
## Project window showed), "the question said 'Receivers: append.' and a receiver file's add
## left 1 traces".
## A change of the gathers counted gives the switches back to the default when it has taken
## effect, not when it is asked (`kindChangeEnds`, and the cancelled change in `door`). Seen
## to fail: with `commitClear` clearing the choice at the submit, "a kind change took the
## choice before it took effect", and the add after the cancelled change "did not take the
## chosen switches"; without `ended`'s `run.applied`, "a kind change that failed took the
## choice"; without `ended` clearing at all, "a kind change that took effect kept the
## choice"; without `leavePreview` dropping `commitSetsKind`, "a kind change that ended
## after its project was left took the next project's choice".
## The two copies of a landed file are given their own modification times, as a copy on
## Linux has and a copy on Windows has not: seen to fail with the copies given their
## source's time to the nanosecond (`touch -r`, what a Windows copy keeps), "the add did not
## hash".
## File and Folder Add in both reports, and Add by command, carry the preview's SNR
## tallies for each station and component group in both gather directions.
## Seen to fail with SNR dropped on the Add rescan: shot 1/99 had zero instead of four units.
## Seen to fail: with the job-count cache key naming only the bin counts, two sizes larger
## than the survey shared a binning and "the second preview binned on the first spacing".
## Sliced receiver 10/1 and logged shot 1/99 give the same SNR and RMS totals with X records
## alone as with O records ready. With empty geometry fed to the reducer, the X-only preview
## failed with zero SNR and RMS units at shot 1/99.
## Applying the receiver fallback to shot gathers failed with "jgkShot jcMissing preview O
## derivations".
## Seen to fail with sizes inferred from neighbouring centres: the second add left 5 of 8
## traces in one bin and 6 of 8 on the crooked line, in both sessions. The stored grid
## differed from the pre-plot grid and the stored difference was refused. Keying inputs
## on the requested sizes made a second set when the natural sizes were typed.

import std/[assertions, atomics, math, options, os, strutils, tables, times]
import parseSEG
import processSEG/stack/binning
from processSEG/synth import addNoise
import viewSEG/core/[agentask, components, filesystem, foldjobs, jobs, joinedsurvey, qualityjobs,
  shotlog, state]
import viewSEG/core/app/[foldcopy, jobcountadd, jobcountcommit, jobcountpark, jobcountsstate,
  mapfold]
from viewSEG/core/records/jobcountrows import JobCountRow, JobCountRows, JobFileRows, JobOwner,
  JobTraceCounts, `[]`, contains
from viewSEG/core/relationcheck import receiverRelationsBySource
from viewSEG/core/records/jobqueries import ShotColumn
import viewSEG/core/records/[foldread, jobcountread, jobcountswitches, jobcountwrite,
  queries, schema, storeprotocol, storethread]
import viewSEG/core/store/db
import viewSEG/remote/tools
import utils/[jobcountfiles, shotinputs, steps, waiting]

type
  Count = ref object
    n: int
  Asked = ref object
    n: Atomic[bool]
  StepBox = ref object
    steps: seq[AddStep]
    at: int

proc tempFolder(name: string): string =
  result = getTempDir() / (name & "-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc stepOf(path: string; kind: JobGatherKind; ordinal: int; readable = true;
    generation: int64 = 0; shotRevision: int64 = 0; files = 1;
    own = jswOverwrite): AddStep =
  if not readable: return AddStep(path: path, readable: false)
  var sw = defaultSwitches(kind)
  if kind == jgkReceiver: sw.receivers = own else: sw.sources = own
  AddStep(path: path, readable: true, commit: JobFileCommit(kind: kind, ordinal: ordinal,
    files: files, switches: sw, generation: generation, shotRevision: shotRevision))

proc feedOf(steps: seq[AddStep]): AddFeed =
  let box = StepBox(steps: steps)
  result = proc (): tuple[step: AddStep; done: bool] {.gcsafe.} =
    if box.at >= box.steps.len: return (AddStep(), true)
    let step = box.steps[box.at]
    inc box.at
    (step, false)

proc counting(c: Count; failAt = 0): FileAsk =
  result = proc (file: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
    inc c.n
    if failAt > 0 and c.n == failAt:
      raise newException(ValueError, "disk")
    (true, "")

proc stopping(c: Count; after: int): StopAsk =
  result = proc (): bool {.gcsafe.} = c.n >= after

proc neverStop(): bool {.gcsafe.} = false

proc policy() =
  let shot = stepOf("a.sgy", jgkShot, 0)
  let recv = stepOf("b.sgy", jgkReceiver, 0)
  doAssert overwrites(jgkShot, defaultSwitches(jgkShot))
  var appendSw = defaultSwitches(jgkShot)
  appendSw.sources = jswAppend
  doAssert not overwrites(jgkShot, appendSw)
  doAssert refuseAdd("shot", true, 1) == "the selection mixes shot and receiver files"
  doAssert refuseAdd("neither", false, 1) ==
    "the project counts neither shot nor receiver files"
  doAssert refuseAdd("shot", false, 0) == "no file is staged"
  doAssert addJobCountsWhy(true, true, true) == "job counts are being committed"
  doAssert addJobCountsWhy(true, false, false) == "the preview is not ready"
  var calls = Count()
  let otherGen = runAdd("shot", 0, 0, false, feedOf(@[stepOf("a.sgy", jgkShot, 0,
    generation = 4)]), counting(calls), neverStop)
  doAssert calls.n == 0 and otherGen.why == "a file was read at another generation"
  calls = Count()
  let otherRev = runAdd("shot", 0, 0, false, feedOf(@[stepOf("a.sgy", jgkShot, 0,
    shotRevision = 3)]), counting(calls), neverStop)
  doAssert calls.n == 0 and otherRev.why == "a file was keyed against another shot table"
  calls = Count()
  let notShot = runAdd("shot", 0, 0, false, feedOf(@[recv]), counting(calls), neverStop)
  doAssert calls.n == 0 and notShot.why == "a file is not a shot gather"
  calls = Count()
  let notRecv = runAdd("receiver", 0, 0, false, feedOf(@[shot]), counting(calls), neverStop)
  doAssert calls.n == 0 and notRecv.why == "a file is not a receiver gather"
  calls = Count()
  let mixed = runAdd("shot", 0, 0, true, feedOf(@[shot]), counting(calls), neverStop)
  doAssert calls.n == 0 and mixed.why == "the selection mixes shot and receiver files"
  doAssert preparedClear(true, "line").why == "the gather kind is neither shot nor receiver"
  doAssert preparedClear(false, "").why.len == 0
  doAssert preparedClear(true, "receiver").clear.kind == jgkReceiver
  doAssert askApplied(akTimeout, false), "a timed-out ask was not applied"
  doAssert askApplied(akOk, true)
  doAssert not askApplied(akOk, false)
  doAssert not askApplied(akFailed, true)
  doAssert jobCountQuestion(true).len > 0
  doAssert "Survey stations" in jobCountQuestion(true)
  doAssert "already holds" in jobCountQuestion(false)

  calls = Count()
  let unread = runAdd("shot", 0, 0, false, feedOf(@[stepOf("gone.sgy", jgkShot, 0,
    readable = false), shot]), counting(calls), neverStop)
  doAssert calls.n == 1, "an unreadable file was asked"
  doAssert unread.outcomes[0].why == "the file could not be read"
  doAssert unread.applied

  calls = Count()
  let early = runAdd("shot", 0, 0, false, feedOf(@[shot]), counting(calls),
    proc (): bool {.gcsafe.} = true)
  doAssert calls.n == 0, "a cancel before the ask sent a file"
  doAssert early.why == "cancelled before the ask"
  doAssert not early.applied

  calls = Count()
  let two = @[shot, stepOf("c.sgy", jgkShot, 1, files = 2)]
  let mid = runAdd("shot", 0, 0, false, feedOf(two), counting(calls), stopping(calls, 1))
  doAssert calls.n == 1, "a cancel after the ask asked the next file"
  doAssert mid.applied, "a cancel after the ask dropped the file"
  doAssert mid.why == "cancelled after a file was sent"

  calls = Count()
  let failed = runAdd("shot", 0, 0, false, feedOf(two), counting(calls, failAt = 1), neverStop)
  doAssert not failed.outcomes[0].applied, "a failed file was marked applied"
  doAssert failed.outcomes[0].why == "disk"
  doAssert failed.outcomes[1].applied, "a later file was not asked"
  doAssert "disk" in outcome(failed, false)

  let cleared = runClear(JobCountClear(), proc (clear: JobCountClear): tuple[applied: bool;
      generation: int64; kind, why: string] {.gcsafe.} = (true, 2, "receiver", ""),
    neverStop)
  doAssert cleared.applied and cleared.generation == 2
  doAssert "receiver" in outcome(cleared, true)

proc workerHold() =
  ## The job hook holds the add after its first file's ask; a cancel then stops it
  ## before the second file (`runAdd`'s check before each ask).
  var jobs = initJobs()
  defer: discard jobs.stop()
  let flag = Asked()
  let asks = Count()
  let sink = CountSink()
  let ask = proc (file: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
    inc asks.n
    flag.n.store(true)
    (true, "")
  holdStep(FileSentPhase)
  let feedPin = AddFeedPin(call: feedOf(@[stepOf("a.sgy", jgkShot, 0, files = 2),
    stepOf("b.sgy", jgkShot, 1, files = 2)]))
  let askPin = FileAskPin(call: ask)
  let id = jobs.submit(JobSpec(title: AddJobCountsTitle, lane: jlBackground,
    userWrite: true, auto: true),
    addWork("shot", 0, 0, false, addr feedPin[], addr askPin[], addr sink[]))
  doAssert waitUntil(flag.n.load), "the ask was not handed"
  doAssert waitUntil(inStep(FileSentPhase).len == 1), "the add was not held after its ask"
  var named = false
  for info in jobs.list:
    if info.id == id and info.spec.userWrite and info.spec.title == AddJobCountsTitle:
      named = true
  doAssert named, "the add is not named"
  doAssert jobs.cancel(id)
  releaseStep(FileSentPhase)
  doAssert waitUntil(cameBack(id)), "the add did not come back"
  doAssert sink.run.applied, "a cancel after the ask dropped the file"
  doAssert asks.n == 1, "a cancel after the ask asked the next file"
  doAssert sink.run.why == "cancelled after a file was sent", sink.run.why

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc content(d: Database; n: int): ContentId =
  d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
    $n & ", " & $n & ", 1, 1, 0)"
  ContentId(d.lastInsertRowId)

proc figures(n: int64): JobCountRow =
  result.expected = n
  result.loaded = n
  result.all.traces = n
  result.all.nonKilled = n

proc fileOf(token: int64; content: ContentId; generation: int64): JobFileCommit =
  JobFileCommit(token: token, ordinal: 0, files: 1, kind: jgkShot,
    switches: defaultSwitches(jgkShot), content: content, generation: generation,
    owners: @[JobKeyedRow(shot: 1000, counts: figures(1))],
    destinations: @[JobKeyedRow(line: 1.0, point: 1.0, counts: figures(1))])

proc storeReplay() =
  let dir = tempFolder("tjobcountadd-store")
  let path = dir / "job.vsdb"
  var contentId: ContentId
  block seed:
    let d = open(path, RecordsAppId, Migrations)
    contentId = d.content(1)
    d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
      "source_type, source_id) VALUES(1000, 1, '', 0, '', '')"
    d.exec "INSERT INTO job_receiver(line, point) VALUES(1, 1)"
    discard d
  var box = initInbox()
  let th = newStoreThread(box.poster())
  let store = th.openStore(path, skProject, dmReadWrite)
  let access = RecordsAccess(link: th.link, store: store)
  let cleared = runClear(JobCountClear(), clearAsk(access), neverStop)
  doAssert cleared.applied, cleared.why
  doAssert cleared.generation == 1, "the clear did not advance the generation"
  let stale = runAdd("shot", 0, 0, false, feedOf(@[AddStep(path: "old.sgy", readable: true,
    commit: fileOf(1, contentId, 0))]), fileAsk(access), neverStop)
  doAssert not stale.applied, "a generation from before the clear was counted"
  doAssert "cleared since" in stale.outcomes[0].why, stale.outcomes[0].why
  let fresh = runAdd("shot", 1, 0, false, feedOf(@[AddStep(path: "new.sgy", readable: true,
    commit: fileOf(2, contentId, 1))]), fileAsk(access), neverStop)
  doAssert fresh.applied, fresh.outcomes[0].why
  doAssert fresh.outcomes[0].why.len == 0
  discard th.stop()
  removeDir(dir)

type
  OnceEnv = object of AddEnv
    looks: Table[string, int]
    contents: Table[string, ContentId]

proc onceEnv(env: ptr AddEnv): ptr OnceEnv {.inline.} = cast[ptr OnceEnv](env)

proc firstLookOnly(env: ptr AddEnv; ctx: JobContext; path: string): tuple[rows: JobFileRows;
    read, told: bool] {.nimcall, gcsafe.} =
  ## A file that reads on its first look only, as one replaced while the add runs:
  ## its shot is its time in the name. "gone" never reads.
  let e = onceEnv(env)
  e.looks.mgetOrPut(path, 0) += 1
  if "gone" in path or e.looks[path] > 1: return (JobFileRows(), false, false)
  let shot = parseBiggestInt(path.splitFile.name)
  (JobFileRows(shotGathers: true, owners: @[JobOwner(shot: shot, counts: figures(1))]),
    true, true)

proc contentOf(env: ptr AddEnv; ctx: JobContext; path: string): ContentId {.nimcall,
    gcsafe.} =
  {.cast(gcsafe).}: onceEnv(env).contents.getOrDefault(path)

proc heldNow(env: ptr AddEnv): tuple[read: bool; generation, shotRevision: int64;
    grid: Option[Binning]] {.nimcall, gcsafe.} =
  (true, 0'i64, 0'i64, none(Binning))

proc parkedRows() =
  ## A file's rows come back as they were parked, by its place; a place never parked
  ## raises; the scratch file goes with the park.
  let dir = tempFolder("tjobcountadd-park")
  block parking:
    let p = openParked(dir)
    var file = JobFileCommit(owners: @[JobKeyedRow(shot: 7, counts: figures(3))],
      destinations: @[JobKeyedRow(line: 1.0, point: 2.0, counts: figures(1), bin: 4,
        owner: 0), JobKeyedRow(line: 1.0, point: 3.0, owner: 0)],
      bins: @[JobBinDelta(bin: 4, fold: 1, owner: 0)])
    p.park(0, file)
    p.park(2, JobFileCommit())
    var back = JobFileCommit()
    p.unpark(0, back)
    doAssert back.owners == file.owners and back.destinations == file.destinations and
      back.bins == file.bins, "the parked rows did not come back as they were"
    p.unpark(2, back)
    doAssert back.owners.len == 0 and back.destinations.len == 0 and back.bins.len == 0
    doAssertRaises(ValueError): p.unpark(1, back)
  for kind, f in walkDir(dir):
    doAssert "jobadd" notin f, "the park's scratch file was left behind: " & f
  removeDir(dir)

proc finished(jobs: Jobs; id: JobId): bool =
  for f in jobs.takeFinished:
    if f.id == id: return true

proc onceEach() =
  ## Each file of an add is counted once: its kind and owner keys come from the same
  ## count as its rows, so a file that cannot be read on a second look neither loses its
  ## rows nor leaves the selection short of its last file (`selection_complete`). The
  ## parked rows' scratch file is gone when the add is back.
  let dir = tempFolder("tjobcountadd-once")
  let path = dir / "job.vsdb"
  var env = OnceEnv()
  block seed:
    let d = open(path, RecordsAppId, Migrations)
    for t in [1000, 2000]:
      d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
        "source_type, source_id) VALUES(" & $t & ", 1, '', 0, '', '')"
      env.contents[dir / ($t & ".sgd")] = d.content(t)
    discard d
  var box = initInbox()
  let th = newStoreThread(box.poster())
  let store = th.openStore(path, skProject, dmReadWrite)
  let access = RecordsAccess(link: th.link, store: store)
  var jobs = initJobs()
  let sink = CountSink()
  let files = @[dir / "1000.sgd", dir / "gone.sgd", dir / "2000.sgd"]
  for f in files: writeFile(f, "")
  let id = jobs.submit(JobSpec(title: AddJobCountsTitle, lane: jlBackground, userWrite: true,
    auto: true), addJob(AddBits(paths: files, access: access, scratchDir: dir), addr env,
    firstLookOnly, contentOf, heldNow, nil, nil, addr sink[]))
  # (not `cameBack`: an earlier test's job had the same id)
  doAssert waitUntil(jobs.finished(id)), "the add did not come back"
  discard jobs.stop()
  doAssert sink.run.applied, sink.run.why & " " & $sink.run.outcomes
  for f in files:
    doAssert env.looks.getOrDefault(f) == 1, f & " was counted " & $env.looks.getOrDefault(f) &
      " times"
  doAssert sink.run.outcomes.len == 3, $sink.run.outcomes
  for o in sink.run.outcomes:
    doAssert o.applied == ("gone" notin o.path), $o
  discard th.stop()
  block stored:
    let d = open(path, RecordsAppId, Migrations, dmReadOnly)
    doAssert d.scalar("SELECT selection_complete FROM job_meta WHERE id = 1") == 1,
      "the add's last file did not complete the selection"
    doAssert d.scalar("SELECT COALESCE(SUM(traces), 0) FROM job_source") == 2,
      "a file counted on its first look was not stored"
  for kind, f in walkDir(dir):
    doAssert "jobadd" notin f, "the parked rows were left behind: " & f
  removeDir(dir)

proc sliced(env: ptr AddEnv; ctx: JobContext; path: string): tuple[rows: JobFileRows;
    read, told: bool] {.nimcall, gcsafe.} =
  ## A sliced receiver gather of station (10, 7), one trace.
  (JobFileRows(owners: @[JobOwner(receiver: stationKey(10, 7, 0), counts: figures(1))]),
    true, true)

proc unsetKind() =
  ## Before the first add the project counts no gathers, and the add takes the kind of its
  ## files. The question (and the Project window, in the same words) says for each side
  ## what the add will use, chosen or not: a receiver file's add does that to the
  ## receiver's row, which held 1000 traces of no file.
  for chosen in [false, true]:
    let dir = tempFolder("tjobcountadd-unset")
    let path = dir / "job.vsdb"
    let file = dir / "recv.sgd"
    writeFile(file, "")
    var env = OnceEnv()
    block seed:
      let d = open(path, RecordsAppId, Migrations)
      d.exec "INSERT INTO job_receiver(line, point, traces) VALUES(10, 7, 1000)"
      env.contents[file] = d.content(7)
      doAssert d.scalar("SELECT COUNT(*) FROM job_meta WHERE gather_kind IS NOT NULL") == 0,
        "a new project counts gathers already"
      discard d
    var choice = JobSwitchChoice()
    if chosen: choice.receivers = some(jswAppend)
    let question = jobCountQuestion(false, choice = choice)
    let said = switchWords(choice)
    doAssert said[0] in question and said[1] in question, question
    let overwrites = said[0] == "Receivers: overwrite." or
      said[0].endsWith("overwrite with receiver gathers.")
    var box = initInbox()
    let th = newStoreThread(box.poster())
    let store = th.openStore(path, skProject, dmReadWrite)
    var jobs = initJobs()
    let sink = CountSink()
    let id = jobs.submit(JobSpec(title: AddJobCountsTitle, lane: jlBackground, userWrite: true,
      auto: true), addJob(AddBits(paths: @[file], access: RecordsAccess(link: th.link,
      store: store), scratchDir: dir, choice: choice), addr env, sliced, contentOf, heldNow,
      nil, nil, addr sink[]))
    doAssert waitUntil(jobs.finished(id)), "the add did not come back"
    discard jobs.stop()
    discard th.stop()
    doAssert sink.run.applied, sink.run.why & " " & $sink.run.outcomes
    block stored:
      let d = open(path, RecordsAppId, Migrations, dmReadOnly)
      doAssert d.scalar("SELECT COUNT(*) FROM job_meta WHERE gather_kind = 'receiver'") == 1,
        "the first add did not set the gathers counted from its files"
      let traces = d.scalar("SELECT traces FROM job_receiver WHERE line = 10 AND point = 7")
      doAssert traces == (if overwrites: 1 else: 1001), "the question said '" & said[0] &
        "' and a receiver file's add left " & $traces & " traces"
    doAssert said[0] == (if chosen: "Receivers: append."
      else: "Receivers: append with shot gathers, overwrite with receiver gathers."), said[0]
    doAssert said[1] == "Sources: overwrite with shot gathers, append with receiver gathers.",
      said[1]
    doAssert chosen or byFilesWords(true) in said[0], "the window's words are not the question's"
    removeDir(dir)

proc kindChangeEnds() =
  ## A change of the gathers counted gives the switches back to the default when it has
  ## taken effect: one that failed keeps the kind and the choice, and one that ends after
  ## its project was left does not take the next project's choice.
  let dir = tempFolder("tjobcountadd-kind")
  let path = dir / "job.vsdb"
  block seed:
    discard open(path, RecordsAppId, Migrations)
  proc kindNow(): int64 =
    let d = open(path, RecordsAppId, Migrations, dmReadOnly)
    d.scalar("SELECT COUNT(*) FROM job_meta WHERE gather_kind = 'receiver'")
  for (name, mode, leave) in [("failed", dmReadOnly, false), ("took effect", dmReadWrite, false),
      ("left", dmReadWrite, true)]:
    block clean:
      let d = open(path, RecordsAppId, Migrations)
      d.exec "UPDATE job_meta SET gather_kind = NULL"
    var box = initInbox()
    let th = newStoreThread(box.poster())
    let store = th.openStore(path, skProject, mode)
    var jobs = initJobs()
    var j = JobCountsState()
    doAssert j.chooseSwitches(true, "overwrite", "") == ""
    let why = j.commitClear(jobs, RecordsAccess(link: th.link, store: store), path, false, true,
      0, true, true, "receiver")
    doAssert why == "", why
    doAssert j.switchChoice.receivers == some(jswOverwrite),
      "a kind change took the choice before it took effect"
    var done: seq[JobInfo] = @[]
    doAssert waitUntil((done.add jobs.takeFinished; done.len > 0)), "the clear did not end"
    if leave:
      j.leavePreview(jobs)
      doAssert j.chooseSwitches(true, "", "append") == ""
    for f in done: discard j.ended(f, jobs)
    doAssert not j.writing, name
    discard jobs.stop()
    discard th.stop()
    case name
    of "failed":
      doAssert not j.commitRun.applied and kindNow() == 0, "a read-only store took the clear"
      doAssert j.switchChoice.receivers == some(jswOverwrite),
        "a kind change that failed took the choice"
    of "took effect":
      doAssert j.commitRun.applied and kindNow() == 1, j.commitRun.why
      doAssert j.switchChoice == JobSwitchChoice(), "a kind change that took effect kept the choice"
    else:
      doAssert j.commitRun.applied and kindNow() == 1, j.commitRun.why
      doAssert j.switchChoice.sources == some(jswAppend),
        "a kind change that ended after its project was left took the next project's choice"
  removeDir(dir)

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc said(st: AppState; fromSerial: int; bit: string): bool =
  for e in st.log.since(fromSerial):
    if bit in e.text: return true

proc start(config, job: string; data: seq[string]): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(config)
  result.openDefaultProject()
  doAssert result.settled(result.inProject and result.jobs.active.len == 0)
  result.apply Command(kind: ckNewProject, projectPath: job, dataFolders: data)
  doAssert result.settled(result.project.dir == job and result.jobs.active.len == 0),
    "the project was not made"
  result.relaunchOnProjectChange(true)
  result.askBeforeLeaving(true)
  doAssert result.settled(result.recordsStatus.state == ssReady), "no records database"

proc windowed() =
  discard toolList()
  let dir = tempFolder("tjobcountadd-app")
  var st = start(dir / "cfg", dir / "job", @[dir / "data"])
  try:
    let door = st.considerAsk(Command(kind: ckClearJobCounts, origin: coAgent),
      jobCountQuestion(true))
    doAssert door.door == wdAsked, "the clear was not asked"
    doAssert st.openAsks.len == 1
    doAssert "Survey stations" in st.openAsks[0].words, st.openAsks[0].words
    let before = st.log.nextSerial
    let asked = st.considerAsk(Command(kind: ckAddJobCounts, origin: coAgent),
      jobCountQuestion(false))
    doAssert asked.door == wdAsked, "the add was not asked"
    st.apply Command(kind: ckAddJobCounts)
    doAssert not st.jobCounts.writing
    doAssert not st.said(before, "Ignored"), "an unconfirmed add was logged"
    let agentAt = st.log.nextSerial
    st.apply Command(kind: ckAddJobCounts, origin: coAgent, jobConfirmed: true)
    doAssert st.said(agentAt, "an add is asked first"), "an agent confirmed the add itself"
    doAssert not st.jobCounts.writing
    let clearAt = st.log.nextSerial
    st.apply Command(kind: ckClearJobCounts)
    doAssert not st.said(clearAt, "Ignored"), "an unconfirmed clear was logged"
    st.apply Command(kind: ckClearJobCounts, origin: coAgent, jobConfirmed: true)
    doAssert st.said(clearAt, "a clear is asked first"), "an agent confirmed the clear itself"
    st.apply Command(kind: ckClearJobCounts, jobConfirmed: true, jobSetKind: true,
      jobKind: "line")
    doAssert st.said(clearAt, "neither shot nor receiver")
    discard st.requestJobCounts(jcMissing, JobCountRequest(
      key: "preview",
      spec: JobSpec(title: "scan", lane: jlBackground),
      work: proc (ctx: JobContext) {.gcsafe.} = ctx.setPhase("scanning")))
    doAssert st.settled(st.jobCounts.previewStatus(jcMissing) == psReady),
      "the preview did not finish"
    holdStep(CommitPhase)
    let runAt = st.log.nextSerial
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true)
    doAssert st.settled(st.jobCounts.writing), "the confirmed add did not start"
    doAssert addJobCountsWhy(true, st.jobCounts.writing, true) ==
      "job counts are being committed", "Add was not dimmed while writing"
    doAssert st.jobCounts.previewStatus(jcMissing) == psNone, "the preview was not retired"
    var named = false
    for info in st.jobs.list:
      if info.spec.title == AddJobCountsTitle and info.spec.userWrite: named = true
    doAssert named, "the add is not named"
    st.apply Command(kind: ckImportDatabase, confirmed: true)
    doAssert st.said(runAt, "job counts are being committed"), "the import was not refused"
    let shotAt = st.log.nextSerial
    st.apply Command(kind: ckImportShotLog, logPath: dir / "no.log")
    doAssert st.said(shotAt, "job counts are being committed"), "the shot log was not refused"
    let surveyAt = st.log.nextSerial
    st.apply Command(kind: ckUpdateSurvey)
    doAssert st.said(surveyAt, "job counts are being committed"), "the survey update was not refused"
    let joinAt = st.log.nextSerial
    st.apply Command(kind: ckJoin)
    doAssert st.said(joinAt, "job counts are being committed"), "the join was not refused"
    doAssert st.jobCounts.writing
    st.apply Command(kind: ckCloseProject)
    doAssert st.settled(st.leaveAsking), "the add is not named"
    st.answerLeave(goOn = false)
    doAssert st.jobs.cancel(st.jobCounts.commitJob)
    releaseStep(CommitPhase)
    doAssert st.settled(not st.jobCounts.writing), "the add did not end"
    doAssert st.said(runAt, "cancelled before the ask"), "a cancel before the ask sent a file"
    let clearRun = st.log.nextSerial
    st.apply Command(kind: ckClearJobCounts, jobConfirmed: true, jobSetKind: true,
      jobKind: "receiver")
    doAssert st.settled(st.jobCounts.commitRun.applied), "the clear did not land"
    doAssert st.said(clearRun, "receiver"), "the clear did not say the new kind"
    doAssert not st.jobCounts.writing, "an applied clear left the add running"
  finally:
    discard st.shutdown()
    removeDir(dir)

proc advanceMeta(path: string; generation, shots: int64) =
  ## Advances the job tables' generation and shot table revision, as another program's
  ## clear and shot log import would.
  let db = open(path, RecordsAppId, Migrations)
  db.exec "UPDATE job_meta SET generation = generation + " & $generation &
    ", shot_revision = shot_revision + " & $shots & " WHERE id = 1"

proc storedGrid(path: string): tuple[rows, id, bins: int64; inlines, crosslines: int] =
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let n = db.prepare("SELECT COUNT(*) FROM job_grid")
  doAssert n.step()
  result.rows = n.columnInt(0)
  let meta = db.prepare("SELECT grid_id FROM job_meta WHERE id = 1")
  doAssert meta.step()
  if not meta.columnIsNull(0): result.id = meta.columnInt(0)
  if result.id > 0:
    let b = db.prepare("SELECT COALESCE(SUM(fold), 0) FROM job_bin WHERE grid_id = ?1")
    b.bindInt(1, result.id)
    doAssert b.step()
    result.bins = b.columnInt(0)
    let g = db.prepare("SELECT inlines, crosslines FROM job_grid WHERE id = ?1")
    g.bindInt(1, result.id)
    doAssert g.step()
    result.inlines = int(g.columnInt(0))
    result.crosslines = int(g.columnInt(1))

proc foldFinds(path: string; gridId: int64): bool =
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let page = db.readFoldTiles(FoldTileAsk())
  page.state == cpPage and page.grid.id == gridId and page.rows.len > 0

proc storedBins(path: string): Table[int, int64] =
  ## Occupied stored bins, keyed as the map keys them: inline * crosslines + crossline.
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let page = db.readFoldTiles(FoldTileAsk())
  doAssert page.state == cpPage and page.grid.crosslines > 0, "no stored fold"
  for t in page.rows:
    result[t.inline * page.grid.crosslines + t.crossline] = int64(t.fold)

proc mapReads(st: var AppState; grid: Binning; want: Table[int, int64]; name: string) =
  ## The map's copy of the stored fold (`app/mapfold`) holds the stored bins, at the
  ## survey grid's places, on a grid equal to the map's own pre-plot fold grid.
  doAssert st.settled((st.followMapFold(true); st.mapFold.finished)),
    name & " map did not read the stored fold: " & st.mapFold.failed
  doAssert st.mapFold.hasGrid, name & " map found no stored grid"
  let g = st.mapFold.gridOf
  let c0 = grid.location(0)
  doAssert g.firstInline == c0.inline and g.firstCrossline == c0.crossline,
    name & " stored first inline " & $g.firstInline & ", crossline " & $g.firstCrossline &
    " is not the survey grid's " & $c0.inline & ", " & $c0.crossline
  var got = initTable[int, int64]()
  for t in st.mapFold.tiles[]: got[t.inline * g.crosslines + t.crossline] = int64(t.fold)
  doAssert got == want, name & " map read " & $got & " not the stored " & $want
  let plan = FoldSink()
  let inp = foldInputs(st.survey, 50, 50)
  discard st.jobs.submit(foldSpec(), foldWork(inp.stations, inp.binAlong, inp.binAcross,
    inp.maxCells, inp.kind, inp.split, inp.known,
    (if inp.relations.isNil: nil else: addr inp.relations[]),
    (if inp.actual.isNil: nil else: addr inp.actual[]), addr plan[]))
  doAssert st.settled(st.jobs.active.len == 0 and plan.result.ok), "no pre-plot fold"
  doAssert g.sameGrid(plan.result), name & " stored grid is not the map's pre-plot grid"
  st.followMapFold(false)

proc door(agent: bool) =
  ## A ready preview is what the add counts, file by file, when it is pressed.
  let name = if agent: "agent" else: "window"
  let dir = tempFolder("tjobcountadd-door-" & name)
  createDir(dir / "scratch")
  createDir(dir / "data")
  let shot = dir / "data" / "shot.sgd"
  writeShot(shot, 1_700_000_000.0)
  let logged = shotTime(shot)
  var st = start(dir / "cfg", dir / "job", @[dir / "data"])
  try:
    let survey = writeSurvey(dir / "data")
    st.apply Command(kind: ckLoadSurvey, paths: survey)
    doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
      "the survey did not load"
    st.apply Command(kind: ckMapOptions,
      mapOptions: MapOptionEdit(fold: FoldEdit(along: some(50.0), across: some(50.0))))
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let log = ShotView(rows: @[shotlog.Shot(timeUtcUs: some(logged), sourceLine: 1,
      shotPoint: 99)])
    var roster: seq[StationKey] = @[]
    for p in 1 .. 4: roster.add stationKey(10, float64(p), 0)
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(log, roster, x, o, some(grid.get), dir / "scratch")
    let sink = st.requestJobCountPreview(jcQuality, inputs, "door", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    doAssert sink != nil and sink.result.jobCounted and sink.result.jobCountsWhy.len == 0,
      sink.result.jobCountsWhy
    let wantTraces = sink.result.jobCounts.traces
    doAssert wantTraces > 0, "the preview counted no traces"
    doAssert sink.result.jobCounts.fold.bins.len == 0 and
      sink.result.jobCounts.issues.len == 0 and
      sink.result.jobCounts.ownedReceivers.len == 0,
      "the preview kept rows the window does not show"
    seedShot(st.recordsFile, logged)
    # the add must read these on the worker, or the store refuses the rows
    advanceMeta(st.recordsFile, generation = 3, shots = 2)
    let sharedBefore = countsFold(inputs)
    if agent:
      let agentAt = st.log.nextSerial
      st.apply Command(kind: ckAddJobCounts, origin: coAgent, jobConfirmed: true)
      doAssert not st.jobCounts.writing
      doAssert st.said(agentAt, "an add is asked first"), "an agent confirmed the add itself"
      st.askPass = 1
      st.apply Command(kind: ckAddJobCounts, origin: coAgent)
    else:
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true,
        jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the " & name & " add did not land: " & st.jobCounts.commitRun.why & " " &
        $st.jobCounts.commitRun.outcomes
    doAssert countsFold(inputs) == sharedBefore, "the add wrote the preview's inputs"
    doAssert st.jobCounts.hasHeldGrid, "the add did not keep the grid it binned on"
    let got = storedSums(st.recordsFile)
    doAssert got.traces == wantTraces, name & " stored traces " & $got.traces &
      " preview " & $wantTraces
    doAssert got.bins > 0, name & " stored no fold"
    let stored = storedGrid(st.recordsFile)
    doAssert stored.rows == 1, name & " stored " & $stored.rows & " grids"
    doAssert stored.id > 0, name & " stored no grid id"
    doAssert stored.inlines == grid.get.inlines and stored.crosslines == grid.get.crosslines,
      name & " stored " & $stored.inlines & "x" & $stored.crosslines & " not the survey grid " &
      $grid.get.inlines & "x" & $grid.get.crosslines
    doAssert foldFinds(st.recordsFile, stored.id), name & " stored fold was not found"
    st.mapReads(grid.get, storedBins(st.recordsFile), name)
    if not agent:
      let records = st.recordsFile
      let gridId = stored.id
      discard st.shutdown()
      st = initAppState()
      st.rememberFilesIn(dir / "cfg")
      st.keepDefaultProjectIn(dir / "cfg")
      st.apply Command(kind: ckOpenProject, projectPath: dir / "job")
      doAssert st.settled(st.inProject and st.recordsFile == records and
        st.recordsStatus.state == ssReady and st.jobs.active.len == 0),
        "the project did not reopen on the stored grid"
      st.apply Command(kind: ckLoadSurvey, paths: survey)
      doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
        "the survey did not reload"
      st.apply Command(kind: ckMapOptions,
        mapOptions: MapOptionEdit(fold: FoldEdit(along: some(50.0), across: some(50.0))))
      let later = dir / "data" / "later.sgd"
      writeShot(later, 1_700_000_100.0)
      let laterTime = shotTime(later)
      seedShot(records, laterTime)
      let again = st.jobFoldGrid
      doAssert again.isSome, "the later preview has no survey grid"
      let (lx, lo) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
      let laterInputs = tableInputs(ShotView(rows: @[shotlog.Shot(timeUtcUs: some(laterTime),
        sourceLine: 1, shotPoint: 99)]), roster, lx, lo, some(again.get),
        dir / "scratch")
      let laterSink = st.requestJobCountPreview(jcQuality, laterInputs, "later", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the later preview did not finish"
      doAssert laterSink != nil and laterSink.result.jobCounts.traces > 0,
        "the later preview counted no traces"
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(st.jobCounts.commitRun.applied),
        "the later add did not land: " & st.jobCounts.commitRun.why
      let kept = storedGrid(records)
      doAssert kept.rows == 1 and kept.id == gridId, "a later commit stored another grid"
      doAssert kept.bins == stored.bins * 2, "the later commit's bins are not on the " &
        "stored grid: " & $kept.bins & " not " & $stored.bins & " * 2"
      doAssert foldFinds(records, kept.id), "the later fold was not found"
      # the switches chosen at the press are the add's: the same file again, receivers
      # overwritten, resets the rows it reaches (the default appends and skips it)
      block:
        let db = open(records, RecordsAppId, Migrations)
        db.exec "INSERT OR REPLACE INTO job_receiver(line, point, traces) VALUES" &
          "(10, 1, 1000), (10, 2, 1000), (10, 3, 1000), (10, 4, 1000)"
      st.apply Command(kind: ckJobSwitches, jobReceivers: "overwrite")
      let badAt = st.log.nextSerial
      st.apply Command(kind: ckJobSwitches, jobSources: "replace")
      doAssert st.said(badAt, "a switch is append, overwrite or default"),
        "an unknown switch word was taken"
      # a change of the gathers counted that is cancelled in Jobs keeps the kind and the
      # choice together: the add after it still takes the chosen switches
      holdStep(ClearPhase)
      st.apply Command(kind: ckClearJobCounts, jobConfirmed: true, jobSetKind: true,
        jobKind: "receiver")
      doAssert st.settled(inStep(ClearPhase).len == 1), "the kind change was not held"
      st.apply Command(kind: ckCancelJob, job: st.jobCounts.commitJob)
      releaseStep(ClearPhase)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0),
        "the cancelled kind change did not end"
      doAssert not st.jobCounts.commitRun.applied, "a cancelled kind change was applied"
      doAssert st.jobCounts.switchChoice.receivers == some(jswOverwrite),
        "a cancelled kind change took the choice"
      discard st.requestJobCountPreview(jcQuality, laterInputs, "switched", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the switched preview did not finish"
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0)
      block:
        let db = open(records, RecordsAppId, Migrations, dmReadOnly)
        let left = db.prepare("SELECT COUNT(*) FROM job_receiver WHERE traces = 1000")
        doAssert left.step()
        doAssert left.columnInt(0) < 4, "the add did not take the chosen switches"
      st.apply Command(kind: ckJobSwitches, jobReceivers: "default")
      doAssert st.jobCounts.switchChoice == JobSwitchChoice()
      # two copies of `later` after that add landed: the add counts them, not the landed
      # selection again, and the second copy is found by its hash as the first's content
      let twins = @[dir / "data" / "twin.sgd", dir / "data" / "twin2.sgd"]
      # each copy its own modification time: a Windows copy keeps its source's, and a file
      # with a seen content's size, ends and time is that content without a hash
      for i, t in twins:
        copyFile(later, t)
        setLastModificationTime(t, getLastModificationTime(later) +
          initDuration(seconds = 10 * (i + 1)))
      discard st.requestJobCountPreview(jcQuality, laterInputs, "twins", twins)
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the copies' preview did not finish"
      # held while it hashes the first copy: another add is refused, not a second add
      holdStep("reading every byte")
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(inStep("reading every byte").len == 1), "the add did not hash"
      let busy = st.log.nextSerial
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      let refused = st.said(busy, "job counts are being committed")
      releaseStep("reading every byte")
      doAssert refused, "an add during an add was not refused"
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0 and
        st.jobCounts.commitRun.outcomes.len > 0 and
        st.jobCounts.commitRun.outcomes[0].path != later),
        "the add after a landed add committed that selection again: " &
        $st.jobCounts.commitRun.outcomes
      doAssert st.jobCounts.commitRun.outcomes.len == 2, $st.jobCounts.commitRun.outcomes
      block:
        let db = open(records, RecordsAppId, Migrations, dmReadOnly)
        var ids: seq[int64] = @[]
        for t in twins:
          let seen = db.prepare("SELECT content_id FROM sighting WHERE path = ?1")
          seen.bindText(1, t)
          doAssert seen.step(), t & " was not seen"
          ids.add seen.columnInt(0)
        doAssert ids[0] == ids[1], "a copy of a remembered file was made another content " &
          "(" & $ids & "), not found by its hash"
      st.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0 and
        st.jobCounts.commitRun.applied and st.jobCounts.commitRun.generation > 0),
        "the clear did not land"
      let left = storedGrid(records)
      doAssert left.rows == 1 and left.id == gridId, "the clear removed the fold grid"
      # another program's clear landing between the add's read of the job tables and its
      # ask is refused
      discard st.requestJobCountPreview(jcQuality, laterInputs, "stale", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the preview after the clear did not finish"
      holdStep(CommitPhase)
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(inStep(CommitPhase).len == 1), "the stale add was not held"
      advanceMeta(records, generation = 1, shots = 0)
      releaseStep(CommitPhase)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0),
        "the stale add did not end"
      let stale = st.jobCounts.commitRun
      doAssert not stale.applied and stale.outcomes.len == 1 and
        "cleared since the file was read" in stale.outcomes[0].why,
        "a stale generation was not refused: " & $stale.outcomes
      # job tables the add cannot read (a counted grid with no row): it writes nothing
      st.apply Command(kind: ckClearJobCounts, jobConfirmed: true)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0 and
        st.jobCounts.commitRun.applied), "the second clear did not land"
      discard st.requestJobCountPreview(jcQuality, laterInputs, "unread", @[later])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
        "the preview after the second clear did not finish"
      block:
        let db = open(records, RecordsAppId, Migrations)
        db.exec "PRAGMA foreign_keys = OFF"
        db.exec "UPDATE job_meta SET grid_id = grid_id + 1000 WHERE id = 1"
      let unread = st.log.nextSerial
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.settled(not st.jobCounts.writing and st.jobs.active.len == 0),
        "the unread add did not end"
      doAssert st.said(unread, "the job tables could not be read"),
        "an add that could not read the job tables was not refused"
  finally:
    discard st.shutdown()
    removeDir(dir)

proc doors() =
  door(agent = false)
  door(agent = true)

proc writeReceiver(path: string) =
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 4, time: 1_700_000_000.0, receiverGather: true))
  for shot in 1 .. 3:
    var k = initTraceKeys()
    k.record = 1
    k.channel = float64(shot)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, float64(shot), 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, 7.0, 1'i16)
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    w.writeTrace(k, newSeq[float32](4))
  doAssert w.close().len == 0, "receiver file was not written: " & path

proc projectWith(name: string): tuple[st: AppState; dir: string] =
  result.dir = tempFolder("tjobcountadd-" & name)
  createDir(result.dir / "data")
  createDir(result.dir / "scratch")
  result.st = start(result.dir / "cfg", result.dir / "job", @[result.dir / "data"])
  let survey = writeSurvey(result.dir / "data")
  result.st.apply Command(kind: ckLoadSurvey, paths: survey)
  doAssert result.st.settled(result.st.jobs.active.len == 0 and result.st.survey.layers.len >= 3),
    "the survey did not load"
  result.st.apply Command(kind: ckMapOptions,
    mapOptions: MapOptionEdit(fold: FoldEdit(along: some(50.0), across: some(50.0))))

proc rosterOf(): seq[StationKey] =
  for p in 1 .. 4: result.add stationKey(10, float64(p), 0)

type
  Tally = object
    sum: float64
    count: int64
  TraceTallies = object
    snr, rms: Tally
  StationTallies = object
    all: TraceTallies
    groups: array[ckHydrophone..ckCrossline, TraceTallies]
  GatherTallies = object
    shot: StationTallies
    receivers: array[1..4, StationTallies]

# One scan at a time sends its rows to this tap. The test waits for job completion
# before reading or resetting the captured values.
var tappedShotTime: int64
var tappedTallies: GatherTallies

func talliesOf(counts: JobTraceCounts): TraceTallies =
  TraceTallies(snr: Tally(sum: counts.snrSum, count: counts.snrCount),
    rms: Tally(sum: counts.rmsSum, count: counts.rmsCount))

func talliesOf(row: JobCountRow): StationTallies =
  result = StationTallies(all: talliesOf(row.all))
  for group in ckHydrophone..ckCrossline:
    result.groups[group] = talliesOf(row.components[group])

proc tapTallies(rows: JobCountRows) {.nimcall, gcsafe.} =
  tappedTallies.shot = talliesOf(rows.sources[tappedShotTime])
  for p in low(tappedTallies.receivers)..high(tappedTallies.receivers):
    let key = stationKey(10, float64(p), 0)
    if key in rows.receivers:
      tappedTallies.receivers[p] = talliesOf(rows.receivers[key])

proc writeSnrGather(path: string; kind: JobGatherKind) =
  # The first-break fit needs a spread of arrivals. Only the listed receivers of
  # the shot gather, or the first sliced trace's logged shot, count towards the job.
  const Time = 1_700_000_000.0
  let receiver = kind == jgkReceiver
  let record = if receiver: 1.0 else: 7.0
  let amplitude = 0.1 * sqrt(200.0)
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 1000, time: Time, receiverGather: receiver))
  var samples: array[1000, float32]
  for p in 1..48:
    var k = initTraceKeys()
    (k.record, k.channel, k.intervalUs) = (record, float64(p), 2000.0)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, 1.0, 1'i16)
    (k.component, k.sensorType) = (1'u8, 1'u8)
    k.status = tsLive
    k.offset = 50.0 + 50.0 * float64(p)
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (500.0, 1000.0, 500.0, 1000.0)
    if receiver:
      k.srcPoint += float64(p - 1)
      k.srcX += k.offset
      k.time = Time + 10.0 * float64(p - 1)
    else:
      k.rcvPoint = float64(p)
      k.rcvX += k.offset
    let firstBreak = 20.0 + 0.4 * k.offset
    for i in 0..<samples.len:
      let t = float64(i) * 2.0 - firstBreak
      samples[i] = if t >= 0: float32(amplitude * sin(2.0 * PI * 25.0 * t / 1000.0))
        else: 0.0'f32
    samples.addNoise(0.1, int64(p))
    w.writeTrace(k, samples)
  doAssert w.close().len == 0, "file was not written: " & path

proc assertStationTallies(got, want: StationTallies; label: string) =
  doAssert got.all == want.all, label & " All: " & $got.all & " vs preview " & $want.all
  for group in ckHydrophone..ckCrossline:
    let (added, preview) = (got.groups[group], want.groups[group])
    doAssert added == preview, label & " " & $group & ": " & $added & " vs preview " & $preview

proc checkAddTallies(kind: JobGatherKind; consumer: JobCountConsumer; byCommand = false;
    readyO = true; templateOnly = true): GatherTallies =
  let label = $kind & " " & (if byCommand: "Add by command" else: $consumer) &
    (if readyO: "" else: " with X alone")
  let opened = projectWith("snr")
  var st = opened.st
  try:
    let receiver = kind == jgkReceiver
    let traces = if receiver: 1 else: 4
    let folder = opened.dir / "gathers"
    createDir(folder)
    let path = folder / "snr.sgd"
    writeSnrGather(path, kind)
    let folderPreview = consumer in {jcMissingFolder, jcQualityFolder}
    let duplicate = receiver and folderPreview
    if duplicate:
      copyFile(path, folder / "copy.sgd")
    let time = shotTime(path)
    seedShot(st.recordsFile, time)
    var noise = st.noiseInEffect
    noise.templateOnly = templateOnly
    st.apply Command(kind: ckQcLimits, qcSetNoise: true, qcNoise: noise)
    doAssert st.noiseInEffect.templateOnly == templateOnly, label & " noise template setting"
    let x = st.qcRelations(rdSource)[0]
    if receiver and readyO:
      let ops = opened.dir / "data" / "door.o"
      let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
      doAssert writeSps(SpsFile(headers: @[header],
        relations: x[].receiverRelationsBySource()), ops).len == 0
      st.apply Command(kind: ckLoadSurvey, paths: @[ops])
      doAssert st.settled(st.jobs.active.len == 0 and st.qcRelations(rdReceiver)[0] != nil),
        "the O records did not load"
    let o = st.qcRelations(rdReceiver)[0]
    if not readyO:
      doAssert o.isNil and x != nil, "the fixture needs X records without ready O records"
    let log = ShotView(rows: @[shotlog.Shot(timeUtcUs: some(time), sourceLine: 1, shotPoint: 99)])
    let inputs = tableInputs(log, rosterOf(), x, o, st.jobFoldGrid, opened.dir / "scratch")
    tappedShotTime = time
    tappedTallies = GatherTallies()
    jobRowsTap = tapTallies
    let before = derivedBuilds.load
    let derivations = ord(not readyO)
    let sink = if folderPreview:
        st.requestJobCountPreview(consumer, inputs, "snr", folder = folder)
      else:
        st.requestJobCountPreview(consumer, inputs, "snr", @[path])
    doAssert st.settled(st.jobCounts.previewStatus(consumer) == psReady and
      st.jobs.active.len == 0), label & " preview did not finish"
    doAssert derivedBuilds.load - before == derivations, label & " preview O derivations"
    let sides = sink.result.sides
    doAssert (sides.shots, sides.receivers) == (ord(not receiver), ord(receiver) + ord(duplicate)),
      label & " preview used the wrong gather direction: " & $sides
    let preview = tappedTallies
    doAssert preview.shot.all.snr.count == traces, label & " preview shot: " & $preview.shot.all
    doAssert sink.result.jobCounts.traces == traces, label & " preview: " & sink.result.jobCountsWhy
    doAssert preview.shot.all.rms.count == traces, label & " preview shot: " & $preview.shot.all
    if receiver:
      let missing = sink.result.missing.receiver.stats
      doAssert (missing.expectedInRecords, missing.presentInRecords, missing.missingInRecords) ==
        (1, 1, 0), label & " Missing: " & $missing
    for p in 1..traces:
      let row = preview.receivers[p]
      let snr = row.all.snr
      doAssert snr.count == 1 and snr.sum > 0 and row.groups[ckHydrophone] == row.all and
          row.all.rms.count == 1,
        label & " preview receiver 10/" & $p & ": " & $row
      if receiver:
        doAssert abs(snr.sum - 17.6) < 0.1, label & " receiver 10/" & $p & " SNR: " & $snr.sum

    tappedTallies = GatherTallies()
    if byCommand:
      st.useLiveAgentLevel(alKeep)
      var applied = false
      let reply = st.runCommand(Frontend(), """{"kind":"add job counts"}""", applied)
      doAssert not applied and st.openAsks.len == 1, label & " did not ask: " & reply
      doAssert st.answer(st.openAsks[0].id, aaOnce).len == 0
      st.takeAsks()
    else:
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(consumer) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied and st.jobs.active.len == 0),
      label & " did not land: " & st.jobCounts.commitRun.why & " " &
          $st.jobCounts.commitRun.outcomes
    doAssert derivedBuilds.load - before == derivations * 2, label & " Add O derivations"
    assertStationTallies(tappedTallies.shot, preview.shot, label & " shot 1/99")
    for p in low(preview.receivers)..high(preview.receivers):
      assertStationTallies(tappedTallies.receivers[p], preview.receivers[p], label &
          " receiver 10/" & $p)
    result = preview
  finally:
    discard st.shutdown()
    jobRowsTap = nil
    removeDir(opened.dir)

proc noLog() =
  ## No loaded log. The shot table's seeded row is what the add counts.
  let opened = projectWith("nolog")
  var st = opened.st
  try:
    let shot = opened.dir / "data" / "shot.sgd"
    writeShot(shot, 1_700_000_000.0)
    let logged = shotTime(shot)
    seedShot(st.recordsFile, logged)
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQuality, inputs, "nolog", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "an add with no loaded log did not land: " & st.jobCounts.commitRun.why
    doAssert storedSums(st.recordsFile).traces > 0, "the shot table's row was not counted"
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc voidShot() =
  ## A void shot in the table credits no fold.
  let opened = projectWith("void")
  var st = opened.st
  try:
    let shot = opened.dir / "data" / "shot.sgd"
    writeShot(shot, 1_700_000_000.0)
    seedShot(st.recordsFile, shotTime(shot), valid = 0)
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQuality, inputs, "void", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(not st.jobCounts.writing), "the void add did not end"
    doAssert storedSums(st.recordsFile).bins == 0, "a void shot credited fold"
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc flipMovesFold() =
  ## A counted shot voided in the shot table comes off the bins the add counted it in, by
  ## the edit, its redo and an import's merge; the undo and an import that restores it put
  ## the same fold back. The grid's first lines are the survey grid's (1, 1).
  let opened = projectWith("flip")
  var st = opened.st
  try:
    let shot = opened.dir / "data" / "shot.sgd"
    writeShot(shot, 1_700_000_000.0)
    let logged = shotTime(shot)
    seedShot(st.recordsFile, logged)
    block seedReceivers:
      # a receiver's counts go onto a row that is already there, and only a call such a row
      # holds moves with its shot
      let db = open(st.recordsFile, RecordsAppId, Migrations)
      for p in 1 .. 4: db.exec "INSERT INTO job_receiver(line, point) VALUES(10, " & $p & ")"
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQuality, inputs, "flip", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the add did not land: " & st.jobCounts.commitRun.why
    let path = st.recordsFile
    let counted = storedBins(path)
    doAssert storedSums(path).bins > 0, "the add stored no fold"
    proc number(sql: string): int64 =
      let db = open(path, RecordsAppId, Migrations, dmReadOnly)
      db.scalar(sql)
    proc left(): string =
      ## What a void left: the fold still stored and the bins that kept a deficit.
      $storedSums(path).bins & " fold, " & $number("SELECT COUNT(*) FROM job_bin " &
        "WHERE balance != 0 OR error_fold != 0 OR fold < 0") & " bins off"
    template quiet(): bool =
      st.jobs.active.len == 0 and not st.shotTableState.editing and
        not st.shotTableState.loading
    let id = number("SELECT id FROM job_source")
    let status = ShotColumn(role: $crStatus)
    let serial = st.log.nextSerial
    proc heard(): string =
      for e in st.log.since(serial): result.add e.text & " | "
      result.add $st.jobs.active.len & " jobs, editing " & $st.shotTableState.editing &
        ", loading " & $st.shotTableState.loading
      let db = open(path, RecordsAppId, Migrations, dmReadOnly)
      let row = db.prepare("SELECT quote(status_text) || '/' || valid || '/' || " &
        "status_known || '/' || (SELECT COUNT(*) FROM job_source_text) || '/' || " &
        "(SELECT COUNT(*) FROM shot_column) FROM job_source")
      if row.step(): result.add ", row " & row.columnText(0)
    doAssert st.editShotTableCell(id, status, "", "1") == ""
    doAssert st.settled(quiet and
      number("SELECT COUNT(*) FROM job_source WHERE status_text = '1'") == 1),
      "the status was not written: " & heard()
    doAssert storedBins(path) == counted, "a status that keeps the shot valid moved the fold"
    doAssert st.editShotTableCell(id, status, "1", "0") == ""
    doAssert st.settled(quiet and number("SELECT valid FROM job_source") == 0),
      "the void was not written"
    doAssert left() == "0 fold, 0 bins off",
      "a void in the shot table did not take the fold off the bins the add counted: " & left()
    doAssert st.undoShotTableEdit() == ""
    doAssert st.settled(quiet and number("SELECT valid FROM job_source") == 1),
      "the undo was not written"
    doAssert storedBins(path) == counted, "the undo did not put the fold back"
    doAssert st.redoShotTableEdit() == ""
    doAssert st.settled(quiet and number("SELECT valid FROM job_source") == 0),
      "the redo was not written"
    doAssert left() == "0 fold, 0 bins off", "the redo did not take the fold off: " & left()
    # an import's merge that restores the shot, then one that voids it (GPS time: UTC less
    # the epochs' 315 964 800 s, plus 18 leap seconds)
    let gps = logged - 315_964_800_000_000 + 18_000_000
    for (text, valid) in [("1", 1), ("0", 0)]:
      let log = opened.dir / ("status" & text & ".csv")
      writeFile(log, "source line,shot point,index,status,gpstb\n1,99,1," & text & "," &
        $gps & "\n")
      st.apply Command(kind: ckImportShotLog, logPath: log)
      doAssert st.settled(quiet and number("SELECT valid FROM job_source") == valid),
        "the import of status " & text & " did not change the shot: " &
        $number("SELECT COUNT(*) FROM job_source") & " shots"
      if valid == 1:
        doAssert storedBins(path) == counted, "an import that restores the shot did not " &
          "put the fold back"
      else:
        doAssert left() == "0 fold, 0 bins off",
          "an import that voids the shot did not take the fold off: " & left()
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc mixedFolder() =
  ## A folder of both kinds writes nothing.
  let opened = projectWith("mixed")
  var st = opened.st
  try:
    writeShot(opened.dir / "data" / "shot.sgd", 1_700_000_000.0)
    writeReceiver(opened.dir / "data" / "recv.sgd")
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQualityFolder, inputs, "mixed", folder = opened.dir /
      "data",
      subfolders = false)
    doAssert st.settled(st.jobCounts.previewStatus(jcQualityFolder) == psReady),
      "the mixed preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true,
      jobConsumer: ord(jcQualityFolder) + 1)
    doAssert st.settled(not st.jobCounts.writing), "the mixed add did not end"
    let run = st.jobCounts.commitRun
    doAssert not run.applied and "mixes shot and receiver" in run.why, $run.why
    doAssert storedSums(st.recordsFile).traces == 0, "a mixed folder wrote traces"
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc nothingSelected() =
  ## A press with no ready preview in its tab is refused at once, with the reason, and
  ## starts no job.
  let opened = projectWith("nothing")
  var st = opened.st
  try:
    let serial = st.log.nextSerial
    let jobsBefore = st.jobs.list.len
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.said(serial, "nothing is selected to add"),
      "a press with nothing selected was not refused with its reason"
    doAssert not st.jobCounts.writing and st.jobs.list.len == jobsBefore,
      "a press with nothing selected started a job"
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc unreadableMiddle() =
  ## A file in the middle that cannot be read is skipped; the files after it are asked.
  let opened = projectWith("unread")
  var st = opened.st
  try:
    let a = opened.dir / "data" / "a.sgd"
    let z = opened.dir / "data" / "z.sgd"
    writeShot(a, 1_700_000_000.0)
    writeShot(z, 1_700_000_100.0)
    writeFile(opened.dir / "data" / "mid.txt", "not seismic\n")
    seedShot(st.recordsFile, shotTime(a))
    seedShot(st.recordsFile, shotTime(z))
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQualityFolder, inputs, "unread",
      folder = opened.dir / "data", subfolders = false)
    doAssert st.settled(st.jobCounts.previewStatus(jcQualityFolder) == psReady),
      "the preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true,
      jobConsumer: ord(jcQualityFolder) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the files after an unreadable one were not asked: " & st.jobCounts.commitRun.why &
      " " & $st.jobCounts.commitRun.outcomes
    var unread = false
    var asked = 0
    for o in st.jobCounts.commitRun.outcomes:
      if "mid.txt" in o.path:
        doAssert not o.applied and "could not be read" in o.why, o.why
        unread = true
      elif o.applied: inc asked
    doAssert unread, "the unreadable file was not recorded: " & $st.jobCounts.commitRun.outcomes
    doAssert asked == 2, "a file after the unreadable one was not asked"
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc writeListedShot(path: string; time: float64) =
  ## As `writeShot` (source 1/99, receivers 10/1 .. 10/4), with a second copy of receiver
  ## 10/1: the first trace joins its listing of index 2, the last one its index 1. The copy
  ## seen first in the file is the one of index 2.
  const layout = [(1, 2'i16), (2, 1'i16), (3, 1'i16), (4, 1'i16), (1, 1'i16)]
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 40, time: time))
  for c in 0 ..< layout.len:
    let (p, index) = layout[c]
    var k = initTraceKeys()
    k.record = 7
    k.channel = float64(c + 1)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, float64(p), index)
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    var data = newSeq[float32](40)
    for i in 0 ..< 40: data[i] = float32(sin(float64(i + c + 1) * 0.7))
    w.writeTrace(k, data)
  doAssert w.close().len == 0, "file was not written: " & path

proc writeListedSurvey(dir: string): seq[string] =
  ## As `writeSurvey` (source 1/99, receivers 10/1 .. 10/4), but receiver 10/1 is listed
  ## twice: index 1 at x=25 first in the file, then index 2 at x=900.
  let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
  proc point(kind: SpsPointKind; line, pt, x, y: float64): SpsPoint =
    SpsPoint(kind: kind, line: line, point: pt, index: 1, code: "G1", easting: x,
      northing: y, dayOfYear: -1, hour: -1, minute: -1, second: -1)
  var s, r = SpsFile(headers: @[header])
  s.points.add point(pkSource, 1, 99, 500, 0)
  r.points.add point(pkReceiver, 10, 1, 25, 100)
  var later = point(pkReceiver, 10, 1, 900, 100)
  later.index = 2
  r.points.add later
  for p in 2 .. 4:
    r.points.add point(pkReceiver, 10, float64(p), float64(p) * 25, 100)
  var x = SpsFile(headers: @[header])
  x.relations.add SpsRelation(fieldRecord: 7, recordIncrement: 1, instrumentCode: '1',
    srcLine: 1, srcPoint: 99, srcIndex: 1, fromChannel: 1, toChannel: 4,
    channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 4, rcvIndex: 1)
  result = @[dir / "listed.s", dir / "listed.r", dir / "listed.x"]
  doAssert writeSps(s, result[0]).len == 0
  doAssert writeSps(r, result[1]).len == 0
  doAssert writeSps(x, result[2]).len == 0

proc listedAndStatus() =
  ## The rows a window add stores for the file it counts on its own pass (`countOne`): a
  ## shot the log marks not valid credits no receiver row; and where a shot holds two copies
  ## of one receiver record, listed twice in the survey (index 1 at x 25, index 2 at x 900),
  ## the fold keeps the copy of the record listed first (x 25), not the copy seen first.
  ## Seen to fail with the log's status text never read (`countPlan`: receiver 10/1
  ## "loaded_sources" 2, not 1), and with the fold's receiver row set to 0 (the copy seen
  ## first decides: the bin of x 900 holds the fold).
  let dir = tempFolder("tjobcountadd-listed")
  createDir(dir / "scratch")
  createDir(dir / "data")
  let valid = dir / "data" / "valid.sgd"
  let notValid = dir / "data" / "void.sgd"
  writeListedShot(valid, 1_700_000_000.0)
  writeShot(notValid, 1_700_000_100.0)
  let (validAt, voidAt) = (shotTime(valid), shotTime(notValid))
  var st = start(dir / "cfg", dir / "job", @[dir / "data"])
  try:
    let survey = writeListedSurvey(dir / "data")
    st.apply Command(kind: ckLoadSurvey, paths: survey)
    doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
      "the survey did not load"
    st.apply Command(kind: ckMapOptions,
      mapOptions: MapOptionEdit(fold: FoldEdit(along: some(50.0), across: some(50.0))))
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let log = ShotView(rows: @[
      shotlog.Shot(timeUtcUs: some(validAt), sourceLine: 1, shotPoint: 99, status: "1"),
      shotlog.Shot(timeUtcUs: some(voidAt), sourceLine: 1, shotPoint: 99, status: "0")])
    var roster: seq[StationKey] = @[]
    for p in 1 .. 4: roster.add stationKey(10, float64(p), 0)
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(log, roster, x, o, some(grid.get), dir / "scratch")
    let sink = st.requestJobCountPreview(jcQuality, inputs, "listed", @[valid, notValid])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    doAssert sink != nil and sink.result.jobCounted and sink.result.jobCountsWhy.len == 0,
      sink.result.jobCountsWhy
    seedShot(st.recordsFile, validAt)
    seedShot(st.recordsFile, voidAt, valid = 0)
    block seedReceivers:
      # the store writes a receiver's counts onto a row that is already there
      let db = open(st.recordsFile, RecordsAppId, Migrations)
      for p in 1 .. 4: db.exec "INSERT INTO job_receiver(line, point) VALUES(10, " & $p & ")"
    advanceMeta(st.recordsFile, generation = 3, shots = 2)
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the add did not land: " & st.jobCounts.commitRun.why & " " &
        $st.jobCounts.commitRun.outcomes
    block receiverRows:
      let db = open(st.recordsFile, RecordsAppId, Migrations, dmReadOnly)
      let loaded = db.scalar("SELECT COALESCE(SUM(loaded_sources), 0) FROM job_receiver " &
        "WHERE line = 10 AND point = 1")
      doAssert loaded == 1, "receiver 10/1 stored " & $loaded &
        " loaded sources, the valid shot's one: the void shot's status was not read"
    block fold:
      let bins = storedBins(st.recordsFile)
      let near = grid.get.binAt((500.0 + 25.0) * 0.5, 50.0)
      let far = grid.get.binAt((500.0 + 900.0) * 0.5, 50.0)
      doAssert near >= 0 and bins.getOrDefault(near) > 0,
        "the trace on 10/1 (x 25) is not in its bin: " & $bins
      doAssert far < 0 or far notin bins,
        "the fold went to the bin of the copy seen first (x 900): " & $bins
  finally:
    discard st.shutdown()
    removeDir(dir)

proc voidBeforeFill() =
  ## A counted shot voided before any receiver row exists comes off the fold the add
  ## stored from the shot's row, and the undo puts that fold back. The receiver counts
  ## have no row to move.
  ## Seen to fail: with the fold moved only for a call a receiver row holds, "a void
  ## before a receiver row did not take the fold off". With the restore crediting the
  ## receiver rows the survey fill left NULL (`jobcountstatus.moveReceiver`), "the undo
  ## credited receiver rows the void never took".
  let opened = projectWith("nofill")
  var st = opened.st
  try:
    let shot = opened.dir / "data" / "shot.sgd"
    writeShot(shot, 1_700_000_000.0)
    seedShot(st.recordsFile, shotTime(shot))
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQuality, inputs, "nofill", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the add did not land: " & st.jobCounts.commitRun.why
    let path = st.recordsFile
    let counted = storedBins(path)
    doAssert storedSums(path).bins > 0, "the add stored no fold"
    proc number(sql: string): int64 =
      let db = open(path, RecordsAppId, Migrations, dmReadOnly)
      db.scalar(sql)
    doAssert number("SELECT COUNT(*) FROM job_receiver") == 0, "a receiver row was already there"
    template quiet(): bool =
      st.jobs.active.len == 0 and not st.shotTableState.editing and
        not st.shotTableState.loading
    let id = number("SELECT id FROM job_source")
    let status = ShotColumn(role: $crStatus)
    doAssert st.editShotTableCell(id, status, "", "1") == ""
    doAssert st.settled(quiet and
      number("SELECT COUNT(*) FROM job_source WHERE status_text = '1'") == 1),
      "the status was not written"
    doAssert storedBins(path) == counted, "a status that keeps the shot valid moved the fold"
    doAssert st.editShotTableCell(id, status, "1", "0") == ""
    doAssert st.settled(quiet and number("SELECT valid FROM job_source") == 0),
      "the void was not written"
    doAssert storedSums(path).bins == 0,
      "a void before a receiver row did not take the fold off: " & $storedSums(path).bins &
      " fold"
    block fillAfterVoid:
      # the survey fill inserts receiver rows with NULL counts; the void took nothing from
      # them, so the undo gives them nothing back
      let db = open(path, RecordsAppId, Migrations)
      for p in 1 .. 4: db.exec "INSERT INTO job_receiver(line, point) VALUES(10, " & $p & ")"
    doAssert st.undoShotTableEdit() == ""
    doAssert st.settled(quiet and number("SELECT valid FROM job_source") == 1),
      "the undo was not written"
    doAssert storedBins(path) == counted, "the undo did not put the fold back"
    doAssert number("SELECT COALESCE(SUM(expected_sources), 0) FROM job_receiver") == 0,
      "the undo credited receiver rows the void never took"
  finally:
    discard st.shutdown()
    removeDir(opened.dir)

proc abandonedVoid() =
  ## A void abandoned while its worker places the calls, then a survey file loaded, still
  ## takes the fold off the bins the add counted. The join address is kept as a pointer
  ## only: a ref here would keep it alive and hide the drop.
  ## Seen to fail: with the calls source dropped when the job is listed ended, before its
  ## work is back, "read a freed join (POISON32)".
  let opened = projectWith("left")
  var st = opened.st
  try:
    let shot = opened.dir / "data" / "shot.sgd"
    writeShot(shot, 1_700_000_000.0)
    seedShot(st.recordsFile, shotTime(shot))
    block seedReceivers:
      let db = open(st.recordsFile, RecordsAppId, Migrations)
      for p in 1 .. 4: db.exec "INSERT INTO job_receiver(line, point) VALUES(10, " & $p & ")"
    let grid = st.jobFoldGrid
    doAssert grid.isSome, "no survey fold grid"
    let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
    let inputs = tableInputs(ShotView(), rosterOf(), x, o, some(grid.get),
      opened.dir / "scratch")
    discard st.requestJobCountPreview(jcQuality, inputs, "left", @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the preview did not finish"
    st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
    doAssert st.settled(st.jobCounts.commitRun.applied),
      "the add did not land: " & st.jobCounts.commitRun.why
    let path = st.recordsFile
    doAssert storedSums(path).bins > 0, "the add stored no fold"
    proc number(sql: string): int64 =
      let db = open(path, RecordsAppId, Migrations, dmReadOnly)
      db.scalar(sql)
    proc left(): string =
      $storedSums(path).bins & " fold, " & $number("SELECT COUNT(*) FROM job_bin " &
        "WHERE balance != 0 OR error_fold != 0 OR fold < 0") & " bins off"
    template quiet(): bool =
      st.jobs.active.len == 0 and not st.shotTableState.editing and
        not st.shotTableState.loading
    let id = number("SELECT id FROM job_source")
    let status = ShotColumn(role: $crStatus)
    doAssert st.editShotTableCell(id, status, "", "1") == ""
    doAssert st.settled(quiet and
      number("SELECT COUNT(*) FROM job_source WHERE status_text = '1'") == 1),
      "the status was not written"
    holdStep("placing the calls")
    doAssert st.editShotTableCell(id, status, "1", "0") == ""
    doAssert st.settled(inStep("placing the calls").len == 1), "the void did not place calls"
    let job = inStep("placing the calls")[0]
    let joinAt = block:
      let held = st.pendingShotEdit
      if held.calls.join.isNil: nil else: cast[pointer](addr held.calls.join[])
    doAssert joinAt != nil, "the void's join was not held to read"
    st.apply Command(kind: ckCancelJob, job: job)
    advanceFsClock(CancelGrace + initDuration(seconds = 1))
    doAssert st.settled(st.jobs.info(job).isSome and st.jobs.info(job).get.abandoned),
      "the void was not left running"
    doAssert not st.shotTableState.editing, "the listed end kept the calls source"
    let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
    var moreS = SpsFile(headers: @[header])
    moreS.points.add SpsPoint(kind: pkSource, line: 2, point: 1, index: 1, code: "G1",
      easting: 1, northing: 1, dayOfYear: -1, hour: -1, minute: -1, second: -1)
    let more = opened.dir / "data" / "more.s"
    doAssert writeSps(moreS, more).len == 0
    let told = st.log.len
    st.apply Command(kind: ckLoadSurvey, paths: @[more])
    doAssert st.settled(st.said(told, "Loaded more.s")),
      "the later survey file did not load"
    var poison: JoinedSurvey = nil
    var spare: seq[JoinedSurvey] = @[]
    for i in 1 .. 64:
      let made = JoinedSurvey(key: "POISON32" & $i)
      if cast[pointer](addr made[]) == joinAt:
        poison = made
        break
      spare.add made
    spare.setLen 0
    releaseStep("placing the calls")
    doAssert waitUntil(cameBack(job)), "the void's work did not come back"
    doAssert st.settled(number("SELECT valid FROM job_source") == 0),
      "the abandoned void was not written"
    doAssert left() == "0 fold, 0 bins off",
      "a void abandoned while it placed the calls read a freed join (POISON32): " & left()
    doAssert poison.isNil or poison.key.startsWith("POISON32")
  finally:
    releaseStep("placing the calls")
    discard st.shutdown()
    removeDir(opened.dir)

proc sameGrid(a, b: Binning): bool =
  ## Whether `a` and `b` bin the same way. A ring at 8000 is outside a 10000-bin
  ## (its corner is about 7071 from the centre) and inside a 20000-bin.
  let ca = a.location(0)
  let cb = b.location(0)
  result = a.inlines == b.inlines and a.crosslines == b.crosslines and
    ca.x == cb.x and ca.y == cb.y
  if result:
    for step in 0 ..< 36:
      let ang = degToRad(float64(step) * 10.0)
      let x = cb.x + 8000.0 * cos(ang)
      let y = cb.y + 8000.0 * sin(ang)
      if a.binAt(x, y) != b.binAt(x, y): return false

proc setBins(st: var AppState; along, across: float64) =
  st.apply Command(kind: ckMapOptions,
    mapOptions: MapOptionEdit(fold: FoldEdit(along: some(along), across: some(across))))

proc narrowGridAdds(along, across: float64; crooked, reopen: bool):
    tuple[first, total: int64; matches: bool; refusal: string] =
  let dir = tempFolder("tjobcountadd-narrow")
  let data = dir / "data"
  let job = dir / "job"
  let cfg = dir / "cfg"
  createDir(data)
  createDir(dir / "scratch")
  let survey = writeSurvey(data)
  if crooked:
    var receivers = readSps(survey[1])
    for i in 2..3:
      receivers.points[i].northing += 30
    doAssert writeSps(receivers, survey[1]).len == 0
  var st = start(cfg, job, @[data])
  try:
    st.apply Command(kind: ckLoadSurvey, paths: survey)
    doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len == 3)
    st.setBins(along, across)
    var plan: FoldTracker
    let wantAlong = if along == 0: NaN else: along
    doAssert st.settled((plan.follow(st.jobs, st.survey, true, wantAlong, across);
      plan.status == fmReady)), plan.reason
    doAssert plan.shown.inlines == 1 and plan.shown.crosslines == (if crooked: 4 else: 1),
      "unexpected pre-plot grid shape"
    let want = plan.shown
    let records = st.recordsFile
    let roster = @[stationKey(10, 1, 0), stationKey(10, 2, 0), stationKey(10, 3, 0),
      stationKey(10, 4, 0)]
    for n in 0..1:
      let shot = data / ("shot-" & $n & ".sgd")
      writeShot(shot, 1_700_000_000.0 + float64(n) * 100)
      let logged = shotTime(shot)
      seedShot(records, logged)
      let (x, o) = (st.qcRelations(rdSource)[0], st.qcRelations(rdReceiver)[0])
      let grid = st.jobFoldGrid
      doAssert grid.isSome, "no grid for preview " & $n
      let log = ShotView(rows: @[shotlog.Shot(timeUtcUs: some(logged), sourceLine: 1,
        shotPoint: 99)])
      let inputs = tableInputs(log, roster, x, o, grid, dir / "scratch")
      let sink = st.requestJobCountPreview(jcQuality, inputs, "narrow-" & $n, @[shot])
      doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady)
      doAssert sink.result.jobCounts.traces == 4
      st.apply Command(kind: ckAddJobCounts, jobConfirmed: true, jobConsumer: ord(jcQuality) + 1)
      doAssert st.jobCounts.writing, "add " & $n & " did not start"
      doAssert st.settled(not st.jobCounts.writing), "add " & $n & " did not finish"
      doAssert st.jobCounts.commitRun.applied, st.jobCounts.commitRun.why
      if n == 0:
        result.first = storedGrid(records).bins
        if reopen:
          discard st.shutdown()
          st = initAppState()
          st.rememberFilesIn(cfg)
          st.keepDefaultProjectIn(cfg)
          st.apply Command(kind: ckOpenProject, projectPath: job)
          doAssert st.settled(st.inProject and st.recordsFile == records and
            st.recordsStatus.state == ssReady and st.jobs.active.len == 0)
          st.apply Command(kind: ckLoadSurvey, paths: survey)
          doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len == 3)
    let kept = storedGrid(records)
    doAssert kept.rows == 1 and kept.id > 0
    result.total = kept.bins
    doAssert st.settled((st.followMapFold(true); st.mapFold.finished)), st.mapFold.failed
    doAssert st.mapFold.hasGrid
    let stored = st.mapFold.gridOf
    result.matches = stored.sameGrid(want[])
    result.refusal = stored.differenceWhy(want, "")
  finally:
    discard st.shutdown()
    removeDir(dir)

proc naturalBinsKept(): bool =
  let dir = tempFolder("tjobcountadd-natural")
  var st = start(dir / "cfg", dir / "job", @[])
  try:
    st.apply Command(kind: ckLoadSurvey,
      paths: @["samples/land/land.s", "samples/land/land.r", "samples/land/land.x"])
    doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len == 3)
    let first = st.appJobCountInputs()
    let grid = countsGrid(first.inputs)
    doAssert grid.isSome
    st.setBins(grid.get.crosslineSpacing, grid.get.inlineSpacing)
    let typed = st.appJobCountInputs()
    result = first.key == typed.key and first.inputs == typed.inputs
  finally:
    discard st.shutdown()
    removeDir(dir)

proc hugeBins() =
  ## Two sizes larger than the survey both lay one bin. The second preview bins
  ## on the second spacing, not the grid the first preview kept.
  let dir = tempFolder("tjobcountadd-huge")
  createDir(dir / "scratch")
  createDir(dir / "data")
  let shot = dir / "data" / "shot.sgd"
  writeShot(shot, 1_700_000_000.0)
  var st = start(dir / "cfg", dir / "job", @[dir / "data"])
  try:
    let survey = writeSurvey(dir / "data")
    st.apply Command(kind: ckLoadSurvey, paths: survey)
    doAssert st.settled(st.jobs.active.len == 0 and st.survey.layers.len >= 3),
      "the survey did not load"
    st.setBins(10_000.0, 10_000.0)
    let first = st.appJobCountInputs()
    let firstGrid = countsGrid(first.inputs)
    doAssert firstGrid.isSome and firstGrid.get.inlines == 1 and
      firstGrid.get.crosslines == 1, "a size larger than the survey did not lay one bin"
    discard st.requestJobCountPreview(jcQuality, first.inputs, first.key, @[shot])
    doAssert st.settled(st.jobCounts.previewStatus(jcQuality) == psReady),
      "the first preview did not finish"
    st.setBins(20_000.0, 20_000.0)
    let second = st.appJobCountInputs()
    discard st.requestJobCountPreview(jcQuality, second.inputs, second.key, @[shot])
    let got = countsGrid(second.inputs)
    let want = st.jobFoldGrid
    doAssert got.isSome and want.isSome and want.get.inlines == 1 and
      want.get.crosslines == 1, "the second size did not lay one bin"
    doAssert not sameGrid(firstGrid.get, want.get),
      "the two sizes laid one grid, so the preview cannot show the second spacing"
    doAssert sameGrid(got.get, want.get), "the second preview binned on the first spacing"
  finally:
    discard st.shutdown()
    removeDir(dir)

proc main*() =
  block singleAxisAdds:
    let oneBinReopen = narrowGridAdds(10_000, 10_000, crooked = false, reopen = true)
    let oneBinSame = narrowGridAdds(10_000, 10_000, crooked = false, reopen = false)
    let oneRowReopen = narrowGridAdds(0, 50, crooked = true, reopen = true)
    let oneRowSame = narrowGridAdds(0, 50, crooked = true, reopen = false)
    let kept = naturalBinsKept()
    let want = (4'i64, 8'i64, true, "")
    doAssert oneBinReopen == want and oneBinSame == want and oneRowReopen == want and
      oneRowSame == want and kept,
      "expected 4 then 8 fold, matching grid and no refusal" &
      "\none bin after reopen " & $oneBinReopen & "\none bin in same session " & $oneBinSame &
      "\none row after reopen " & $oneRowReopen & "\none row in same session " & $oneRowSame &
      "\nkept natural inputs after typing their sizes " & $kept
  hugeBins()
  installSteps()
  policy()
  workerHold()
  storeReplay()
  parkedRows()
  onceEach()
  unsetKind()
  kindChangeEnds()
  doors()
  listedAndStatus()
  noLog()
  voidShot()
  flipMovesFold()
  voidBeforeFill()
  abandonedVoid()
  mixedFolder()
  nothingSelected()
  unreadableMiddle()
  windowed()
  for kind in JobGatherKind:
    for consumer in JobCountConsumer:
      let ready = checkAddTallies(kind, consumer)
      if kind == jgkReceiver:
        doAssert checkAddTallies(kind, consumer, readyO = false) == ready, $consumer & " tallies"
        doAssert checkAddTallies(kind, consumer, readyO = false, templateOnly = false) == ready,
          $consumer & " tallies with the template filter off"
    let ready = checkAddTallies(kind, jcQuality, byCommand = true)
    if kind == jgkReceiver:
      doAssert checkAddTallies(kind, jcQuality, byCommand = true, readyO = false,
        templateOnly = false) == ready,
        "Add by command tallies"
  echo "tjobcountadd: ok"

when isMainModule:
  main()
