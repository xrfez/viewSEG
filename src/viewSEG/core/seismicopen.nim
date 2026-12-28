## Opens seismic files by path on a worker.

import parseSEG
import ./[filesystem, threads]

proc openSeismicFile*(path: string; keys = false; progress: Progress = nil;
    opts = OpenOptions()): SeismicFile {.gcsafe.} =
  ## Opens the file with parseSEG on a worker. Concurrent multiplexed SEG-D opens each
  ## get their own temporary copy. Raises as `openSeismic` does, or `IOError` for a
  ## database file.
  assertWorkerThread()
  fs.refuseDbFile(path)
  # parseSEG's viewer API supports worker opens, but Nim cannot prove its record source
  # methods GC-safe.
  {.cast(gcsafe).}:
    result = openSeismic(path, keys, progress, opts)
