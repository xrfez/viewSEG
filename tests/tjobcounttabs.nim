## The Database tab's reads and CSV without a window: the totals are shown only at the
## revision of the page on screen, and the CSV is not written without counts or across two
## revisions (the destination and no temporary file are left).
## Seen to fail with the revision check of `totals` removed ("totals of another revision"),
## with a stale page taken as the end of the rows, and with the refusal of empty counts and
## the removal of the temporary file left out (`jobcountexport`).
## Dropping SNR fields from later CSV pages lost the first measured receiver on page two.

import std/[options, os, strutils]
import viewSEG/core/[filesystem, inbox, jobs]
import viewSEG/core/app/[jobcountexport, jobcounttabs]
import viewSEG/core/store/db
import viewSEG/core/records/[jobcountread, schema, storeprotocol, storethread]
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

    block source_snr_rows_pool:
      ## The CSV names the SNR columns, and the rows it writes pool to the same
      ## mean as one page: -80 dB and 0 dB, not the unmeasured shot.
      var d = open(path, RecordsAppId, Migrations)
      d.exec "UPDATE job_source SET snr_sum = -80.0, snr_count = 1 WHERE id = 1"
      d.exec "UPDATE job_source SET snr_sum = 0.0, snr_count = 1 WHERE id = 3"
      d.exec "UPDATE job_source SET snr_sum = NULL, snr_count = NULL WHERE id = 4"
      d.close()
      doAssert finished(jobs, jobs.submit(JobSpec(title: "csv"),
        jobCountsCsv(path, dest, "", CountAsk(side: cnSources, rows: crAll)))).state == jsDone
      let lines = readFile(dest).strip.splitLines
      let names = lines[0].split(',')
      doAssert names[^5..^1] == @["snrSum", "snrCount", "snrMean", "errorSnrSum",
        "errorSnrCount"], lines[0]
      var sum = 0.0
      var n = 0'i64
      var blank = false
      for line in lines[1..^1]:
        let cells = line.split(',')
        if cells[names.find("snrMean")].len == 0: blank = true
        elif cells[1] == "1":
          sum += parseFloat(cells[names.find("snrSum")])
          n += parseBiggestInt(cells[names.find("snrCount")])
      doAssert blank and n == 2 and abs(sum / float64(n) - (-40.0)) < 1e-12,
        "pooling: -80 and 0 dB plus an unmeasured shot give -40 dB over two, got " &
        $sum & " / " & $n
      removeFile(dest)

    seedManyReceivers(path, MaxCountPage + 10)

    block every_page_is_written:
      let lastOnFirstPage = MaxCountPage - 4
      var d = open(path, RecordsAppId, Migrations)
      d.exec "UPDATE job_receiver SET snr_sum = -9, snr_count = 3, error_snr_sum = 1.5, " &
        "error_snr_count = 0.25 WHERE line = 20 AND point = " & $lastOnFirstPage
      d.exec "UPDATE job_receiver SET snr_sum = 10, snr_count = 4, error_snr_sum = 2.5, " &
        "error_snr_count = 0.75 WHERE line = 20 AND point = " & $(lastOnFirstPage + 1)
      d.close()
      doAssert written().state == jsDone
      let lines = readFile(dest).strip.splitLines
      doAssert lines.len == 1 + 4 + MaxCountPage + 10
      for (i, snr) in [(MaxCountPage, @["-9.0", "3", "-3.0", "1.5", "0.25"]),
          (MaxCountPage + 1, @["10.0", "4", "2.5", "2.5", "0.75"])]:
        let cells = lines[i].split(',')
        doAssert cells[0] == "20.0" and cells[1] == $(i - 4).float64
        doAssert cells[^5..^1] == snr, "CSV receiver row " & $i & " lost SNR fields: " & lines[i]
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
