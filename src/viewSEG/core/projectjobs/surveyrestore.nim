## Restores the survey and map layers from the records database, and plans
## joins for newly opened files against the restored geometry.

import std/[json, jsonutils, monotimes, options, strutils, times]
import parseSEG
from ../coordreport import buildFlaggedStationTable, discardFlaggedInput
import ../[coords, crsdef, filekinds, inbox, jobs, join, project, session, survey, surveycrs,
  surveyjobs, surveyread]
import ../app/[surveygrids, surveyrequest]
import ../records/[storeprotocol, storethread, surveyparts, surveypoints]
from ../records/queries import timeOfNs
import jobpost

proc surveyAnswer*(access: RecordsAccess; request: sink Request): Answer =
  ## Gets a definitive result from the records thread, raising on a refused request.
  request.store = access.store
  result = access.link.ask(request, -1)
  if result.kind != akOk: raise newException(IOError, result.why)

iterator heldParts*(access: RecordsAccess; id: int64; ctx: JobContext): SurveyPart =
  ## Yields checked packed parts of a held file, one bulk request per part.
  var after = -1'i64
  while true:
    ctx.checkCancelled()
    let got = access.surveyAnswer(Request(kind: rqSurveyPartPage, surveyFile: id,
      afterPart: after)).surveyPart
    if got.isNone: break
    after = got.get.n
    yield got.get.part

func pointIndex(i: int): int16 {.inline.} =
  int16(clamp(i, int(low(int16)), int(high(int16))))

iterator heldPoints(access: RecordsAccess; kind: SurveyPointKind; id: int64;
    ctx: JobContext): seq[HeldSurveyPoint] =
  ## Yields the points of held file `id` page by page, in the file's order: one file's
  ## page is all a restore keeps of them at once.
  var after = -1'i64
  while true:
    ctx.checkCancelled()
    let page = access.surveyAnswer(Request(kind: rqSurveyPointPage, surveyPointKind: kind,
      surveyFile: id, afterRecord: after)).surveyPoints
    if page.len == 0: break
    after = page[^1].point.n
    yield page

func pointOf(p: SurveyPoint; kind: SurveyPointKind): SpsPoint =
  SpsPoint(kind: if kind == spReceiver: pkReceiver else: pkSource, index: p.idx,
    lineName: p.lineName, pointName: p.pointName, line: p.line.get(NaN), point: p.point.get(NaN),
    easting: p.easting.get(NaN), northing: p.northing.get(NaN),
    elevation: p.elevation.get(NaN), code: p.code)

func surveyReading*(kind: FileKind; choices: SpsChoices): string =
  ## Encodes the identified file type and reading choices for the original's database row.
  let reading = toJson(choices)
  reading["toldKind"] = %($kind)
  result = $reading

proc readingOf(draft: SurveyFileDraft): tuple[kind: FileKind; choices: SpsChoices] =
  result = (fkUnknown, SpsChoices())
  if draft.choices.len > 0:
    let reading = parseJson(draft.choices)
    result.kind = parseEnum[FileKind](reading{"toldKind"}.getStr, fkUnknown)
    result.choices = reading.jsonTo(SpsChoices, Joptions(allowExtraKeys: true))

proc headOf(draft: SurveyFileDraft; kind: FileKind): SurveyHead =
  ## What the held headers of `draft` say of its unit, as the import read them.
  let fmt = if draft.format == sfP1: jkP1 else: jkSps
  let header = if fmt == jkP1: draft.head else: headerText(draft.headers)
  result = SurveyHead(file: JoinFile(path: draft.path, kind: fmt), kind: kind, done: true,
    head: headUnitOf(header, fmt, whole = fmt == jkSps or header.len == draft.size.get(0)))

