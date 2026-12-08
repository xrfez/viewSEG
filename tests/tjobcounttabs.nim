## The Database tab's reads and CSV without a window: the totals are shown only at the
## revision of the page on screen, and the CSV is not written without counts or across two
## revisions (the destination and no temporary file are left).
## Seen to fail with the revision check of `totals` removed ("totals of another revision"),
## with a stale page taken as the end of the rows, and with the refusal of empty counts and
## the removal of the temporary file left out (`jobcountexport`).

import std/[options, os, strutils]
import viewSEG/core/[filesystem, inbox, jobs]
import viewSEG/core/app/[jobcountexport, jobcounttabs]
import viewSEG/core/records/[jobcountread, storeprotocol, storethread]
import utils/[fixtures, jobseed, waiting]

var revisedDb: string ## the database the hook revises at the CSV's first write

proc reviseAtWrite(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foWrite and path.endsWith(".tmp") and revisedDb.len > 0:
      let db = revisedDb
      revisedDb = ""
      try: reviseJobCounts(db)
      except Exception as e: raise newException(OSError, e.msg)

proc finished(jobs: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(jobs.info(id).get.state notin {jsQueued, jsRunning}), "the export hung"
  jobs.info(id).get

proc main*() =
  withFixtures fx:
    let path = fx.dir / "job.vsdb"
    var box = initInbox()
    let th = newStoreThread(box.poster())
    let store = th.openStore(path, skProject)
    doAssert th.ask(jobCountReadRequest(store, CountAsk()), 30_000).kind == akOk
    let jobs = initJobs()
    let dest = fx.dir / "out.csv"
    proc written(): JobInfo =
      finished(jobs, jobs.submit(JobSpec(title: "csv"),
        jobCountsCsv(path, dest, "", CountAsk(rows: crAll))))
    proc leftovers(): seq[string] =
      for f in walkDir(fx.dir):
        if f.path.endsWith(".tmp"): result.add f.path

    block no_counts_no_file:
      let info = written()
      doAssert info.state == jsFailed and ExportNoCounts in info.error, info.error
      doAssert not fileExists(dest) and leftovers().len == 0, "a file was left"

    seedJobCounts(path)

    block totals_of_another_revision:
      var view = CountView()
      view.refresh(th, store, CountAsk(rows: crAll))
      var answers: seq[Msg] = @[]
      var page, totals = Answer()
      proc sorted(): bool =
        box.drainInto(answers)
        for m in answers:
          if m.kind == mkRecordsPage and m.recAnswer.countPage.state == cpPage:
            if m.recAnswer.countPage.rows.len > 0: page = m.recAnswer
            else: totals = m.recAnswer
        answers.setLen 0
        page.request != NoRequest and totals.request != NoRequest
      doAssert waitUntil(sorted()), "the two reads were not answered"
      doAssert view.take(page) and view.have
      inc totals.countPage.revision.counts
      doAssert view.take(totals)
      doAssert view.totals.isNone, "totals of another revision were given"

    seedManyReceivers(path, MaxCountPage + 10)

    block every_page_is_written:
      doAssert written().state == jsDone
      doAssert readFile(dest).strip.splitLines.len == 1 + 4 + MaxCountPage + 10
      removeFile(dest)

    block a_change_between_pages_fails_the_export:
      writeFile(dest, "before\n")
      revisedDb = path
      setFsHook(reviseAtWrite)
      let info = written()
      setFsHook(nil)
      doAssert info.state == jsFailed and ExportChanged in info.error, $info.state & info.error
      doAssert readFile(dest) == "before\n" and leftovers().len == 0,
        "the destination was touched, or a temporary file left"
  echo "tjobcounttabs: ok"

when isMainModule:
  main()
