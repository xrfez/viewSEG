## The job that lists the coordinate systems for the chooser (`crsCatalogWork`),
## on the interactive lane (and `crsCheckWork`, which looks one system up): the library's
## list and each system's unit take about half a second, and the list is kept by the state
## once read. `gridFoldersWork` handles the chooser's grid folders on the peeks lane.

import coords, crsdef, crsrows, gridfolders, inbox, jobs, surveyunit

proc crsCatalogWork*(to: Poster): JobWork {.jobMaker.} =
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

proc crsCheckWork*(code: string; target: CrsFor; key: string; ask: int; to: Poster;
    geographic = false): JobWork {.jobMaker.} =
  ## The work of a job that looks `code` up in the library (`crsFacts`, `crsWkt`): its
  ## name, unit, the dataset version and the WKT snapshot a project keeps, posted
  ## (`mkCrsChecked`) with `target`, `key` and `ask` as given; or why it cannot be used (an
  ## unknown code, a build with no library, a definition too long to keep, or, with
  ## `geographic`, a system that is not of latitude and longitude). Nothing raises.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var def = CrsDef(code: normalCode(code))
    var why = ""
    try:
      {.cast(gcsafe).}:
        let facts = crsFacts(def)
        let wkt = crsWkt(def)
        why = wktProblem(wkt)
        if facts.id.len == 0:
          why = "it is not a system with an authority code"
        elif why.len == 0:
          why = crsKindProblem(facts.id, wkt)
        if why.len == 0 and geographic and not facts.geographic:
          why = "it is not a geographic one"
        if why.len == 0:
          def = CrsDef(code: facts.id, name: facts.name, wkt: wkt,
            unit: unitWord(facts.unit), epsgVersion: coordVersions().epsg)
    except CatchableError as e:
      why = e.msg
      if why.len == 0: why = "the library did not know it"
    discard ctx.progress(1, 1)
    to.post Msg(job: ctx.id, kind: mkCrsChecked, crsFor: target, crsKey: key, crsAsk: ask,
      crsDef: def, crsProblem: why)

proc gridFoldersWork*(folders: seq[string]; create: string; to: Poster): JobWork {.jobMaker.} =
  ## Counts the files in `folders`, posting `mkGridCounts`. When `create` names the
  ## project grids folder, ensures it exists first and posts `mkGridCreated`
  ## before counting. File-system failures are reported in the results.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    if create.len > 0:
      let problem = makeGridFolder(create)
      ctx.checkCancelled()
      to.post Msg(job: ctx.id, kind: mkGridCreated, gridFolderPath: create,
        gridFolderProblem: problem)
    var counts = newSeqOfCap[GridFileCount](folders.len)
    for folder in folders:
      counts.add countGridFiles(folder)
      if not ctx.progress(counts.len, folders.len):
        ctx.checkCancelled()
    to.post Msg(job: ctx.id, kind: mkGridCounts, gridCounts: move counts)
