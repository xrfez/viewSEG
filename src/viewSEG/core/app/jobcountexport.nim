## The CSV of a Database tab: every row of the question, read page by page on a worker from
## the records database file (its own read-only connection) against one revision of the job
## tables, written to a temporary file and renamed over the destination.

import std/[options, os]
import ../[filesystem, jobs]
import ../records/[jobcountread, schema]
import ../store/db

const
  ExportChanged* = "The job counts changed while they were being written. Export again."
  ExportNoCounts* = "No job counts yet: nothing was written."

proc jobCountsCsv*(dbPath, dest, head: string; ask: CountAsk): JobWork {.jobMaker.} =
  ## The work of a job that writes `head` (comment lines), `csvHeader` and a `csvLine` for
  ## every row of `ask`'s side, rows, sort and component to `dest`, including each row's
  ## SNR sum, measured units, mean, sum error and count error. It fails, leaving `dest`
  ## as it was, when there are no counts or the revision changes between two pages.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    var store = db.open(dbPath, RecordsAppId, Migrations, dmReadOnly)
    defer: store.close()
    let tmp = dest & "." & $getCurrentProcessId() & ".tmp"
    var f: syncio.File
    if not fs.open(f, tmp, fmWrite): raise newException(IOError, "cannot write " & tmp)
    var open, done = true
    done = false
    defer:
      if open: close(f)
      if not done: discard fs.tryRemoveFile(tmp)
    proc put(text: string) =
      if text.len > 0 and fs.writeBuffer(f, tmp, addr text[0], text.len) != text.len:
        raise newException(IOError, "the disk did not take " & tmp)
    var next = ask
    next.limit = MaxCountPage
    next.after = CountCursor()
    next.summaryOnly = false
    var first = true
    while true:
      ctx.checkCancelled()
      let page = store.readJobCounts(next)
      case page.state
      of cpEmpty: raise newException(IOError, if first: ExportNoCounts else: ExportChanged)
      of cpStale: raise newException(IOError, ExportChanged)
      of cpPage: discard
      var text = if first: head & csvHeader(ask.side) & "\n" else: ""
      first = false
      for r in page.rows:
        text.add csvLine(ask.side, r)
        text.add '\n'
      put(text)
      if page.next.isNone: break
      next.after = page.next.get
    flushFile(f)
    close(f)
    open = false
    fs.moveFile(tmp, dest)
    done = true
