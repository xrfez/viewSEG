## A counted selection becomes one commit per file (`jobcountplan.stepsOf`), each
## file's rows split by owner (`jobcountrows.finishJobFileRows`). Two shot-gather files,
## one with an invalid shot, are counted as one selection is counted, then committed file
## by file: the database's receiver and shot rows and its fold equal the selection's rows.
## The invalid shot's calls carry no bin and credit no fold. A file of the other kind
## than the add, or read at another generation, is refused and asks nothing.
## The temporary folder is removed after the database in it is closed: with the removal
## deferred in the proc that holds it open, Windows (and wine) failed with "Sharing
## violation" on job.vsdb.

import std/[options, os, strutils, tables]
import parseSEG
import processSEG/stack/binning
import viewSEG/core/[components, relationcheck, shotfollow, shotlog]
import viewSEG/core/app/[jobcountcommit, jobcountplan]
import viewSEG/core/records/[jobcountrows, jobcountswitches, jobcountwrite, queries, schema]
import viewSEG/core/store/db

type StepBox = ref object
  steps: seq[AddStep]
  at: int

const
  A = 1000'i64 # valid shot of file 1
  B = 2000'i64 # valid shot of file 2
  V = 3000'i64 # void shot of file 1

proc tempFolder(): string =
  result = getTempDir() / ("tjobcountplan-" & $getCurrentProcessId())
  removeDir(result)
  createDir(result)

proc scalar(d: Database; sql: string): int64 =
  let st = d.prepare(sql)
  doAssert st.step(), sql
  st.columnInt(0)

