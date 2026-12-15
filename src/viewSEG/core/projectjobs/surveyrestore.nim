## Restores project survey layers and join geometry from the saved survey
## store, and plans joins for newly opened files against that geometry.

import std/[math, monotimes, options, sequtils, strutils, times]
import parseSEG
from ../coordreport import discardFlaggedInput
from ../numbertext import toFloatGuarded
import ../[coords, filekinds, inbox, jobs, join, project, session, survey, surveycrs, surveyjobs,
  surveystore, threads]
import ../app/surveygrids
import ../records/jobqueries
import jobpost

func roleOf(k: SpsPointKind): PointRole {.inline.} =
  if k == pkSource: prSource else: prReceiver

func pointIndex(i: int): int16 {.inline.} =
  int16(clamp(i, int(low(int16)), int(high(int16))))

func p1Number(lineName: string): float64 =
  result = NaN
  if not lineName.isEmptyOrWhitespace:
    try: result = toFloatGuarded(lineName.strip)
    except ValueError: discard

proc restoreWork*(dir: string; doc: ProjectDoc; layers: bool; places: seq[FilePlace];
    to: Poster; relationsOnly = false; stationCopies: seq[string] = @[];
    collectRows = false): JobWork {.jobMaker.} =
  ## The work of a job that makes the survey of the project in `dir` from
  ## its `survey.bin`: with `layers`, the map's layer of each SPS and P1
  ## file (`mkSurvey`, as a survey file loaded is) and their missing grids, then the joins' geometry
  ## with the project's options (`pnSurvey`). Each file is placed into the
  ## project's system through `places` (one `FilePlace` a file, matched by
  ## name; a missing one is drawn as stored), from the header text the store
  ## kept, with no survey file read. A file that cannot be placed is left out
  ## and refused in the map load's words; the others are made, and the project
  ## still opens. The restore job fails with the placement errors.
  ## `collectRows` includes a database payload for an import or update.
  ## `relationsOnly` limits that payload to template counts. A nonempty `stationCopies`
  ## limits its stations to the listed copies. The store's SPS records are
  ## already limited to each copy's accepted kinds. The restored survey keeps a short
  ## placement report per point file, including when its map layers are already loaded.
  ## When the store cannot be read, or records a file as one kind and its bytes as the
  ## other (a store of an older build), the job posts `pnSurvey` with the reason and fails.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let began = getMonoTime()
    var news = ProjectNews(dir: dir, kind: pnSurvey, relationsOnly: relationsOnly)
    var built: seq[SurveyLayer] = @[]
    var failures: seq[string] = @[]
    proc refusePlacement(path, error: string) =
      failures.add error
      refuseLoad(to, ctx.id, path, error)
    {.cast(gcsafe).}:
      try:
        ctx.setPhase "making the survey kept in the project"
        let opts = doc.options
        let held = places
        var g = new SurveyGeometry
        g[] = initSurveyGeometry()
        g.trailingDigits = opts.trailingDigits
        g.multiComponent = opts.multiComponent
        for ln in opts.lineNames: g[].mapLine(ln.name, ln.line)
        var naming: seq[(string, float64)] = @[]
        for ln in opts.lineNames: naming.add (ln.name, ln.line)
        var names: seq[string] = @[]
        var reports: typeof(news.survey.coords) = @[]
        var b: SurveyFileBuilder
        var building = false
        var fillStations = false
        var preplot = if collectRows: new SurveyPreplot else: nil
        var fileRows = SurveyPreplot()
        var ordinal = 0
        var hasSpsRecords = false
        var earlierX = 0
        var spsHeaders: seq[SpsHeader] = @[]
        var seenHeaders = false
        var placing = Placing()
        var havePlace = false
        var refused = false
        var fileHead = ""
        var fileFp = FilePlace()
        # one file of each kind: of two the store holds the later is used, the earlier is
        # neither on the map nor in the geometry (a project saved when more were allowed)
        # Its record blocks are passed over here so the store is read once, below.
        proc onlyKinds(copy: string): set[SurveyContent] =
          for c in doc.survey:
            if c.copy == copy: return c.onlyKinds
        var stored: seq[tuple[copy: string; kinds: set[SurveyContent]]] = @[]
        try:
          for f in storeFiles(dir.partOf(SurveyStoreName)):
            let selected = onlyKinds(f.copy)
            let kinds = if selected == {}: contentsOf(f.fileKind, f.domain) else: selected
            stored.add (f.copy, kinds)
        except IOError:
          discard # the read below says why the store cannot be used
        var skip = newSeq[bool](stored.len)
        var taken: set[SurveyContent] = {}
        for k in countdown(stored.high, 0):
          if stored[k].kinds * taken != {}:
            skip[k] = true
            news.unused.add stored[k].copy
          else: taken = taken + stored[k].kinds
        var at = -1
        var skipping = false
        var (rows, skipped) = (0, 0)
        var problems: seq[string] = @[]
        proc placeFor(name: string): FilePlace =
          for fp in held:
            if fp.name == name: return fp
          FilePlace(name: name)
        proc markRefused(f: StoredFile; error: string) =
          refused = true
          havePlace = false
          building = false
          refusePlacement(dir.partOf(f.copy), error)
        proc beginPlace(f: StoredFile; kind: JoinFileKind; head: string; whole, angles: bool) =
          if havePlace or refused: return
          fileFp = placeFor(f.name)
          if fileFp.name.len == 0: fileFp.name = f.name
          try:
            fileFp = headPlace(fileFp, kind, head, whole, angles)
            placing = newPlacing(fileFp)
            havePlace = true
          except CoordError as e:
            markRefused(f, e.msg)
        proc copyAngles(pf: var P1File) =
          for lf in pf.files.mitems:
            for r in lf.records.mitems:
              if r.easting.isNaN: r.easting = r.longitude
              if r.northing.isNaN: r.northing = r.latitude
        proc onFile(f: StoredFile) =
          inc at
          skipping = at < skip.len and skip[at]
          fillStations = collectRows and not relationsOnly and
            (stationCopies.len == 0 or f.copy in stationCopies)
          fileRows = SurveyPreplot()
          ordinal = 0
          hasSpsRecords = false
          earlierX = g[].relationCount(rdSource)
          refused = false
          havePlace = false
          placing = Placing()
          fileHead = ""
          fileFp = FilePlace()
          building = false
          spsHeaders = @[]
          seenHeaders = false
          if skipping: return
          # a store written before the kind was told from the bytes may record two kinds
          let told = joinKindOf(f.fileKind, f.kind)
          if told != f.kind:
            raise newException(IOError, "survey.bin records " & f.name &
              " as " & $f.kind & " and its bytes as " & $told)
          if layers and f.kind != jkCsv:
            b = initSurveyFileBuilder(dir.partOf(f.copy), f.fileKind, f.size, f.modified,
              naming, opts.trailingDigits)
            building = true
        proc onHead(f: StoredFile; text: string) =
          if skipping or refused: return
          fileHead = text
        proc onSps(f: StoredFile; part: SpsFile) =
          if skipping or refused: return
          hasSpsRecords = hasSpsRecords or part.points.len > 0 or part.relations.len > 0
          var got = part
          let relations = f.fileKind == fkSpsRelation
          if not relations:
            if not seenHeaders:
              seenHeaders = true
              spsHeaders = got.headers
            if not havePlace:
              beginPlace(f, jkSps, headerText(got.headers), true, false)
            if refused: return
            if havePlace:
              try: placing.place(got)
              except CoordError as e:
                markRefused(f, e.msg)
                return
          elif not seenHeaders:
            seenHeaders = true
            spsHeaders = got.headers
          if fillStations: fileRows.addStations(got, g[], ordinal)
          if building:
            for q in got.points:
              b.addPoint(roleOf(q.kind), b.lineOf(q.lineName, q.line), q.point,
                pointIndex(q.index), q.easting, q.northing, q.elevation, q.code)
            var rel = got
            b.addRelations(rel, f.domain)
          g[].addSps(got, f.domain)
        proc onP1(f: StoredFile; pf: P1File) =
          if skipping or refused: return
          var got = pf
          if not havePlace:
            let whole = fileHead.len > 0 and int64(fileHead.len) >= f.size
            beginPlace(f, jkP1, fileHead, whole, got.anglesOnly)
          if refused: return
          if havePlace:
            try: placing.place(got)
            except CoordError as e:
              markRefused(f, e.msg)
              return
            if fileFp.latLon and fileFp.target.isNone: copyAngles(got)
          if building:
            for lf in got.files:
              if lf.format == pfP1:
                for r in lf.records:
                  let line = b.lineOf(r.lineName, p1Number(r.lineName))
                  let index = if r.reshoot in {'A' .. 'Z'}:
                                int16(ord(r.reshoot) - ord('A') + 2)
                              else: 0'i16
                  b.addPoint(prSource, line, r.point, index, r.easting, r.northing, NaN)
          g[].addP1(got)
        proc onCsv(f: StoredFile; text: string) =
          if skipping or refused: return
          if fillStations and f.role == crReceivers:
            preplot.csvReceiversSupplied = true
          let receivers = if fillStations: addr preplot.csvReceivers else: nil
          rows += g[].addCsv(text, f.name, f.role, problems, skipped, receivers)
        proc onEnd(f: StoredFile) =
          if skipping: return
          if refused:
            building = false
            return
          names.add f.name
          if havePlace:
            try:
              var report = placing.finish()
              report.discardFlaggedInput()
              reports.add (f.name, dir.partOf(f.copy), report)
            except CoordError as e:
              # Without a layer to make, the file stays in the survey with no report.
              if building:
                markRefused(f, e.msg)
                return
          if building:
            var l = b.finish()
            if havePlace:
              l.placed = reports[^1].report
              l.keepHeadCrs(fileFp)
            else:
              l.keepHeadOf(spsHeaders)
            l.withLevels()
            built.add l
            building = false
          if collectRows and g[].relationCount(rdSource) > earlierX:
            for copy in doc.survey:
              if copy.copy == f.copy:
                news.xIdentity.add copy.original.absolute & '\t' & $copy.size & '\t' &
                  $copy.modified.toUnix & '.' & $copy.modified.nanosecond & '\n'
                break
          if f.kind == jkSps and fillStations:
            # A header-only file may have been identified under its temporary copy name.
            let kind = if not hasSpsRecords and f.fileKind in {fkUnknown, fkSps}:
                         spsByName(f.name)
                       else: f.fileKind
            let selected = onlyKinds(f.copy)
            if selected == {}: fileRows.supplyStations(kind)
            else:
              if scReceivers in selected: fileRows.supplied.incl ppReceiver
              if scSources in selected: fileRows.supplied.incl ppSource
            for kind in fileRows.supplied:
              if kind in preplot.supplied: preplot.stations[kind].add fileRows.stations[kind]
              else: preplot.stations[kind] = move fileRows.stations[kind]
              preplot.supplied.incl kind
        readStore(dir.partOf(SurveyStoreName), ctx, StoreReader(onFile: onFile, onSps: onSps,
          onP1: onP1, onHead: onHead, onCsv: onCsv, onEnd: onEnd))
        news.survey = surveyOf(g[], names)
        news.survey.coords = move reports
        news.preplot = move preplot
        news.survey.notes = doc.notes
        (news.survey.csvRows, news.survey.csvSkipped) = (rows, skipped)
        news.geometry = move g
      except JobCancelledError:
        raise
      except CoordError as e:
        refusePlacement(dir, e.msg)
        if news.geometry.isNil:
          var empty = new SurveyGeometry
          empty[] = initSurveyGeometry()
          news.survey = surveyOf(empty[], @[])
          news.geometry = empty
      except CatchableError as e:
        news.surveyFailure = e.msg.splitLines()[0]
        failures.add news.surveyFailure
        built.setLen 0
    ctx.checkCancelled()
    news.layers = built.len
    if layers:
      news.surveyGrids = some(collectSurveyGrids(built,
        doc.survey.mapIt((it.original.absolute, dir.partOf(it.copy)))))
    for l in built.mitems:
      to.post Msg(job: ctx.id, kind: mkSurvey, layer: move l)
    news.restoreMs = float64((getMonoTime() - began).inMicroseconds) / 1000
    clearCycleRoots()
    # `news` is captured by the restore callbacks. Transfer it out of their environment.
    to.postResult(ctx, move news, failures.join("\n"))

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
