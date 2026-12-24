## Writes a printable Missing traces report through a sibling part file.

import std/[syncio, times]
import ../[filesystem, jobs, missingpdf, missingreport]

proc writePdfFile*(ctx: JobContext; dest: string; rows: seq[StationRow]; stats: MissingStats;
    folder: bool; project: string; paper: MissingPdfPaper; filter: string) =
  ## Streams rows in display order. A failed or cancelled job discards the part file
  ## and leaves the destination as it was. After commit, the rename runs to completion.
  ## A write, flush or close that fails raises `IOError` as "cannot write <dest>: <cause>".
  ctx.checkCancelled()
  var file: File
  let part = fs.createTemporary(file, dest)
  var opened = true
  var done = false
  try:
    proc emit(chunk: string) =
      try:
        fs.writeAll(file, part, chunk)
      except CatchableError as e:
        raise newException(IOError, "cannot write " & dest & ": " & e.msg)
    proc cancelled(): bool {.raises: [].} =
      ctx.cancelled()
    if not writeMissingPdf(rows, stats.side, stats, folder, "Missing traces", project, now(),
        emit, paper, filter, cancelled):
      raise newException(JobCancelledError, "cancelled")
    try:
      fs.syncChecked(file, part)
      opened = false # closed by the next call, whatever it says
      fs.closeChecked(file, part)
    except IOError as e:
      raise newException(IOError, "cannot write " & dest & ": " & e.msg)
    if not ctx.commit():
      raise newException(JobCancelledError, "cancelled")
    fs.moveFile(part, dest)
    done = true
  finally:
    if opened: close(file)
    if not done: discard fs.tryRemoveFile(part)
