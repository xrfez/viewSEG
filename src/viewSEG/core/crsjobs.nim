## The job that lists the coordinate systems for the chooser (`crsCatalogWork`),
## on the interactive lane: the library's list and each system's unit take about
## half a second, and the list is kept by the state once read.

import coords, crsrows, inbox, jobs

proc crsCatalogWork*(to: Poster): JobWork =
  ## The work of a job that reads the coordinate systems (`crsCatalogRows`) and
  ## posts them (`mkCrsCatalog`), or why it cannot (a build with no library);
  ## nothing raises.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var rows: seq[CrsRow] = @[]
    var why = ""
    try:
      {.cast(gcsafe).}:
        rows = crsCatalogRows()
    except CatchableError as e:
      why = e.msg
      if why.len == 0: why = "the list could not be read"
    discard ctx.progress(1, 1)
    to.post Msg(job: ctx.id, kind: mkCrsCatalog, catalogRows: move rows, catalogProblem: why,
      catalogRetry: HaveCoords)
