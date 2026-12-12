## The job that tells each trace of an open file its shot (`buildTraceMap`), so that choosing
## a shot on the map is a look-up.

import parseSEG
import jobs, shotfollow, shotselect

proc traceMapSpec*(name, path: string): JobSpec =
  ## The job that reads the keys of open file `path`: background, reading it.
  JobSpec(title: "Find the shots of " & name, lane: jlBackground, reads: @[path])

proc traceMapWork*(file: ptr SeismicFile; index: ptr ShotIndex; rows: int;
    sink: ptr ShotTraceSinkObj): JobWork {.jobMaker.} =
  ## Builds the map of `file` (which stays open until the job ends) against `index`, a log of
  ## `rows` rows, on a job thread, into `sink` (not nil). `index` may be nil. The caller keeps
  ## both alive until the work is back (`holdRef`). `sink.map` is set when it finishes; a
  ## cancel leaves it unset.
  let into = sink
  let ix = index
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      let map = buildTraceMap(file, ix, rows, proc () {.gcsafe.} = ctx.checkCancelled())
      ctx.checkCancelled()
      into.map = map