proc entryOf(dir: string; draft: SurveyFileDraft; choices: SpsChoices): SurveyEntry =
  # The original and import identity of a file held in the database.
  let fmt = if draft.format == sfP1: jkP1 else: jkSps
  let crs = if draft.crs.len > 0: parseJson(draft.crs).jsonTo(Option[SourceCrs])
            else: none(SourceCrs)
  result = SurveyEntry(kind: fmt, original: placeOf(dir, draft.path), size: draft.size.get(0),
    modified: timeOfNs(draft.modified.get(0)), quick: draft.quick.get(0),
    full: draft.full.get(0), crs: crs, choices: choices)
  if draft.madeFrom.len > 0: result.original.path = "survey/made/" & draft.name
  for content in SurveyContent:
    if ($content)[0] in draft.contents: result.onlyKinds.incl content

func storeOf(counts: HeldSurveyCounts): StoreInfo =
  ## The document's record of `counts`.
  StoreInfo(sources: counts.sources, receivers: counts.receivers, relations: counts.xRecords,
    receiverRelations: counts.oRecords, splitKnown: true)

type HeldListing* = object
  ## The held survey files as one request to the records database gives them.
  files*: seq[SurveyEntry] ## the document's entries for the files
  heads*: seq[SurveyHead]  ## what their headers say of their units
  counts*: StoreInfo       ## what they hold

proc heldListing*(access: RecordsAccess; dir: string): HeldListing =
  ## The document's entries for the held survey files, what their headers say of their
  ## units and what they hold, without reading their records.
  result = HeldListing()
  let answer = access.surveyAnswer(Request(kind: rqHeldSurveyFiles))
  for held in answer.surveyFiles:
    let (kind, choices) = held.draft.readingOf
    result.files.add entryOf(dir, held.draft, choices)
    result.heads.add held.draft.headOf(kind)
  result.counts = answer.surveyCounts.storeOf

proc readHeldSurvey*(access: RecordsAccess; dir: string; doc: ProjectDoc; target: FilePlace;
    layers: bool; ctx: JobContext;
    refusePlacement: proc (path: string; error: ref CoordError); detailed = false): ProjectNews =
  ## Makes the held geometry and optional map layers for both import and reopen.
  ## Labels each file with its saved kind and builds geometry from its stored records.
  ## Places the held rows in the project system. P1 parts never supply map or match points.
  ## `refusePlacement` receives a file that cannot be placed (an SPS R or S file, a P1 file)
  ## before the reader skips it: its points and layer are left out, the other files' kept.
  ctx.setPhase "making the survey kept in the project"
  let began = getMonoTime()
  result = ProjectNews(dir: dir, kind: pnSurvey)
  let answer = access.surveyAnswer(Request(kind: rqHeldSurveyFiles))
  let files = answer.surveyFiles
  result.heldCounts = answer.surveyCounts.storeOf
  let opts = doc.options
  var g = new SurveyGeometry
  g[] = initSurveyGeometry()
  g.trailingDigits = opts.trailingDigits
  g.multiComponent = opts.multiComponent
  for line in opts.lineNames: g[].mapLine(line.name, line.line)
  let naming = opts.lineNaming
  var names: seq[string] = @[]
  var heads: seq[SurveyHead] = @[]
  var reports: typeof(result.survey.coords) = @[]
  for held in files:
    ctx.checkCancelled()
    let draft = held.draft
    let (kind, choices) = draft.readingOf
    let path = draft.path
    let fmt = if draft.format == sfP1: jkP1 else: jkSps
    let modified = timeOfNs(draft.modified.get(0))
    let headers = headerText(draft.headers)
    let header = if fmt == jkP1: draft.head else: headers
    heads.add draft.headOf(kind)
    result.heldFiles.add entryOf(dir, draft, choices)
    var fp = target
    fp.name = draft.name
    fp.source = result.heldFiles[^1].crs
    var placing = Placing()
    let placed = 'R' in draft.contents or 'S' in draft.contents
    var builder = initSurveyFileBuilder(path, kind, draft.size.get(0), modified, naming,
      opts.trailingDigits)
    var sps = readHeaderRecords(headers)
    sps.name = draft.name
    if placed:
      try:
        fp = headPlace(fp, fmt, header, fmt == jkSps or draft.head.len >= draft.size.get(0),
          draft.revision == "angles")
        placing = newPlacing(fp)
      except CoordError as e:
        refusePlacement(path, e)
        continue
    if fmt == jkSps:
      for part in access.heldParts(held.id, ctx):
        var cursor = initBlockCursor(part.data)
        case part.kind
        of spX, spO:
          let domain = if part.kind == spX: rdSource else: rdReceiver
          sps.relations = cursor.readRelations(uint32(part.records))
          g[].addSps(sps, domain)
          if layers: builder.addRelations(sps, domain)
          sps.relations.setLen 0
        of spP1Info: discard
    for role in SurveyPointKind:
      for page in access.heldPoints(role, held.id, ctx):
        sps.points = newSeqOfCap[SpsPoint](page.len)
        for row in page: sps.points.add pointOf(row.point, role)
        placing.place(sps)
        g[].addSps(sps)
        if layers:
          for q in sps.points:
            let r = if role == spReceiver: prReceiver else: prSource
            builder.addPoint(r, builder.lineOf(q.lineName, q.line), q.point,
              pointIndex(q.index), q.easting, q.northing, q.elevation, q.code)
      sps.points.setLen(0)
    names.add draft.name
    if layers:
      var layer = builder.finish()
      if placed:
        var report = placing.finish()
        if detailed: report.buildFlaggedStationTable(draft.name)
        report.discardFlaggedInput()
        reports.add (draft.name, path, report)
        layer.placed = reports[^1].report
        layer.keepHeadCrs(fp)
      else: layer.keepHeadOf(draft.headers)
      layer.withLevels()
      result.heldLayers.add move layer
  result.survey = surveyOf(g[], names)
  result.survey.heads = move heads
  result.survey.coords = move reports
  result.survey.notes = doc.notes
  result.geometry = move g
  if layers: result.surveyGrids = some(collectSurveyGrids(result.heldLayers, []))
  result.layers = result.heldLayers.len
  result.restoreMs = float64((getMonoTime() - began).inMicroseconds) / 1000

