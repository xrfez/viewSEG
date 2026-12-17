## Restores the survey and map layers from the records database, and plans
## joins for newly opened files against the restored geometry.

import std/[json, jsonutils, math, monotimes, options, strutils, times]
import parseSEG
from ../coordreport import buildFlaggedStationTable, discardFlaggedInput
from ../numbertext import toFloatGuarded
import ../[coords, crsdef, filekinds, inbox, jobs, join, project, session, survey, surveycrs,
  surveyjobs,
  surveyread]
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

func p1Number(lineName: string): float64 =
  result = NaN
  if not lineName.isEmptyOrWhiteSpace:
    try: result = toFloatGuarded(lineName.strip)
    except ValueError: discard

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

proc headOf(draft: SurveyFileDraft): SurveyHead =
  ## What the held headers of `draft` say of its unit, as the import read them.
  let fmt = if draft.format == sfP1: jkP1 else: jkSps
  let header = if fmt == jkP1: draft.head else: headerText(draft.headers)
  SurveyHead(file: JoinFile(path: draft.path, kind: fmt), done: true,
    head: headUnitOf(header, fmt, whole = fmt == jkSps or header.len == draft.size.get(0)))

proc copyOf(dir: string; draft: SurveyFileDraft; copyNames: var seq[string]): SurveyCopy =
  ## The document's entry for held file `draft`; `copyNames` keeps its name apart from the
  ## ones before it.
  let fmt = if draft.format == sfP1: jkP1 else: jkSps
  let crs = if draft.crs.len > 0: parseJson(draft.crs).jsonTo(Option[SourceCrs])
            else: none(SourceCrs)
  copyNames.add copyName(draft.name, copyNames)
  result = SurveyCopy(kind: fmt, copy: SurveyCopies & "/" & copyNames[^1],
    original: placeOf(dir, draft.path), size: draft.size.get(0),
    modified: timeOfNs(draft.modified.get(0)), quick: draft.quick.get(0),
    full: draft.full.get(0), crs: crs)
  if draft.choices.len > 0: result.choices = parseJson(draft.choices).jsonTo(SpsChoices)
  if draft.madeFrom.len > 0: result.original.path = "survey/made/" & draft.name
  for content in SurveyContent:
    if ($content)[0] in draft.contents: result.onlyKinds.incl content

func storeOf(counts: HeldSurveyCounts): StoreInfo =
  ## The document's record of `counts`.
  StoreInfo(sources: counts.sources, receivers: counts.receivers, relations: counts.xRecords,
    receiverRelations: counts.oRecords, splitKnown: true)

type HeldListing* = object
  ## The held survey files as one request to the records database gives them.
  files*: seq[SurveyCopy] ## the document's entries for the files
  heads*: seq[SurveyHead] ## what their headers say of their units
  counts*: StoreInfo      ## what they hold

proc heldListing*(access: RecordsAccess; dir: string): HeldListing =
  ## The document's entries for the held survey files, what their headers say of their
  ## units and what they hold, without reading their records.
  result = HeldListing()
  let answer = access.surveyAnswer(Request(kind: rqHeldSurveyFiles))
  var copyNames: seq[string] = @[]
  for held in answer.surveyFiles:
    result.files.add copyOf(dir, held.draft, copyNames)
    result.heads.add held.draft.headOf
  result.counts = answer.surveyCounts.storeOf

func fileKind(draft: SurveyFileDraft): FileKind =
  case draft.contents
  of "R": result = fkSpsReceiver
  of "S": result = if draft.format == sfP1: fkP1 else: fkSpsSource
  of "X", "O": result = fkSpsRelation
  else: result = fkSps

proc readHeldSurvey*(access: RecordsAccess; dir: string; doc: ProjectDoc; target: FilePlace;
    layers: bool; ctx: JobContext;
    refusePlacement: proc (path: string; error: ref CoordError); detailed = false): ProjectNews =
  ## Makes the held geometry and optional map layers for both import and reopen.
  ## Sources in the database are placed into the current project system here.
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
  var copyNames: seq[string] = @[]
  var heads: seq[SurveyHead] = @[]
  var reports: typeof(result.survey.coords) = @[]
  for held in files:
    ctx.checkCancelled()
    let draft = held.draft
    let kind = draft.fileKind
    let path = draft.path
    let fmt = if draft.format == sfP1: jkP1 else: jkSps
    let modified = timeOfNs(draft.modified.get(0))
    let headers = headerText(draft.headers)
    let header = if fmt == jkP1: draft.head else: headers
    heads.add draft.headOf
    result.heldFiles.add copyOf(dir, draft, copyNames)
    var fp = target
    fp.name = draft.name
    fp.source = result.heldFiles[^1].crs
    var placing = Placing()
    var placed = false
    var builder = initSurveyFileBuilder(path, kind, draft.size.get(0), modified, naming,
      opts.trailingDigits)
    proc beginPlace(angles: bool) =
      if not placed:
        fp = headPlace(fp, fmt, header, fmt == jkSps or draft.head.len >= draft.size.get(0), angles)
        placing = newPlacing(fp)
        placed = true
    var sps = readHeaderRecords(headers)
    sps.name = draft.name
    if fmt == jkSps and ('R' in draft.contents or 'S' in draft.contents):
      try:
        beginPlace(false)
      except CoordError as e:
        refusePlacement(path, e)
        continue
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
      sps.points.setLen 0
    var p1: PLogicalFile
    var pf = P1File(name: draft.name)
    for part in access.heldParts(held.id, ctx):
      var cursor = initBlockCursor(part.data)
      case part.kind
      of spX, spO:
        let domain = if part.kind == spX: rdSource else: rdReceiver
        sps.relations = cursor.readRelations(uint32(part.records))
        g[].addSps(sps, domain)
        if layers: builder.addRelations(sps, domain)
        sps.relations.setLen 0
      of spP1:
        p1 = cursor.readP1Block()
      of spP1Angles:
        var angles: seq[P1Angle] = @[]
        cursor.readP1Angles(uint32(part.records), angles)
        if angles.len != p1.records.len:
          raise newException(IOError, draft.name & ": P1 positions and angles disagree")
        for i, angle in angles:
          p1.records[i].longitude = angle.lon
          p1.records[i].latitude = angle.lat
        pf.files.add move p1
    if pf.files.len > 0:
      try:
        beginPlace(pf.anglesOnly)
        placing.place(pf)
      except CoordError as e:
        refusePlacement(path, e)
        continue
      for lf in pf.files.mitems:
        if lf.format == pfP1:
          for r in lf.records.mitems:
            if fp.latLon and fp.target.isNone:
              if r.easting.isNaN: r.easting = r.longitude
              if r.northing.isNaN: r.northing = r.latitude
            if layers:
              let index = if r.reshoot in {'A'..'Z'}: ord(r.reshoot) - ord('A') + 2 else: 0
              builder.addPoint(prSource, builder.lineOf(r.lineName, p1Number(r.lineName)),
                r.point, int16(index), r.easting, r.northing, NaN)
      g[].addP1(pf)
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