proc trace(point, shotPoint: float64; component = 2'u8): JobTraceObservation =
  JobTraceObservation(keys: TraceKeys(srcLine: 5.0, srcPoint: shotPoint, rcvLine: 20.0,
    rcvPoint: point, status: tsLive, sensorType: 2, component: component),
    rms: some(1.0), source: Coordinates(x: 20.0, y: 20.0),
    receiver: Coordinates(x: 20.0 + point, y: 20.0))

proc calls(record: int; points: openArray[float64]): JobShotCalls =
  result = JobShotCalls(record: record)
  for p in points: result.receivers.incl((20.0, p))

proc shotQuery(time: int64; file: int; shotPoint: float64): ShotQuery =
  queryOfKeys(some(time), true, float64(file), 5.0, shotPoint, 0)

proc feedFile1(b: var JobCountBuild; plan: jobcountrows.JobCountPlan) =
  b.addShotGather(plan, shotQuery(A, 1, 1.0), calls(1, [1.0, 2.0]),
    [trace(1.0, 1.0), trace(2.0, 1.0)])
  b.addShotGather(plan, shotQuery(V, 3, 3.0), calls(3, [1.0, 2.0]), [trace(1.0, 3.0)])

proc feedFile2(b: var JobCountBuild; plan: jobcountrows.JobCountPlan) =
  b.addShotGather(plan, shotQuery(B, 2, 2.0), calls(2, [1.0, 2.0]),
    [trace(1.0, 2.0), trace(1.0, 2.0, component = 3'u8)])

proc check(dir: string) =
  let log = ShotView(rows: @[
    Shot(timeUtcUs: some(A), sourceLine: 5.0, shotPoint: 1.0, fileNumber: some(1'i64)),
    Shot(timeUtcUs: some(B), sourceLine: 5.0, shotPoint: 2.0, fileNumber: some(2'i64)),
    Shot(timeUtcUs: some(V), sourceLine: 5.0, shotPoint: 3.0, fileNumber: some(3'i64),
      status: "void")])
  let plan = initJobCountPlan(log, [stationKey(20.0, 1.0, 0), stationKey(20.0, 2.0, 0)], true)
  let grid = gridBinning(20, 20, 90, crosslineSpacing = 10, inlineSpacing = 10,
    inlines = 2, crosslines = 4, clockwise = false)

  # The selection counted as the preview counts it: one reduction of both files.
  var whole = initJobCountBuild("the selection", grid, dir)
  whole.feedFile1(plan)
  whole.feedFile2(plan)
  let preview = finishJobCountRows(move whole, plan)
  doAssert preview.fold.bins.len > 0, "the fixture placed no trace in the grid"

  # The same files, each on its own and split by owner.
  var one = initJobCountBuild("one.sgy", grid, dir)
  one.feedFile1(plan)
  let first = finishJobFileRows(move one, plan, shotGathers = true)
  var two = initJobCountBuild("two.sgy", grid, dir)
  two.feedFile2(plan)
  let second = finishJobFileRows(move two, plan, shotGathers = true)
  doAssert first.owners.len == 2 and second.owners.len == 1, $first.owners.len
  for call in first.calls:
    if call.shot == V:
      doAssert call.counts.expected == 0 and call.counts.all.traces == 0,
        "the invalid shot credited a receiver"
      doAssert call.bin < 0, "the invalid shot's call carries a bin"
    else:
      doAssert call.bin >= 0, "a valid call has no bin"
  for b in first.bins:
    doAssert first.owners[b.owner].shot != V, "the invalid shot added fold"

  let path = dir / "job.vsdb"
  let d = open(path, RecordsAppId, Migrations)
  for t in [A, B, V]:
    d.exec "INSERT INTO job_source(time_utc_us, valid, status_text, status_known, " &
      "source_type, source_id) VALUES(" & $t & ", 1, '', 0, '', '')"
  for p in [1, 2]:
    d.exec "INSERT INTO job_receiver(line, point) VALUES(20, " & $p & ")"
  d.exec "INSERT INTO job_grid(projection, x0, y0, azimuth_deg, bin_along, bin_across, " &
    "first_inline, first_crossline, inlines, crosslines, made_at) VALUES('t', 20, 20, 90, " &
    "10, 10, 1, 1, 2, 4, 1)"
  let gridId = d.lastInsertRowId
  var contents: seq[ContentId] = @[]
  for n in 1..2:
    d.exec "INSERT INTO content(size, quick, first_seen, last_seen, changed_seq) VALUES(" &
      $n & ", " & $n & ", 1, 1, 0)"
    contents.add ContentId(d.lastInsertRowId)
  let counted = CountedSelection(kind: jgkShot, inputs: "files|log 1|survey 1|shot",
    grid: gridId, files: @[
      CountedFile(path: "one.sgy", content: contents[0], readable: true, rows: first),
      CountedFile(path: "two.sgy", content: contents[1], readable: true, rows: second)])

  let steps = stepsOf(counted, 7, defaultSwitches(jgkShot))
  doAssert steps.len == 2 and steps[1].commit.ordinal == 1
  for s in steps: doAssert jobFileProblem(s.commit) == "", jobFileProblem(s.commit)
  proc feedOf(steps: seq[AddStep]): AddFeed =
    let box = StepBox(steps: steps)
    result = proc (): tuple[step: AddStep; done: bool] {.gcsafe.} =
      if box.at >= box.steps.len: return (AddStep(), true)
      let step = box.steps[box.at]
      inc box.at
      (step, false)
  block wrongKind:
    var asked = 0
    let run = runAdd("receiver", 0, 0, false, feedOf(steps),
      proc (f: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
      (inc asked; (true, "")), proc (): bool {.gcsafe.} = false)
    doAssert asked == 0 and not run.applied and run.why == "a file is not a receiver gather",
      "a receiver project took shot gathers"
  block otherGen:
    var asked = 0
    let run = runAdd("shot", 9, 0, false, feedOf(steps),
      proc (f: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
      (inc asked; (true, "")), proc (): bool {.gcsafe.} = false)
    doAssert asked == 0 and not run.applied and "another generation" in run.why,
      "a file read at another generation was asked"
  let ask = proc (f: JobFileCommit): tuple[applied: bool; why: string] {.gcsafe.} =
    {.cast(gcsafe).}:
      let r = d.commitJobFile(f)
      result = (r.status == jfsApplied, r.why)
  let run = runAdd("shot", 0, 0, false, feedOf(steps), ask, proc (): bool {.gcsafe.} = false)
  doAssert run.applied and run.outcomes.len == 2, outcome(run, false)
  for o in run.outcomes: doAssert o.applied, o.why

  # The database holds what the selection's one reduction counted.
  for p in [1.0, 2.0]:
    let want = preview.receivers[stationKey(20.0, p, 0)]
    let at = " FROM job_receiver WHERE line = 20 AND point = " & $p
    doAssert d.scalar("SELECT coalesce(expected_sources, 0)" & at) == want.expected,
      "receiver " & $p & " expected"
    doAssert d.scalar("SELECT coalesce(loaded_sources, 0)" & at) == want.loaded,
      "receiver " & $p & " loaded"
    doAssert d.scalar("SELECT coalesce(traces, 0)" & at) == want.all.traces,
      "receiver " & $p & " traces"
  for t in [A, B, V]:
    let want = preview.sources[t]
    let at = " FROM job_source WHERE time_utc_us = " & $t
    doAssert d.scalar("SELECT coalesce(expected_receivers, 0)" & at) == want.expected,
      "shot " & $t & " expected"
    doAssert d.scalar("SELECT coalesce(loaded_receivers, 0)" & at) == want.loaded,
      "shot " & $t & " loaded"
    doAssert d.scalar("SELECT coalesce(traces, 0)" & at) == want.all.traces,
      "shot " & $t & " traces"
  var stored = initTable[int, int64]()
  let bins = d.prepare("SELECT inline, crossline, fold FROM job_bin WHERE grid_id = " & $gridId)
  while bins.step():
    if bins.columnInt(2) != 0:
      # the grid's first inline and crossline are 1: a bin row names its line numbers
      stored[int((bins.columnInt(0) - 1) * 4 + bins.columnInt(1) - 1)] = bins.columnInt(2)
  doAssert stored == preview.fold.bins, "fold " & $stored & " is not " & $preview.fold.bins

proc main*() =
  # The folder goes once `check` has closed the database in it: Windows removes no file that
  # is open.
  let dir = tempFolder()
  try: check(dir)
  finally: removeDir(dir)
  echo "tjobcountplan: ok"

when isMainModule:
  main()