proc restoreWork*(access: RecordsAccess; dir: string; doc: ProjectDoc; target: FilePlace;
    layers: bool; to: Poster): JobWork {.jobMaker.} =
  ## Restores the held survey on a worker. A file that cannot be placed fails the job
  ## with its placement error and leaves the other layers usable.
  result = proc(ctx: JobContext) {.gcsafe.} =
    var news = ProjectNews(dir: dir, kind: pnSurvey)
    var refusals: seq[string] = @[]
    proc refusePlacement(path: string; error: ref CoordError) =
      refusals.add error.msg
      refuseLoad(to, ctx.id, path, error.msg)
    {.cast(gcsafe).}:
      try:
        news = readHeldSurvey(access, dir, doc, target, layers, ctx, refusePlacement)
      except JobCancelledError: raise
      except CatchableError as e:
        news.surveyFailure = e.msg
        refusals.add e.msg
        # A damaged part can prevent matching while its file is still held.
        try:
          let listing = access.heldListing(dir)
          news.heldFiles = listing.files
          news.heldCounts = listing.counts
        except CatchableError: discard # the restore already reports the failure
    to.postResult(ctx, move news, refusals.join("\n"))

proc planWork*(file: ptr SeismicFile; session: SessionId; g: ptr SurveyGeometry;
    names, notes: seq[string]; opts: JoinOptions; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that works out what joining the project's survey `g`
  ## (already made) to open file `session` does (`planJoin`), and posts it
  ## as the import's first job does (`mkJoining`, its geometry nil: the
  ## project keeps its own). Submitted with the file in `reads`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var plan: JoinPlan
    var survey: JoinSurvey
    {.cast(gcsafe).}:
      ctx.setPhase "matching the traces"
      plan = planJoin(file, g[], opts, proc (done, total: int): bool =
        ctx.progress(done, total))
      survey = surveyOf(g[], names)
    if plan.traces != file[].len: raise newException(JobCancelledError, "cancelled")
    survey.notes = notes
    discard ctx.progress(1, 1)
    to.post Msg(job: ctx.id, kind: mkJoining, planSession: session, plan: move plan,
      joinSurvey: move survey)
