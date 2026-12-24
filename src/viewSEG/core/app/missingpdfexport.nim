## Writes a printable Missing traces report through a sibling part file.

import std/[syncio, times]
import ../[filesystem, jobs, missingpdf, missingreport]

proc writePdfFile*(ctx: JobContext; dest: string; rows: seq[StationRow]; stats: MissingStats;
    folder: bool; project: string; paper: MissingPdfPaper; filter: string) =
  ## Streams rows in display order. A failed or cancelled job discards the part file
  ## and leaves the destination as it was. After commit, the rename runs to completion.
  ctx.checkCancelled()
  var file: File
  let part = fs.createTemporary(file, dest & ".part")
  try:
    proc emit(chunk: string) =
      fs.writeAll(file, part, chunk)
    proc cancelled(): bool {.raises: [].} =
      ctx.cancelled()
    try:
      if not writeMissingPdf(rows, stats.side, stats, folder, "Missing traces", project, now(),
          emit, paper, filter, cancelled):
        raise newException(JobCancelledError, "cancelled")
      fs.syncChecked(file, part)
    except:
      close(file)
      raise
    fs.closeChecked(file, part)
    if not ctx.commit():
      raise newException(JobCancelledError, "cancelled")
    fs.moveFile(part, dest)
  except:
    discard fs.tryRemoveFile(part)
    raise
